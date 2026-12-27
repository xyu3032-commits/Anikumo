// Batch 352 (#16): danmaku highlight moments — the
// densest stretches of the loaded danmaku, as jump
// targets. Pure computation over the controller's
// per-second buckets (second → entries); sample
// messages come from the caller so this stays free of
// danmaku model types.
//
// Method: sliding window density (default 15s), peaks
// picked greedily strongest-first with a minimum gap,
// then presented in time order. A peak must also clear
// a floor relative to the episode's average density,
// so a uniformly quiet episode yields no fake
// highlights.

class DanmakuHighlight {
  const DanmakuHighlight({
    required this.second,
    required this.count,
    required this.strength,
  });

  /// Window start second (source-timeline).
  final int second;

  /// Danmaku inside the window.
  final int count;

  /// 0..1 relative to the strongest window.
  final double strength;
}

List<DanmakuHighlight> danmakuHighlights(
  Map<int, List<Object?>> bySecond, {
  required int totalSeconds,
  int windowSeconds = 15,
  int maxHighlights = 8,
  int minGapSeconds = 45,
  double minRelativeToAverage = 2.0,
}) {
  if (totalSeconds <= 0 || bySecond.isEmpty || windowSeconds <= 0) {
    return const [];
  }
  final counts = List<int>.filled(totalSeconds + 1, 0);
  var total = 0;
  bySecond.forEach((second, entries) {
    if (second < 0 || second > totalSeconds) return;
    counts[second] += entries.length;
    total += entries.length;
  });
  if (total == 0) return const [];

  // Prefix sums → O(1) window density.
  final prefix = List<int>.filled(totalSeconds + 2, 0);
  for (var i = 0; i <= totalSeconds; i++) {
    prefix[i + 1] = prefix[i] + counts[i];
  }
  int windowCount(int start) {
    final end = (start + windowSeconds).clamp(0, totalSeconds + 1);
    return prefix[end] - prefix[start.clamp(0, totalSeconds + 1)];
  }

  final averageWindow = total * windowSeconds / (totalSeconds + 1);
  final floor = averageWindow * minRelativeToAverage;

  final candidates = <(int, int)>[]; // (second, count)
  for (var s = 0; s <= totalSeconds; s += 5) {
    final c = windowCount(s);
    if (c >= floor && c > 0) candidates.add((s, c));
  }
  if (candidates.isEmpty) return const [];
  candidates.sort((a, b) => b.$2.compareTo(a.$2));
  final strongest = candidates.first.$2;

  final picked = <DanmakuHighlight>[];
  for (final (second, count) in candidates) {
    if (picked.length >= maxHighlights) break;
    final tooClose = picked.any(
      (h) => (h.second - second).abs() < minGapSeconds,
    );
    if (tooClose) continue;
    picked.add(
      DanmakuHighlight(
        second: second,
        count: count,
        strength: strongest == 0 ? 0 : count / strongest,
      ),
    );
  }
  picked.sort((a, b) => a.second.compareTo(b.second));
  return picked;
}

/// `12:34` / `1:02:03` clock label for a second offset.
String highlightClockLabel(int second) {
  final s = second.clamp(0, 1 << 31);
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}
