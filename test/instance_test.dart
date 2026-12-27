import 'dart:io';

import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/instance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("a launcher in another process keeps this one from starting", () async {
    final real = dataDirectory;
    dataDirectory = Directory.systemTemp.createTempSync("launcher");
    addTearDown(() => dataDirectory = real);
    // Locks belong to a process, so the other one has to be real
    final script = dataFile("other.dart")
      ..writeAsStringSync('''
import 'dart:io';
void main() {
  File("${dataFile("launcher.lock").path.replaceAll(r"\", r"\\")}").openSync(mode: FileMode.append).lockSync();
  print("locked");
  stdin.readLineSync();
}''');
    final flutter = Platform.environment["FLUTTER_ROOT"]!;
    final other = await Process.start("$flutter/bin/cache/dart-sdk/bin/dart", [script.path]);
    await other.stdout.first;
    expect(claimInstance(), isFalse);
    other.kill();
    await other.exitCode;
    expect(claimInstance(), isTrue);
  });
}
