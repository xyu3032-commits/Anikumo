// Batch 352 (#14): download scheduling rules — pure
// decisions shared by the download gate, the queue and
// the watched-cleanup hook. Nothing here starts or
// deletes anything; callers act on the verdicts.
//
// Rules, in order: Wi-Fi-only (metered network blocks),
// then the optional night window (only start inside
// it). Already-running downloads are never interrupted
// — like the B282 gate, this is consulted at start
// points only, queued work simply waits.

enum DownloadBlockReason { none, meteredNetwork, outsideNightWindow }

class DownloadScheduleDecision {
  const DownloadScheduleDecision(this.reason);
  final DownloadBlockReason reason;
  bool get allowed => reason == DownloadBlockReason.none;
}

/// A nightly start window in local hours, e.g. 23 → 7
/// wraps past midnight. start == end means "all day".
class NightWindow {
  const NightWindow({required this.startHour, required this.endHour});

  final int startHour;
  final int endHour;

  static int _clampHour(int h) => h.clamp(0, 23);

  bool containsHour(int hour) {
    final start = _clampHour(startHour);
    final end = _clampHour(endHour);
    final h = _clampHour(hour);
    if (start == end) return true;
    if (start < end) return h >= start && h < end;
    return h >= start || h < end;
  }

  bool contains(DateTime time) => containsHour(time.hour);
}

abstract final class DownloadScheduler {
  static DownloadScheduleDecision decide({
    required bool wifiOnly,
    required bool metered,
    required bool nightOnly,
    required NightWindow window,
    required DateTime now,
  }) {
    if (wifiOnly && metered) {
      return const DownloadScheduleDecision(DownloadBlockReason.meteredNetwork);
    }
    if (nightOnly && !window.contains(now)) {
      return const DownloadScheduleDecision(
        DownloadBlockReason.outsideNightWindow,
      );
    }
    return const DownloadScheduleDecision(DownloadBlockReason.none);
  }

  /// Stable priority ordering for a pending queue:
  /// higher [priorityOf] first, original order kept
  /// inside one priority (manual 0 ahead of prefetch -1,
  /// urgent 1 ahead of both). Returns a new list.
  static List<T> sortByPriority<T>(
    List<T> items,
    int Function(T item) priorityOf,
  ) {
    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
    indexed.sort((a, b) {
      final byPriority = priorityOf(b.$2).compareTo(priorityOf(a.$2));
      return byPriority != 0 ? byPriority : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  /// Whether a downloaded episode counts as watched for
  /// auto-cleanup: a later episode was started, or this
  /// episode's saved progress passed [watchedSeconds]
  /// (no duration is stored, so a long absolute progress
  /// is the honest signal available).
  static bool isWatched({
    required int episodeNumber,
    required int lastWatchEpisode,
    required int progressSeconds,
    int watchedSeconds = 1200,
  }) {
    if (lastWatchEpisode > episodeNumber) return true;
    return lastWatchEpisode == episodeNumber &&
        progressSeconds >= watchedSeconds;
  }

  /// Keys of completed downloads that auto-cleanup may
  /// remove: watched, and not protected. Prefetched
  /// entries are NOT protected here — the prefetch
  /// registry owns its own eviction (#15); callers pass
  /// manual downloads only, or accept both.
  static List<String> watchedCleanupKeys(
    Iterable<({String key, bool completed, bool watched, bool protected})>
    entries,
  ) {
    return [
      for (final e in entries)
        if (e.completed && e.watched && !e.protected) e.key,
    ];
  }
}
