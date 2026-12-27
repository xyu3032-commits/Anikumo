/// B351 (#11): mid-playback stall detection + road failover
/// ordering. Pure logic, no Flutter imports: the video page
/// feeds one sample every couple of seconds and acts on the
/// verdict. Resolve-time road walking already existed
/// (autoSwitchRoad); this covers a road that resolved fine
/// and then froze mid-episode.
library;

/// One playback observation from the player page.
class PlaybackSample {
  const PlaybackSample({
    required this.position,
    required this.playing,
    required this.buffering,
    required this.loading,
    required this.completed,
    required this.now,
  });

  final Duration position;

  /// The user wants playback running (not paused by hand).
  final bool playing;
  final bool buffering;

  /// Episode resolve/init still in flight — never a stall.
  final bool loading;
  final bool completed;
  final DateTime now;
}

/// Stateful stall detector: fires once when the playhead has
/// not advanced for [stallThreshold] while playback should
/// be running, then stays quiet until [reset] (the page
/// resets it after a failover attempt or episode change).
class PlaybackStallDetector {
  PlaybackStallDetector({this.stallThreshold = const Duration(seconds: 12)});

  final Duration stallThreshold;

  Duration? _lastPosition;
  DateTime? _lastAdvanceAt;
  bool _fired = false;

  void reset() {
    _lastPosition = null;
    _lastAdvanceAt = null;
    _fired = false;
  }

  /// Returns true exactly once per stall episode.
  bool observe(PlaybackSample sample) {
    if (_fired) return false;
    // Paused by hand, still resolving, or finished: the
    // frozen playhead is expected, not a stall. Restart
    // the clock so resuming gets a full threshold.
    if (!sample.playing || sample.loading || sample.completed) {
      _lastPosition = sample.position;
      _lastAdvanceAt = sample.now;
      return false;
    }
    final last = _lastPosition;
    if (last == null || sample.position > last) {
      _lastPosition = sample.position;
      _lastAdvanceAt = sample.now;
      return false;
    }
    // Playhead moved backwards (seek) — also a fresh start.
    if (sample.position < last - const Duration(seconds: 2)) {
      _lastPosition = sample.position;
      _lastAdvanceAt = sample.now;
      return false;
    }
    final since = _lastAdvanceAt;
    if (since == null) {
      _lastAdvanceAt = sample.now;
      return false;
    }
    if (sample.now.difference(since) >= stallThreshold) {
      _fired = true;
      return true;
    }
    return false;
  }
}

/// Road order for a mid-playback failover: every road except
/// the stalled one, starting from the next road and wrapping
/// around. Empty when there is no backup road.
List<int> failoverRoadOrder({
  required int totalRoads,
  required int stalledRoad,
}) {
  if (totalRoads <= 1) return const [];
  return [
    for (var step = 1; step < totalRoads; step++)
      (stalledRoad + step) % totalRoads,
  ];
}

/// Whether a failover may start now: feature on, online
/// playback, a backup road exists, and the per-episode
/// attempt budget is not exhausted (a source whose every
/// road stalls must not loop forever).
bool shouldFailover({
  required bool enabled,
  required bool offline,
  required int totalRoads,
  required int attemptsThisEpisode,
  int maxAttempts = 3,
}) =>
    enabled && !offline && totalRoads > 1 && attemptsThisEpisode < maxAttempts;
