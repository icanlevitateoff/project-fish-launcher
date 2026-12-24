import 'dart:io';

import 'log.dart';

const String _kSysctlKey = "net.ipv4.ip_unprivileged_port_start";
const String _kSysctlFile = "/etc/sysctl.d/60-fish-launcher.conf";

enum MatchmakerPortService { systemd, openrc }

/// Ports below net.ipv4.ip_unprivileged_port_start (1024 by default) are
/// reserved for root, so the embedded backend can't open the XMPP and
/// matchmaker port 80 on most distributions.
/// Returns false only when binding is refused: a port held by another
/// process (like a backend that's already running) is not our problem.
Future<bool> canListenOnXmppPort(int port) async {
  try {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await socket.close();
    return true;
  } on SocketException catch(error) {
    final code = error.osError?.errorCode;
    return code != 13 && code != 1; // EACCES, EPERM
  }
}

List<MatchmakerPortService> get availableMatchmakerPortServices {
  final systemd = Directory("/run/systemd/system").existsSync();
  final openrc = Directory("/run/openrc").existsSync();
  if(!systemd && !openrc) {
    return MatchmakerPortService.values;
  }

  return [
    if(systemd) MatchmakerPortService.systemd,
    if(openrc) MatchmakerPortService.openrc
  ];
}

/// Writes a sysctl.d drop-in that lets users bind [port] and above, applied
/// on boot by systemd-sysctl or OpenRC's sysctl service, and applies it now.
/// Runs through pkexec, so the desktop's polkit agent asks for the password.
Future<void> installUnprivilegedPortService(MatchmakerPortService service, int port) async {
  final script = StringBuffer()
    ..write("printf '%s=%s\\n' $_kSysctlKey $port > $_kSysctlFile")
    ..write(" && sysctl -q -w $_kSysctlKey=$port");
  if(service == MatchmakerPortService.openrc) {
    script.write(" && { rc-update show boot | grep -qw sysctl || rc-update add sysctl boot; }");
  }

  log("[LINUX] Installing $_kSysctlFile ($service, port $port)");
  final result = await Process.run("pkexec", ["sh", "-c", script.toString()]);
  if(result.exitCode != 0) {
    throw "pkexec exited with ${result.exitCode}: ${result.stderr}".trim();
  }
}

/// Sets [values] in one section of an ini file and keeps everything else, comments included.
String setIniValues(String content, String section, Map<String, String> values) {
  final lines = content.split(RegExp(r'\r?\n'));
  var start = lines.indexWhere((line) => line.trim() == "[$section]");
  if (start == -1) {
    lines.addAll(["", "[$section]"]);
    start = lines.length - 1;
  }

  for (final entry in values.entries) {
    var end = lines.indexWhere((line) => line.trim().startsWith("["), start + 1);
    if (end == -1) end = lines.length;
    final existing = lines.indexWhere((line) => line.trim().startsWith("${entry.key}="), start + 1);
    if (existing != -1 && existing < end) {
      lines[existing] = "${entry.key}=${entry.value}";
    } else {
      lines.insert(start + 1, "${entry.key}=${entry.value}");
    }
  }
  return lines.join("\n");
}

/// The cloudstorage DefaultEngine.ini tells the game which port XMPP is on:
/// keep it in sync with the port the backend listens on.
Future<void> setCloudStorageXmppPort(File engineIni, int port) async {
  if(!await engineIni.exists()) {
    return;
  }

  var content = await engineIni.readAsString();
  if(!content.contains("net.AllowEncryption")) {
    // Older copies of the backend miss this: without it, newer clients get kicked in-game
    content += "\n\n[ConsoleVariables]\nnet.AllowEncryption=0\n";
    await engineIni.writeAsString(content, flush: true);
    log("[BACKEND] Added net.AllowEncryption=0 to ${engineIni.path}");
  }
  final updated = content.replaceAllMapped(RegExp(r'^(\s*ServerPort\s*=\s*)\d+', multiLine: true), (match) => "${match[1]}$port");
  if(updated != content) {
    await engineIni.writeAsString(updated, flush: true);
    log("[BACKEND] Set the XMPP port in ${engineIni.path} to $port");
  }
}

