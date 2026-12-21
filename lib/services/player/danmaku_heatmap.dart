/// Batch 273 (#7): danmaku density heatmap buckets for
/// the player's progress bar — how many danmaku fall
/// into each slice of the episode, normalized so the
/// busiest slice is 1.0.
///
/// [bySecond] is the danmaku controller's bucket map
/// (second → entries). Pure and total-duration driven
/// so it can be unit-tested without a player.
List<double> danmakuHeatmapBuckets(
  Map<int, List<Object?>> bySecond, {
  required int totalSeconds,
  int buckets = 60,
}) {
  if (totalSeconds <= 0 || buckets <= 0 || bySecond.isEmpty) {
    return const [];
  }
  final counts = List<int>.filled(buckets, 0);
  bySecond.forEach((second, entries) {
    if (second < 0) return;
    final index = (second * buckets / totalSeconds).floor();
    counts[index.clamp(0, buckets - 1)] += entries.length;
  });
  var max = 0;
  for (final c in counts) {
    if (c > max) max = c;
  }
  if (max == 0) return const [];
  return [for (final c in counts) c / max];
}

/// Batch 312 (#20): high-energy peaks in the density
/// buckets — local maxima at or above [threshold] of
/// the busiest bucket, strongest first, capped so the
/// strip stays readable. Returns bucket indices.
List<int> danmakuHeatmapPeaks(
  List<double> buckets, {
  double threshold = 0.7,
  int maxPeaks = 5,
}) {
  if (buckets.length < 3) return const [];
  final peaks = <int>[];
  for (var i = 0; i < buckets.length; i++) {
    final value = buckets[i];
    if (value < threshold) continue;
    final left = i == 0 ? 0.0 : buckets[i - 1];
    final right = i == buckets.length - 1 ? 0.0 : buckets[i + 1];
    if (value >= left && value >= right && (value > left || value > right)) {
      peaks.add(i);
    }
  }
  peaks.sort((a, b) => buckets[b].compareTo(buckets[a]));
  return peaks.take(maxPeaks).toList()..sort();
}

/// Fraction (0..1) of a bucket's center, for markers
/// and tap-to-jump snapping.
double danmakuBucketFraction(int bucket, int bucketCount) =>
    bucketCount <= 0 ? 0 : (bucket + 0.5) / bucketCount;
