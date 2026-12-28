import 'dart:io';

import 'package:fish_launcher/core/builds.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/settings.dart';
import 'package:fish_launcher/ui/download_page.dart';
import 'package:fish_launcher/ui/play_page.dart';
import 'package:fish_launcher/ui/theme.dart';
import 'package:flutter/gestures.dart';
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

  Future<void> open(WidgetTester tester, Widget page) async {
    // The smallest window, where the longest names have to fit too
    tester.view
      ..physicalSize = const Size(900, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(light: false, contrast: false), home: Scaffold(body: page)));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String chapter, String season) async {
    // With a mouse, because hovering can open and close menus too
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byIcon(Icons.filter_list)));
    await mouse.down(tester.getCenter(find.byIcon(Icons.filter_list)));
    await mouse.up();
    await tester.pumpAndSettle();
    // The chapter of the current choice is already unfolded
    for (final target in [if (find.text("All of $chapter").evaluate().isEmpty) find.text(chapter), find.text(season)]) {
      await mouse.moveTo(tester.getCenter(target.last));
      await tester.pumpAndSettle();
      await mouse.down(tester.getCenter(target.last));
      await mouse.up();
      await tester.pumpAndSettle();
    }
    await mouse.removePointer();
  }

  testWidgets("the Play page shows one chapter or season", (tester) async {
    Library.instance.builds = [
      for (final version in ["4.5", "10.40", "11.31", "12.41"]) Build(directory: "/games/$version", version: version)
    ];
    addTearDown(() => Library.instance.builds = []);
    Finder card(String version) => find.bySemanticsLabel(RegExp("^Fortnite ${RegExp.escape(version)}"));
    await open(tester, PlayPage(onBrowse: () {}));
    expect(card("4.5"), findsOneWidget);

    await choose(tester, "Chapter 2", "All of Chapter 2");
    expect(card("4.5"), findsNothing);
    expect(card("11.31"), findsOneWidget);
    expect(card("12.41"), findsOneWidget);

    await choose(tester, "Chapter 2", "Season 2");
    expect(find.text("Chapter 2, Season 2"), findsOneWidget);
    expect(card("11.31"), findsNothing);

    // Its last version is removed: the others come back instead of an empty page
    Library.instance.remove(Library.instance.builds.last);
    await tester.pumpAndSettle();
    expect(find.text("All seasons"), findsOneWidget);
    expect(card("4.5"), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("the Download page shows one season, together with the search and the switch", (tester) async {
    await open(tester, const DownloadPage());
    await choose(tester, "Chapter 4", "Season OG");
    expect(find.text("27.11"), findsOneWidget);
    expect(find.text("25.30"), findsNothing);

    await tester.enterText(find.byType(TextField), "10.40");
    await tester.pumpAndSettle();
    expect(find.text("There is no version 10.40 in Chapter 4, Season OG. Choose All seasons above to see it."), findsOneWidget);
    await tester.enterText(find.byType(TextField), "");

    Settings.instance.set("show_experimental", true);
    await tester.pumpAndSettle();
    await choose(tester, "Chapter 5", "Chapter 2 Remix");
    expect(find.text("Chapter 5, Chapter 2 Remix"), findsOneWidget);
    expect(find.text("32.11"), findsOneWidget);

    Settings.instance.set("show_experimental", false);
    await tester.pumpAndSettle();
    expect(find.text("All seasons"), findsOneWidget);

    // Versions with Byfron are hidden too, and marked where they show
    await tester.enterText(find.byType(TextField), "21.50");
    await tester.pumpAndSettle();
    expect(find.text("21.50 is experimental or not supported. Turn on the switch above to see it."), findsOneWidget);

    Settings.instance.set("show_experimental", true);
    await tester.pumpAndSettle();
    await choose(tester, "Chapter 3", "Season 3");
    expect(find.text("Not supported"), findsOneWidget);
    await tester.tap(find.byIcon(Icons.download));
    await tester.pumpAndSettle();
    expect(find.text("21.50 isn't supported"), findsOneWidget);
    expect(find.text(kByfronReason), findsOneWidget);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    expect(find.text("21.50 isn't supported"), findsNothing);
    Settings.instance.set("show_experimental", false);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("the Play page marks unsupported versions and says why", (tester) async {
    Library.instance.builds = [
      for (final version in ["21.10", "21.51", "32.11"]) Build(directory: "/games/$version", version: version)
    ];
    addTearDown(() => Library.instance.builds = []);
    Library.instance.select(Library.instance.builds.first);
    await open(tester, PlayPage(onBrowse: () {}));
    expect(find.bySemanticsLabel("Fortnite 21.51, Not supported"), findsOneWidget);
    expect(find.text(kByfronReason), findsNothing);
    Library.instance.select(Library.instance.builds[1]);
    await tester.pumpAndSettle();
    expect(find.text(kByfronReason), findsOneWidget);
    expect(find.bySemanticsLabel("Fortnite 32.11, Not supported"), findsOneWidget);
    Library.instance.select(Library.instance.builds.last);
    await tester.pumpAndSettle();
    expect(find.text(kEasyAntiCheatReason), findsOneWidget);
    expect(find.text("Launch 32.11"), findsOneWidget, reason: "it's not blocked");
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("the launch options keep their own text when the server address comes and goes", (tester) async {
    Library.instance.builds = [const Build(directory: "/games/26.30", version: "26.30")];
    addTearDown(() => Library.instance.builds = []);
    await open(tester, PlayPage(onBrowse: () {}));
    List<String> texts() => [for (final field in tester.widgetList<TextField>(find.byType(TextField))) field.controller!.text];
    expect(texts(), ["ProjectFISH", ""]);

    await tester.tap(find.text("Join a server"));
    await tester.pumpAndSettle();
    expect(texts(), ["", "ProjectFISH", ""]);

    await tester.enterText(find.byType(TextField).first, "203.0.113.7");
    await tester.tap(find.text("This computer"));
    await tester.pumpAndSettle();
    expect(texts(), ["ProjectFISH", ""]);
    await tester.pump(const Duration(seconds: 1));
  });
}
