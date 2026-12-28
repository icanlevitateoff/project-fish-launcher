import 'package:material_ui/material_ui.dart';

import '../core/downloads.dart';
import 'common.dart';
import 'cover.dart';
import 'download_page.dart';
import 'theme.dart';

/// Every download that isn't finished, one below the other
class ActiveDownloadsPage extends StatelessWidget {
  final VoidCallback onBrowse;

  const ActiveDownloadsPage({super.key, required this.onBrowse});

  @override
  Widget build(BuildContext context) => PageFrame(
      title: "Downloads in progress",
      actions: [
        OutlinedButton.icon(onPressed: onBrowse, icon: const Icon(Icons.add, size: 20), label: const Text("Download another"))
      ],
      child: ListenableBuilder(
          listenable: Downloads.instance,
          builder: (context, _) {
            final downloads = Downloads.instance.unfinished;
            if (downloads.isEmpty) return const Text("Nothing is downloading. Finished versions are on the Play page.");
            return ListView.separated(
                padding: const EdgeInsets.only(bottom: 28),
                itemCount: downloads.length,
                separatorBuilder: (context, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) => _Row(downloads[index], key: ValueKey(downloads[index].entry.version)));
          }));
}

class _Row extends StatelessWidget {
  final Download download;

  const _Row(this.download, {super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Container(
        height: 112,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(8)),
        foregroundDecoration:
            BoxDecoration(border: Border.all(color: p.line, width: p.stroke), borderRadius: BorderRadius.circular(8)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 112, child: Cover(version: download.entry.version)),
          const SizedBox(width: 20),
          Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, spacing: 4, children: [
            Text(download.entry.version, style: text.titleLarge),
            Text(download.error ?? download.directory,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall!.copyWith(color: download.error == null ? null : p.bad))
          ])),
          const SizedBox(width: 20),
          SizedBox(width: 160, child: Center(child: SizedBox(height: 36, child: DownloadSourceMenu(download)))),
          const SizedBox(width: 12),
          SizedBox(width: 260, child: Center(child: SizedBox(width: 260, height: 48, child: DownloadControls(download)))),
          // Keeps its place while the download runs, so that the rows line up
          SizedBox(
              width: 56,
              child: download.active
                  ? null
                  : Center(
                      child: IconButton(
                          tooltip: "Remove ${download.entry.version} from this list. What was downloaded stays in its folder.",
                          onPressed: () => Downloads.instance.remove(download),
                          icon: const Icon(Icons.close)))),
        ]));
  }
}
