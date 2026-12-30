import 'dart:math' as math;

import 'package:anikumo/services/stats/mood_log.dart';

/// B385 (#31): mood vs the user's own ratings.
///
/// Join keys are the ones the mood log already uses:
/// anime entries carry 'anime:ID' (older
/// 'bangumi:ID'), manga entries carry the manga
/// storageKey 'source:id'. Anime ratings are
/// LocalRatings (1..10); manga ratings are stars
/// (0..5 in 0.5 steps) rescaled x2 onto the same
/// 10-point scale. Diary/film/novel entries have no
/// rating store to join against and count as
/// unmatched — never guessed by title.
///
/// The correlation unit is the work, not the entry:
/// a work watched for 24 episodes must not outweigh
/// 24 works watched once, so each work contributes
/// its mean mood once. Entry-level means are reported
/// alongside, labelled as such.

/// Minimum paired works before a Pearson r is shown;
/// below this the page states the sample is too small
/// instead of dressing noise up as a finding.
const int kMoodRatingMinWorks = 5;

enum MoodRatingStrength { insufficient, noVariance, weak, moderate, strong }

class MoodRatingAnalysis {
  const MoodRatingAnalysis({
    required this.totalMoodEntries,
    required this.pairedEntries,
    required this.pairedWorks,
    required this.ratedWorks,
    required this.pearson,
    required this.strength,
    required this.highCount,
    required this.highMeanMood,
    required this.lowCount,
    required this.lowMeanMood,
    required this.positiveMeanRating,
    required this.positiveEntries,
    required this.negativeMeanRating,
    required this.negativeEntries,
  });

  final int totalMoodEntries;

  /// Mood entries whose work has a user rating.
  final int pairedEntries;

  /// Distinct works with both mood and rating.
  final int pairedWorks;

  /// Works with a user rating (anime + manga stores).
  final int ratedWorks;

  /// Pearson r over per-work (mean mood, rating);
  /// null when [strength] is insufficient/noVariance.
  final double? pearson;
  final MoodRatingStrength strength;

  /// Works rated >= 8 vs <= 5 (10-point scale) and
  /// their mean mood (-2..2); null mean = empty group.
  final int highCount;
  final double? highMeanMood;
  final int lowCount;
  final double? lowMeanMood;

  /// Entry-level: mean rating of works behind
  /// positive (score > 0) vs negative (score < 0)
  /// mood entries; null mean = no such entries.
  final double? positiveMeanRating;
  final int positiveEntries;
  final double? negativeMeanRating;
  final int negativeEntries;

  int get unmatchedEntries => totalMoodEntries - pairedEntries;
}

/// Rating (10-point scale) for a mood [workKey], or
/// null when that zone has no rating / no store.
double? moodWorkRating(
  String workKey, {
  required Map<int, int> animeRatings,
  required Map<String, double> mangaStars,
}) {
  if (workKey.startsWith('anime:') || workKey.startsWith('bangumi:')) {
    final id = int.tryParse(workKey.substring(workKey.indexOf(':') + 1));
    final rate = id == null ? null : animeRatings[id];
    return (rate != null && rate >= 1 && rate <= 10) ? rate.toDouble() : null;
  }
  final stars = mangaStars[workKey];
  return (stars != null && stars > 0 && stars <= 5) ? stars * 2 : null;
}

MoodRatingAnalysis analyzeMoodRating(
  List<MoodEntry> entries, {
  required Map<int, int> animeRatings,
  required Map<String, double> mangaStars,
}) {
  // Per-work mood sums, keyed by the normalised work
  // key so 'anime:1' and 'bangumi:1' are one work.
  final moodSum = <String, int>{};
  final moodCount = <String, int>{};
  final ratingOf = <String, double>{};
  var pairedEntries = 0;
  var posRatingSum = 0.0, negRatingSum = 0.0;
  var posEntries = 0, negEntries = 0;
  for (final e in entries) {
    final rating = moodWorkRating(
      e.workKey,
      animeRatings: animeRatings,
      mangaStars: mangaStars,
    );
    if (rating == null) continue;
    pairedEntries++;
    final key = e.workKey.startsWith('bangumi:')
        ? 'anime:${e.workKey.substring(8)}'
        : e.workKey;
    moodSum[key] = (moodSum[key] ?? 0) + e.score;
    moodCount[key] = (moodCount[key] ?? 0) + 1;
    ratingOf[key] = rating;
    if (e.score > 0) {
      posRatingSum += rating;
      posEntries++;
    } else if (e.score < 0) {
      negRatingSum += rating;
      negEntries++;
    }
  }

  final works = moodSum.keys.toList();
  double meanMood(String k) => moodSum[k]! / moodCount[k]!;

  double? groupMean(bool Function(double rating) test, List<String> out) {
    out.addAll(works.where((k) => test(ratingOf[k]!)));
    if (out.isEmpty) return null;
    return out.fold<double>(0, (a, k) => a + meanMood(k)) / out.length;
  }

  final high = <String>[], low = <String>[];
  final highMean = groupMean((r) => r >= 8, high);
  final lowMean = groupMean((r) => r <= 5, low);

  double? pearson;
  var strength = MoodRatingStrength.insufficient;
  if (works.length >= kMoodRatingMinWorks) {
    final xs = [for (final k in works) meanMood(k)];
    final ys = [for (final k in works) ratingOf[k]!];
    final mx = xs.fold<double>(0, (a, b) => a + b) / xs.length;
    final my = ys.fold<double>(0, (a, b) => a + b) / ys.length;
    var cov = 0.0, vx = 0.0, vy = 0.0;
    for (var i = 0; i < xs.length; i++) {
      cov += (xs[i] - mx) * (ys[i] - my);
      vx += (xs[i] - mx) * (xs[i] - mx);
      vy += (ys[i] - my) * (ys[i] - my);
    }
    if (vx <= 0 || vy <= 0) {
      strength = MoodRatingStrength.noVariance;
    } else {
      pearson = (cov / math.sqrt(vx * vy)).clamp(-1.0, 1.0);
      final a = pearson.abs();
      strength = a >= 0.6
          ? MoodRatingStrength.strong
          : a >= 0.3
          ? MoodRatingStrength.moderate
          : MoodRatingStrength.weak;
    }
  }

  return MoodRatingAnalysis(
    totalMoodEntries: entries.length,
    pairedEntries: pairedEntries,
    pairedWorks: works.length,
    ratedWorks:
        animeRatings.values.where((r) => r >= 1 && r <= 10).length +
        mangaStars.values.where((s) => s > 0 && s <= 5).length,
    pearson: pearson,
    strength: strength,
    highCount: high.length,
    highMeanMood: highMean,
    lowCount: low.length,
    lowMeanMood: lowMean,
    positiveMeanRating: posEntries == 0 ? null : posRatingSum / posEntries,
    positiveEntries: posEntries,
    negativeMeanRating: negEntries == 0 ? null : negRatingSum / negEntries,
    negativeEntries: negEntries,
  );
}
