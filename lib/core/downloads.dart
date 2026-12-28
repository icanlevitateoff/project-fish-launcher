import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'builds.dart';
import 'fetch.dart';
import 'files.dart';
import 'linux_os.dart';
import 'log.dart';
import 'settings.dart';

const String _manifests =
    "https://raw.githubusercontent.com/VastBlast/FortniteManifestArchive/main/Fortnite/Windows";
const List<String> _epicServers = [
  "https://epicgames-download1.akamaized.net/Builds/Fortnite/CloudDir",
  "https://fastly-download.epicgames.com/Builds/Fortnite/CloudDir",
  "https://download.epicgames.com/Builds/Fortnite/CloudDir",
  "https://cloudflare.epicgamescdn.com/Builds/Fortnite/CloudDir",
  "https://egdownload.fastly-edge.com/Builds/Fortnite/CloudDir",
];

/// A version that can be downloaded: from Epic's servers if [manifest] is set, otherwise as an archive
class CatalogEntry {
  final String version;
  final Uri archive;
  final String? manifest;

  const CatalogEntry(this.version, this.archive, this.manifest);

  /// [manifest] is either the name of one in the usual archive, or the full address of another
  String? get manifestAddress =>
      manifest == null || manifest!.startsWith("https://") ? manifest : "$_manifests/$manifest.manifest";

  bool get experimental => whyUnsupported(version) != null;

  static Future<List<CatalogEntry>> load() async => [
        for (final entry in jsonDecode(await rootBundle.loadString("assets/versions.json")) as List)
          CatalogEntry(entry["version"], Uri.parse(entry["archive"]), entry["manifest"])
      ]..sort((a, b) => compareVersions(b.version, a.version));
}

/// Archive sizes, asked from the server once and then remembered
class ArchiveSizes {
  static final Map<String, Future<int?>> _sizes = {};

  static Future<int?> of(CatalogEntry entry) => _sizes[entry.version] ??= _ask(entry);

  static Future<int?> _ask(CatalogEntry entry) async {
    try {
      final response = await http.head(entry.archive).timeout(const Duration(seconds: 15));
      return response.statusCode == 200 ? int.tryParse(response.headers["content-length"] ?? "") : null;
    } catch (_) {
      return null;
    }
  }
}

String formatSize(num bytes) {
  final gigabytes = bytes / 1e9;
  return gigabytes >= 1 ? "${gigabytes.toStringAsFixed(1)} GB" : "${(bytes / 1e6).toStringAsFixed(0)} MB";
}

/// Some versions come as an archive with another archive in it. Returns that one, or null once the game is there.
Future<File?> archiveInside(Directory directory) async {
  File? found;
  await for (final entity in directory.list(recursive: true, followLinks: false)) {
    if (path.basename(entity.path) == "FortniteGame") return null;
    if (entity is File && const {".7z", ".rar", ".zip"}.contains(path.extension(entity.path).toLowerCase())) {
      if (found == null || await entity.length() > await found.length()) found = entity;
    }
  }
  return found;
}

enum DownloadStage { downloading, unpacking, paused, failed, done }

class Download extends ChangeNotifier {
  final CatalogEntry entry;
  final String directory;
  DownloadStage stage = DownloadStage.downloading;

  /// 0 to 1, or null while it isn't known
  double? progress;
  int speed = 0;
  String? error;
  Process? _process;
  Fetch? _fetch;
  Future<void>? _running;

  /// Goes up with every start and pause, so that an earlier run knows it was stopped
  int _attempt = 0;

  Download(this.entry, this.directory);

  bool get active => stage == DownloadStage.downloading || stage == DownloadStage.unpacking;
  bool get finished => stage == DownloadStage.done;

  void _update(DownloadStage value, {String? failure}) {
    stage = value;
    error = failure;
    notifyListeners();
  }

  /// Starts it, or continues what was downloaded before
  Future<void> run() => _running = _run(_running, ++_attempt);

  Future<void> _run(Future<void>? previous, int attempt) async {
    bool stopped() => attempt != _attempt;
    progress = null;
    _update(DownloadStage.downloading);
    // Two at once would write to the same files
    await previous;
    if (stopped()) return;
    try {
      await Directory(directory).create(recursive: true);
      final partial = File(path.join(directory, ".download"));
      final archive = File(path.join(directory, ".downloaded"));
      if (!await archive.exists()) {
        if (entry.manifest != null && !await partial.exists() && await _fromEpic(stopped)) {
          return await _finish(stopped);
        }
        if (stopped()) return;
        final fetch = _fetch = Fetch(entry.archive, partial);
        try {
          await fetch.run((received, total, speed) {
            this.speed = speed;
            progress = total > 0 ? received / total : null;
            notifyListeners();
          });
        } finally {
          _fetch = null;
          speed = 0;
        }
        if (stopped()) return;
        await partial.rename(archive.path);
      }
      progress = null;
      _update(DownloadStage.unpacking);
      while (true) {
        await _unpack(archive, stopped);
        if (stopped()) return;
        final inner = await archiveInside(Directory(directory));
        if (inner == null) break;
        // Takes the place of the one it came in, so that trying again continues here
        await inner.rename(archive.path);
      }
      await archive.delete();
      await _finish(stopped);
    } catch (failure) {
      if (stopped()) return;
      log("[DOWNLOAD] ${entry.version}: $failure");
      _update(DownloadStage.failed, failure: "$failure");
    }
  }

