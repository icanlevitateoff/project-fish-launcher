import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as path;

import 'broker.dart';
import 'builds.dart';
import 'files.dart';
import 'log.dart';
import 'sessions.dart';

/// How many runs of each build stay in the history
const int _kKeptRuns = 20;

enum CheckState { pass, fail, skip, wait }

class Check {
  final String name;
  final CheckState state;
  final String detail;

  const Check(this.name, this.state, [this.detail = ""]);

  /// Something we don't know counts as failed, so it gets noticed
  factory Check.fromJson(Map<String, dynamic> json) => Check(
      "${json["name"]}", CheckState.values.asNameMap()[json["state"]] ?? CheckState.fail, "${json["detail"] ?? ""}");

  Map<String, dynamic> toJson() => {"name": name, "state": state.name, "detail": detail};
}

/// What the game server, or the player's game, writes down while it tests itself
class TestReport {
  final String commit;
  final bool finished;
  final int seconds;
  final List<Check> checks;

  /// What is happening in the match, or "" from a server that doesn't say
  final String now;

  const TestReport({this.commit = "", this.finished = false, this.seconds = 0, this.checks = const [], this.now = ""});

  factory TestReport.fromJson(Map<String, dynamic> json) => TestReport(
      commit: "${json["commit"] ?? ""}",
      finished: json["finished"] == true,
      seconds: (json["seconds"] as num?)?.round() ?? 0,
      now: "${json["now"] ?? ""}",
      checks: [for (final check in json["checks"] as List? ?? const []) Check.fromJson(check)]);

