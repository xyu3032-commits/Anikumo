/// Batch 332 (#27): smart playback speed.
///
/// Rule-based, no audio analysis available on-device:
/// the only density signals the player already has are
/// danmaku timestamps (loaded per episode) and, when a
/// subtitle track is parsed, subtitle characters. The
/// mapping is deliberately conservative:
///
/// - dense dialogue (many subtitle chars, or a steady
///   danmaku stream with little subtitle) -> slow down
///   so lines are not rushed past;
/// - danmaku burst with sparse dialogue (action /
///   climax moments draw comment floods) -> speed up;
/// - near-silent stretch (almost no danmaku, no
///   subtitle) -> speed up by the user-set quiet rate
///   (B368 #5: no-dialogue stretches fast-forward,
///   dialogue restores the base speed);
/// - no signal at all -> keep the base speed, stated
///   as the degradation path.
///
/// Manual speed always wins: once the user sets a speed
/// by hand, [SmartSpeedGate] pauses smart adjustments
/// until it is resumed (episode switch or re-enable).
library;

enum SmartSpeedIntensity { gentle, standard, strong }

enum SmartSpeedReason { dialogue, climax, quiet, neutral, noData, manualPaused }

class SmartSpeedDecision {
  const SmartSpeedDecision(this.speed, this.reason);

  final double speed;
  final SmartSpeedReason reason;
}

/// Factor applied to the base speed per reason/intensity.
/// [quietRate] is the B368 no-dialogue multiplier
/// (1.0 = never speed up), clamped to 1..3.
double smartSpeedFactor(
  SmartSpeedReason reason,
  SmartSpeedIntensity intensity, {
  double quietRate = 1.5,
}) {
  final step = switch (intensity) {
    SmartSpeedIntensity.gentle => 0.1,
    SmartSpeedIntensity.standard => 0.2,
    SmartSpeedIntensity.strong => 0.35,
  };
  return switch (reason) {
    SmartSpeedReason.dialogue => 1 - step,
    SmartSpeedReason.quiet => quietRate.clamp(1.0, 3.0).toDouble(),
    SmartSpeedReason.climax => 1 + step,
    _ => 1.0,
  };
}

/// Decides the speed for the current window.
///
/// [danmakuPerMinute] / [subtitleCharsPerMinute] are
/// densities around the playhead; null means the signal
/// is unavailable (no danmaku loaded / no subtitle
/// track), which is different from a measured zero.
SmartSpeedDecision decideSmartSpeed({
  required double baseSpeed,
  required SmartSpeedIntensity intensity,
  double? danmakuPerMinute,
  double? subtitleCharsPerMinute,
  double quietRate = 1.5,
}) {
  if (danmakuPerMinute == null && subtitleCharsPerMinute == null) {
    return SmartSpeedDecision(baseSpeed, SmartSpeedReason.noData);
  }
  final danmaku = danmakuPerMinute ?? 0;
  final subtitle = subtitleCharsPerMinute ?? 0;
  final reason = _classify(
    danmaku,
    subtitle,
    hasSubtitle: subtitleCharsPerMinute != null,
  );
  final speed =
      (baseSpeed *
              smartSpeedFactor(reason, intensity, quietRate: quietRate))
      .clamp(0.5, 3.0)
      .toDouble();
  // Round to 0.05 steps so the rate does not jitter.
  final rounded = (speed * 20).round() / 20;
  return SmartSpeedDecision(rounded, reason);
}

SmartSpeedReason _classify(
  double danmakuPerMinute,
  double subtitleCharsPerMinute, {
  required bool hasSubtitle,
}) {
  // Dense dialogue: subtitles carry the scene.
  if (hasSubtitle && subtitleCharsPerMinute >= 220) {
    return SmartSpeedReason.dialogue;
  }
  // Comment flood + sparse dialogue: action / climax.
  if (danmakuPerMinute >= 60 && subtitleCharsPerMinute < 120) {
    return SmartSpeedReason.climax;
  }
  // Steady comments without subtitle data read as a
  // dialogue-heavy stretch for most shows.
  if (!hasSubtitle && danmakuPerMinute >= 25) {
    return SmartSpeedReason.dialogue;
  }
  if (danmakuPerMinute < 3 && subtitleCharsPerMinute < 30) {
    return SmartSpeedReason.quiet;
  }
  return SmartSpeedReason.neutral;
}

/// Danmaku density (per minute) in a ±[windowSeconds]
/// window around [positionSeconds], from the per-second
/// buckets the player already keeps. Null when nothing
/// is loaded at all (no signal, not a measured zero).
double? danmakuDensityPerMinute(
  Map<int, List<Object?>> bucketsBySecond,
  double positionSeconds, {
  int windowSeconds = 30,
}) {
  if (bucketsBySecond.isEmpty) return null;
  final center = positionSeconds.round();
  var count = 0;
  for (var s = center - windowSeconds; s <= center + windowSeconds; s++) {
    count += bucketsBySecond[s]?.length ?? 0;
  }
  return count * 60 / (windowSeconds * 2);
}

/// B350 (#5): subtitle density (chars per minute) in a
/// ±[windowSeconds] window around [positionSeconds], from
/// parsed external-subtitle cues. Null when no cues are
/// loaded (embedded tracks are not parsed — degradation
/// stated in settings); a measured empty window is 0.
double? subtitleDensityPerMinute(
  List<({double startSeconds, double endSeconds, int chars})>? cues,
  double positionSeconds, {
  int windowSeconds = 30,
}) {
  if (cues == null || cues.isEmpty) return null;
  final from = positionSeconds - windowSeconds;
  final to = positionSeconds + windowSeconds;
  var chars = 0;
  for (final cue in cues) {
    if (cue.endSeconds < from) continue;
    if (cue.startSeconds > to) break;
    chars += cue.chars;
  }
  return chars * 60 / (windowSeconds * 2);
}

/// Manual-override gate: a hand-set speed pauses smart
/// adjustments; [resume] (episode switch / re-enable)
/// hands control back.
class SmartSpeedGate {
  bool _manualPaused = false;
  double? _lastApplied;

  bool get manualPaused => _manualPaused;
  double? get lastApplied => _lastApplied;

  void noteManualSpeed() => _manualPaused = true;

  void resume() {
    _manualPaused = false;
    _lastApplied = null;
  }

  /// Returns the speed to apply, or null when nothing
  /// should change (paused, or same as last applied).
  double? apply(SmartSpeedDecision decision) {
    if (_manualPaused) return null;
    if (_lastApplied != null &&
        (decision.speed - _lastApplied!).abs() < 0.001) {
      return null;
    }
    _lastApplied = decision.speed;
    return decision.speed;
  }
}

SmartSpeedIntensity smartSpeedIntensityFromName(String? name) =>
    SmartSpeedIntensity.values.firstWhere(
      (value) => value.name == name,
      orElse: () => SmartSpeedIntensity.standard,
    );
