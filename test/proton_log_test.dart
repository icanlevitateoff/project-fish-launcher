import 'dart:io';

import 'package:fish_launcher/core/proton_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final redirect in [">", ">>"]) {
    test("Proton's log stays small while a program writes to it with $redirect", () async {
      final folder = Directory.systemTemp.createTempSync("logs");
      addTearDown(() => folder.deleteSync(recursive: true));
      File file(String name) => File("${folder.path}/$name");
      file("steam-default.old.log").writeAsStringSync("from last time");
      file("launcher.old.log").writeAsStringSync("not Proton's");
      final proton = await Process.start("sh", ["-c", 'exec 3$redirect "\$0"; while read line; do echo "\$line" >&3; echo; done', file("steam-default.log").path]);
      final answers = proton.stdout.asBroadcastStream();
      Future<void> write(String line) async {
        final answer = answers.first;
        proton.stdin.writeln(line);
        await answer;
      }

      final log = ProtonLog(folder, limit: 10)..start();
      expect(file("steam-default.old.log").existsSync(), isFalse);
      await write("short");
      await log.check();
      expect(file("steam-default.log").readAsStringSync(), "short\n");
      for (final line in ["111", "2222222222", "3333333333", "4444"]) {
        await write(line);
        await log.check();
      }
      await proton.stdin.close();
      await proton.exitCode;
      await log.stop();
      expect(file("steam-default.start.log").readAsStringSync(), "short\n111\n");
      expect(file("steam-default.old.log").readAsStringSync(), "333333333\n");
      expect(file("steam-default.log").readAsStringSync(), "4444\n");
      expect(folder.listSync(), hasLength(4));
      expect(file("launcher.old.log").readAsStringSync(), "not Proton's");
    }, skip: Platform.isWindows);
  }
}
