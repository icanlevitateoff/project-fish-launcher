import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'builds.dart';
import 'downloads.dart';
import 'log.dart';
import 'settings.dart';

/// The project's own archive. Its front page is nginx's list of the files that are there.
final Uri _archive = Uri.parse("https://fnbuilds.icanlevitate.xyz/");
const String kOwnArchive = "Project FISH";

/// The builds in a list of files with their sizes, like 30.00-CL-33962396.zip. One that ends in -hq.zip has only the
/// high quality textures and DirectX 12 files.
Map<String, DownloadSource> archiveSources(Map<String, dynamic> files, Uri address) {
  final name = RegExp(r"^(\d+\.\d+)-CL-(\d+)\.zip$");
  final newest = <String, int>{};
  final sources = <String, DownloadSource>{};
  for (final MapEntry(key: file, value: size) in files.entries) {
    final match = name.firstMatch(file);
    if (match == null || size is! int) continue;
    final version = match[1]!, change = int.parse(match[2]!);
    if (change < (newest[version] ?? 0)) continue;
    newest[version] = change;
    final hq = "${file.substring(0, file.length - 4)}-hq.zip";
    final hqSize = files[hq];
    sources[version] = DownloadSource(kOwnArchive,
        archive: address.resolve(file),
        size: size,
        hqArchive: hqSize is int ? address.resolve(hq) : null,
        hqSize: hqSize is int ? hqSize : null);
  }
  return sources;
}

/// The zips and their sizes from the page that nginx makes for a folder
Map<String, int> readFileList(String page) => {
      for (final match in RegExp(r'<a href="([\w.-]+\.zip)">[^<]*</a>\s+\S+ \S+\s+(\d+)\s').allMatches(page))
        match[1]!: int.parse(match[2]!)
    };

/// Every version that can be downloaded, the newest first
class Catalog extends ChangeNotifier {
  static final Catalog instance = Catalog(_archive);

  final Uri archive;
  List<CatalogEntry>? _builtIn;

  Catalog(this.archive);

  /// Null until it's loaded. The project's archive comes first, as it was when it last answered.
  List<CatalogEntry>? get entries {
    final builtIn = _builtIn;
    if (builtIn == null) return null;
    final own = archiveSources(Settings.instance.get("archive_files", const <String, dynamic>{}), archive);
    return [
      for (final entry in builtIn) CatalogEntry(entry.version, [?own.remove(entry.version), ...entry.sources]),
      for (final MapEntry(key: version, value: source) in own.entries) CatalogEntry(version, [source])
    ]..sort((a, b) => compareVersions(b.version, a.version));
  }

  Future<void> load() async {
    if (_builtIn != null) return;
    final json = jsonDecode(await rootBundle.loadString("assets/versions.json")) as List;
    _builtIn = [for (final entry in json) CatalogEntry.fromJson(entry)];
    notifyListeners();
  }

  /// Asks the project's archive what it has now, because builds are still being added
  Future<void> refresh() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final response = await (await client.getUrl(archive)).close();
      if (response.statusCode != HttpStatus.ok) throw "HTTP ${response.statusCode}";
      final page = await response.transform(utf8.decoder).join();
      if (!page.contains("Index of /")) throw "it didn't answer with a list of files";
      final files = readFileList(page);
      if (mapEquals<String, dynamic>(files, Settings.instance.get("archive_files", const <String, dynamic>{}))) return;
      Settings.instance.set("archive_files", files);
      notifyListeners();
    } catch (error) {
      log("[DOWNLOAD] The project's archive can't be reached: $error");
    } finally {
      client.close(force: true);
    }
  }
}
