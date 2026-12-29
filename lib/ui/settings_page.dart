import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/broker.dart';
import '../core/files.dart';
import '../core/settings.dart';
import '../core/version.dart';
import 'common.dart';
import 'credits.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Settings",
      child: ListView(children: [
        Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ListenableBuilder(listenable: Settings.instance, builder: (context, _) => Section(title: "Appearance", children: [
                    const SettingSwitch("light_mode", label: "Light mode", help: "Dark text on a light background."),
                    const SettingSwitch("high_contrast",
                        label: "High contrast", help: "Plain black and white, with strong outlines. Works with light mode too."),
                    if (Settings.instance.wingdings && Settings.instance.lightMode && Settings.instance.highContrast)
                      // Whoever gets this far may read it
                      const SettingSwitch("wingdings", label: "Wingdings", help: "You did this to yourself.", font: "Chakra Petch"),
                  ])),
                  if (Platform.isLinux)
                    const Section(title: "Proton", children: [
                      SettingField("proton_path",
                          label: "Proton version", fallback: kDefaultProtonPath, help: "GE-Proton is the newest one. Or enter the folder of another."),
                      SettingField("umu_run", label: "umu-run", fallback: kDefaultUmuRun),
                      SettingField("prefix_path", label: "Prefix folder", help: "Empty keeps it with the launcher's other files."),
                      SettingField("environment", label: "Environment variables", hint: "Example: DXVK_HUD=1"),
                    ]),
                  Section(title: "Developer", children: [
                    const SettingSwitch("developer_mode",
                        label: "Developer mode", help: "Detailed logs, and the newest development build of the game server."),
                    ListenableBuilder(
                        listenable: Settings.instance,
                        builder: (context, _) => Labeled(
                            label: "Sign-in DLL (experiment)",
                            help: "Which login redirect to inject. Temporary, for comparing which versions reach sign-in and a loaded server map.",
                            child: Choice<String>(
                                options: const {"auth": "Project FISH", "tellurium": "Tellurium"},
                                value: Settings.instance.signInDll,
                                onChanged: (value) => Settings.instance.set("sign_in_dll", value)))),
                    SettingField("game_server_dll",
                        label: "Game server DLL",
                        help: "Empty downloads Project FISH's own and keeps it up to date.",
                        action: OutlinedButton(
                            onPressed: () async {
                              final file = await openFile(acceptedTypeGroups: const [XTypeGroup(label: "DLL", extensions: ["dll"])]);
                              if (file != null) Settings.instance.set("game_server_dll", file.path);
                            },
                            child: const Text("Choose"))),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                            onPressed: () => launchUrl(Uri.directory(dataDirectory.path)), child: const Text("Open the launcher's folder")))
                  ]),
                  Section(title: "About", children: [
                    const Text("Project FISH Launcher $kVersion ($kCommit)\nFree software under the GPL-3.0. The source is on GitHub."),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(onPressed: () => showCredits(context), child: const Text("Credits")))
                  ])
                ])))
      ]));
}
