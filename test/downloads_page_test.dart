import 'dart:io';

import 'package:fish_launcher/core/downloads.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/settings.dart';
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
    for (final (version, stage) in [
      ("10.40", DownloadStage.downloading),
      ("6.31", DownloadStage.paused),
      ("7.30", DownloadStage.failed),
      ("21.50", DownloadStage.done)
    ]) {
      downloads[version] = Download(CatalogEntry(version, Uri(), null), "/games/$version")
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
    expect(Settings.instance.get("downloads", const {}), {"10.40": "/games/10.40", "7.30": "/games/7.30"});
  });
}
