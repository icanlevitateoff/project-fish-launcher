import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// The archive that every download came from before there was a choice
const String _firstArchive = "Reboot";
const String _epic = "Epic Games";

/// Somewhere a version can be downloaded from: Epic's servers with a [manifest], or an [archive]
class DownloadSource {
  final String name;
  final Uri? archive;
  final String? manifest;

  /// How much there is to download, in bytes. Without the high quality textures, if they are a choice.
  final int? size;

  /// An archive with only the high quality textures and DirectX 12 files, which is unpacked over the other one
  final Uri? hqArchive;

  /// How much more there is with them. Null if this source has no such choice.
  final int? hqSize;

  const DownloadSource(this.name, {this.archive, this.manifest, this.size, this.hqArchive, this.hqSize});

  factory DownloadSource.fromJson(Map<String, dynamic> json) => DownloadSource(json["name"],
      archive: json["archive"] == null ? null : Uri.parse(json["archive"]),
      manifest: json["manifest"],
      size: json["size"],
      hqArchive: json["hqArchive"] == null ? null : Uri.parse(json["hqArchive"]),
      hqSize: json["hqSize"]);

  bool get hasHq => hqSize != null;

  int? sizeWith({required bool hq}) => size == null ? null : size! + (hq ? hqSize ?? 0 : 0);

  /// [manifest] is either the name of one in the usual archive, or the full address of another
  String? get manifestAddress =>
      manifest == null || manifest!.startsWith("https://") ? manifest : "$_manifests/$manifest.manifest";

  String _file(String start) => name == _firstArchive ? start : "$start-${name.replaceAll(RegExp("[^A-Za-z0-9]+"), "-")}";

  /// Each archive has its own files, because one can't continue what another began
  String get partialName => _file(".download");
  String get archiveName => _file(".downloaded");
}

/// A version that can be downloaded. The first of its [sources] is the usual one.
class CatalogEntry {
  final String version;
  final List<DownloadSource> sources;

  const CatalogEntry(this.version, this.sources);

  factory CatalogEntry.fromJson(Map<String, dynamic> json) =>
      CatalogEntry(json["version"], [for (final source in json["sources"]) DownloadSource.fromJson(source)]);

  bool get experimental => whyUnsupported(version) != null;

  /// 30.00 runs in DirectX 12 unless it was changed, and closes itself without those files
  bool get hqByDefault => compareVersions(version, "30.00") >= 0;

  static Future<List<CatalogEntry>> load() async => [
        for (final entry in jsonDecode(await rootBundle.loadString("assets/versions.json")) as List) CatalogEntry.fromJson(entry)
      ]..sort((a, b) => compareVersions(b.version, a.version));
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

  /// With the high quality textures and DirectX 12 files, where the source has them separately
  final bool hq;
  DownloadSource _source;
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

  Download(this.entry, this.directory, {DownloadSource? source, this.hq = false}) : _source = source ?? entry.sources.first;

  DownloadSource get source => _source;