  Future<void> _finish(bool Function() stopped) async {
    if (stopped()) return;
    final added = await Library.instance.addFolder(directory);
    if (added.isEmpty && !Library.instance.builds.any((build) => path.isWithin(directory, build.directory) || path.equals(directory, build.directory))) {
      throw "The download finished, but there is no game in it.";
    }
    _update(DownloadStage.done);
  }

  /// What was downloaded stays, so it can continue later
  void pause() {
    _attempt++;
    _process?.kill();
    _fetch?.stop();
    speed = 0;
    _update(DownloadStage.paused);
  }

  Future<void> _unpack(File archive, bool Function() stopped) async {
    final input = await archive.open();
    final magic = String.fromCharCodes(await input.read(4));
    await input.close();
    final rar = magic == "Rar!";

    final String command;
    final List<String> arguments;
    if (Platform.isWindows) {
      // Windows comes with a tar that reads zip, and rar since Windows 11
      (command, arguments) = ("tar", ["-xf", archive.path, "-C", directory]);
    } else {
      final name = rar ? "unrar" : "7z";
      final tool = await findLinuxTool(name);
      if (tool == null) throw "Install $name to unpack this version, then try again.";
      command = tool;
      arguments = rar
          ? ["x", "-o+", "-idq", archive.path, "$directory/"]
          : ["x", "-y", "-bso0", "-bsp0", "-o$directory", archive.path];
    }
    final process = _process = await Process.start(command, arguments);
    if (stopped()) process.kill();
    final problems = StringBuffer();
    process.stdout.drain<void>();
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(problems.write);
    final code = await process.exitCode;
    _process = null;
    if (code != 0 && !stopped()) {
      log("[DOWNLOAD] $command exited with $code: $problems");
      throw "The download could not be unpacked. Is the disk full?${Platform.isWindows ? " This also needs Windows 11." : ""}";
    }
  }

  /// Returns false if Epic no longer has this version, so that the archive is used. Once part of it
  /// is there, a failure is thrown instead, because the archive would start over.
  Future<bool> _fromEpic(bool Function() stopped) async {
    final tool = File(path.join(toolsDirectory.path, Platform.isWindows ? "fish-legendary.exe" : "fish-legendary"));
    if (!await tool.exists()) return false;
    final process = _process = await Process.start(tool.path, [
      "--manifest", entry.manifestAddress!,
      for (final server in _epicServers) ...["--base-url", server],
      "--output", directory,
    ]);
    if (stopped()) process.kill();
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) => log("[DOWNLOAD] $line"));
    var done = false;
    String? failure;
    await for (final line in process.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
      final Map<String, dynamic> event;
      try {
        event = jsonDecode(line);
      } on FormatException {
        continue;
      }
      switch (event["type"]) {
        case "progress":
          progress = (event["progress"] as num) / 100;
          speed = event["speed"];
          notifyListeners();
        case "done":
          done = true;
        case "error":
          log("[DOWNLOAD] Epic: ${event["message"]}");
          if (progress != null) failure = event["message"];
      }
    }
    _process = null;
    speed = 0;
    if (failure != null && !stopped()) throw failure;
    return done;
  }
}

/// The version gets its own folder in [picked]. If that is such a folder itself, for example picked
/// again to continue, it goes next to it and not inside.
String downloadDirectory(String version, String picked) {
  final parent = RegExp(r"^Fortnite \d+\.\d+$").hasMatch(path.basename(picked)) ? path.dirname(picked) : picked;
  return path.join(parent, "Fortnite $version");
}

class Downloads extends ChangeNotifier {
  static final Downloads instance = Downloads._();

  Downloads._();

  final Map<String, Download> byVersion = {};

  /// Everything that was started and isn't finished, paused and failed ones too
  List<Download> get unfinished => [
        for (final download in byVersion.values)
          if (!download.finished) download
      ];

  /// Shows the unfinished downloads from last time as paused, so that they can continue
  Future<void> restore() async {
    final catalog = {for (final entry in await CatalogEntry.load()) entry.version: entry};
    for (final MapEntry(key: version, value: directory) in _saved.entries) {
      final entry = catalog[version];
      if (entry == null || byVersion.containsKey(version) || !Directory(directory).existsSync()) continue;
      _add(Download(entry, directory)..stage = DownloadStage.paused);
    }
    notifyListeners();
  }

  void start(CatalogEntry entry, String picked) {
    final download = Download(entry, downloadDirectory(entry.version, picked));
    _add(download);
    download.run();
  }

  /// Takes it off the list. What was downloaded stays in its folder.
  void remove(Download download) {
    if (download.active) download.pause();
    download.removeListener(_changed);
    byVersion.remove(download.entry.version);
    _changed();
  }

  void _add(Download download) {
    byVersion[download.entry.version] = download;
    download.addListener(_changed);
  }

  void _changed() {
    final current = {for (final download in unfinished) download.entry.version: download.directory};
    if (!mapEquals(current, _saved)) Settings.instance.set("downloads", current);
    notifyListeners();
  }

  Map<String, String> get _saved => {
        for (final MapEntry(:key, :value) in Settings.instance.get("downloads", const <String, dynamic>{}).entries)
          if (value is String) key: value
      };

  void stopAll() {
    for (final download in byVersion.values) {
      if (download.active) download.pause();
    }
  }
}
