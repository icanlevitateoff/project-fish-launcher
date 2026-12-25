import 'package:material_ui/material_ui.dart';

import '../core/backend.dart';
import '../core/downloads.dart';
import '../core/radio.dart';
import '../core/sessions.dart';
import 'active_downloads_page.dart';
import 'backend_page.dart';
import 'common.dart';
import 'download_page.dart';
import 'host_page.dart';
import 'logs_page.dart';
import 'play_page.dart';
import 'settings_page.dart';
import 'theme.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _page = 0;

  /// Not in the list of pages: the download count at the bottom opens it
  static const _activeDownloads = 6;
  static const _backend = 3;

  static const _items = [
    (Icons.sports_esports, "Play"),
    (Icons.download, "Download"),
    (Icons.dns, "Host"),
    (Icons.hub, "Backend"),
    (Icons.subject, "Logs"),
    (Icons.settings, "Settings"),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
        body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
          width: 208,
          decoration: BoxDecoration(border: Border(right: BorderSide(color: p.line, width: p.stroke))),
          padding: const EdgeInsets.fromLTRB(12, 24, 12, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text("Project FISH", style: Theme.of(context).textTheme.headlineLarge!.copyWith(fontSize: 32)))),
            for (final (index, (icon, label)) in _items.indexed)
              _NavigationItem(icon: icon, label: label, selected: index == _page, onTap: () => setState(() => _page = index)),
            const Spacer(),
            _Activity(
                onDownloads: () => setState(() => _page = _activeDownloads), onRadio: () => setState(() => _page = _backend))
          ])),
      Expanded(
          child: switch (_page) {
        0 => PlayPage(onBrowse: () => setState(() => _page = 1)),
        1 => const DownloadPage(),
        2 => const HostPage(),
        _backend => const BackendPage(),
        4 => const LogsPage(),
        _activeDownloads => ActiveDownloadsPage(onBrowse: () => setState(() => _page = 1)),
        _ => const SettingsPage()
      })
    ]));
  }
}

class _NavigationItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavigationItem({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final strong = selected && p.highContrast;
    return Semantics(
        selected: selected,
        child: TextButton(
            onPressed: onTap,
            style: ButtonStyle(
                alignment: Alignment.centerLeft,
                backgroundColor: WidgetStatePropertyAll(strong ? p.accent : selected ? p.field : Colors.transparent),
                foregroundColor: WidgetStatePropertyAll(strong ? p.onAccent : selected ? p.text : p.quiet),
                padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 16))),
            child: Row(spacing: 12, children: [
              Icon(icon, size: 20, color: strong ? p.onAccent : selected ? p.mark : p.quiet),
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)))
            ])));
  }
}

/// What is running, visible from every page
class _Activity extends StatelessWidget {
  final VoidCallback onDownloads;
  final VoidCallback onRadio;

  const _Activity({required this.onDownloads, required this.onRadio});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([Backend.instance, Session.server, Session.player, Downloads.instance, CarRadio.instance]),
      builder: (context, _) {
        final radio = CarRadio.instance;
        final unfinished = Downloads.instance.unfinished;
        final running = unfinished.where((download) => download.active).length;
        final failed = unfinished.any((download) => download.stage == DownloadStage.failed);
        final count = running > 0 ? running : unfinished.length;
        final downloads = count == 1 ? "1 download" : "$count downloads";
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (unfinished.isNotEmpty)
            _link("Show the downloads", onDownloads,
                StatusLine(running > 0 ? downloads : failed ? "$downloads stopped" : "$downloads paused",
                    good: running == 0 && failed ? false : null)),
          if (radio.progress != null || radio.failed)
            _link("Show the car radio", onRadio,
                StatusLine(radio.progress == null ? "Car radio failed" : "Car radio ${radio.progress!.percent}%",
                    good: radio.progress == null ? false : null)),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(spacing: 8, children: [
                if (Session.player.active) StatusLine("Game", good: Session.player.state == SessionState.running ? true : null),
                if (Session.server.active) StatusLine("Server", good: Session.server.state == SessionState.running ? true : null),
                if (Backend.instance.state != BackendState.stopped)
                  StatusLine("Backend", good: Backend.instance.state == BackendState.running ? true : null)
              ]))
        ]);
      });

  Widget _link(String tooltip, VoidCallback onPressed, Widget child) => Tooltip(
      message: tooltip,
      child: TextButton(
          onPressed: onPressed,
          style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 12))),
          child: child));
}
