import 'package:anikumo/services/stats/mood_log.dart';

/// B394 (#29): mood × genre association. Per-work mean
/// mood (same unit rule as the mood/rating analysis)
/// grouped by the work's tags. A genre is only
/// recommended when at least [kMoodGenreMinWorks]
/// distinct works carry it and their mean mood is
/// clearly positive; below that the page says the
/// sample is too small instead of dressing noise up
/// as a taste profile. Tags come from the caller's
/// already privacy-filtered candidate set — works
/// without known tags count as unmatched, never
/// guessed by title.
const int kMoodGenreMinWorks = 3;
const double kMoodGenreRecommendMean = 0.5;

class MoodGenreStat {
  const MoodGenreStat({
    required this.tag,
    required this.works,
    required this.entries,
    required this.meanMood,
  });

  final String tag;
  final int works;
  final int entries;

  /// Mean of per-work mean mood, -2..2.
  final double meanMood;

  bool get recommendable =>
      works >= kMoodGenreMinWorks && meanMood >= kMoodGenreRecommendMean;
}

class MoodGenreAnalysis {
  const MoodGenreAnalysis({
    required this.stats,
    required this.pairedWorks,
    required this.unmatchedEntries,
  });

  /// Genres with at least one paired work, best mean
  /// mood first (ties: more works first).
  final List<MoodGenreStat> stats;
  final int pairedWorks;
  final int unmatchedEntries;

  List<MoodGenreStat> get recommended => [
    for (final s in stats)
      if (s.recommendable) s,
  ];

  /// True when nothing can be recommended yet — the UI
  /// states the sample size instead of guessing.
  bool get insufficient => recommended.isEmpty;
}

/// [tagsByWorkKey] maps normalised mood work keys
/// ('anime:ID') to tag names. Pure.
MoodGenreAnalysis analyzeMoodGenres(
  List<MoodEntry> entries, {
  required Map<String, List<String>> tagsByWorkKey,
}) {
  final moodSum = <String, int>{};
  final moodCount = <String, int>{};
  var unmatched = 0;
  for (final e in entries) {
    final key = e.workKey.startsWith('bangumi:')
        ? 'anime:${e.workKey.substring(8)}'
        : e.workKey;
    if (!(tagsByWorkKey[key]?.isNotEmpty ?? false)) {
      unmatched++;
      continue;
    }
    moodSum[key] = (moodSum[key] ?? 0) + e.score;
    moodCount[key] = (moodCount[key] ?? 0) + 1;
  }
  final tagWorks = <String, List<String>>{};
  for (final key in moodSum.keys) {
    for (final tag in tagsByWorkKey[key]!.toSet()) {
      if (tag.trim().isEmpty) continue;
      tagWorks.putIfAbsent(tag, () => []).add(key);
    }
  }
  final stats = <MoodGenreStat>[];
  for (final entry in tagWorks.entries) {
    final works = entry.value;
    final mean =
        works.fold<double>(0, (sum, k) => sum + moodSum[k]! / moodCount[k]!) /
        works.length;
    stats.add(
      MoodGenreStat(
        tag: entry.key,
        works: works.length,
        entries: works.fold<int>(0, (sum, k) => sum + moodCount[k]!),
        meanMood: mean,
      ),
    );
  }
  stats.sort((a, b) {
    final byMean = b.meanMood.compareTo(a.meanMood);
    return byMean != 0 ? byMean : b.works.compareTo(a.works);
  });
  return MoodGenreAnalysis(
    stats: stats,
    pairedWorks: moodSum.length,
    unmatchedEntries: unmatched,
  );
}
