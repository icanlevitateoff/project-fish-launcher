import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/catalog.dart';
import '../core/downloads.dart';
import '../core/seasons.dart';
import '../core/settings.dart';
import 'common.dart';
import 'cover.dart';
import 'season_menu.dart';
import 'theme.dart';
import 'version_card.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  String _search = "";
  SeasonFilter? _season;

  @override
  void initState() {
    super.initState();
    Catalog.instance
      ..load()
      ..refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([Catalog.instance, Settings.instance, Downloads.instance, Library.instance]),
      builder: (context, _) => _page(Catalog.instance.entries));

  Widget _page(List<CatalogEntry>? catalog) {
    final showAll = Settings.instance.get("show_experimental", false);
    // One that is being downloaded stays in view, so it can still be paused
    bool shown(CatalogEntry entry) =>
        showAll || !entry.experimental || Downloads.instance.byVersion.containsKey(entry.version);
    final offered = [...?catalog?.where(shown)];
    // It may be a season of experimental versions, which were hidden after it was chosen
    final season = offered.any((entry) => _season?.matches(entry.version) ?? true) ? _season : null;
    return PageFrame(
        title: "Download",
        actions: [
          SeasonMenu(
              versions: offered.map((entry) => entry.version),
              value: season,
              onChanged: (value) => setState(() => _season = value)),
          SizedBox(
              width: 220,
              child: TextField(
                  decoration: const InputDecoration(hintText: "Find a version", prefixIcon: Icon(Icons.search)),
                  onChanged: (value) => setState(() => _search = value.trim())))
        ],
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
          const SettingSwitch("show_experimental",
              label: "Experimental/Unsupported versions",
              help: "Show 21.20 to 22.20 and everything above $kNewestSupportedVersion. Anti-tamper or anti-cheat keeps them from running with this launcher."),
          if (catalog != null) Expanded(child: _versions(catalog, offered, season))
        ]));
  }

  Widget _versions(List<CatalogEntry> catalog, List<CatalogEntry> offered, SeasonFilter? season) {
    bool found(CatalogEntry entry) => entry.version.startsWith(_search);
    final entries = [
      for (final entry in offered)
        if (found(entry) && (season?.matches(entry.version) ?? true)) entry
    ];
    if (entries.isEmpty) {
      return Text(offered.any(found)
          ? "There is no version $_search in ${season!.label}. Choose All seasons above to see it."
          : catalog.any(found)
              ? "$_search is experimental or not supported. Turn on the switch above to see it."
              : "There is no version $_search to download. Try a number like 10.40.");
    }
    return CardGrid(
        extent: 316,
        count: entries.length,
        builder: (context, index) => _EntryCard(entries[index], key: ValueKey(entries[index].version)));
  }
}

class _EntryCard extends StatefulWidget {
  final CatalogEntry entry;

  const _EntryCard(this.entry, {super.key});

  @override
  State<_EntryCard> createState() => _EntryCardState();
}

class _EntryCardState extends State<_EntryCard> {
  CatalogEntry get entry => widget.entry;

  /// The name of the chosen source. The list can change while the page is open.
  String? _chosen;
  DownloadSource get _source =>
      entry.sources.firstWhere((source) => source.name == _chosen, orElse: () => entry.sources.first);
  late bool _hq = entry.hqByDefault;

  @override
  Widget build(BuildContext context) {
    final download = Downloads.instance.byVersion[entry.version];
    final installed = Library.instance.builds.where((build) => build.version == entry.version).firstOrNull;
    return CardShell(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
          child: Stack(fit: StackFit.expand, children: [
        Cover(version: entry.version, build: installed),
        CoverLabel(entry.version, note: whyUnsupported(entry.version) != null ? "Not supported" : null),
      ])),
      Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
            SizedBox(
                height: 36,
                child: download != null && !download.finished
                    ? DownloadSourceMenu(download)
                    : installed != null
                        ? null
                        : SourceMenu(entry,
                            value: _source,
                            hq: _hq,
                            onChanged: (source) => setState(() => _chosen = source.name),
                            onHqChanged: (hq) => setState(() => _hq = hq))),
            SizedBox(height: 48, child: _action(context, download, installed != null))
          ]))
    ]));
  }

  Widget _action(BuildContext context, Download? download, bool installed) {
    if (download != null && !download.finished) return DownloadControls(download);
    if (installed) return const Align(child: StatusLine("In your versions", good: true));
    final size = _source.sizeWith(hq: _hq);
    return OutlinedButton.icon(
        onPressed: () => _start(context),
        icon: const Icon(Icons.download, size: 20),
        label: Text(size == null ? "Download" : formatSize(size), semanticsLabel: "Download ${entry.version}"));
  }

  Future<void> _start(BuildContext context) async {
    final reason = whyUnsupported(entry.version);
    if (reason != null) {
      final anyway = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  title: Text("${entry.version} isn't supported"),
                  content: SizedBox(width: 420, child: Text(reason)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, true), child: const Text("Download anyway")),
                    FilledButton(onPressed: () => Navigator.pop(context), child: const Text("Cancel"))
                  ]));
      if (anyway != true) return;
    }
    final last = Settings.instance.get("download_folder", "");
    final folder = await getDirectoryPath(
        initialDirectory: last.isEmpty ? null : last, confirmButtonText: "Download here");
    if (folder == null) return;
    Settings.instance.set("download_folder", folder);
    Downloads.instance.start(entry, folder, source: _source, hq: _hq);
  }
}

