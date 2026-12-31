import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as path;

import 'log.dart';
import 'notifier.dart';
import 'settings.dart';

const String kGameExecutable = "FortniteClient-Win64-Shipping.exe";

/// One installed copy of the game
class Build {
  final String directory;

  /// "26.30", or the folder's name if the game doesn't say
  final String version;

  /// A picture the player chose for the card
  final String? picture;

  /// How often it was played, counted from the moment a game is signed in
  final int plays;

  const Build({required this.directory, required this.version, this.picture, this.plays = 0});

  factory Build.fromJson(Map<String, dynamic> json) =>
      Build(directory: json["directory"], version: json["version"], picture: json["picture"], plays: json["plays"] is int ? json["plays"] : 0);

  Map<String, dynamic> toJson() =>
      {"directory": directory, "version": version, if (picture != null) "picture": picture, if (plays > 0) "plays": plays};

  bool get exists => Directory(directory).existsSync();

  /// Older games have the executables straight in FortniteGame/Binaries/Win64, and so do the new ones
  File executable(String name) => File(path.join(directory, "FortniteGame", "Binaries", "Win64", name));

  /// Every game comes with its own season's loading picture
  File get splash => File(path.join(directory, "FortniteGame", "Content", "Splash", "Splash.bmp"));
}

/// Sorts "4.5" before "10.40"
int compareVersions(String first, String second) {
  List<int> parts(String text) =>
      RegExp(r"\d+").allMatches(text).map((match) => int.parse(match[0]!)).toList();
  final a = parts(first), b = parts(second);
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return a.length != b.length ? a.length.compareTo(b.length) : first.compareTo(second);
}

const String kNewestSupportedVersion = "30.00";

/// Epic packed the game with Byfron's Hyperion from 21.20 until 22.30. It encrypts the game's code, so
/// nothing can be loaded into it, and it closes the game under Wine.
const String kByfronReason = "Versions 21.20 to 22.20 are protected by Byfron's Hyperion, an anti-tamper that keeps them from running with this launcher. "
    "Older versions and those from 22.30 on don't have it.";

/// Seen on 32.11, which asks to be launched through the Epic Games Launcher
const String kEasyAntiCheatReason = "Versions above $kNewestSupportedVersion check that they were started by Epic's own launcher, with EasyAntiCheat. "
    "That keeps them from running with this launcher. Changed game files that get around it aren't something we ship or support.";

/// Why [version] isn't supported, or null if it is. The player can still try it.
String? whyUnsupported(String version) {
  final number = RegExp(r"\d+\.\d+").firstMatch(version)?[0];
  if (number == null) return null;
  if (compareVersions(number, kNewestSupportedVersion) > 0) return kEasyAntiCheatReason;
  return compareVersions(number, "21.20") >= 0 && compareVersions(number, "22.30") < 0 ? kByfronReason : null;
}

enum BuildOrder {
  oldest("Oldest version first"),
  newest("Newest version first"),
  played("Most played first"),
  custom("Your own order");

  final String label;

  const BuildOrder(this.label);

  static BuildOrder get current => values.asNameMap()[Settings.instance.get("play_order", "")] ?? oldest;

  List<Build> sort(List<Build> builds) {
    int version(Build a, Build b) => compareVersions(a.version, b.version);
    return builds.toList()
      ..sort(switch (this) {
        oldest => version,
        newest => (a, b) => version(b, a),
        // Among the ones played equally often, such as never, the newest comes first
        played => (a, b) => a.plays != b.plays ? b.plays.compareTo(a.plays) : version(b, a),
        custom => _byPlace(version),
      });
  }

  /// Versions that were never moved come last
  static int Function(Build, Build) _byPlace(int Function(Build, Build) otherwise) {
    final places = {for (final (index, directory) in _places.indexed) directory: index};
    int place(Build build) => places[build.directory] ?? places.length;
    return (a, b) => place(a) != place(b) ? place(a).compareTo(place(b)) : otherwise(a, b);
  }

  static List<String> get _places => Settings.instance.get<List>("play_places", const []).whereType<String>().toList();

  /// Shows [builds] in this order from now on. The player's own order begins as the one that was shown before it.
  void choose(List<Build> builds) {
    if (this == custom && _places.isEmpty) _keep(current.sort(builds));
    Settings.instance.set("play_order", name);
  }

  static void _keep(List<Build> builds) =>
      Settings.instance.set("play_places", [for (final build in builds) build.directory]);

  /// Puts [build] in the place of [target], and the ones between them one place closer to where it was
  static void move(List<Build> builds, Build build, Build target) {
    final order = custom.sort(builds);
    int place(Build wanted) => order.indexWhere((other) => other.directory == wanted.directory);
    final from = place(build), to = place(target);
    if (from == -1 || to == -1 || from == to) return;
    _keep(order..insert(to, order.removeAt(from)));
  }
}

class Library extends ChangeNotifier {
  static final Library instance = Library._();

  Library._();

