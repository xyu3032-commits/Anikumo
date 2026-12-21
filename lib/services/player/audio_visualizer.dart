import 'dart:math' as math;

/// B328 (#18): audio visualization — honest level-driven
/// animation. The player exposes no FFT/spectrum data, so
/// bars/wave are driven by playback volume level (0-100)
/// plus a deterministic phase variation; the UI labels it
/// 电平可视化（非频谱）and never claims a real spectrum.

enum AudioVisualizerStyle { bars, wave }

AudioVisualizerStyle audioVisualizerStyleFromInt(int value) =>
    value == 1 ? AudioVisualizerStyle.wave : AudioVisualizerStyle.bars;

/// Normalizes player volume (0-100, -1 = unknown) to a
/// 0..1 level; paused or muted means silence. Pure.
double audioLevelFromVolume({
  required double volume,
  required bool playing,
}) {
  if (!playing || volume.isNaN) return 0;
  return (volume / 100).clamp(0.0, 1.0);
}

/// Exponential smoothing toward [target] so bars do not
/// jump frame to frame. [dtMs] is elapsed milliseconds.
/// Pure.
double smoothAudioLevel(double current, double target, int dtMs) {
  if (dtMs <= 0) return current.clamp(0.0, 1.0);
  final alpha = 1 - math.exp(-dtMs / 120.0);
  return (current + (target - current) * alpha).clamp(0.0, 1.0);
}

/// Bar heights (0..1) for [count] bars at smoothed [level]
/// and animation [phase] (radians-ish, grows with time).
/// Deterministic per bar; silent level yields a flat floor.
/// Pure.
List<double> visualizerBarHeights({
  required double level,
  required double phase,
  int count = 24,
}) {
  if (count <= 0) return const [];
  final clamped = level.clamp(0.0, 1.0);
  return [
    for (var i = 0; i < count; i++)
      (0.04 +
              clamped *
                  (0.55 +
                      0.45 *
                          math.sin(phase * 2.1 + i * 0.85).abs() *
                          (0.6 + 0.4 * math.sin(i * 1.7).abs())))
          .clamp(0.0, 1.0),
  ];
}

/// Waveform sample offsets (-1..1) across [count] points.
/// Pure.
List<double> visualizerWavePoints({
  required double level,
  required double phase,
  int count = 48,
}) {
  if (count <= 0) return const [];
  final clamped = level.clamp(0.0, 1.0);
  return [
    for (var i = 0; i < count; i++)
      (clamped *
              (0.7 * math.sin(phase * 3 + i * 0.45) +
                  0.3 * math.sin(phase * 5.3 + i * 1.1)))
          .clamp(-1.0, 1.0),
  ];
}

/// Refresh throttle: at most one repaint per [intervalMs]
/// (default ~15fps) so the overlay never janks playback.
class VisualizerThrottle {
  VisualizerThrottle({this.intervalMs = 66});

  final int intervalMs;
  int? _lastEmitMs;

  bool shouldEmit(int nowMs) {
    final last = _lastEmitMs;
    if (last != null && nowMs - last < intervalMs) return false;
    _lastEmitMs = nowMs;
    return true;
  }

  void reset() => _lastEmitMs = null;
}
