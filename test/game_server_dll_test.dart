import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/game_server_dll.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    final real = dataDirectory;
    dataDirectory = Directory.systemTemp.createTempSync("launcher");
    addTearDown(() {
      dataDirectory.deleteSync(recursive: true);
      dataDirectory = real;
    });
  });

  test("the download of the game server says how far it is", () async {
    Future<List<(int, int, bool)>> prepare(List<List<int>> pieces, {bool cutOff = false}) async {
      final all = pieces.expand((piece) => piece).toList();
      final progress = <(int, int, bool)>[];
      await http.runWithClient(
          () => prepareGameServerDll(
              onProgress: (received, total, {required update}) => progress.add((received, total, update))),
          () => MockClient.streaming((request, _) async {
                if (request.url.host == "api.github.com") {
                  final release = {
                    "assets": [
                      {"name": "fishmp.dll", "digest": "sha256:${sha256.convert(all)}", "browser_download_url": "https://example.com/dll"}
                    ]
                  };
                  return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(release))), 200);
                }
                return http.StreamedResponse(Stream.fromIterable(cutOff ? pieces.take(1) : pieces), 200, contentLength: all.length);
              }));
      return progress;
    }

    final file = dataFile("game-server", "fishmp.dll");
    final first = [[0x4D, 0x5A, 1], [2, 3]];
    expect(await prepare(first), [(0, 5, false), (3, 5, false), (5, 5, false)]);
    expect(await file.readAsBytes(), [0x4D, 0x5A, 1, 2, 3]);

    // Nothing to download, so nothing to show
    expect(await prepare(first), isEmpty);

    final second = [[0x4D, 0x5A], [7, 8]];
    expect((await prepare(second, cutOff: true)).last, (2, 4, true));
    expect(await file.readAsBytes(), [0x4D, 0x5A, 1, 2, 3], reason: "half an update must not replace it");
    expect((await prepare(second)).last, (4, 4, true));
    expect(await file.readAsBytes(), [0x4D, 0x5A, 7, 8]);
  });
}
