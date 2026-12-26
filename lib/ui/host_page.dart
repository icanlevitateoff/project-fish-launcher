import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/port_opener.dart';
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
                          SettingSwitch("host_restart",
                              fallback: true, label: "Restart after each match", help: "So that players can join a new one."),
                          SettingField("game_port",
                              label: "Port", fallback: "7777", help: "To let people outside your home join, forward this UDP port in your router, or turn on the switch below."),
                          SettingSwitch("open_port",
                              label: "Open the port automatically",
                              help: "Asks your router to do it while the server runs, with UPnP, NAT-PMP or PCP. "
                                  "Your computer's own firewall has to allow the port too."),
                          _PortStatus(),
                          SettingField("host_arguments", label: "Launch options", help: "Added to the server's command line.")
                        ])
                      ])))
            ]);
          }));
}

class _PortStatus extends StatelessWidget {
  const _PortStatus();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: PortOpener.instance,
      builder: (context, _) {
        final port = PortOpener.instance;
        if (port.message.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
          StatusLine(port.message, good: port.open),
          // The address isn't on the screen, because people stream and share pictures of it
          if (port.address case final address?)
            OutlinedButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: address));
                  showNotice(context, "Copied. Friends paste it on their Play page, under \"Join a server\".");
                },
                child: const Text("Copy address for friends"))
        ]);
      });
}