/// Chooses where a version is downloaded from, and whether it comes with the high quality textures if the source
/// has them separately. Without [onChanged] and [onHqChanged] it only shows it.
class SourceMenu extends StatelessWidget {
  final CatalogEntry entry;
  final DownloadSource value;
  final bool hq;
  final ValueChanged<DownloadSource>? onChanged;
  final ValueChanged<bool>? onHqChanged;

  const SourceMenu(this.entry, {super.key, required this.value, required this.hq, this.onChanged, this.onHqChanged});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final label = value.hasHq && hq ? "${value.name}, HQ" : value.name;
    final name = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style, semanticsLabel: "Source: $label");
    final offersHq = value.hasHq && onHqChanged != null;
    if (onChanged == null || entry.sources.length == 1 && !offersHq) {
      return Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Align(alignment: Alignment.centerLeft, child: name));
    }
    return MenuAnchor(
        menuChildren: [
          for (final source in entry.sources)
            RadioMenuButton<DownloadSource>(
                value: source,
                groupValue: value,
                onChanged: (_) => onChanged!(source),
                child: Text(source.size == null ? source.name : "${source.name}, ${formatSize(source.size!)}")),
          if (offersHq) ...[
            const Divider(height: 8),
            CheckboxMenuButton(
                value: hq,
                closeOnActivate: false,
                onChanged: (value) => onHqChanged!(value!),
                // Only since then are the DirectX 12 files separate
                child: Text("HQ textures${compareVersions(entry.version, "24.30") >= 0 ? " and DirectX 12" : ""}, +${formatSize(value.hqSize!)}"))
          ]
        ],
        builder: (context, menu, _) => Tooltip(
            message: "Choose where ${entry.version} comes from",
            child: OutlinedButton(
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.only(left: 12, right: 6), minimumSize: const Size(0, 36)),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                child: Row(children: [Expanded(child: name), const Icon(Icons.arrow_drop_down, size: 20)]))));
  }
}

/// The source of a download, which can be changed while it's paused or failed
class DownloadSourceMenu extends StatelessWidget {
  final Download download;

  const DownloadSourceMenu(this.download, {super.key});

  @override
  Widget build(BuildContext context) => SourceMenu(download.entry,
      value: download.source, hq: download.hq, onChanged: download.active ? null : (source) => download.source = source);
}

/// What a download that isn't finished is doing, and the button to pause it or go on
class DownloadControls extends StatelessWidget {
  final Download download;

  const DownloadControls(this.download, {super.key});

  @override
  Widget build(BuildContext context) {
    if (download.stage == DownloadStage.paused) {
      return OutlinedButton.icon(onPressed: download.run, icon: const Icon(Icons.play_arrow, size: 20), label: const Text("Continue"));
    }
    if (download.stage == DownloadStage.failed) {
      return Tooltip(
          message: download.error,
          child: OutlinedButton.icon(
              onPressed: download.run,
              icon: Icon(Icons.error, size: 20, color: context.palette.bad),
              label: const Text("Try again")));
    }
    final unpacking = download.stage == DownloadStage.unpacking;
    final progress = download.progress;
    return Row(children: [
      Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: [
        Text(
            unpacking ? "Unpacking" : progress == null ? "Starting" : "${(progress * 100).toStringAsFixed(0)}%, ${formatSize(download.speed)}/s",
            style: Theme.of(context).textTheme.bodySmall),
        ProgressBar(progress)
      ])),
      IconButton(tooltip: "Pause ${download.entry.version}", onPressed: download.pause, icon: const Icon(Icons.pause))
    ]);
  }
}
