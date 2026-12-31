import 'dart:async';
import 'dart:convert';

/// B401 engine extras: request log, request coalescing,
/// concurrency limiting, decode-size / prefetch-window /
/// cache-budget planning, and source export/import with
/// secrets stripped. Pure logic, unit-tested; the log is
/// in-memory only (never persisted, never leaves device).

class MangaRequestLogEntry {
  const MangaRequestLogEntry({
    required this.method,
    required this.url,
    required this.status,
    required this.elapsedMs,
    this.sourceId = '',
    this.error = '',
  });
  final String method;
  final String url;
  final int? status;
  final int elapsedMs;
  final String sourceId;
  final String error;
  bool get ok => status != null && status! >= 200 && status! < 400;
}

const _secretParams = {
  'token', 'key', 'apikey', 'api_key', 'cookie', 'session',
  'password', 'secret', 'auth', 'sign', 'signature',
};

/// Mask credential-looking query values before logging.
String sanitizeLogUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.queryParameters.isEmpty) return url;
  final params = {
    for (final e in uri.queryParameters.entries)
      e.key: _secretParams.contains(e.key.toLowerCase())
          ? '***'
          : e.value,
  };
  return uri.replace(queryParameters: params).toString();
}

class MangaRequestLog {
  MangaRequestLog._();
  static const cap = 200;
  static final List<MangaRequestLogEntry> _entries = [];
  static List<MangaRequestLogEntry> get entries =>
      List.unmodifiable(_entries.reversed);

  static void record(MangaRequestLogEntry entry) {
    _entries.add(MangaRequestLogEntry(
      method: entry.method,
      url: sanitizeLogUrl(entry.url),
      status: entry.status,
      elapsedMs: entry.elapsedMs,
      sourceId: entry.sourceId,
      error: entry.error,
    ));
    while (_entries.length > cap) {
      _entries.removeAt(0);
    }
  }

  static void clear() => _entries.clear();

  static ({int total, int errors, double errorRate, int avgMs, int p95Ms})
      summary() {
    if (_entries.isEmpty) {
      return (total: 0, errors: 0, errorRate: 0, avgMs: 0, p95Ms: 0);
    }
    final times = [for (final e in _entries) e.elapsedMs]..sort();
    final errors = _entries.where((e) => !e.ok).length;
    return (
      total: _entries.length,
      errors: errors,
      errorRate: errors / _entries.length,
      avgMs: times.fold(0, (a, b) => a + b) ~/ times.length,
      p95Ms: times[((times.length - 1) * 0.95).round()],
    );
  }
}

/// In-flight request coalescing: identical concurrent
/// requests share one future; a short TTL memo serves
/// repeats. Failures are never memoized.
class MangaRequestCoalescer {
  MangaRequestCoalescer({this.ttl = const Duration(seconds: 20)});
  final Duration ttl;
  final Map<String, Future<dynamic>> _inFlight = {};
  final Map<String, ({DateTime at, dynamic value})> _memo = {};
  int get inFlightCount => _inFlight.length;

  Future<T> run<T>(String key, Future<T> Function() task,
      {bool Function(T value)? shouldMemo}) {
    final hit = _memo[key];
    if (hit != null && DateTime.now().difference(hit.at) < ttl) {
      return Future.value(hit.value as T);
    }
    final existing = _inFlight[key];
    if (existing != null) return existing as Future<T>;
    final future = task().then((value) {
      if (shouldMemo?.call(value) ?? true) {
        _memo[key] = (at: DateTime.now(), value: value);
      }
      return value;
    }).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  void invalidate([String? key]) {
    if (key == null) {
      _memo.clear();
    } else {
      _memo.remove(key);
    }
  }
}

/// Bounded concurrency for batch work (category loads,
/// probes, downloads): at most [max] tasks at once.
class MangaConcurrencyLimiter {
  MangaConcurrencyLimiter(this.max);
  final int max;
  int _running = 0;
  final List<Completer<void>> _waiters = [];
  int get running => _running;

  Future<T> run<T>(Future<T> Function() task) async {
    if (_running >= max) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _running++;
    try {
      return await task();
    } finally {
      _running--;
      if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
    }
  }

