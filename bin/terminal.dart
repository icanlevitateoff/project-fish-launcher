import 'dart:async';
import 'dart:io';

import 'package:fish_launcher/core/builds.dart';
import 'package:fish_launcher/core/instance.dart';
import 'package:fish_launcher/core/log.dart';
import 'package:fish_launcher/core/port_opener.dart';
import 'package:fish_launcher/core/sessions.dart';
import 'package:fish_launcher/core/settings.dart';
import 'package:fish_launcher/core/terminal.dart';

/// The launcher without its window, for servers. linux/runner/main.cc starts it when it's needed.
Future<void> main(List<String> arguments) async {
  Settings.instance.load();
  Library.instance.load();
  if (await answer(arguments)) exit(0);
  if (arguments.contains("--test")) exit(await testVersions(arguments));
  if (!arguments.contains("--host")) {
    stderr.writeln("Without a window the launcher can only host and test. Try --host VERSION, or --help for more.");
    exit(2);
  }
  final build = findVersion(valueOf(arguments, "--host"));
  if (build == null) exit(2);
  if (!claimInstance()) {
    stderr.writeln("$kAlreadyOpen Close it first, or host from its Host page.");
    exit(1);
  }

  openLog();
  stdout.writeln("Hosting ${build.version}. Press Ctrl+C to stop. Log: ${logFile.path}");
  final server = Session.server;
  final done = Completer<int>();
  void finish(int code) {
    if (!done.isCompleted) done.complete(code);
  }

  var shown = "";
  server.addListener(() {
    if (server.message.isNotEmpty && server.message != shown) stdout.writeln(server.message);
    shown = server.message;
    if (!server.active && !server.restarting) finish(server.failed ? 1 : 0);
  });
  PortOpener.instance.addListener(() {
    final message = PortOpener.instance.message;
    if (message.isNotEmpty) stdout.writeln(message);
  });
  for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    signal.watch().listen((_) {
      if (!done.isCompleted) stdout.writeln("Stopping");
      finish(0);
    });
  }
  unawaited(server.start(build));

  final code = await done.future;
  await stopEverything();
  await closeLog();
  exit(code);
}
