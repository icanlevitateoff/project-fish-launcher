import 'dart:io';

import 'package:fish_launcher/core/downloads.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/settings.dart';
import 'package:fish_launcher/ui/download_page.dart';
import 'package:fish_launcher/ui/shell.dart';
import 'package:fish_launcher/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() {
    final real = dataDirectory;
    dataDirectory = Directory.systemTemp.createTempSync("launcher");
    addTearDown(() {
      dataDirectory.deleteSync(recursive: true);
      dataDirectory = real;
    });
  });

  testWidgets("the download count opens a page with every unfinished download", (tester) async {
    tester.view
      ..physicalSize = const Size(1240, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final downloads = Downloads.instance.byVersion;
    final sources = [DownloadSource("Epic Games", manifest: "abc", size: 41000000000), DownloadSource("Reboot", archive: Uri())];
    for (final (version, stage) in [
      ("10.40", DownloadStage.downloading),
      ("6.31", DownloadStage.paused),
      ("7.30", DownloadStage.failed),
      ("21.50", DownloadStage.done)
    ]) {
      downloads[version] = Download(CatalogEntry(version, sources), "/games/$version")
        ..stage = stage
        ..progress = 0.4
        ..error = stage == DownloadStage.failed ? "The connection was lost." : null;
    }
    addTearDown(downloads.clear);

    await tester.pumpWidget(MaterialApp(theme: buildTheme(light: false, contrast: false), home: const Shell()));
    await tester.tap(find.text("1 download"));
    await tester.pump();
    expect(find.text("Downloads in progress"), findsOneWidget);
    expect(find.text("40%, 0 MB/s"), findsOneWidget);
    expect(find.text("Continue"), findsOneWidget);
    expect(find.text("The connection was lost."), findsOneWidget);
    expect(find.text("21.50"), findsNothing);

    await tester.tap(find.byTooltip("Remove 6.31 from this list. What was downloaded stays in its folder."));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("Continue"), findsNothing);
    expect(Settings.instance.get("downloads", const {}), {
      "10.40": {"directory": "/games/10.40", "source": "Epic Games", "hq": false},
      "7.30": {"directory": "/games/7.30", "source": "Epic Games", "hq": false}
    });
  });

  testWidgets("a paused download can go on from another source", (tester) async {
    tester.view
      ..physicalSize = const Size(1240, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final entry = CatalogEntry("10.40", [
      const DownloadSource("Epic Games", manifest: "abc", size: 41000000000),
      const DownloadSource("Mirror", size: 20000000000)
    ]);
    final download = Download(entry, "/games/10.40")..stage = DownloadStage.failed;
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(light: false, contrast: false),
        home: Material(child: ListenableBuilder(listenable: download, builder: (context, _) => DownloadSourceMenu(download)))));
    await tester.tap(find.text("Epic Games"));
    await tester.pumpAndSettle();
    expect(find.text("Epic Games, 41.0 GB"), findsOneWidget);
    await tester.tap(find.text("Mirror, 20.0 GB"));
    await tester.pumpAndSettle();
    expect((download.source.name, download.stage), ("Mirror", DownloadStage.paused));

    download.stage = DownloadStage.downloading;
    download.source = entry.sources.first;
    expect(download.source.name, "Mirror", reason: "it's in use");
  });

  testWidgets("downloads from before there was a choice continue where they were", (tester) async {
    final folder = Directory("${dataDirectory.path}/Fortnite 13.40")..createSync();
    File("${folder.path}/.download").createSync();
    final other = Directory("${dataDirectory.path}/Fortnite 18.20")..createSync();
    Settings.instance.set("downloads", {"13.40": folder.path, "18.20": other.path, "18.30": {"directory": other.path, "source": "Epic Games"}});
    await tester.runAsync(Downloads.instance.restore);
    addTearDown(Downloads.instance.byVersion.clear);
    final sources = Downloads.instance.byVersion.map((version, download) => MapEntry(version, download.source.name));
    expect(sources, {"13.40": "Reboot", "18.20": "Epic Games", "18.30": "Epic Games"});
    expect(Downloads.instance.byVersion.values.every((download) => download.hq), isTrue);
    await tester.pump(const Duration(seconds: 1)); // The settings are saved a moment later
  });

  testWidgets("the high quality textures are a choice where they are separate", (tester) async {
    final entry = CatalogEntry("26.30", [
      const DownloadSource("Epic Games", manifest: "abc", size: 40000000000, hqSize: 34000000000),
      const DownloadSource("Mirror", size: 20000000000)
    ]);
    var (source, hq) = (entry.sources.first, false);
    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(light: false, contrast: false),
        home: Material(
            child: StatefulBuilder(
                builder: (context, setState) => SourceMenu(entry,
                    value: source,
                    hq: hq,
                    onChanged: (value) => setState(() => source = value),
                    onHqChanged: (value) => setState(() => hq = value))))));
    await tester.tap(find.text("Epic Games"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("HQ textures and DirectX 12, +34.0 GB"));
    await tester.pumpAndSettle();
    expect((hq, source.sizeWith(hq: hq)), (true, 74000000000));
    expect(find.text("Epic Games, HQ"), findsOneWidget);
    await tester.tap(find.text("Mirror, 20.0 GB"));
    await tester.pumpAndSettle();
    expect(find.text("Mirror"), findsOneWidget);
    expect(source.sizeWith(hq: hq), 20000000000);
  });
}
