import 'dart:io';

import 'package:fish_launcher/core/backend.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/radio.dart';
import 'package:fish_launcher/ui/shell.dart';
import 'package:fish_launcher/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory temporary;
  setUp(() {
    final real = dataDirectory;
    dataDirectory = temporary = Directory.systemTemp.createTempSync("launcher");
    addTearDown(() {
      dataDirectory.deleteSync(recursive: true);
      dataDirectory = real;
    });
  });

  testWidgets("every page shows how far the car radio is, and that it failed", (tester) async {
    tester.view
      ..physicalSize = const Size(1240, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final radio = CarRadio.instance;
    addTearDown(() => radio
      ..progress = null
      ..message = ""
      ..failed = false);
    radio.progress = const RadioProgress("Road trip", "Drive.mp3", 3, 12, 0.279);

    await tester.pumpWidget(MaterialApp(theme: buildTheme(light: false, contrast: false), home: const Shell()));
    await tester.tap(find.text("Car radio 27%"));
    await tester.pump();
    expect(find.text("Making Road trip: 27%, song 3 of 12"), findsOneWidget);
    expect(find.text("Drive.mp3"), findsOneWidget);

    radio
      ..progress = null
      ..message = "Install ffmpeg"
      ..failed = true
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      ..notifyListeners();
    await tester.pump();
    expect(find.text("Car radio failed"), findsOneWidget);
    expect(find.text("Install ffmpeg"), findsOneWidget);
  });

  test("the progress goes up over every song and station", () async {
    final radio = CarRadio.instance;
    for (final (file, seconds) in [("A/1.mp3", 5), ("A/2.flac", 600), ("B/1.ogg", 5)]) {
      final song = File("${temporary.path}/radio/$file")..parent.createSync(recursive: true);
      final made = await Process.run("ffmpeg", ["-v", "error", "-f", "lavfi", "-i", "sine=440:d=$seconds", song.path]);
      expect(made.exitCode, 0, reason: "${made.stderr}");
    }
    File("${temporary.path}/radio/B/2.mp3").writeAsStringSync("not a song");
    Backend.instance.directory.createSync(recursive: true);

    final seen = <RadioProgress>[];
    void listen() {
      if (radio.progress case final progress? when seen.isEmpty || !identical(seen.last, progress)) seen.add(progress);
    }

    radio.addListener(listen);
    await radio.update();
    radio.removeListener(listen);

    expect(radio.failed, isFalse, reason: radio.message);
    expect(radio.ready, ["A", "B"]);
    expect(radio.progress, isNull);
    expect({for (final progress in seen) "${progress.station}${progress.number}/${progress.songs}"}, ["A1/2", "A2/2", "B1/2", "B2/2"]);
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i].fraction, greaterThanOrEqualTo(seen[i - 1].fraction));
    }
    // The long song is most of the progress, and shows more than its start and its end
    final long = seen.where((progress) => progress.number == 2 && progress.station == "A");
    expect(long.last.fraction - long.first.fraction, greaterThan(0.8));
    expect(long.length, greaterThan(20));

    seen.clear();
    await radio.update();
    expect(seen, isEmpty);
  }, skip: Process.runSync("which", ["ffmpeg"]).exitCode != 0 ? "ffmpeg isn't installed" : false);
}
