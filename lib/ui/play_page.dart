import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/builds.dart';
import '../core/sessions.dart';
import '../core/settings.dart';
import 'common.dart';
import 'cover.dart';
import 'theme.dart';
import 'version_card.dart';

/// Your versions on the left, and everything about launching the chosen one on the right
class PlayPage extends StatelessWidget {
  final VoidCallback onBrowse;

  const PlayPage({super.key, required this.onBrowse});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([Library.instance, Settings.instance, Session.player, Session.server]),
      builder: (context, _) {
        final library = Library.instance;
        final selected = library.selected;
        final order = BuildOrder.current;
        final builds = order.sort(library.builds);
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              child: PageFrame(
                  title: "Play",
                  actions: [
                    if (builds.length > 1) _OrderMenu(order),
                    OutlinedButton.icon(
                        onPressed: () => addFolder(context),
                        icon: const Icon(Icons.create_new_folder_outlined, size: 20),
                        label: const Text("Add folder")),
                  ],
                  child: builds.isEmpty
                      ? _Empty(onBrowse: onBrowse)
                      : CardGrid(
                          extent: 230,
                          count: builds.length,
                          builder: (context, index) {
                            final build = builds[index];
                            return _BuildCard(build,
                                key: ValueKey(build.directory),
                                selected: build == selected,
                                note: order == BuildOrder.played ? _plays(build.plays) : null);
                          }))),
          if (selected != null) LaunchPanel(selected)
        ]);
      });

  static Future<void> addFolder(BuildContext context) async {
    final folder = await getDirectoryPath(confirmButtonText: "Add");
    if (folder == null) return;
    final added = await Library.instance.addFolder(folder);
    if (!context.mounted) return;
    showNotice(
        context,
        added.isEmpty
            ? "No new versions in that folder. Pick the one that has FortniteGame and Engine in it."
            : "Added ${added.map((build) => build.version).join(", ")}");
  }
}

String _plays(int count) => switch (count) { 0 => "Not played yet", 1 => "Played once", _ => "Played $count times" };

class _OrderMenu extends StatelessWidget {
  final BuildOrder order;

  const _OrderMenu(this.order);

  @override
  Widget build(BuildContext context) => MenuAnchor(
      menuChildren: [
        for (final option in BuildOrder.values)
          RadioMenuButton(
              value: option,
              groupValue: order,
              onChanged: (_) => Settings.instance.set("play_order", option.name),
              child: Text(option.label))
      ],
      builder: (context, menu, _) {
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        // The text only fits next to the title in a wide window
        if (MediaQuery.sizeOf(context).width < 1150) {
          return IconButton(tooltip: "Sort: ${order.label}", onPressed: toggle, icon: const Icon(Icons.sort));
        }
        return OutlinedButton.icon(
            onPressed: toggle,
            icon: const Icon(Icons.sort, size: 20),
            label: Text(order.label, semanticsLabel: "Sort: ${order.label}"));
      });
}

class _Empty extends StatelessWidget {
  final VoidCallback onBrowse;

  const _Empty({required this.onBrowse});

  @override
  Widget build(BuildContext context) => Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [
            Text("Add a version of Fortnite to start", style: Theme.of(context).textTheme.titleLarge),
            const Text("Choose the folder of a version you already have. A folder with several versions in it works too: "
                "all of them are added."),
            const SizedBox(height: 4),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton(onPressed: () => PlayPage.addFolder(context), child: const Text("Add folder")),
              OutlinedButton(onPressed: onBrowse, child: const Text("Download a version"))
            ])
          ])));
}

class _BuildCard extends StatelessWidget {
  final Build build_;
  final bool selected;
  final String? note;

  const _BuildCard(this.build_, {super.key, required this.selected, this.note});

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        CardShell(
            selected: selected,
            label: ["Fortnite ${build_.version}", ?note].join(", "),
            onTap: () => Library.instance.select(build_),
            child: ExcludeSemantics(
                child: Stack(fit: StackFit.expand, children: [
              Cover(version: build_.version, build: build_),
              CoverLabel(build_.version, note: note),
            ]))),
        Positioned(top: 8, right: 8, child: _BuildMenu(build_))
      ]);
}

class _BuildMenu extends StatelessWidget {
  final Build build_;

