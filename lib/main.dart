import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'core/builds.dart';
import 'core/downloads.dart';
import 'core/instance.dart';
import 'core/log.dart';
import 'core/sessions.dart';
import 'core/settings.dart';
import 'core/terminal.dart';
import 'ui/already_open.dart';
import 'ui/konami.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  Settings.instance.load();
  Library.instance.load();
  if (await answer(arguments)) exit(0);
  // On Linux, the launcher without a window does it
  if (arguments.contains("--test")) exit(await testVersions(arguments));
  if (!claimInstance()) return runApp(const AlreadyOpen());

  openLog();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    log("[ERROR] ${details.exceptionAsString()}\n${details.stack}");
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log("[ERROR] $error\n$stack");
    return true;
  };
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(["Chakra Petch"], await rootBundle.loadString("fonts/OFL.txt"));
    yield LicenseEntryWithLineBreaks(["Noto"], await rootBundle.loadString("fonts/OFL-FishDings.txt"));
  });
  Downloads.instance.restore();
  Future<void> cleanUp() async {
    Downloads.instance.stopAll();
    await stopEverything();
  }

  AppLifecycleListener(onExitRequested: () async {
    await cleanUp();
    return AppExitResponse.exit;
  });
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().first.then((_) => cleanUp()).whenComplete(() => exit(0));
  }
  HardwareKeyboard.instance.addHandler(KonamiCode(() => Settings.instance.set("wingdings", true)).onKey);
  runApp(const FishLauncher());

  for (final (flag, session) in [("--host", Session.server), ("--launch", Session.player)]) {
    if (!arguments.contains(flag)) continue;
    final build = findVersion(valueOf(arguments, flag));
    if (build != null) session.start(build);
  }
}

class FishLauncher extends StatelessWidget {
  const FishLauncher({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Settings.instance,
      builder: (context, _) => MaterialApp(
          title: "Project FISH Launcher",
          debugShowCheckedModeBanner: false,
          theme: buildTheme(light: Settings.instance.lightMode, contrast: Settings.instance.highContrast, wingdings: Settings.instance.wingdings),
          home: const Shell()));
}
