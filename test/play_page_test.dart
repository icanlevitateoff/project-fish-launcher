import 'dart:io';

import 'package:fish_launcher/core/builds.dart';
import 'package:fish_launcher/core/files.dart';
import 'package:fish_launcher/core/settings.dart';
import 'package:fish_launcher/ui/play_page.dart';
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

  testWidgets("versions can be dragged into the player's own order", (tester) async {
    tester.view
      ..physicalSize = const Size(1240, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Library.instance.builds = [
      for (final version in ["4.5", "7.30", "10.40", "26.30"]) Build(directory: "/games/$version", version: version)
    ];
    addTearDown(() => Library.instance.builds = []);
    List<String> shown() => [for (final build in BuildOrder.current.sort(Library.instance.builds)) build.version];
    Finder card(String version) => find.bySemanticsLabel(RegExp("^Fortnite ${RegExp.escape(version)}"));

    Future<void> drag(String version, String onto) async {
      final gesture = await tester.startGesture(tester.getCenter(card(version)));
      await gesture.moveBy(const Offset(30, 30));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(card(onto).first));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.pumpWidget(MaterialApp(
        theme: buildTheme(light: false, contrast: false), home: Scaffold(body: PlayPage(onBrowse: () {}))));

    Future<void> choose(BuildOrder order) async {
      await tester.tap(find.text(BuildOrder.current.label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(order.label).last);
      await tester.pumpAndSettle();
    }

    await choose(BuildOrder.newest);
    await choose(BuildOrder.custom);
    expect(shown(), ["26.30", "10.40", "7.30", "4.5"], reason: "it begins as the order before it");

    await drag("26.30", "7.30");
    expect(shown(), ["10.40", "7.30", "26.30", "4.5"]);
    await drag("4.5", "10.40");
    expect(shown(), ["4.5", "10.40", "7.30", "26.30"]);
    await tester.tap(card("7.30"));
    await tester.pump(const Duration(seconds: 1));
    expect(Library.instance.selected!.version, "7.30");

    await tester.tap(find.byTooltip("Options for 7.30"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Move back"));
    await tester.pumpAndSettle();
    expect(shown(), ["4.5", "7.30", "10.40", "26.30"]);

    await choose(BuildOrder.oldest);
    await choose(BuildOrder.newest);
    await choose(BuildOrder.custom);
    expect(shown(), ["4.5", "7.30", "10.40", "26.30"], reason: "the player's order is kept");
    expect(Settings.instance.get("play_places", const []), hasLength(4));
    await tester.pump(const Duration(seconds: 1)); // The settings are saved a moment later
  });
}