  Future<List<T>> mapAll<T>(
    List<Future<T> Function()> tasks,
  ) =>
      Future.wait([for (final t in tasks) run(t)]);
}

/// Decode width for a cover/page shown at [displayWidth]
/// logical px: physical size, capped, never upscale.
int mangaDecodeWidth({
  required double displayWidth,
  required double devicePixelRatio,
  int cap = 1440,
}) {
  final physical = (displayWidth * devicePixelRatio).ceil();
  if (physical <= 0) return cap;
  return physical > cap ? cap : physical;
}

/// B407: decode width capped so a very tall page's
/// bitmap height stays bounded. Width-only capping let
/// an 800x20000 strip page decode to ~1200x30000
/// (~144MB) — OOM / black on mid-range phones. When the
/// aspect (height/width) is known, shrink width so
/// width*aspect <= [maxBitmapHeight].
int mangaDecodeWidthForAspect({
  required int decodeWidth,
  double? aspect,
  int maxBitmapHeight = 8192,
}) {
  if (aspect == null || !aspect.isFinite || aspect <= 0) {
    return decodeWidth;
  }
  final byHeight = (maxBitmapHeight / aspect).floor();
  if (byHeight >= decodeWidth) return decodeWidth;
  return byHeight < 160 ? 160 : byHeight;
}

/// Prefetch window (pages ahead) from scroll velocity:
/// still reading keeps a small window, fast flinging
/// widens it, capped for memory.
int mangaPrefetchWindow({required double velocityPxPerSec}) {
  final v = velocityPxPerSec.abs();
  if (v < 200) return 2;
  if (v < 800) return 4;
  if (v < 2000) return 6;
  return 8;
}

/// LRU eviction plan for the offline/image cache: given
/// entries (key, bytes, lastUsedMs) and a byte budget,
/// return keys to evict, oldest first, until under budget.
List<String> mangaCacheEvictionPlan(
  List<({String key, int bytes, int lastUsedMs})> entries, {
  required int budgetBytes,
}) {
  var total = entries.fold(0, (sum, e) => sum + e.bytes);
  if (total <= budgetBytes) return const [];
  final sorted = List.of(entries)
    ..sort((a, b) => a.lastUsedMs.compareTo(b.lastUsedMs));
  final evict = <String>[];
  for (final entry in sorted) {
    if (total <= budgetBytes) break;
    evict.add(entry.key);
    total -= entry.bytes;
  }
  return evict;
}

String formatMangaBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

// ---- Source export / import (secrets stripped) ----

const _secretHeaderNames = {
  'cookie', 'authorization', 'x-api-key', 'api-key', 'token',
};

Map<String, dynamic> _stripSourceSecrets(Map<String, dynamic> source) {
  final out = <String, dynamic>{};
  for (final e in source.entries) {
    final key = e.key.toLowerCase();
    // B402: a source entry's own 'key' field is its id,
    // not a credential — keep it or import loses identity.
    if (key != 'key' &&
        (_secretParams.contains(key) || key.contains('password'))) {
      continue;
    }
    if (e.value is Map && key.contains('header')) {
      out[e.key] = {
        for (final h in (e.value as Map).entries)
          if (!_secretHeaderNames.contains('${h.key}'.toLowerCase()))
            '${h.key}': h.value,
      };
    } else {
      out[e.key] = e.value;
    }
  }
  return out;
}

/// Export installed-source definitions as JSON with
/// cookies/tokens/passwords removed.
String exportMangaSourcesJson(List<Map<String, dynamic>> sources) =>
    const JsonEncoder.withIndent('  ').convert({
      'app': 'anikumo',
      'kind': 'manga-sources',
      'version': 1,
      'sources': [for (final s in sources) _stripSourceSecrets(s)],
    });

/// Parse an export back: validates shape, dedupes by
/// id/url, reports how many entries were skipped.
({List<Map<String, dynamic>> sources, int skipped}) importMangaSourcesJson(
  String raw,
) {
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return (sources: const [], skipped: 0);
  }
  final list = decoded is Map
      ? decoded['sources']
      : decoded is List
          ? decoded
          : null;
  if (list is! List) return (sources: const [], skipped: 0);
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  var skipped = 0;
  for (final entry in list) {
    if (entry is! Map) {
      skipped++;
      continue;
    }
    final map = entry.cast<String, dynamic>();
    final identity =
        '${map['id'] ?? map['key'] ?? ''}|${map['url'] ?? map['baseUrl'] ?? map['origin'] ?? ''}';
    if (identity == '|' || !seen.add(identity)) {
      skipped++;
      continue;
    }
    out.add(_stripSourceSecrets(map));
  }
  return (sources: out, skipped: skipped);
}
