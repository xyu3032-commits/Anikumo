// B380 (#1/#2/#4): pure helpers for frame stepping,
// activity-strip segment selection and sleep fade.
// The player exposes no true frame index or audio
// waveform, so stepping seeks by 1/fps (fps chosen by
// the user) and the strip is an activity approximation
// — the UI labels both degradations honestly.

const List<int> frameStepFpsOptions = [12, 24, 30, 60];

int normalizeFrameStepFps(int fps) =>
    frameStepFpsOptions.contains(fps) ? fps : 24;

/// Target position after stepping [frames] frames
/// (negative = backwards) at [fps], clamped to
/// [0, total] (total zero/unknown only clamps below).
Duration frameStepTarget({
  required Duration position,
  required Duration total,
  required int fps,
  int frames = 1,
}) {
  final stepMs = 1000 / normalizeFrameStepFps(fps);
  var ms = position.inMilliseconds + stepMs * frames;
  if (ms < 0) ms = 0;
  if (total > Duration.zero && ms > total.inMilliseconds) {
    ms = total.inMilliseconds.toDouble();
  }
  return Duration(milliseconds: ms.round());
}

/// Normalized activity buckets (0..1) from per-second
/// event counts (danmaku entries). Empty when no data.
List<double> activityBuckets(
  Map<int, int> countBySecond, {
  required int totalSeconds,
  int buckets = 72,
}) {
  if (totalSeconds <= 0 || buckets <= 0 || countBySecond.isEmpty) {
    return const [];
  }
  final counts = List<int>.filled(buckets, 0);
  countBySecond.forEach((second, count) {
    if (second < 0 || count <= 0) return;
    final index = (second * buckets / totalSeconds).floor();
    counts[index.clamp(0, buckets - 1)] += count;
  });
  var max = 0;
  for (final c in counts) {
    if (c > max) max = c;
  }
  if (max == 0) return const [];
  return [for (final c in counts) c / max];
}

/// A dragged strip selection as (start, end) durations,
/// ordered and clamped; null when shorter than
/// [minSeconds] (a stray tap, not a segment).
({Duration start, Duration end})? stripSelection({
  required double fractionA,
  required double fractionB,
  required Duration total,
  double minSeconds = 1,
}) {
  if (total <= Duration.zero) return null;
  final lo = fractionA.clamp(0.0, 1.0);
  final hi = fractionB.clamp(0.0, 1.0);
  final startF = lo < hi ? lo : hi;
  final endF = lo < hi ? hi : lo;
  final start = Duration(
    milliseconds: (total.inMilliseconds * startF).round(),
  );
  final end = Duration(milliseconds: (total.inMilliseconds * endF).round());
  if ((end - start).inMilliseconds < minSeconds * 1000) return null;
  return (start: start, end: end);
}

/// Sleep fade volume: full [original] until the last
/// [fadeSeconds], then linear down to 0 at expiry.
/// Pure; remaining/fade in seconds.
double sleepFadeVolume({
  required double original,
  required int remainingSeconds,
  required int fadeSeconds,
}) {
  if (fadeSeconds <= 0 || remainingSeconds >= fadeSeconds) {
    return original.clamp(0.0, 100.0);
  }
  if (remainingSeconds <= 0) return 0;
  return (original * remainingSeconds / fadeSeconds).clamp(0.0, 100.0);
}