  List<Build> builds = [];

  Build? get selected {
    final directory = Settings.instance.get("selected_build", "");
    return builds.where((build) => build.directory == directory).firstOrNull ?? builds.firstOrNull;
  }

  void load() {
    builds = [
      for (final entry in Settings.instance.get<List>("builds", const []))
        if (entry is Map<String, dynamic> && entry["directory"] is String && entry["version"] is String)
          Build.fromJson(entry)
    ];
  }

  void select(Build build) {
    Settings.instance.set("selected_build", build.directory);
    notifyListeners();
  }

  void _store() {
    builds.sort((a, b) => compareVersions(a.version, b.version));
    Settings.instance.set("builds", [for (final build in builds) build.toJson()]);
    notifyListeners();
  }

  /// Adds every game in [folder] (itself, or up to three folders down). Returns the new ones.
  Future<List<Build>> addFolder(String folder) async {
    final found = await _findInBackground(folder);
    final added = [
      for (final build in found)
        if (!builds.any((existing) => path.equals(existing.directory, build.directory))) build
    ];
    builds.addAll(added);
    if (added.isNotEmpty) {
      Settings.instance.set("selected_build", added.last.directory);
      _store();
    }
    log("[LIBRARY] Found ${found.length} game(s) in $folder, ${added.length} new");
    return added;
  }

  /// Takes it off the list. The files stay where they are.
  void remove(Build build) {
    builds.remove(build);
    _store();
  }

  void countPlay(Build build) {
    // It may have been renamed since the game started
    final index = builds.indexWhere((other) => other.directory == build.directory);
    if (index == -1) return;
    final Build(:directory, :version, :picture, :plays) = builds[index];
    builds[index] = Build(directory: directory, version: version, picture: picture, plays: plays + 1);
    _store();
  }

  void change(Build build, {String? version, String? picture, bool defaultPicture = false}) {
    final index = builds.indexOf(build);
    if (index == -1) return;
    builds[index] = Build(
        directory: build.directory,
        version: version ?? build.version,
        picture: defaultPicture ? null : picture ?? build.picture,
        plays: build.plays);
    _store();
  }
}

/// Outside of [Library], so the isolate doesn't take the whole library along
Future<List<Build>> _findInBackground(String root) => Isolate.run(() => findBuilds(root));

List<Build> findBuilds(String root) {
  final result = <Build>[];
  void visit(Directory directory, int depth) {
    final build = Build(directory: directory.path, version: "");
    if (build.executable(kGameExecutable).existsSync()) {
      result.add(Build(directory: directory.path, version: readVersion(build) ?? path.basename(directory.path)));
      return;
    }
    if (depth == 0) return;
    try {
      for (final entry in directory.listSync(followLinks: false)) {
        if (entry is Directory) visit(entry, depth - 1);
      }
    } on FileSystemException {
      // Not readable for us
    }
  }

  visit(Directory(path.normalize(path.absolute(root))), 3);
  return result;
}

final RegExp _release = RegExp(r"\+\+Fortnite\+Release-(\d+(?:\.\d+)+)");

/// The game and its crash reporter have "++Fortnite+Release-26.30-CL-28688692" in them as UTF-16
String? readVersion(Build build) {
  final reporter =
      File(path.join(build.directory, "Engine", "Binaries", "Win64", "CrashReportClient.exe"));
  // The reporter is a lot smaller, so it's faster to search
  for (final file in [reporter, build.executable(kGameExecutable)]) {
    if (!file.existsSync()) continue;
    try {
      final version = findRelease(file);
      if (version != null) return version;
    } on FileSystemException {
      continue;
    }
  }
  final name = RegExp(r"(?<!\d)\d{1,2}\.\d{1,2}(?:\.\d)?(?!\d)").firstMatch(path.basename(build.directory));
  return name?[0];
}

String? findRelease(File file) {
  final needle = Uint8List.fromList([for (final unit in "++Fortnite+Release-".codeUnits) ...[unit, 0]]);
  const chunk = 8 << 20, overlap = 256;
  final buffer = Uint8List(chunk + overlap);
  final input = file.openSync();
  try {
    var kept = 0;
    while (true) {
      final read = input.readIntoSync(buffer, kept, buffer.length);
      final length = kept + read;
      if (read <= 0) return null;
      for (var i = 0; i + needle.length <= length; i++) {
        if (buffer[i] != 0x2B || buffer[i + 2] != 0x2B) continue;
        var j = 0;
        while (j < needle.length && buffer[i + j] == needle[j]) {
          j++;
        }
        if (j < needle.length) continue;
        final end = (i + overlap).clamp(0, length);
        final text = String.fromCharCodes([for (var k = i; k < end; k += 2) buffer[k]]);
        final match = _release.firstMatch(text);
        if (match != null) return match[1];
      }
      kept = length < overlap ? length : overlap;
      buffer.setRange(0, kept, buffer, length - kept);
    }
  } finally {
    input.closeSync();
  }
}
