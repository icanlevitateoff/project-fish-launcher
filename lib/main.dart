import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'core/backend.dart';
import 'core/broker.dart';
import 'core/builds.dart';
import 'core/downloads.dart';
import 'core/log.dart';
import 'core/sessions.dart';
import 'core/settings.dart';
import 'ui/konami.dart';
import 'ui/settings_page.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

const String _usage = """
Project FISH Launcher $kVersion

  fish-launcher                    open the launcher
  fish-launcher --list             list your versions
  fish-launcher --launch VERSION   open it and launch a version
  fish-launcher --host VERSION     open it and start a server
  fish-launcher --help             show this""";

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.contains("--help") || arguments.contains("-h")) {
    stdout.writeln(_usage);
    await stdout.flush();
    exit(0);
  }

  Settings.instance.load();
  Library.instance.load();
  if (arguments.contains("--list")) {
    final builds = Library.instance.builds;
    stdout.writeln(builds.isEmpty
        ? "No versions added yet"
        : builds.map((build) => "${build.version}\t${build.directory}").join("\n"));
    await stdout.flush();
    exit(0);
  }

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
    await Future.wait([Session.player.stop(), Session.server.stop()]);
    await Future.wait([Backend.instance.stop(), ProtonBroker.instance.shutdown()])
        .timeout(const Duration(seconds: 8), onTimeout: () => const []);
    Settings.instance.flush();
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
    final index = arguments.indexOf(flag);
    if (index == -1) continue;
    final version = index + 1 < arguments.length ? arguments[index + 1] : "";
    final build = Library.instance.builds.where((build) => build.version == version).firstOrNull;
    if (build == null) {
      stderr.writeln("There is no version \"$version\". --list shows the ones you have.");
      continue;
    }
    session.start(build);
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
