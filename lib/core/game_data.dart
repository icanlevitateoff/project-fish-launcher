import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as path;

import 'broker.dart';
import 'builds.dart';
import 'log.dart';
import 'seasons.dart';

/// Every version the launcher knows understands this. "c4s4" makes the game use the folder Saved_c4s4 instead of Saved.
const String kSavedFolderArgument = "-saveddirsuffix";

/// Where the game keeps its settings, logs and small content updates, in a folder for each season
Directory get gameDataDirectory => Directory(path.join(
    Platform.isWindows
        ? Platform.environment["LOCALAPPDATA"]!
        : path.join(ProtonSettings.prefixDirectory.path, "drive_c", "users", "steamuser", "AppData", "Local"),
    "FortniteGame"));

Directory savedFolder(String suffix) =>
    Directory(path.join(gameDataDirectory.path, suffix.isEmpty ? "Saved" : "Saved_$suffix"));

/// "c4s4", or "" for a season that isn't known. Those use the game's normal folder.
/// The game only takes letters and numbers.
String savedFolderSuffix(Season? season) => season == null
    ? ""
    : "c${season.chapter}${season.name.replaceFirst("Season ", "s").toLowerCase().replaceAll(RegExp("[^a-z0-9]"), "")}";

/// What the player typed for a build comes first, then what the game says about itself
Future<Season?> seasonOfBuild(Build build) async {
  final known = seasonFor(build.version);
  if (known != null) return known;
  final directory = build.directory;
  final version = await _readInBackground(directory);
  return version == null ? null : seasonFor(version);
}

/// Outside of [seasonOfBuild], so the isolate only takes the text along
Future<String?> _readInBackground(String directory) =>
    Isolate.run(() => readVersion(Build(directory: directory, version: "")));

File gameSettingsFile(Directory saved) =>
    File(path.join(saved.path, "Config", "WindowsClient", "GameUserSettings.ini"));

/// A season that is played for the first time begins with the graphics settings that all versions used to share.
/// Keybinds aren't in there: the backend keeps those, for each version.
Future<void> bringSharedSettings(Directory saved, {required Directory shared}) async {
  final target = gameSettingsFile(saved), source = gameSettingsFile(shared);
  try {
    if (await target.exists() || !await source.exists()) return;
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    log("[GAME] ${path.basename(saved.path)} starts with the settings from ${path.basename(shared.path)}");
  } on FileSystemException catch (error) {
    // The game makes its own then
    log("[GAME] Could not copy the game's settings: $error");
  }
}
