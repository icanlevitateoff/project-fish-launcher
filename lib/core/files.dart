import 'dart:io';

import 'package:path/path.dart' as path;

final Directory executableDirectory = File(Platform.resolvedExecutable).parent;

/// The programs and DLLs that ship with the launcher (made by packaging/build.sh). FISH_TOOLS overrides it for development.
final Directory toolsDirectory =
    Directory(Platform.environment["FISH_TOOLS"] ?? path.join(executableDirectory.path, "tools"));

/// Where the launcher keeps its settings, logs, backend and Proton prefix. Tests set their own.
Directory dataDirectory = () {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return Directory(path.join(env["LOCALAPPDATA"] ?? Directory.systemTemp.path, "Project FISH Launcher"));
  }
  final home = env["XDG_DATA_HOME"] ?? "";
  return Directory(path.join(home.isNotEmpty ? home : path.join(env["HOME"] ?? "/tmp", ".local", "share"),
      "project-fish-launcher"));
}();

File dataFile(String first, [String? second, String? third]) => File(path.join(dataDirectory.path, first, second, third));

/// Writes through a temporary file, so a crash never leaves half a file behind
Future<void> writeSafely(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final temporary = File("${file.path}.tmp");
  await temporary.writeAsBytes(bytes, flush: true);
  await temporary.rename(file.path);
}
