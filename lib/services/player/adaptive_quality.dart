/// B356 (#29): adaptive playback quality. Pure decision
/// logic: the player feeds one sample per second and acts
/// on the verdict by switching the video track (mpv keeps
/// the playhead, so a downgrade never restarts playback).
/// Only real renditions the line exposes are ever picked —
/// a single-rendition line simply never switches, which
/// the settings copy states plainly.
library;

/// One rendition tier, best-first ordering is the
/// caller's (video_quality.dart already sorts that way).
class QualityTier {
  const QualityTier({required this.id, this.height, this.bitrate});

  final String id;
  final int? height;
  final int? bitrate;

  @override
  bool operator ==(Object other) =>
      other is QualityTier &&
      other.id == id &&
      other.height == height &&
      other.bitrate == bitrate;

  @override
  int get hashCode => Object.hash(id, height, bitrate);
}

/// Tiers allowed under [maxHeight] (0 = no cap). Unknown
/// heights stay allowed (bitrate-only tiers); when the
/// cap would remove everything, the lowest tier survives
/// so playback always has something to pick.
List<QualityTier> tiersUnderCap(List<QualityTier> tiers, int maxHeight) {
  if (maxHeight <= 0 || tiers.isEmpty) return tiers;
  final allowed = [
    for (final tier in tiers)
      if (tier.height == null || tier.height! <= maxHeight) tier,
  ];
  return allowed.isEmpty ? [tiers.last] : allowed;
}

/// Index of the tier to start on: the best allowed tier
/// at or under the cap, never above it.
int initialTierIndex(List<QualityTier> tiers, int maxHeight) {
  if (tiers.isEmpty) return -1;
  final allowed = tiersUnderCap(tiers, maxHeight);
  return tiers.indexOf(allowed.first);
}

/// One per-second observation from the player page.
class AdaptiveSample {
  const AdaptiveSample({
    required this.playing,
    required this.buffering,
    required this.bufferAhead,
    required this.now,
  });

  /// The user wants playback running (not paused by hand).
  final bool playing;
  final bool buffering;

  /// Buffered media ahead of the playhead.
  final Duration bufferAhead;
  final DateTime now;
}

enum AdaptiveAction { hold, stepDown, stepUp }

/// Stateful controller with hysteresis: a downgrade needs
/// sustained buffering (or a starving buffer), an upgrade
/// needs a long stable stretch with a healthy buffer, and
/// switches are rate-limited by a cooldown so the picture
/// never ping-pongs between tiers.
class AdaptiveQualityController {
  AdaptiveQualityController({
    this.downAfter = const Duration(seconds: 4),
    this.upAfter = const Duration(seconds: 60),
    this.cooldown = const Duration(seconds: 30),
    this.lowBuffer = const Duration(seconds: 2),
    this.healthyBuffer = const Duration(seconds: 15),
  });

  final Duration downAfter;
  final Duration upAfter;
  final Duration cooldown;
  final Duration lowBuffer;
  final Duration healthyBuffer;

  DateTime? _strugglingSince;
  DateTime? _stableSince;
  DateTime? _lastSwitchAt;

  void reset() {
    _strugglingSince = null;
    _stableSince = null;
    _lastSwitchAt = null;
  }

  /// [tierIndex] is the current index into a best-first
  /// tier list of length [tierCount]. Returns the action
  /// to apply now; the caller moves one step and reports
  /// the new index on the next sample.
  AdaptiveAction observe(
    AdaptiveSample sample, {
    required int tierIndex,
    required int tierCount,
  }) {
    if (tierCount <= 1 || tierIndex < 0) return AdaptiveAction.hold;
    if (!sample.playing) {
      _strugglingSince = null;
      _stableSince = null;
      return AdaptiveAction.hold;
    }
    final struggling = sample.buffering || sample.bufferAhead < lowBuffer;
    if (struggling) {
      _stableSince = null;
      _strugglingSince ??= sample.now;
    } else {
      _strugglingSince = null;
      if (sample.bufferAhead >= healthyBuffer) {
        _stableSince ??= sample.now;
      } else {
        _stableSince = null;
      }
    }
    final cooled =
        _lastSwitchAt == null ||
        sample.now.difference(_lastSwitchAt!) >= cooldown;
    if (!cooled) return AdaptiveAction.hold;
    final strugglingFor = _strugglingSince == null
        ? null
        : sample.now.difference(_strugglingSince!);
    if (strugglingFor != null &&
        strugglingFor >= downAfter &&
        tierIndex < tierCount - 1) {
      _lastSwitchAt = sample.now;
      _strugglingSince = null;
      return AdaptiveAction.stepDown;
    }
    final stableFor = _stableSince == null
        ? null
        : sample.now.difference(_stableSince!);
    if (stableFor != null && stableFor >= upAfter && tierIndex > 0) {
      _lastSwitchAt = sample.now;
      _stableSince = null;
      return AdaptiveAction.stepUp;
    }
    return AdaptiveAction.hold;
  }
}
