import 'dart:io';

import 'backend_ports.dart';
import 'log.dart';

const String _section = "/Script/FortniteGame.FortGameUserSettings";

/// The first time the game signs in with new settings it measures the graphics card, and 26.30 dies while it does so under
/// Proton. This marks that test as done. Players who already have a result keep it.
Future<void> skipFirstBenchmark(File target) async {
  try {
    final before = await target.exists() ? await target.readAsString() : "";
    if (RegExp(r"^InitialBenchmarkState=(?!-)", multiLine: true).hasMatch(before)) return;
    await target.parent.create(recursive: true);
    await target.writeAsString(setIniValues(before, _section, {"InitialBenchmarkState": "1"}), flush: true);
    log("[PROTON] Skipping the game's first graphics test");
  } on FileSystemException catch (error) {
    // Also when the game saved it as UTF-16. It can still start then.
    log("[PROTON] Could not change the game's settings: $error");
  }
}

/// Since Chapter 4 the game writes a 3D resolution of 0 for "automatic". Older versions take that as 0% and show
/// everything in 640x360. This gives them the full resolution, and keeps anything else the player chose.
Future<void> fixAutomaticResolution(File target) async {
  try {
    if (!await target.exists()) return;
    final before = await target.readAsString();
    if (!RegExp(r"^sg\.ResolutionQuality=0*(\.0*)?\s*$", multiLine: true).hasMatch(before)) return;
    await target.writeAsString(setIniValues(before, "ScalabilityGroups", {"sg.ResolutionQuality": "100.000000"}), flush: true);
    log("[GAME] Set the 3D resolution to 100%, because this version doesn't know the automatic one");
  } on FileSystemException catch (error) {
    log("[GAME] Could not change the game's 3D resolution: $error");
  }
}
