import 'dart:io';

import 'package:path/path.dart' as path;

import 'builds.dart';
import 'instance.dart';
import 'settings.dart';
import 'version.dart';

const String _usage = """
Project FISH Launcher $kVersion

  fish-launcher                    open the launcher
  fish-launcher --list             list your versions
  fish-launcher --add FOLDER       add the versions in a folder
  fish-launcher --launch VERSION   open it and launch a version
  fish-launcher --host VERSION     open it and start a server
  fish-launcher --help             show this

On Linux, --host works without a display too. The server then runs in the
terminal until you press Ctrl+C. With --no-window it always does.""";

/// What follows [flag] on the command line
String valueOf(List<String> arguments, String flag) {
  final index = arguments.indexOf(flag);
  return index != -1 && index + 1 < arguments.length ? arguments[index + 1] : "";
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
