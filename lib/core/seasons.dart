import 'builds.dart';

/// "Chapter 2, Season 3"
class Season {
  final int chapter;
  final String name;

  const Season(this.chapter, this.name);
}

/// By the number before the dot, which goes up with every season since 3.00
const Map<int, Season> _seasons = {
  2: Season(1, "Season 2"), 3: Season(1, "Season 3"), 4: Season(1, "Season 4"), 5: Season(1, "Season 5"),
  6: Season(1, "Season 6"), 7: Season(1, "Season 7"), 8: Season(1, "Season 8"), 9: Season(1, "Season 9"),
  10: Season(1, "Season X"),
  11: Season(2, "Season 1"), 12: Season(2, "Season 2"), 13: Season(2, "Season 3"), 14: Season(2, "Season 4"),
  15: Season(2, "Season 5"), 16: Season(2, "Season 6"), 17: Season(2, "Season 7"), 18: Season(2, "Season 8"),
  19: Season(3, "Season 1"), 20: Season(3, "Season 2"), 21: Season(3, "Season 3"), 22: Season(3, "Season 4"),
  23: Season(4, "Season 1"), 24: Season(4, "Season 2"), 25: Season(4, "Season 3"), 26: Season(4, "Season 4"),
  27: Season(4, "Season OG"),
  28: Season(5, "Season 1"), 29: Season(5, "Season 2"), 30: Season(5, "Season 3"), 31: Season(5, "Season 4"),
  32: Season(5, "Chapter 2 Remix"),
  33: Season(6, "Season 1"), 34: Season(6, "Season 2"), 35: Season(6, "Galactic Battle"), 36: Season(6, "Season 3"),
  37: Season(6, "Season 4"), 38: Season(6, "The Simpsons"),
  39: Season(7, "Season 1"), 40: Season(7, "Season 2"), 41: Season(7, "Season 3"), 42: Season(7, "Season 4"),
};

/// Null for a version that is newer than this list, or renamed to something without a number
Season? seasonFor(String version) {
  final number = RegExp(r"\d+\.\d+(\.\d+)?").firstMatch(version)?[0];
  if (number == null) return null;
  final major = int.parse(number.split(".").first);
  if (major != 1) return _seasons[major];
  // The first two seasons began in the middle of 1.x
  if (compareVersions(number, "1.8") < 0) return const Season(1, "Pre-season");
  return compareVersions(number, "1.11") < 0 ? const Season(1, "Season 1") : _seasons[2];
}

/// A whole chapter, one season of it, or without a chapter the versions that belong to none
class SeasonFilter {
  final int? chapter;
  final String? season;

  const SeasonFilter(this.chapter, [this.season]);

  bool matches(String version) {
    final found = seasonFor(version);
    return found?.chapter == chapter && (season == null || found?.name == season);
  }

  String get label => chapter == null ? "Other versions" : ["Chapter $chapter", ?season].join(", ");

  @override
  bool operator ==(Object other) => other is SeasonFilter && other.chapter == chapter && other.season == season;

  @override
  int get hashCode => Object.hash(chapter, season);
}

/// The chapters that [versions] are from, each with its seasons, oldest first
Map<int?, List<String>> chaptersOf(Iterable<String> versions) {
  final result = <int?, List<String>>{};
  var other = false;
  for (final version in versions.toList()..sort(compareVersions)) {
    final season = seasonFor(version);
    if (season == null) {
      other = true;
      continue;
    }
    final names = result[season.chapter] ??= [];
    if (!names.contains(season.name)) names.add(season.name);
  }
  if (other) result[null] = const [];
  return result;
}
