import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../core/builds.dart';
import '../core/downloads.dart';
import '../core/settings.dart';
import 'common.dart';
import 'cover.dart';
import 'theme.dart';
import 'version_card.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  static final Future<List<CatalogEntry>> _catalog = CatalogEntry.load();
  String _search = "";

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Download",
      actions: [
        SizedBox(
            width: 260,
            child: TextField(
                decoration: const InputDecoration(hintText: "Find a version", prefixIcon: Icon(Icons.search)),
                onChanged: (value) => setState(() => _search = value.trim())))
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
        const SettingSwitch("show_experimental",
            label: "Experimental/Unsupported versions",
            help: "Show versions above $kNewestSupportedVersion. They may not start or work properly."),
        Expanded(child: ListenableBuilder(listenable: Settings.instance, builder: (context, _) => _versions()))
      ]));

  Widget _versions() => FutureBuilder(
          future: _catalog,
          builder: (context, snapshot) {
            final showAll = Settings.instance.get("show_experimental", false);
            final matches = [
              for (final entry in snapshot.data ?? const <CatalogEntry>[])
                if (entry.version.startsWith(_search)) entry
            ];
            // One that is being downloaded stays in view, so it can still be paused
            final entries = [
              for (final entry in matches)
                if (showAll || !entry.experimental || Downloads.instance.byVersion.containsKey(entry.version)) entry
            ];
            if (entries.isEmpty && matches.isNotEmpty) {
              return Text("$_search is an experimental version. Turn on the switch above to see it.");
            }
            if (snapshot.hasData && entries.isEmpty) {
              return Text("There is no version $_search to download. Try a number like 10.40.");
            }
            return ListenableBuilder(
                listenable: Listenable.merge([Downloads.instance, Library.instance]),
                builder: (context, _) => CardGrid(
                    extent: 272,
                    count: entries.length,
                    builder: (context, index) => _EntryCard(entries[index], key: ValueKey(entries[index].version))));
          });
}

class _EntryCard extends StatelessWidget {
  final CatalogEntry entry;

  const _EntryCard(this.entry, {super.key});

  @override
  Widget build(BuildContext context) {
    final download = Downloads.instance.byVersion[entry.version];
    final installed = Library.instance.builds.where((build) => build.version == entry.version).firstOrNull;
    return CardShell(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
          child: Stack(fit: StackFit.expand, children: [
        Cover(version: entry.version, build: installed),
        CoverLabel(entry.version),
      ])),
      Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(height: 48, child: _action(context, download, installed != null)))
    ]));
  }

  Widget _action(BuildContext context, Download? download, bool installed) {
    if (download != null && !download.finished) return DownloadControls(download);
    if (installed) return const Align(child: StatusLine("In your versions", good: true));
    return FutureBuilder(
        future: ArchiveSizes.of(entry),
        builder: (context, size) => OutlinedButton.icon(
            onPressed: () => _start(context),
            icon: const Icon(Icons.download, size: 20),
            label: Text(size.data == null ? "Download" : formatSize(size.data!), semanticsLabel: "Download ${entry.version}")));
  }

  Future<void> _start(BuildContext context) async {
    final last = Settings.instance.get("download_folder", "");
    final folder = await getDirectoryPath(
        initialDirectory: last.isEmpty ? null : last, confirmButtonText: "Download here");
    if (folder == null) return;
    Settings.instance.set("download_folder", folder);
    Downloads.instance.start(entry, folder);
  }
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
        Container(
            // In high contrast the empty part has the color of the background
            decoration: context.palette.highContrast
                ? BoxDecoration(border: Border.all(color: context.palette.line, width: context.palette.stroke))
                : null,
            child: LinearProgressIndicator(value: progress, minHeight: 6, backgroundColor: context.palette.field))
      ])),
      IconButton(tooltip: "Pause ${download.entry.version}", onPressed: download.pause, icon: const Icon(Icons.pause))
    ]);
  }
}
