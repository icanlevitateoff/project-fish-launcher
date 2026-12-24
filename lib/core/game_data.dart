import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as path;

import 'broker.dart';
import 'builds.dart';
import 'log.dart';
import 'seasons.dart';

/// Where the game keeps its settings, logs and small content updates on Linux. It always uses the folder "Saved" in here.
Directory get gameDataDirectory => Directory(path.join(
    ProtonSettings.prefixDirectory.path, "drive_c", "users", "steamuser", "AppData", "Local", "FortniteGame"));

/// The folder that every version used before, and that versions of an unknown season still use
const String kSharedFolder = "Saved_shared";

/// "Saved_c4s4"
String savedFolderName(Season? season) => season == null
    ? kSharedFolder
    : "Saved_c${season.chapter}${season.name.replaceFirst("Season ", "s").toLowerCase().replaceAll(RegExp("[^a-z0-9]"), "")}";

/// Makes the game's "Saved" folder a link to the folder [name], and returns that folder. The game drops the argument for
/// another folder from its command line, so this is the only way. No game may be running with a different one.
///
/// Nothing in here waits, so two games that start together can't get in each other's way.
Directory useSavedFolder(String name, {Directory? data}) {
  final root = (data ?? gameDataDirectory)..createSync(recursive: true);
  final saved = path.join(root.path, "Saved");
  switch (FileSystemEntity.typeSync(saved, followLinks: false)) {
    case FileSystemEntityType.link when Link(saved).targetSync() == name:
      break;
    case FileSystemEntityType.link:
      Link(saved).updateSync(name);
    case FileSystemEntityType.directory:
      var kept = path.join(root.path, kSharedFolder);
      for (var number = 2; FileSystemEntity.typeSync(kept, followLinks: false) != FileSystemEntityType.notFound; number++) {
        kept = path.join(root.path, "${kSharedFolder}_$number");
      }
      Directory(saved).renameSync(kept);
      log("[GAME] Moved the settings that all versions shared to $kept");
      Link(saved).createSync(name);
    default:
      Link(saved).createSync(name);
  }
  return Directory(path.join(root.path, name))..createSync();
}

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
Future<void> bringSharedSettings(Directory saved) async {
  final target = gameSettingsFile(saved);
  final source = gameSettingsFile(Directory(path.join(saved.parent.path, kSharedFolder)));
  try {
    if (await target.exists() || !await source.exists()) return;
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    log("[GAME] ${path.basename(saved.path)} starts with the settings that all versions shared");
  } on FileSystemException catch (error) {
    // The game makes its own then
    log("[GAME] Could not copy the game's settings: $error");
  }
}
