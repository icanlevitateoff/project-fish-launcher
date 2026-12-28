import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'files.dart';
import 'log.dart';
import 'settings.dart';

const String _releases = "https://api.github.com/repos/icanlevitateoff/Project-FISH-mp/releases";

/// fishmp.dll, our game server. It also runs in the player's game, where it fixes things for old servers.
/// Downloads it if it's missing or a newer one was released, and says how far that is.
Future<File> prepareGameServerDll({void Function(int received, int total, {required bool update})? onProgress}) async {
  final custom = Settings.instance.gameServerDll.trim();
  if (custom.isNotEmpty) {
    final file = File(custom);
    if (await file.exists()) return file;
    throw "There is no game server DLL at $custom. Fix the path in Settings, or clear it to use Project FISH's.";
  }

  final file = dataFile("game-server", "fishmp.dll");
  try {
    final asset = await _newestAsset();
    final update = await file.exists();
    if (update) {
      final digest = "sha256:${sha256.convert(await file.readAsBytes())}";
      if (asset["digest"] == digest) return file;
    }

    final bytes = await _download(Uri.parse(asset["browser_download_url"]),
        (received, total) => onProgress?.call(received, total ?? asset["size"] ?? 0, update: update));
    if (bytes.length < 2 || bytes[0] != 0x4D || bytes[1] != 0x5A) throw "the download is not a DLL";
    if (asset["digest"] != null && asset["digest"] != "sha256:${sha256.convert(bytes)}") {
      throw "the download is damaged";
    }
    await writeSafely(file, bytes);
    log("[DLL] Downloaded fishmp.dll (${bytes.length} bytes)");
  } catch (error) {
    log("[DLL] Cannot update fishmp.dll: $error");
    if (!await file.exists()) {
      throw "The game server could not be downloaded. Check your internet connection and try again.";
    }
  }
  return file;
}

Future<List<int>> _download(Uri address, void Function(int received, int? total) onProgress) async {
  final client = http.Client();
  try {
    final response = await client.send(http.Request("GET", address)).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) throw "HTTP ${response.statusCode}";
    final bytes = BytesBuilder(copy: false);
    onProgress(0, response.contentLength);
    // A slow connection may take its time, as long as something arrives
    await for (final piece in response.stream.timeout(const Duration(seconds: 30))) {
      bytes.add(piece);
      onProgress(bytes.length, response.contentLength);
    }
    return bytes.takeBytes();
  } finally {
    client.close();
  }
}

/// The released DLL, or the newest development build in developer mode or while nothing is released
Future<Map<String, dynamic>> _newestAsset() async {
  final developer = Settings.instance.developerMode;
  Object? failure;
  for (final release in developer ? ["tags/dev", "latest"] : ["latest", "tags/dev"]) {
    final response = await http.get(Uri.parse("$_releases/$release"),
        headers: {"Accept": "application/vnd.github+json"}).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      failure = "HTTP ${response.statusCode}";
      continue;
    }
    for (final asset in jsonDecode(response.body)["assets"] as List) {
      if (asset["name"] == "fishmp.dll") return asset;
    }
    failure = "the release has no fishmp.dll";
  }
  throw failure ?? "no release found";
}
