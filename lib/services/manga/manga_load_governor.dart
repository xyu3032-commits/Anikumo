import 'dart:async';

/// B402: load governance — adaptive concurrency (AIMD),
/// per-source circuit breaker, prioritized image queue,
/// memory-pressure degradation, batch-diagnostics cap,
/// and large-list virtualization windows. Pure logic so
/// heavy chapters / many sources stay smooth.

/// AIMD concurrency: successes with healthy latency grow
/// the limit by 1/window, failures/timeouts halve it.
/// Bounds keep a bad source from starving or flooding.
class MangaAdaptiveConcurrency {
  MangaAdaptiveConcurrency({int initial = 4, this.min = 1, this.max = 12})
      : _limit = initial.clamp(min, max).toDouble();
  final int min;
  final int max;
  double _limit;
  int get limit => _limit.floor().clamp(min, max);

  void onSuccess({required int elapsedMs}) {
    // Slow success = congestion signal: hold, don't grow.
    if (elapsedMs > 4000) return;
    _limit = (_limit + 1 / _limit).clamp(min.toDouble(), max.toDouble());
  }

  void onFailure() {
    _limit = (_limit / 2).clamp(min.toDouble(), max.toDouble());
  }
}

/// Per-source circuit breaker: [threshold] consecutive
/// failures open it for [cooldown]; after cooldown one
/// half-open probe decides. Stops hammering a dead source
/// across explore/search/diagnostics at once.
class MangaCircuitBreaker {
  MangaCircuitBreaker({
    this.threshold = 5,
    this.cooldown = const Duration(seconds: 60),
  });
  final int threshold;
  final Duration cooldown;
  final Map<String, ({int fails, DateTime? openedAt})> _state = {};

  bool allow(String sourceId, {DateTime? now}) {
    final s = _state[sourceId];
    if (s == null || s.openedAt == null) return true;
    return (now ?? DateTime.now()).difference(s.openedAt!) >= cooldown;
  }

  bool isOpen(String sourceId, {DateTime? now}) => !allow(sourceId, now: now);

  void onSuccess(String sourceId) => _state.remove(sourceId);

  void onFailure(String sourceId, {DateTime? now}) {
    final s = _state[sourceId];
    final fails = (s?.fails ?? 0) + 1;
    _state[sourceId] = (
      fails: fails,
      openedAt: fails >= threshold ? (now ?? DateTime.now()) : s?.openedAt,
    );
  }

  int consecutiveFailures(String sourceId) => _state[sourceId]?.fails ?? 0;
}

/// Image-load priorities: visible page first, then
/// prefetch, covers, downloads last. Aging: a queued task
/// gains one level per [aging] wait so downloads cannot
/// starve forever under continuous reading.
enum MangaImagePriority { visible, prefetch, cover, download }

class MangaPriorityGate {
  MangaPriorityGate({this.maxConcurrent = 6, this.aging = const Duration(seconds: 10)});
  int maxConcurrent;
  final Duration aging;
  int _running = 0;
  final List<({MangaImagePriority priority, DateTime at, Completer<void> waiter})>
      _queue = [];
  int get running => _running;
  int get waiting => _queue.length;

  int _effective(({MangaImagePriority priority, DateTime at, Completer<void> waiter}) e) {
    final waited = DateTime.now().difference(e.at);
    final boost = aging.inMilliseconds == 0
        ? 0
        : waited.inMilliseconds ~/ aging.inMilliseconds;
    return (e.priority.index - boost).clamp(0, 3);
  }

  static final Object _zoneKey = Object();

  Future<T> run<T>(
    Future<T> Function() task, {
    MangaImagePriority priority = MangaImagePriority.prefetch,
  }) async {
    // B405: reentrancy — a gated task that itself loads
    // through this gate (strip warm-up -> page-store file
    // service) must not queue behind itself. Eight nested
    // warm-ups held every slot waiting for inner slots
    // that could never free: permanent black reader.
    if (Zone.current[_zoneKey] == this) return task();
    if (_running >= maxConcurrent) {
      final waiter = Completer<void>();
      _queue.add((priority: priority, at: DateTime.now(), waiter: waiter));
      await waiter.future;
    } else {
      _running++;
    }
    try {
      return await runZoned(task, zoneValues: {_zoneKey: this});
    } finally {
      if (_queue.isNotEmpty) {
        var best = 0;
        for (var i = 1; i < _queue.length; i++) {
          if (_effective(_queue[i]) < _effective(_queue[best])) best = i;
        }
        _queue.removeAt(best).waiter.complete();
      } else {
        _running--;
      }
    }
  }
}

/// Memory-pressure degradation plan: level 0 normal,
/// 1 tight, 2 critical. Scales decode cap, prefetch
/// window, image concurrency, and cache budget together.
({int decodeCap, int prefetchWindow, int imageConcurrency, double cacheScale})
    mangaMemoryDegradePlan({
  required int level,
  int baseDecodeCap = 1440,
  int basePrefetch = 4,
  int baseConcurrency = 6,
}) {
  return switch (level) {
    <= 0 => (
        decodeCap: baseDecodeCap,
        prefetchWindow: basePrefetch,
        imageConcurrency: baseConcurrency,
        cacheScale: 1.0,
      ),
    1 => (
        decodeCap: (baseDecodeCap * 0.7).round(),
        prefetchWindow: (basePrefetch / 2).ceil(),
        imageConcurrency: (baseConcurrency / 2).ceil(),
        cacheScale: 0.6,
      ),
    _ => (
        decodeCap: (baseDecodeCap * 0.45).round(),
        prefetchWindow: 1,
        imageConcurrency: 2,
        cacheScale: 0.3,
      ),
  };
}

/// Pressure level from resident size vs a soft budget.
int mangaMemoryPressureLevel({
  required int residentBytes,
  required int budgetBytes,
}) {
  if (budgetBytes <= 0) return 0;
  final ratio = residentBytes / budgetBytes;
  if (ratio >= 0.95) return 2;
  if (ratio >= 0.75) return 1;
  return 0;
}

/// Batch diagnostics parallelism: never more than 3
/// sources at once, fewer when many sources / slow net.
int mangaDiagnosticsParallelism({
  required int sourceCount,
  bool slowNetwork = false,
}) {
  if (sourceCount <= 1) return 1;
  if (slowNetwork) return 2;
  return sourceCount >= 6 ? 3 : 2;
}

/// Virtualization window for a huge chapter/list:
/// [start, end) indices to build = visible ± overscan,
/// clamped; the rest render as spacers.
({int start, int end}) mangaVirtualWindow({
  required int total,
  required int firstVisible,
  required int visibleCount,
  int overscan = 8,
}) {
  if (total <= 0) return (start: 0, end: 0);
  final start = (firstVisible - overscan).clamp(0, total);
  final end = (firstVisible + visibleCount + overscan).clamp(start, total);
  return (start: start, end: end);
}

/// Chunked processing plan: split [total] items into
/// batches that yield to the UI between frames.
List<({int start, int end})> mangaChunkPlan(int total, {int chunk = 200}) {
  if (total <= 0 || chunk <= 0) return const [];
  return [
    for (var s = 0; s < total; s += chunk)
      (start: s, end: (s + chunk).clamp(0, total)),
  ];
}
