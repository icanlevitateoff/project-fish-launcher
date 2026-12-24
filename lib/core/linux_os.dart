import 'dart:io';

import 'package:path/path.dart' as path;
import 'files.dart';
import 'log.dart';

/// A command line tool from PATH, or else the copy that ships with the launcher: the deb, rpm and AppImage have
/// umu-run in its tools folder, and the AppImage also has aria2c, 7z and unrar. Null if there is none.
Future<String?> findLinuxTool(String name) async {
  final result = await Process.run("which", [name]);
  if(result.exitCode == 0) {
    return (result.stdout as String).trim();
  }

  final bundled = File(path.join(toolsDirectory.path, name));
  return await bundled.exists() ? bundled.path : null;
}

final int _selfPid = pid;

/// Kills every process left over in the launcher's Proton prefix
/// ([prefixPath], matched through WINEPREFIX in `/proc/PID/environ`), such as
/// FortniteLauncher, EAC or a wineserver from an earlier session. While any of
/// them lives, a new umu-run joins their old Steam Linux Runtime container, and
/// after a system upgrade that container can point at deleted libraries (for
/// example libvulkan.so.1), which makes every game crash during D3D12 startup.
/// Returns how many processes were killed.
int killStaleProtonPrefixProcesses(String prefixPath) {
  final marker = "WINEPREFIX=${prefixPath.endsWith("/") ? prefixPath.substring(0, prefixPath.length - 1) : prefixPath}";
  Iterable<FileSystemEntity> processes;
  try {
    processes = Directory("/proc").listSync(followLinks: false);
  } catch (_) {
    return 0;
  }

  var killed = 0;
  for (final entry in processes) {
    final pid = int.tryParse(entry.uri.pathSegments.where((segment) => segment.isNotEmpty).last);
    if (pid == null || pid == _selfPid) {
      continue;
    }

    List<int> environ;
    try {
      environ = File("${entry.path}/environ").readAsBytesSync();
    } catch (_) {
      continue; // Not our process, or it exited in the meantime
    }

    final variables = String.fromCharCodes(environ).split("\u0000");
    if (!variables.any((variable) => variable == marker || variable == "$marker/")) {
      continue;
    }

    String name;
    try {
      name = File("${entry.path}/comm").readAsStringSync().trim();
    } catch (_) {
      name = "?";
    }

    log("[PROTON] Killing leftover process $pid ($name) from an earlier Proton session");
    if (Process.killPid(pid, ProcessSignal.sigkill)) {
      killed++;
    }
  }

  return killed;
}
