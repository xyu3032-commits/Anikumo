import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B365 (#66): predict the score the user would give an
/// unwatched title, from their own local ratings only.
/// Local model, no network: community score shifted by
/// the user's personal bias (their mean minus the
/// community mean of what they rated), plus a shrunk
/// per-tag affinity. Every input is reported back so
/// the UI can show the basis; with too few ratings the
/// model refuses instead of guessing.

class RatedSample {
  const RatedSample({
    required this.tags,
    required this.communityScore,
    required this.userScore,
  });
  final List<String> tags;
  final double communityScore;
  final int userScore;
}

class RatingPrediction {
  const RatingPrediction({
    required this.score,
    required this.sampleCount,
    required this.bias,
    required this.tagAdjustment,
    required this.matchedTags,
    required this.confidence,
  });

  /// Predicted user score, 1-10 with one decimal.
  final double score;
  final int sampleCount;

  /// User mean minus community mean over rated titles.
  final double bias;
  final double tagAdjustment;

  /// Candidate tags that had rated history, best first.
  final List<String> matchedTags;

  /// 0-1, from sample size and tag overlap.
  final double confidence;
}

const int ratingPredictionMinSamples = 5;

/// Pure model. Returns null when fewer than
/// [ratingPredictionMinSamples] rated samples exist.
RatingPrediction? predictUserRating({
  required List<RatedSample> rated,
  required List<String> candidateTags,
  required double candidateCommunityScore,
}) {
  final samples = [
    for (final s in rated)
      if (s.userScore >= 1 && s.userScore <= 10) s,
  ];
  if (samples.length < ratingPredictionMinSamples) return null;
  final userMean =
      samples.fold(0, (a, s) => a + s.userScore) / samples.length;
  final withCommunity = [
    for (final s in samples)
      if (s.communityScore > 0) s,
  ];
  final bias = withCommunity.isEmpty
      ? 0.0
      : userMean -
            withCommunity.fold(0.0, (a, s) => a + s.communityScore) /
                withCommunity.length;

  // Per-tag affinity: mean deviation from the user's own
  // mean, shrunk toward 0 for tags seen rarely.
  final tagSum = <String, double>{};
  final tagCount = <String, int>{};
  for (final s in samples) {
    for (final tag in s.tags.take(5)) {
      final name = tag.trim();
      if (name.isEmpty) continue;
      tagSum[name] = (tagSum[name] ?? 0) + (s.userScore - userMean);
      tagCount[name] = (tagCount[name] ?? 0) + 1;
    }
  }
  final matched = <(String, double)>[];
  for (final tag in candidateTags.take(5)) {
    final name = tag.trim();
    final count = tagCount[name] ?? 0;
    if (count == 0) continue;
    final affinity = (tagSum[name]! / count) * (count / (count + 2));
    matched.add((name, affinity));
  }
  matched.sort((a, b) => b.$2.abs().compareTo(a.$2.abs()));
  final tagAdjustment = matched.isEmpty
      ? 0.0
      : (matched.fold(0.0, (a, m) => a + m.$2) / matched.length)
            .clamp(-1.5, 1.5)
            .toDouble();

  final base = candidateCommunityScore > 0
      ? candidateCommunityScore + bias * 0.7
      : userMean;
  final score = ((base + tagAdjustment).clamp(1, 10) * 10).round() / 10;
  final confidence =
      ((samples.length / 30).clamp(0, 0.7) +
              (matched.isEmpty ? 0 : 0.3))
          .clamp(0, 1)
          .toDouble();
  return RatingPrediction(
    score: score,
    sampleCount: samples.length,
    bias: bias,
    tagAdjustment: tagAdjustment,
    matchedTags: [for (final m in matched) m.$1],
    confidence: confidence,
  );
}

class PredictedTitle {
  const PredictedTitle({
    required this.bangumiId,
    required this.title,
    required this.image,
    required this.communityScore,
    required this.prediction,
  });
  final int bangumiId;
  final String title;
  final String image;
  final double communityScore;
  final RatingPrediction prediction;
}

/// Rated samples from local ratings joined with the
/// collection (tags/community score live on the item).
List<RatedSample> ratedSamplesFromLocal() {
  final ratings = LocalRatings.all();
  return [
    for (final item in GStorage.collectibles.values)
      if ((ratings[item.bangumiItem.id] ?? 0) > 0)
        RatedSample(
          tags: [for (final t in item.bangumiItem.tags) t.name],
          communityScore: item.bangumiItem.ratingScore,
          userScore: ratings[item.bangumiItem.id]!,
        ),
  ];
}

/// Predictions for 想看 (type 2) titles the user has not
/// rated yet, best predicted first. Empty when the
/// model has too little data.
List<PredictedTitle> predictForWantToWatch() {
  final rated = ratedSamplesFromLocal();
  if (rated.length < ratingPredictionMinSamples) return const [];
  final ratings = LocalRatings.all();
  final out = <PredictedTitle>[];
  for (final item in GStorage.collectibles.values) {
    if (item.type != 2 || (ratings[item.bangumiItem.id] ?? 0) > 0) {
      continue;
    }
    final prediction = predictUserRating(
      rated: rated,
      candidateTags: [for (final t in item.bangumiItem.tags) t.name],
      candidateCommunityScore: item.bangumiItem.ratingScore,
    );
    if (prediction == null) continue;
    out.add(
      PredictedTitle(
        bangumiId: item.bangumiItem.id,
        title: item.bangumiItem.nameCn.isNotEmpty
            ? item.bangumiItem.nameCn
            : item.bangumiItem.name,
        image: item.bangumiItem.images['large']?.toString() ?? '',
        communityScore: item.bangumiItem.ratingScore,
        prediction: prediction,
      ),
    );
  }
  out.sort((a, b) => b.prediction.score.compareTo(a.prediction.score));
  return out;
}
