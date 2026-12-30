import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/services/privacy/guest_temp_favorites.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B390 (#8): personal rating distribution vs the
/// community's, and the user's scoring bias.
///
/// Sample = titles that are still collected, rated by
/// the user on this device ([LocalRatings]) and carry a
/// community score (ratingScore > 0). Ratings for titles
/// no longer collected cannot be title/hidden-checked,
/// so they are counted as excluded, never guessed at.
///
/// Community distribution: BangumiItem.votesCount has
/// length 10 where index i is the vote count for score
/// i+1 (see parseBangumiVoteCount). Aggregation sums
/// those counts across the sample, so titles with more
/// votes weigh more. Legacy/placeholder items may carry
/// an empty or all-zero list; they still count toward
/// bias (via ratingScore) but not toward the community
/// distribution, which [RatingBiasReport] reports via
/// [RatingBiasReport.distributionTitles].
///
/// Bias = my score − community score. Positive means
/// the user scores more generously than the community.
/// Below [ratingBiasMinSample] titles no conclusion
/// (mean bias / rankings) should be presented.
const int ratingBiasMinSample = 5;

class RatingBiasEntry {
  const RatingBiasEntry({
    required this.collected,
    required this.myScore,
  });

  final CollectedBangumi collected;
  final int myScore;

  double get communityScore => collected.bangumiItem.ratingScore;
  double get bias => myScore - communityScore;
  String get title {
    final item = collected.bangumiItem;
    return item.nameCn.isNotEmpty ? item.nameCn : item.name;
  }
}

class RatingBiasReport {
  const RatingBiasReport({
    this.sampleCount = 0,
    this.excludedCount = 0,
    this.personalDistribution = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.communityDistribution = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.distributionTitles = 0,
    this.myAverage = 0,
    this.communityAverage = 0,
    this.meanBias = 0,
    this.overrated = const [],
    this.underrated = const [],
  });

  /// Titles in the sample (see file doc).
  final int sampleCount;

  /// Local ratings not in the sample (not collected,
  /// hidden, or no community score).
  final int excludedCount;

  /// Index i = number of sample titles I scored i+1.
  final List<int> personalDistribution;

  /// Index i = summed community votes for score i+1
  /// across sample titles with vote detail.
  final List<int> communityDistribution;

  /// Sample titles that contributed vote detail.
  final int distributionTitles;

  final double myAverage;
  final double communityAverage;

  /// Mean of (my − community) over the sample.
  final double meanBias;

  /// Largest positive bias first (I score higher).
  final List<RatingBiasEntry> overrated;

  /// Largest negative bias first (I score lower).
  final List<RatingBiasEntry> underrated;

  bool get enoughSample => sampleCount >= ratingBiasMinSample;
  int get communityVoteTotal =>
      communityDistribution.fold(0, (sum, n) => sum + n);
}

/// Pure computation over already-loaded data.
RatingBiasReport computeRatingBias({
  required List<CollectedBangumi> collectibles,
  required Map<int, int> ratings,
  bool Function(int bangumiId)? isHidden,
  int topN = 5,
}) {
  final byId = {for (final c in collectibles) c.bangumiItem.id: c};
  final entries = <RatingBiasEntry>[];
  var excluded = 0;
  for (final rating in ratings.entries) {
    final collected = byId[rating.key];
    if (collected == null ||
        rating.value < 1 ||
        rating.value > 10 ||
        collected.bangumiItem.ratingScore <= 0 ||
        (isHidden?.call(rating.key) ?? false)) {
      excluded++;
      continue;
    }
    entries.add(RatingBiasEntry(collected: collected, myScore: rating.value));
  }
  if (entries.isEmpty) {
    return RatingBiasReport(excludedCount: excluded);
  }

  final personal = List<int>.filled(10, 0);
  final community = List<int>.filled(10, 0);
  var distributionTitles = 0;
  var mySum = 0;
  var communitySum = 0.0;
  for (final entry in entries) {
    personal[entry.myScore - 1]++;
    mySum += entry.myScore;
    communitySum += entry.communityScore;
    final votes = entry.collected.bangumiItem.votesCount;
    if (votes.length >= 10 && votes.any((n) => n > 0)) {
      distributionTitles++;
      for (var i = 0; i < 10; i++) {
        if (votes[i] > 0) community[i] += votes[i];
      }
    }
  }

  final byBiasDesc = [...entries]..sort((a, b) => b.bias.compareTo(a.bias));
  final byBiasAsc = [...entries]..sort((a, b) => a.bias.compareTo(b.bias));
  final n = entries.length;
  return RatingBiasReport(
    sampleCount: n,
    excludedCount: excluded,
    personalDistribution: personal,
    communityDistribution: community,
    distributionTitles: distributionTitles,
    myAverage: mySum / n,
    communityAverage: communitySum / n,
    meanBias: (mySum - communitySum) / n,
    overrated: [
      for (final e in byBiasDesc)
        if (e.bias > 0) e,
    ].take(topN).toList(),
    underrated: [
      for (final e in byBiasAsc)
        if (e.bias < 0) e,
    ].take(topN).toList(),
  );
}

/// Reads local storage. Guest mode and locked
/// privacy-space works never surface.
RatingBiasReport loadRatingBias({int topN = 5}) {
  if (GuestTempFavorites.guestActive) return const RatingBiasReport();
  final hidden = PrivacySpace.hiddenChecker();
  return computeRatingBias(
    collectibles: GStorage.collectibles.values.toList(),
    ratings: LocalRatings.all(),
    isHidden: (id) => hidden('anime:$id'),
    topN: topN,
  );
}
