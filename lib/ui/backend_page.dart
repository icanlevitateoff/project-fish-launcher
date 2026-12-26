import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/backend.dart';
import '../core/backend_ports.dart';
import '../core/radio.dart';
import '../core/settings.dart';
import 'common.dart';

class BackendPage extends StatelessWidget {
  const BackendPage({super.key});

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Backend",
      child: ListenableBuilder(
          listenable: Listenable.merge([Backend.instance, Settings.instance]),
          builder: (context, _) {
            final backend = Backend.instance, settings = Settings.instance;
            final stopped = backend.state == BackendState.stopped;
            return ListView(children: [
              Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 620),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Section(title: "Accounts and matchmaking", children: [
                          const Text("The game signs in here. It starts by itself when you launch a game or a server."),
                          StatusLine(
                              switch (backend.state) {
                                BackendState.running => "Running",
                                BackendState.starting => "Starting",
                                BackendState.stopped => backend.error ?? "Stopped"
                              },
                              good: backend.error != null ? false : backend.state == BackendState.running ? true : null),
                          Align(
                              alignment: Alignment.centerLeft,
                              child: stopped
                                  ? FilledButton(
                                      onPressed: () => backend.start(server: settings.hostAddress.isEmpty ? "127.0.0.1" : settings.hostAddress, port: settings.gamePort).catchError((_) {}),
                                      child: const Text("Start backend"))
                                  : OutlinedButton(
                                      onPressed: backend.state == BackendState.running ? backend.stop : null,
                                      child: const Text("Stop backend")))
                        ]),
                        Section(title: "Which backend", children: [
                          IgnorePointer(
                              ignoring: !stopped,
                              child: Choice(
                                  options: const {"local": "This computer", "remote": "Someone else's"},
                                  value: settings.remoteBackend ? "remote" : "local",
                                  onChanged: (value) => settings.set("backend_mode", value))),
                          if (settings.remoteBackend)
                            const SettingField("backend_address", label: "Backend address", hint: "Example: 203.0.113.7:3551")
                          else ...[
                            const SettingField("xmpp_port",
                                label: "Chat and matchmaking port", fallback: "80",
                                help: "If the system doesn't allow this port, $kFallbackXmppPort is used instead."),
                            if (Platform.isLinux) const _AllowPort()
                          ]
                        ]),
                        if (!settings.remoteBackend) const _CarRadio()
                      ])))
            ]);
          }));
}

class _CarRadio extends StatelessWidget {
  const _CarRadio();

  // It listens by itself: a const widget isn't built again together with the page
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: CarRadio.instance, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final radio = CarRadio.instance;
    final progress = radio.progress;
    return Section(title: "Car radio", children: [
      const Text("Cars play your own music. Every folder with songs in the radio folder is a station. "
          "Only your own game hears it, and it needs ffmpeg."),
      if (progress != null) ...[
        StatusLine("Making ${progress.station}: ${progress.percent}%, song ${progress.number} of ${progress.songs}"),
        ProgressBar(progress.fraction),
        Text(progress.song, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)
      ] else if (radio.message.isNotEmpty)
        StatusLine(radio.message, good: radio.failed ? false : null)
      else if (radio.ready.isNotEmpty)
        StatusLine("Ready: ${radio.ready.join(", ")}", good: true),
      Wrap(spacing: 10, runSpacing: 10, children: [
        OutlinedButton(
            onPressed: () async {
              await radio.folder.create(recursive: true);
              await launchUrl(Uri.directory(radio.folder.path));
            },
            child: const Text("Open radio folder")),
        OutlinedButton(onPressed: radio.working ? null : radio.update, child: const Text("Update stations"))
      ]),
      Text("This also happens when you launch a game. A game that is open already gets new stations after you restart it.",
          style: Theme.of(context).textTheme.bodySmall)
    ]);
  }
}

/// Linux keeps ports under 1024 for root. This offers to change that.
class _AllowPort extends StatefulWidget {
  const _AllowPort();

  @override
  State<_AllowPort> createState() => _AllowPortState();
}

class _AllowPortState extends State<_AllowPort> {
  bool _allowed = true;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final allowed = await canListenOnXmppPort(Settings.instance.xmppPort);
    if (mounted) setState(() => _allowed = allowed);
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed) return const SizedBox.shrink();
    return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
            onPressed: () async {
              try {
                await installUnprivilegedPortService(availableMatchmakerPortServices.first, Settings.instance.xmppPort);
              } catch (error) {
                if (context.mounted) showNotice(context, "The port was not allowed: $error");
              }
              await _check();
            },
            child: Text("Allow port ${Settings.instance.xmppPort} (asks for your password)")));
  }
}
