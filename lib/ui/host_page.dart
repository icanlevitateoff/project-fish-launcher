import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/sessions.dart';
import 'common.dart';

class HostPage extends StatelessWidget {
  const HostPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Host",
      child: ListenableBuilder(
          listenable: Listenable.merge([Library.instance, Session.server]),
          builder: (context, _) {
            final library = Library.instance, session = Session.server;
            final build = library.selected;
            return ListView(children: [
              Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Section(title: "Game server", children: [
                          if (build == null)
                            const Text("Add a version on the Play page first.")
                          else ...[
                            Labeled(
                                label: "Version",
                                child: DropdownMenu<Build>(
                                    key: ValueKey(library.builds.length),
                                    expandedInsets: EdgeInsets.zero,
                                    enabled: !session.active,
                                    requestFocusOnTap: false,
                                    initialSelection: build,
                                    onSelected: (build) => build == null ? null : library.select(build),
                                    dropdownMenuEntries: [
                                      for (final build in library.builds) DropdownMenuEntry(value: build, label: build.version)
                                    ])),
                            if (session.message.isNotEmpty)
                              StatusLine(session.message,
                                  good: session.failed ? false : session.state == SessionState.running ? true : null),
                            Align(
                                alignment: Alignment.centerLeft,
                                child: session.active
                                    ? OutlinedButton(onPressed: session.stop, child: const Text("Stop server"))
                                    : FilledButton(onPressed: () => session.start(build), child: Text("Start ${build.version} server")))
                          ]
                        ]),
                        const Section(title: "Options", children: [
                          SettingSwitch("host_headless", fallback: true, label: "Run without a window", help: "Uses much less graphics memory."),
                          SettingSwitch("host_restart", label: "Restart after each match"),
                          SettingField("game_port",
                              label: "Port", fallback: "7777", help: "To let people outside your home join, forward this UDP port in your router."),
                          SettingField("host_arguments", label: "Launch options", help: "Added to the server's command line.")
                        ])
                      ])))
            ]);
          }));
}
