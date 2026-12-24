import 'dart:io';

import 'package:fish_launcher/core/downloads.dart';
import 'package:fish_launcher/core/fetch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final content = List.generate(9000000, (index) => index * 7 % 251);
  late HttpServer server;
  late Directory directory;
  late File file;

  /// How the server answers a request, with where it should start and how many there were
  late void Function(HttpRequest request, int start, int number) answer;
  final starts = <int>[];

  void send(HttpRequest request, int start) {
    request.response.statusCode = start > 0 ? 206 : 200;
    request.response.contentLength = content.length - start;
    request.response.add(content.sublist(start));
    request.response.close().ignore(); // It may be cut off on purpose
  }

  setUp(() async {
    starts.clear();
    directory = await Directory.systemTemp.createTemp("fetch");
    file = File("${directory.path}/file");
    server = await HttpServer.bind("127.0.0.1", 0);
    server.listen((request) {
      final range = request.headers.value("range");
      starts.add(range == null ? 0 : int.parse(range.substring(6, range.length - 1)));
      answer(request, starts.last, starts.length);
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await directory.delete(recursive: true);
  });

  Fetch fetch({List<Duration> patience = const [Duration.zero, Duration.zero]}) =>
      Fetch(Uri.parse("http://127.0.0.1:${server.port}/file"), file, patience: patience);

  test("downloads the whole file", () async {
    answer = (request, start, _) => send(request, start);
    await fetch().run((_, _, _) {});
    expect(await file.readAsBytes(), content);
  });

  test("continues a download, also when the server first offers to start over", () async {
    await file.writeAsBytes(content.sublist(0, 5000001));
    answer = (request, start, number) => send(request, number == 1 ? 0 : start);
    await fetch().run((_, _, _) {});
    expect(starts, [5000001, 5000001]);
    expect(await file.readAsBytes(), content);
  });

  test("keeps what is there when the server won't continue", () async {
    await file.writeAsBytes(content.sublist(0, 5000001));
    answer = (request, _, _) => send(request, 0);
    await expectLater(fetch().run((_, _, _) {}), throwsA(contains("can't continue")));
    expect(await file.length(), 5000001);
  });

  test("a complete file isn't downloaded again", () async {
    await file.writeAsBytes(content);
    answer = (request, _, _) {
      request.response.statusCode = 416;
      request.response.close();
    };
    await fetch().run((_, _, _) {});
    expect(await file.length(), content.length);
  });

  test("a lost connection keeps what arrived", () async {
    answer = (request, start, number) {
      if (number > 1) return send(request, start);
      request.response.contentLength = content.length;
      request.response.add(content.sublist(0, 6000000));
      request.response.flush().then((_) => server.close(force: true));
    };
    await expectLater(fetch().run((_, _, _) {}), throwsA(contains("connection was lost")));
    final length = await file.length();
    expect(length, greaterThan(0));
    expect(await file.readAsBytes(), content.sublist(0, length));
  });

  test("stopping lets go of the file, and it can continue", () async {
    answer = (request, start, number) {
      if (number > 1) return send(request, start);
      request.response.contentLength = content.length;
      request.response.add(content.sublist(0, 6000000));
      request.response.flush();
    };
    final first = fetch();
    final running = first.run((_, _, _) {});
    await Future.delayed(const Duration(milliseconds: 700));
    first.stop();
    await running;
    expect(await file.length(), inInclusiveRange(1, 6000000));
    await fetch().run((_, _, _) {});
    expect(await file.readAsBytes(), content);
  });

  test("finds an archive inside, unless the game is there", () async {
    expect(await archiveInside(directory), null);
    await File("${directory.path}/.downloaded").writeAsString("outer");
    await File("${directory.path}/11.00/11.00.7z").create(recursive: true);
    expect((await archiveInside(directory))!.path, endsWith("11.00.7z"));
    await Directory("${directory.path}/11.00/FortniteGame").create();
    expect(await archiveInside(directory), null);
  });
}
