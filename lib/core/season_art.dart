import 'dart:io';

import 'package:http/http.dart' as http;

import 'builds.dart';
import 'files.dart';

/// Lobby pictures on Epic's own server, where the game loads them from. The launcher doesn't ship any of Epic's art.
const Map<String, String> _pictures = {
  "19": "t-bp19-lobby-xmas-2048x1024-f85d2684b4af.png",
  "20": "t-bp20-lobby-2048x1024-d89eb522746c.png",
  "20.40": "t-bp20-40-armadillo-glowup-lobby-2048x2048-2048x2048-3b83b887cc7f.jpg",
  "21": "s21-lobby-background-2048x1024-2e7112b25dc3.jpg",
  "21.30": "nss-lobbybackground-2048x1024-f74a14565061.jpg",
  "22": "t-bp22-lobby-square-2048x2048-2048x2048-e4e90c6e8018.jpg",
  "23": "t-bp23-lobby-2048x1024-2048x1024-26f2c1b27f63.png",
  "23.10": "t-bp23-winterfest-lobby-square-2048x2048-2048x2048-277a476e5ca6.png",
  "24": "t-ch4s2-bp-lobby-4096x2048-edde08d15f7e.jpg",
  "25": "s25-lobby-4k-4096x2048-4a832928e11f.jpg",
  "25.11": "t-s25-14dos-lobby-4096x2048-2be24969eee3.jpg",
};

String seasonOf(String version) => version.split(".").first;

/// The loading picture of an installed game from the same season
File? installedArt(String version, List<Build> builds) {
  for (final build in builds) {
    if (seasonOf(build.version) == seasonOf(version) && build.splash.existsSync()) return build.splash;
  }
  return null;
}

final Map<String, Future<File?>> _loaded = {};

/// Epic's picture for a version, kept on disk after the first time. Null if there is none or we're offline.
Future<File?> seasonArt(String version) {
  final name = _pictures[version] ?? _pictures[seasonOf(version)];
  return name == null ? Future.value(null) : _loaded[name] ??= _load(name);
}

Future<File?> _load(String name) async {
  final file = dataFile("pictures", name);
  if (await file.exists()) return file;
  try {
    final response =
        await http.get(Uri.https("cdn2.unrealengine.com", "/$name")).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return null;
    await writeSafely(file, response.bodyBytes);
    return file;
  } catch (_) {
    _loaded.remove(name); // Try again when the card shows up next time
    return null;
  }
}
