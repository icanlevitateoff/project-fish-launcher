import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'builds.dart';
import 'files.dart';
import 'linux_os.dart';
import 'log.dart';

const String _manifests =
    "https://raw.githubusercontent.com/VastBlast/FortniteManifestArchive/main/Fortnite/Windows";
const List<String> _epicServers = [
  "https://epicgames-download1.akamaized.net/Builds/Fortnite/CloudDir",
  "https://fastly-download.epicgames.com/Builds/Fortnite/CloudDir",
  "https://download.epicgames.com/Builds/Fortnite/CloudDir",
  "https://cloudflare.epicgamescdn.com/Builds/Fortnite/CloudDir",
  "https://egdownload.fastly-edge.com/Builds/Fortnite/CloudDir",
];

const String kNewestSupportedVersion = "30.00";

/// A version that can be downloaded: from Epic's servers if [manifest] is set, otherwise as an archive
class CatalogEntry {
  final String version;
  final Uri archive;
  final String? manifest;

  const CatalogEntry(this.version, this.archive, this.manifest);

  /// Newer than what the game server and backend are made for
  bool get experimental => compareVersions(version, kNewestSupportedVersion) > 0;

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
  HttpClient? _client;
  bool _stopping = false;

  Download(this.entry, this.directory);

  bool get active => stage == DownloadStage.downloading || stage == DownloadStage.unpacking;
  bool get finished => stage == DownloadStage.done;

  void _update(DownloadStage value, {String? failure}) {
    stage = value;
    error = failure;
    notifyListeners();
  }

  Future<void> run() async {
    _stopping = false;
    progress = null;
    _update(DownloadStage.downloading);
    try {
      await Directory(directory).create(recursive: true);
      final archive = File(path.join(directory, ".download"));
      final fromEpic = entry.manifest != null && !await archive.exists() && await _fromEpic();
      if (!fromEpic && !_stopping) {
        await _fetch(archive);
        if (_stopping) return;
        progress = null;
        _update(DownloadStage.unpacking);
        await _unpack(archive);
        if (_stopping) return;
        await archive.delete();
      }
      if (_stopping) return;
      final added = await Library.instance.addFolder(directory);
      if (added.isEmpty && !Library.instance.builds.any((build) => path.isWithin(directory, build.directory) || path.equals(directory, build.directory))) {
        throw "The download finished, but there is no game in it.";
      }
      _update(DownloadStage.done);
    } catch (failure) {
      if (_stopping) return;
      log("[DOWNLOAD] ${entry.version}: $failure");
      _update(DownloadStage.failed, failure: failure is SocketException || failure is HttpException ? "The connection was lost. Try again to continue where it stopped." : "$failure");
    }
  }

  /// What was downloaded stays, so it can continue later
  void pause() {
    _stopping = true;
    _process?.kill();
    _client?.close(force: true);
    speed = 0;
    _update(DownloadStage.paused);
  }

  DateTime _measured = DateTime.now();
  int _sinceMeasured = 0;

  void _count(int bytes, int received, int total) {
    _sinceMeasured += bytes;
    final elapsed = DateTime.now().difference(_measured).inMilliseconds;
    if (elapsed < 500) return;
    speed = _sinceMeasured * 1000 ~/ elapsed;
    _sinceMeasured = 0;
    _measured = DateTime.now();
    progress = total > 0 ? received / total : null;
    notifyListeners();
  }

  Future<void> _fetch(File archive) async {
    final client = _client = HttpClient();
    try {
      var received = await archive.exists() ? await archive.length() : 0;
      final request = await client.getUrl(entry.archive);
      if (received > 0) request.headers.set(HttpHeaders.rangeHeader, "bytes=$received-");
      final response = await request.close();
      if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) return; // Already complete
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw "The download server answered with HTTP ${response.statusCode}.";
      }
      if (response.statusCode == 200) received = 0;
      final total = received + response.contentLength;
      final output = await archive.open(mode: received > 0 ? FileMode.append : FileMode.write);
      try {
        await for (final bytes in response) {
          await output.writeFrom(bytes);
          received += bytes.length;
          _count(bytes.length, received, total);
        }
      } finally {
        await output.close();
      }
    } finally {
      client.close(force: true);
      _client = null;
      speed = 0;
    }
  }

  Future<void> _unpack(File archive) async {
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
    final problems = StringBuffer();
    process.stdout.drain<void>();
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(problems.write);
    final code = await process.exitCode;
    _process = null;
    if (code != 0 && !_stopping) {
      log("[DOWNLOAD] $command exited with $code: $problems");
      throw "The download could not be unpacked. Is the disk full?";
    }
  }

  /// Returns false if Epic no longer has this version, so that the archive is used
  Future<bool> _fromEpic() async {
    final tool = File(path.join(toolsDirectory.path, Platform.isWindows ? "fish-legendary.exe" : "fish-legendary"));
    if (!await tool.exists()) return false;
    final process = _process = await Process.start(tool.path, [
      "--manifest", "$_manifests/${entry.manifest}.manifest",
      for (final server in _epicServers) ...["--base-url", server],
      "--output", directory,
    ]);
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) => log("[DOWNLOAD] $line"));
    var done = false;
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
      }
    }
    _process = null;
    speed = 0;
    return done;
  }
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

  void start(CatalogEntry entry, String parent) {
    final download = Download(entry, path.join(parent, "Fortnite ${entry.version}"));
    byVersion[entry.version] = download;
    download.addListener(notifyListeners);
    download.run();
  }

  void stopAll() {
    for (final download in byVersion.values) {
      if (download.active) download.pause();
    }
  }
}