  /// Null while there's none, or while the server is just writing it
  static TestReport? read(File file) {
    try {
      return TestReport.fromJson(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

/// How the test of one build went
class TestResult {
  final String version;
  final DateTime time;
  final TestReport report;

  /// Why the match didn't get to its end, or "" if it did
  final String problem;

  /// The last lines about a crash
  final List<String> faults;

  const TestResult({required this.version, required this.time, required this.report, this.problem = "", this.faults = const []});

  factory TestResult.fromJson(Map<String, dynamic> json) => TestResult(
      version: json["version"], time: DateTime.parse(json["time"]), report: TestReport.fromJson(json), problem: json["problem"]);

  Map<String, dynamic> toJson() => {
        "version": version,
        "time": time.toIso8601String(),
        "problem": problem,
        "commit": report.commit,
        "finished": report.finished,
        "seconds": report.seconds,
        "checks": report.checks
      };

  Iterable<Check> _all(CheckState state) => report.checks.where((check) => check.state == state);

  List<Check> get failed => _all(CheckState.fail).toList();

  /// The match is over, so what it still waited for didn't happen
  List<Check> get notReached => _all(CheckState.wait).toList();

  bool get passed => problem.isEmpty && failed.isEmpty && notReached.isEmpty;

  /// What is different from the run [before] this one
  List<String> changesSince(TestResult before) {
    String describe(CheckState state) => switch (state) {
          CheckState.pass => "passed",
          CheckState.fail => "failed",
          CheckState.skip => "didn't apply",
          CheckState.wait => "wasn't reached"
        };
    final old = {for (final check in before.report.checks) check.name: check.state};
    final names = {for (final check in report.checks) check.name};
    return [
      if (problem != before.problem) problem.isEmpty ? "it got to the end, which it didn't before" : "it didn't get to the end${before.problem.isEmpty ? ", which it did before" : " for another reason: ${before.problem}"}",
      for (final check in report.checks)
        if (!old.containsKey(check.name))
          "${check.name}: new, ${describe(check.state)}"
        else if (old[check.name] != check.state)
          "${check.name}: ${describe(check.state)}, before it ${describe(old[check.name]!)}",
      for (final name in old.keys)
        if (!names.contains(name)) "$name: isn't tested any more"
    ];
  }
}

/// The earlier runs of every build, by its folder and the kind of test
class TestHistory {
  final File file;
  final Map<String, List<TestResult>> _runs = {};

  TestHistory(this.file) {
    try {
      if (!file.existsSync()) return;
      for (final MapEntry(:key, :value) in (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>).entries) {
        _runs[key] = [for (final run in value) TestResult.fromJson(run)];
      }
    } catch (error) {
      log("[TEST] Cannot read ${file.path}, starting a new one: $error");
      _runs.clear();
      file.renameSync("${file.path}.broken");
    }
  }

  static String _key(Build build, TestKind kind) => kind == TestKind.server ? build.directory : "${build.directory}|${kind.name}";

  TestResult? last(Build build, TestKind kind) => _runs[_key(build, kind)]?.lastOrNull;

  Future<void> add(Build build, TestKind kind, TestResult result) {
    final runs = _runs.putIfAbsent(_key(build, kind), () => [])..add(result);
    if (runs.length > _kKeptRuns) runs.removeRange(0, runs.length - _kKeptRuns);
    return writeSafely(file, utf8.encode(const JsonEncoder.withIndent(" ").convert(_runs)));
  }
}

/// The table at the end: one row for each build, then what is wrong with it and what changed
String describeRuns(List<(TestResult, TestResult?)> runs) {
  final rows = [
    ["Version", "Result", "Checks", "Time", "Server"],
    for (final (result, _) in runs)
      [
        result.version,
        result.passed ? "passed" : "FAILED",
        "${result._all(CheckState.pass).length} of ${result.report.checks.where((check) => check.state != CheckState.skip).length}",
        _time(result.report.seconds),
        result.report.commit.isEmpty ? "?" : result.report.commit
      ]
  ];
  final widths = [for (var column = 0; column < rows.first.length; column++) rows.map((row) => row[column].length).reduce(max)];
  final lines = <String>[];
  String withDetail(Check check) => check.detail.isEmpty ? check.name : "${check.name} (${check.detail})";
  for (final (index, row) in rows.indexed) {
    lines.add([for (final (column, text) in row.indexed) text.padRight(widths[column])].join("  ").trimRight());
    if (index == 0) continue;
    final (result, before) = runs[index - 1];
    if (result.problem.isNotEmpty) lines.add("    ${result.problem}");
    lines.addAll(result.failed.map((check) => "    failed: ${withDetail(check)}"));
    if (result.notReached.isNotEmpty) lines.add("    not reached: ${result.notReached.map((check) => check.name).join(", ")}");
    lines.addAll(result.faults.map((line) => "    | $line"));
    if (before == null) continue;
    final changes = result.changesSince(before);
    final date = before.time.toString().substring(0, 16);
    lines.add("    ${changes.isEmpty ? "same as" : "changed since"} $date${before.report.commit.isEmpty ? "" : ", server ${before.report.commit}"}");
    lines.addAll(changes.map((change) => "      $change"));
  }
  return lines.join("\n");
}

/// "9:05"
String _time(int seconds) => "${seconds ~/ 60}:${"${seconds % 60}".padLeft(2, "0")}";

/// What the test is doing right now, in one line. [doing] is what the launcher itself knows.
String describeProgress(String version, Duration passed, Duration longest, TestReport? report, String doing) {
  final checks = report?.checks ?? const <Check>[];
  final open = checks.where((check) => check.state == CheckState.wait).map((check) => check.name).toList();
  return [
    "$version  ${_time(passed.inSeconds)} of ${longest.inMinutes} min",
    if (checks.isNotEmpty) "${checks.length - open.length}/${checks.length} checks",
    if (report == null)
      doing
    else if (report.finished)
      "the test is over, closing the game"
    else if (report.now.isNotEmpty)
      report.now
    else if (open.isNotEmpty)
      "still to come: ${open.join(", ")}"
  ].join("  ").replaceAll(RegExp(r"[\x00-\x1f\x7f]+"), " ");
}

/// The last line of the terminal, which changes in place. Where that's not possible, such as in a file, it's
/// written again every now and then.
class LiveLine {
  static const Duration _pause = Duration(seconds: 30);

  // Dart only knows the names of some terminals
  final bool _inPlace = stdout.hasTerminal &&
      (Platform.isWindows ? stdout.supportsAnsiEscapes : !const ["", "dumb"].contains(Platform.environment["TERM"] ?? ""));
  final Stopwatch _sinceLast = Stopwatch()..start();

  void show(String text) {
    if (_inPlace) {
      // A longer one would wrap, and only its last part could be replaced
      final width = max(20, stdout.terminalColumns - 1);
      stdout.write("\r\x1b[K${text.length > width ? "${text.substring(0, width - 3)}..." : text}");
    } else if (_sinceLast.elapsed >= _pause) {
      _sinceLast.reset();
      stdout.writeln("  $text");
    }
  }

  /// Makes room for a line that stays
  void clear() {
    if (_inPlace) stdout.write("\r\x1b[K");
  }
}

/// The builds that --test [names] stand for, or null after saying which one there isn't
List<Build>? buildsToTest(List<String> names, List<Build> builds) {
  final chosen = <Build>[];
  for (final name in names) {
    final found = switch (name) {
      "all" => builds,
      "all-supported" => builds.where((build) => whyUnsupported(build.version) == null),
      _ => builds.where((build) => build.version == name).take(1)
    };
    if (found.isEmpty) {
      stderr.writeln(name.startsWith("all")
          ? "There are no versions to test. --add adds some."
          : "There is no version \"$name\". --list shows the ones you have, and --add adds more.");
      return null;
    }
    chosen.addAll(found.where((build) => !chosen.contains(build)));
  }
  chosen.sort((a, b) => compareVersions(a.version, b.version));
  return chosen;
}

/// Tests one build after the other
class TestRun {
  final TestKind kind;

  /// The server plays a whole match in this time, or the player the first part of one, or something hangs
  final Duration longest;

  /// A game server DLL that knows the test reports something long before this
  final Duration longestSilence;

  bool _cancelled = false;
  final LiveLine _live = LiveLine();

  TestRun(this.kind, {this.longest = const Duration(minutes: 35), this.longestSilence = const Duration(minutes: 10)});

  /// Where the game server writes its files: %TEMP%\FishMP
  Directory get _folder => Directory(Platform.isWindows
      ? path.join(Directory.systemTemp.path, "FishMP")
      : path.join(ProtonSettings.prefixDirectory.path, "drive_c", "users", "steamuser", "AppData", "Local", "Temp", "FishMP"));

  void cancel() {
    if (!_cancelled) _say("Stopping");
    _cancelled = true;
    unawaited(_stop("Cancelled"));
  }

  Future<void> _stop([String reason = ""]) =>
      Future.wait([for (final session in [Session.player, Session.server]) if (session.active) session.stop(reason: reason)]);

  /// The game that the report comes from
  Session get _tested => kind == TestKind.player ? Session.player : Session.server;

  Future<void> _start(Build build) async {
    final server = Session.server;
    await server.start(build, test: kind);
    if (kind == TestKind.server) return;
    while (server.active && server.state != SessionState.running) {
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (server.active && !_cancelled) await Session.player.start(build, test: kind);
  }

  /// Returns the exit code
  Future<int> run(List<Build> builds) async {
    final history = TestHistory(dataFile("tests", "history.json"));
    final runs = <(TestResult, TestResult?)>[];
    final each = "up to ${longest.inMinutes} minutes";
    _say(builds.length == 1 ? "This can take $each." : "Testing ${builds.length} versions one after the other. Each can take $each.");
    for (final (index, build) in builds.indexed) {
      _say("\nTesting ${build.version} (${index + 1} of ${builds.length})");
      if (whyUnsupported(build.version) case final reason?) _say("It isn't supported. $reason");
      final before = history.last(build, kind);
      final result = await _test(build);
      if (_cancelled) break;
      _say("${build.version} ${result.passed ? "passed" : "failed"} after ${_time(DateTime.now().difference(result.time).inSeconds)}"
          "${result.problem.isEmpty ? "" : ": ${result.problem}"}");
      runs.add((result, before));
      await history.add(build, kind, result);
    }
    if (runs.isNotEmpty) _say("\n${describeRuns(runs)}");
    if (_cancelled) _say("\nCancelled. ${runs.length} of ${builds.length} versions were tested.");
    return !_cancelled && runs.every((run) => run.$1.passed) ? 0 : 1;
  }

  void _say(String text) {
    _live.clear();
    stdout.writeln(text);
    for (final line in const LineSplitter().convert(text)) {
      if (line.isNotEmpty) log("[TEST] $line");
    }
  }

  Iterable<File> _reports() => !_folder.existsSync()
      ? const []
      : _folder.listSync().whereType<File>().where((file) => RegExp(kind == TestKind.player ? r"^play-.*\.json$" : r"^test-.*\.json$").hasMatch(path.basename(file.path)));

  Future<TestResult> _test(Build build) async {
    final server = Session.server, tested = _tested;
    final time = DateTime.now();
    // The build can have a name of the player's own, so any report from now on is this one's
    for (final old in _reports().toList()) {
      old.deleteSync();
    }
    final faults = File(path.join(_folder.path, "faults.txt"));
    final oldFaults = faults.existsSync() ? faults.readAsStringSync() : "";

    TestReport? report;
    final said = <String, CheckState>{};
    void look() {
      for (final file in _reports()) {
        report = TestReport.read(file) ?? report;
      }
      for (final check in report?.checks ?? const <Check>[]) {
        if (check.state == CheckState.wait || said[check.name] == check.state) continue;
        said[check.name] = check.state;
        _say("  ${check.state.name}  ${check.name}${check.detail.isEmpty ? "" : ": ${check.detail}"}");
      }
    }

    var problem = "";
    final clock = Stopwatch();
    String doing() {
      final current = tested.active ? tested : server;
      if (current.progress case final progress?) return "${current.message}: ${(progress * 100).round()}%";
      if (tested.state != SessionState.running) return current == tested ? current.message : "Server: ${current.message}";
      return "Waiting for the first report of the ${kind == TestKind.player ? "player's game" : "game server"}, "
          "for at most ${longestSilence.inMinutes} minutes";
    }

    var starting = true;
    unawaited(_start(build).whenComplete(() => starting = false));
    while (starting || (tested.active && server.active)) {
      await Future.delayed(const Duration(seconds: 1));
      // Proton can take minutes to install itself the first time
      if (server.state != SessionState.preparing) clock.start();
      look();
      if (!server.active || (!starting && !tested.active)) break;
      _live.show(describeProgress(build.version, DateTime.now().difference(time), longest, report, doing()));
      if (report?.finished ?? false) {
        // It ends by itself. If it doesn't, the match still counts.
        for (var i = 0; i < 30 && tested.active; i++) {
          await Future.delayed(const Duration(seconds: 1));
        }
        await _stop();
      } else if (clock.elapsed > longest) {
        problem = "It wasn't done after ${longest.inMinutes} minutes.";
        await _stop();
      } else if (report == null && clock.elapsed > longestSilence) {
        problem = "Nothing was reported for ${longestSilence.inMinutes} minutes. The game server DLL may be too old for this test.";
        await _stop();
      }
    }
    // It writes the last part right before it ends
    look();
    final finished = report?.finished ?? false;
    if (!finished && problem.isEmpty) {
      problem = switch ((server.active, tested.message, server.message)) {
        (true, "", _) => "The player's game closed before the test was over.",
        (true, final message, _) => "Player: $message",
        (_, _, "") => "The server closed before the match was over.",
        (_, _, final message) => kind == TestKind.player ? "Server: $message" : message
      };
    }
    await _stop();
    await _portFree();
    return TestResult(
        version: build.version,
        time: time,
        report: report ?? const TestReport(),
        problem: problem,
        faults: finished ? const [] : _newFaults(faults, oldFaults));
  }

  List<String> _newFaults(File file, String old) {
    if (!file.existsSync()) return const [];
    final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
    if (text == old) return const [];
    final lines = const LineSplitter().convert(text.startsWith(old) ? text.substring(old.length) : text);
    final written = lines.where((line) => line.trim().isNotEmpty).toList();
    return written.sublist(max(0, written.length - 8));
  }

  /// The next server can't start while the last one's process is still going away
  Future<void> _portFree() async {
    for (var i = 0; i < 15 && await Session.server.portTaken; i++) {
      await Future.delayed(const Duration(seconds: 1));
    }
  }
}
