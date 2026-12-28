import 'dart:io';

import 'package:fish_launcher/core/downloads.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the high quality textures come second, and trying again doesn't download the game again", () async {
    final realData = dataDirectory;
    final temp = Directory.systemTemp.createTempSync("hq");
    dataDirectory = Directory("${temp.path}/data")..createSync();
    addTearDown(() {
      dataDirectory = realData;
      temp.deleteSync(recursive: true);
    });

    Future<List<int>> zip(String name, String file) async {
      File("${temp.path}/$name/$file")
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(name);
      final result = await Process.run("7z", ["a", "-tzip", "../$name.zip", "FortniteGame"], workingDirectory: "${temp.path}/$name");
      expect(result.exitCode, 0, reason: "${result.stdout}");
      return File("${temp.path}/$name.zip").readAsBytesSync();
    }

    const exe = "FortniteGame/Binaries/Win64/FortniteClient-Win64-Shipping.exe";
    const textures = "FortniteGame/Content/Paks/pakchunk10optional-WindowsClient.ucas";
    final files = {"/game": await zip("game", exe), "/hq": await zip("hq", textures)};
    final asked = <String>[];
    final server = await HttpServer.bind("127.0.0.1", 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      asked.add(request.uri.path);
      if (asked.length == 2) {
        request.response.statusCode = 500;
      } else {
        request.response
          ..contentLength = files[request.uri.path]!.length
          ..add(files[request.uri.path]!);
      }
      request.response.close();
    });

    Uri address(String path) => Uri.parse("http://127.0.0.1:${server.port}$path");
    final source = DownloadSource("FISH", archive: address("/game"), size: 60, hqArchive: address("/hq"), hqSize: 40);
    final entry = CatalogEntry("26.30", [source]);
    final folder = "${temp.path}/Fortnite 26.30";
    final first = Download(entry, folder, hq: true);
    await first.run();
    expect(first.stage, DownloadStage.failed);
    expect(asked, ["/game", "/hq"]);

    // As after closing the launcher
    final download = Download(entry, folder, hq: true);
    await download.run();
    expect((download.stage, download.error), (DownloadStage.done, null));
    expect(asked, ["/game", "/hq", "/hq"]);
    expect(File("$folder/$exe").readAsStringSync(), "game");
    expect(File("$folder/$textures").readAsStringSync(), "hq");
    expect(Directory(folder).listSync().map((entity) => entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty)), ["FortniteGame"]);

    asked.clear();
    final small = Download(entry, "${temp.path}/small");
    await small.run();
    expect((small.stage, asked.first, asked.contains("/hq")), (DownloadStage.done, "/game", false), reason: small.error);
  }, skip: !Platform.isLinux);
}
