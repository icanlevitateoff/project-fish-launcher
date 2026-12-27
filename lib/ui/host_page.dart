import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/port_opener.dart';
import '../core/sessions.dart';
import '../core/settings.dart';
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
                            if (hasByfron(build.version)) const StatusLine(kByfronReason, good: false),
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
                          _AddressMenu(),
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

/// Which of this computer's addresses the server listens on
class _AddressMenu extends StatefulWidget {
  const _AddressMenu();

  @override
  State<_AddressMenu> createState() => _AddressMenuState();
}

class _AddressMenuState extends State<_AddressMenu> {
  Map<String, String> _addresses = const {};

  @override
  void initState() {
    super.initState();
    ownAddresses().then((addresses) {
      if (mounted) setState(() => _addresses = addresses);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Settings.instance,
      builder: (context, _) {
        final chosen = Settings.instance.hostAddress;
        final options = {
          "": "Every address",
          for (final MapEntry(key: address, value: interface) in _addresses.entries)
            address: address == "127.0.0.1" ? "$address (only this computer)" : "$address ($interface)",
          // Such as one from another network. The server says so when it starts.
          if (chosen.isNotEmpty && !_addresses.containsKey(chosen)) chosen: chosen
        };
        return Labeled(
            label: "Address",
            help: "Where the server listens. Every address is right for most people. Counts from the next start.",
            child: DropdownMenu<String>(
                key: ValueKey((_addresses.length, chosen)),
                expandedInsets: EdgeInsets.zero,
                requestFocusOnTap: false,
                initialSelection: chosen,
                onSelected: (address) => Settings.instance.set("host_address", address ?? ""),
                dropdownMenuEntries: [
                  for (final MapEntry(key: address, value: label) in options.entries) DropdownMenuEntry(value: address, label: label)
                ]));
      });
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