  /// Only while it's paused or failed. What the old source began stays, in case it's chosen again.
  set source(DownloadSource value) {
    if (active) return;
    _source = value;
    _update(DownloadStage.paused);
  }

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
      final source = _source;
      if (source.manifestAddress case final manifest?) {
        await _fromEpic(manifest, stopped, withoutHq: source.hasHq && !hq);
        return await _finish(stopped);
      }
      final archive = File(path.join(directory, source.archiveName));
      final partial = File(path.join(directory, source.partialName));
      if (source.hqArchive case final hqArchive? when hq) {
        final hqPartial = File("${partial.path}-hq"), hqFile = File("${archive.path}-hq");
        final game = source.size! / source.sizeWith(hq: true)!;
        // Either of them means that the game itself is already there
        if (!await hqPartial.exists() && !await hqFile.exists()) {
          await _fetchArchive(source.archive!, partial, archive, stopped, to: game);
          if (stopped()) return;
          await _unpackAll(archive, stopped);
          if (stopped()) return;
          await hqPartial.create();
          await archive.delete();
        }
        _update(DownloadStage.downloading);
        await _fetchArchive(hqArchive, hqPartial, hqFile, stopped, from: game);
        if (stopped()) return;
        await _unpackAll(hqFile, stopped);
      } else {
        await _fetchArchive(source.archive!, partial, archive, stopped);
        if (stopped()) return;
        await _unpackAll(archive, stopped);
      }
      await _finish(stopped);
    } catch (failure) {
      if (stopped()) return;
      log("[DOWNLOAD] ${entry.version}: $failure");
      _update(DownloadStage.failed, failure: "$failure");
    }
  }

  /// Downloads to [partial], which becomes [archive] once it's complete. It takes the progress [from] there [to] there.
  Future<void> _fetchArchive(Uri address, File partial, File archive, bool Function() stopped,
      {double from = 0, double to = 1}) async {
    if (await archive.exists()) return;
    final fetch = _fetch = Fetch(address, partial);
    try {
      await fetch.run((received, total, speed) {
        this.speed = speed;
        progress = total > 0 ? from + (to - from) * received / total : null;
        notifyListeners();
      });
    } finally {
      _fetch = null;
      speed = 0;
    }
    if (!stopped()) await partial.rename(archive.path);
  }

  Future<void> _unpackAll(File archive, bool Function() stopped) async {
    progress = null;
    _update(DownloadStage.unpacking);
    while (true) {
      await _unpack(archive, stopped);
      if (stopped()) return;
      final inner = await archiveInside(Directory(directory));
      if (inner == null) return;
      // Takes the place of the one it came in, so that trying again continues here
      await inner.rename(archive.path);
    }
  }

  Future<void> _finish(bool Function() stopped) async {
    if (stopped()) return;
    final added = await Library.instance.addFolder(directory);
    if (added.isEmpty && !Library.instance.builds.any((build) => path.isWithin(directory, build.directory) || path.equals(directory, build.directory))) {
      throw "The download finished, but there is no game in it.";
    }
    // The archive itself, and what other sources began. That isn't needed any more, and can be as large as the game
    await for (final file in Directory(directory).list()) {
      if (file is File && path.basename(file.path).startsWith(".download")) await file.delete();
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

  Future<void> _fromEpic(String manifest, bool Function() stopped, {required bool withoutHq}) async {
    final tool = File(path.join(toolsDirectory.path, Platform.isWindows ? "fish-legendary.exe" : "fish-legendary"));
    if (!await tool.exists()) throw "${path.basename(tool.path)} is missing from the launcher. Install it again, or choose another source.";
    final process = _process = await Process.start(tool.path, [
      "--manifest", manifest,
      for (final server in _epicServers) ...["--base-url", server],
      "--output", directory,
      if (withoutHq) "--without-hq",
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
          failure = event["message"];
      }
    }
    _process = null;
    speed = 0;
    if (!done && !stopped()) throw failure ?? "The download stopped unexpectedly. The logs may say more.";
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
    for (final MapEntry(key: version, value: saved) in _saved.entries) {
      final entry = catalog[version];
      // Before there was a choice, only the folder was saved, and Epic's servers came first
      final (directory, name) = switch (saved) {
        {"directory": final String directory, "source": final String name} => (directory, name),
        final String directory => (
            directory,
            [".download", ".downloaded"].any((name) => File(path.join(directory, name)).existsSync()) ? _firstArchive : _epic
          ),
        _ => ("", "")
      };
      if (entry == null || byVersion.containsKey(version) || !Directory(directory).existsSync()) continue;
      final source = entry.sources.where((source) => source.name == name).firstOrNull;
      // Before that was a choice, everything was downloaded
      final hq = saved is! Map || saved["hq"] != false;
      _add(Download(entry, directory, source: source, hq: hq)..stage = DownloadStage.paused);
    }
    notifyListeners();
  }

  void start(CatalogEntry entry, String picked, {DownloadSource? source, bool hq = false}) {
    final download = Download(entry, downloadDirectory(entry.version, picked), source: source, hq: hq);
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
    final current = {
      for (final download in unfinished)
        download.entry.version: {"directory": download.directory, "source": download.source.name, "hq": download.hq}
    };
    // This also runs for every bit of progress
    if (jsonEncode(current) != jsonEncode(_saved)) Settings.instance.set("downloads", current);
    notifyListeners();
  }

  Map<String, dynamic> get _saved => Settings.instance.get("downloads", const <String, dynamic>{});

  void stopAll() {
    for (final download in byVersion.values) {
      if (download.active) download.pause();
    }
  }
}
