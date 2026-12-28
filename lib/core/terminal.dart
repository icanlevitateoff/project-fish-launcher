import 'dart:io';

import 'package:path/path.dart' as path;

import 'builds.dart';
import 'instance.dart';
import 'linux_os.dart';
import 'log.dart';
import 'sessions.dart';
import 'settings.dart';
import 'test_run.dart';
import 'version.dart';

const String _usage = """
Project FISH Launcher $kVersion

  fish-launcher                    open the launcher
  fish-launcher --list             list your versions
  fish-launcher --add FOLDER       add the versions in a folder
  fish-launcher --launch VERSION   open it and launch a version
  fish-launcher --host VERSION     open it and start a server
  fish-launcher --test VERSION     let a server play a match without players
                                   and check how it went. Also takes several
                                   versions, "all" or "all-supported"
  fish-launcher --test VERSION --player
                                   let the game play by itself on a server and
                                   check that. It needs a display.
  fish-launcher --help             show this

On Linux, --host works without a display too. The server then runs in the
terminal until you press Ctrl+C. With --no-window it always does.""";

/// What follows [flag] on the command line
String valueOf(List<String> arguments, String flag) {
  final index = arguments.indexOf(flag);
  return index != -1 && index + 1 < arguments.length ? arguments[index + 1] : "";
}

/// Everything that follows [flag] up to the next one
List<String> valuesOf(List<String> arguments, String flag) =>
    arguments.skip(arguments.indexOf(flag) + 1).takeWhile((argument) => !argument.startsWith("--")).toList();

/// Runs --test in the terminal. Returns the exit code.
Future<int> testVersions(List<String> arguments) async {
  final names = valuesOf(arguments, "--test");
  if (names.isEmpty) {
    stderr.writeln("Which versions? For example --test 26.30, --test all or --test all-supported.");
    return 2;
  }
  final kind = arguments.contains("--player") ? TestKind.player : TestKind.server;
  if (whyNoGraphics() case final reason? when kind == TestKind.player) {
    stderr.writeln("--player draws the game, but this computer has $reason. Without --player it isn't needed.");
    return 2;
  }
  final builds = buildsToTest(names, Library.instance.builds);
  if (builds == null) return 2;
  if (!claimInstance()) {
    stderr.writeln("$kAlreadyOpen Close it first.");
    return 1;
  }
  openLog();
  stdout.writeln("Press Ctrl+C to stop. Log: ${logFile.path}");
  final run = TestRun(kind);
  final signals = [
    for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm])
      signal.watch().listen((_) => run.cancel())
  ];
  final code = await run.run(builds);
  await stopEverything();
  for (final signal in signals) {
    await signal.cancel();
  }
  await closeLog();
  await stdout.flush();
  return code;
}

/// Handles the arguments that only print something. Returns whether there was one.
Future<bool> answer(List<String> arguments) async {
  if (arguments.contains("--help") || arguments.contains("-h")) {
    stdout.writeln(_usage);
  } else if (arguments.contains("--add")) {
    await _add(valueOf(arguments, "--add"));
  } else if (arguments.contains("--list")) {
    final builds = Library.instance.builds;
    stdout.writeln(builds.isEmpty
        ? "No versions added yet"
        : builds.map((build) => "${build.version}\t${build.directory}").join("\n"));
  } else {
    return false;
  }
  await stdout.flush();
  return true;
}

Future<void> _add(String folder) async {
  // It would overwrite the list with its own
  if (!claimInstance()) {
    stderr.writeln("$kAlreadyOpen Close it first, or use Add folder on its Play page.");
    return;
  }
  final found = folder.isEmpty ? const <Build>[] : await Library.instance.addFolder(folder);
  if (found.isNotEmpty) {
    Settings.instance.flush();
    stdout.writeln(found.map((build) => "Added ${build.version}\t${build.directory}").join("\n"));
    return;
  }
  final root = path.normalize(path.absolute(folder));
  final known = folder.isNotEmpty &&
      Library.instance.builds.any((build) => path.equals(root, build.directory) || path.isWithin(root, build.directory));
  stdout.writeln(known ? "The versions in $folder are on your list already" : "There is no game in \"$folder\"");
}

/// The version called [name], or null after saying that there is none
Build? findVersion(String name) {
  final build = Library.instance.builds.where((build) => build.version == name).firstOrNull;
  if (build == null) stderr.writeln("There is no version \"$name\". --list shows the ones you have, and --add adds more.");
  final reason = build == null ? null : whyUnsupported(build.version);
  if (reason != null) stderr.writeln("$name isn't supported. $reason");
  return build;
}
