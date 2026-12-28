import 'dart:io';

import 'package:fish_launcher/core/builds.dart';
import 'package:fish_launcher/core/sessions.dart';
import 'package:fish_launcher/core/terminal.dart';
import 'package:fish_launcher/core/test_run.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestResult result(Map<String, String> checks, {bool finished = true, String problem = "", String commit = "c5a054b"}) => TestResult(
      version: "13.40",
      time: DateTime(2026, 12, 28, 18, 5),
      problem: problem,
      report: TestReport.fromJson({
        "format": 1,
        "version": "13.40",
        "commit": commit,
        "finished": finished,
        "seconds": 312,
        "checks": [for (final MapEntry(:key, :value) in checks.entries) {"name": key, "state": value, "detail": ""}]
      }));

  test("chooses the versions to test", () {
    final builds = [for (final version in ["26.30", "4.5", "21.50", "32.11"]) Build(directory: "/games/$version", version: version)];
    List<String>? versions(List<String> names) => buildsToTest(names, builds)?.map((build) => build.version).toList();
    expect(versions(["all"]), ["4.5", "21.50", "26.30", "32.11"]);
    expect(versions(["all-supported"]), ["4.5", "26.30"]);
    expect(versions(["26.30", "4.5", "26.30"]), ["4.5", "26.30"]);
    expect(versions(["all-supported", "9.99"]), isNull);
    expect(buildsToTest(["all"], const []), isNull);
    expect(valuesOf(["--no-window", "--test", "4.5", "26.30", "--list"], "--test"), ["4.5", "26.30"]);
    expect(gameArguments(role: Role.server, name: "Server", custom: "", headless: true, test: TestKind.server), containsAll(["-nullrhi", "-fishtest"]));
    expect(gameArguments(role: Role.server, name: "Server", custom: ""), isNot(contains("-fishtest")));
    expect(gameArguments(role: Role.server, name: "Server", custom: "", test: TestKind.player).join(" "), isNot(contains("test")));
    expect(gameArguments(role: Role.player, name: "FISH", custom: "", test: TestKind.player), contains("-fishplaytest"));
  });

  test("only a match that got to its end without a problem passes", () {
    expect(result({"loaded": "pass", "turrets": "skip"}).passed, isTrue);
    expect(result({"loaded": "pass", "bots move": "fail"}).passed, isFalse);
    expect(result({"loaded": "pass", "storm closes": "wait"}).passed, isFalse);
    expect(result({"loaded": "pass", "bots move": "maybe"}).passed, isFalse);
    expect(result({"loaded": "pass"}, finished: false, problem: "The game crashed.").passed, isFalse);
  });

  test("the table names what is wrong and what changed since the last run", () {
    final before = result({"loaded": "pass", "bots move": "pass", "old": "pass"}, commit: "1234567");
    final now = result({"loaded": "pass", "bots move": "fail", "storm": "wait"}, finished: false, problem: "The game crashed.");
    expect(describeRuns([(now, before), (before, before), (before, null)]), """
Version  Result  Checks  Time  Server
13.40    FAILED  1 of 3  5:12  c5a054b
    The game crashed.
    failed: bots move
    not reached: storm
    changed since 2026-12-28 18:05, server 1234567
      it didn't get to the end, which it did before
      bots move: failed, before it passed
      storm: new, wasn't reached
      old: isn't tested any more
13.40    passed  3 of 3  5:12  1234567
    same as 2026-12-28 18:05, server 1234567
13.40    passed  3 of 3  5:12  1234567""");
  });

  test("the line that is kept up to date says what is going on", () {
    String line(TestReport? report) =>
        describeProgress("12.61", const Duration(minutes: 9, seconds: 5), const Duration(minutes: 35), report, "Loading the map");
    TestReport report(Map<String, dynamic> more) => TestReport.fromJson({
          "checks": [for (final state in ["pass", "fail", "wait"]) {"name": "check $state", "state": state}],
          ...more
        });
    expect(line(null), "12.61  9:05 of 35 min  Loading the map");
    expect(line(report({})), "12.61  9:05 of 35 min  2/3 checks  still to come: check wait");
    expect(line(report({"now": "12 bots\n\x1b[2Jalive"})), "12.61  9:05 of 35 min  2/3 checks  12 bots [2Jalive");
    expect(line(report({"now": "x", "finished": true})), endsWith("the test is over, closing the game"));
  });

  test("the history survives a restart, and a damaged one is kept aside", () async {
    final folder = Directory.systemTemp.createTempSync("tests");
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File("${folder.path}/history.json");
    const build = Build(directory: "/games/13.40", version: "13.40");
    final history = TestHistory(file);
    expect(history.last(build, TestKind.server), isNull);
    for (var run = 0; run < 25; run++) {
      await history.add(build, TestKind.server, result({"loaded": "pass"}, commit: "$run"));
    }
    final last = TestHistory(file).last(build, TestKind.server)!;
    expect(last.report.commit, "24");
    expect(TestHistory(file).last(build, TestKind.player), isNull);
    expect(last.changesSince(result({"loaded": "pass"})), isEmpty);
    expect("\"commit\"".allMatches(file.readAsStringSync()), hasLength(20));

    file.writeAsStringSync("{");
    expect(TestHistory(file).last(build, TestKind.server), isNull);
    expect(File("${file.path}.broken").existsSync(), isTrue);
  });
}
