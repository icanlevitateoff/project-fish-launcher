import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

typedef Credit = ({String name, String use, String license, String url});

/// Everything the launcher uses or downloads. Add new dependencies here by hand; Flutter's own license page has the
/// Dart packages.
const List<Credit> kCredits = [
  (name: "Reboot Launcher", use: "Inspiration. None of its code is used", license: "", url: "https://github.com/Auties00/Reboot-Launcher"),
  (name: "Project FISH MP", use: "The game server, from Project Reboot 3.0", license: "", url: "https://github.com/icanlevitateoff/Project-FISH-mp"),
  (name: "LawinServer", use: "The backend", license: "GPL-3.0", url: "https://github.com/Lawin0129/LawinServer"),
  (name: "Sinum", use: "Signs the game in to the backend", license: "MIT with an extra clause", url: "https://github.com/projectnovafn/Sinum"),
  (name: "Legendary", use: "Downloads from Epic's servers", license: "GPL-3.0", url: "https://github.com/legendary-gl/legendary"),
  (name: "Fortnite manifest archive", use: "Where Epic's old files are", license: "", url: "https://github.com/VastBlast/FortniteManifestArchive"),
  (name: "Fortnite builds archive", use: "The list of downloads", license: "", url: "https://github.com/bekka0668/FortniteArchive"),
  (name: "umu-launcher", use: "Runs Proton on Linux", license: "GPL-3.0", url: "https://github.com/Open-Wine-Components/umu-launcher"),
  (name: "GE-Proton", use: "Runs the game on Linux", license: "Several", url: "https://github.com/GloriousEggroll/proton-ge-custom"),
  (name: "Node.js", use: "Runs the backend on Linux", license: "MIT", url: "https://github.com/nodejs/node"),
  (name: "Flutter", use: "The interface", license: "BSD-3-Clause", url: "https://github.com/flutter/flutter"),
  (name: "Chakra Petch", use: "The typeface", license: "OFL-1.1", url: "https://github.com/googlefonts/Chakra-Petch"),
  (name: "Noto", use: "The symbols", license: "OFL-1.1", url: "https://github.com/notofonts"),
];

void showCredits(BuildContext context) => showDialog(
    context: context,
    builder: (context) => AlertDialog(
            title: const Text("Credits"),
            content: SizedBox(
                width: 560,
                child: ListView(shrinkWrap: true, children: [
                  for (final credit in kCredits)
                    ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                        title: Text(credit.name),
                        subtitle: Text([credit.use, if (credit.license.isNotEmpty) "License: ${credit.license}"].join(". ")),
                        trailing: const Icon(Icons.open_in_new, size: 18),
                        onTap: () => launchUrl(Uri.parse(credit.url))),
                  const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text("Not made or endorsed by Epic Games. Fortnite and its pictures belong to Epic Games."))
                ])),
            actions: [
              TextButton(onPressed: () => showLicensePage(context: context, applicationName: "Project FISH Launcher"), child: const Text("License texts")),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text("Close"))
            ]));