  const _BuildMenu(this.build_);

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
          tooltip: "Options for ${build_.version}",
          style: const ButtonStyle(
              backgroundColor: WidgetStatePropertyAll(Color(0xCC000000)),
              minimumSize: WidgetStatePropertyAll(Size.square(32)),
              padding: WidgetStatePropertyAll(EdgeInsets.all(6))),
          icon: const Icon(Icons.more_horiz, color: Colors.white, size: 20),
          onSelected: (action) => action(),
          itemBuilder: (_) => [
                PopupMenuItem(value: () => launchUrl(Uri.directory(build_.directory)), child: const Text("Open folder")),
                PopupMenuItem(value: _pickPicture, child: const Text("Change picture")),
                if (build_.picture != null)
                  PopupMenuItem(
                      value: () => Library.instance.change(build_, defaultPicture: true),
                      child: const Text("Use the game's picture")),
                PopupMenuItem(value: () => _rename(context), child: const Text("Rename")),
                PopupMenuItem(value: () => _remove(context), child: const Text("Remove from launcher")),
              ]);

  Future<void> _pickPicture() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: "Pictures", extensions: ["png", "jpg", "jpeg", "webp", "bmp"])
    ]);
    if (file != null) Library.instance.change(build_, picture: file.path);
  }

  Future<void> _rename(BuildContext context) async {
    final text = TextEditingController(text: build_.version);
    final name = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text("Rename version"),
                content: TextField(controller: text, autofocus: true, onSubmitted: (value) => Navigator.pop(context, value)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel")),
                  FilledButton(onPressed: () => Navigator.pop(context, text.text), child: const Text("Rename"))
                ]));
    if (name != null && name.trim().isNotEmpty) Library.instance.change(build_, version: name.trim());
  }

  void _remove(BuildContext context) {
    Library.instance.remove(build_);
    showNotice(context, "Removed ${build_.version} from the launcher. Its files are still on your disk.");
  }
}

/// Every launch option of the chosen version, with the button right under them
class LaunchPanel extends StatelessWidget {
  final Build build_;

  const LaunchPanel(this.build_, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final settings = Settings.instance, session = Session.player;
    final join = settings.joinServer;
    return Container(
        width: 360,
        decoration: BoxDecoration(color: p.surface, border: Border(left: BorderSide(color: p.line, width: p.stroke))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
              height: 190,
              child: Stack(fit: StackFit.expand, children: [
                Cover(version: build_.version, build: build_),
                CoverLabel(build_.version, size: 60, inset: 22)
              ])),
          Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(22, 20, 22, 20), children: [
            Labeled(
                label: "Where do you want to play?",
                child: Choice(
                    options: const {"local": "This computer", "join": "Join a server"},
                    value: join ? "join" : "local",
                    onChanged: (value) => settings.set("play_mode", value))),
            const SizedBox(height: 18),
            if (join) ...[
              const SettingField("server_address", label: "Server address", hint: "Example: 203.0.113.7:7777"),
              const SizedBox(height: 18),
            ],
            const SettingField("player_name", label: "Your name", fallback: "Player"),
            const SizedBox(height: 18),
            const SettingField("play_arguments",
                label: "Launch options", hint: "Example: -windowed", help: "Added to the game's command line. Leave empty if unsure."),
          ])),
          Divider(color: p.line, height: p.stroke),
          Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [
                if (session.message.isNotEmpty)
                  Semantics(
                      liveRegion: true,
                      child: StatusLine(session.message,
                          good: session.failed ? false : session.state == SessionState.running ? true : null)),
                if (!join && Session.server.active)
                  StatusLine("Server: ${Session.server.message}",
                      good: Session.server.state == SessionState.running ? true : null)
                else if (!join && Session.server.failed)
                  StatusLine("Server: ${Session.server.message}", good: false),
                SizedBox(
                    height: 56,
                    child: session.active
                        ? OutlinedButton(
                            onPressed: session.stop,
                            child: Text(session.state == SessionState.running ? "Close game" : "Cancel"))
                        : FilledButton(
                            style: ButtonStyle(textStyle: WidgetStatePropertyAll(
                                Theme.of(context).textTheme.headlineLarge!.copyWith(fontSize: 26))),
                            onPressed: () => launchGame(context, build_),
                            child: Text("Launch ${build_.version}", maxLines: 1, overflow: TextOverflow.ellipsis)))
              ]))
        ]));
  }
}

Future<void> launchGame(BuildContext context, Build build) async {
  final settings = Settings.instance;
  if (!settings.joinServer) {
    final server = Session.server;
    if (!server.active) {
      await server.start(build);
      server.stopsWithPlayer = server.active;
    }
    if (server.active) await Session.player.start(build);
    return;
  }

  final address = settings.serverAddress.trim();
  final uri = Uri.tryParse("udp://$address");
  if (address.isEmpty || uri == null || uri.host.isEmpty) {
    showNotice(context, "Enter the server's address first.");
    return;
  }
  await Session.player.start(build, server: uri.host, port: uri.hasPort ? uri.port : 7777);
}
