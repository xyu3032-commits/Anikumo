import 'dart:convert';

/// B413 gap items 1-10 (engine). Pure logic; hosts wire persistence/UI.

/// 1 Source sandbox: per-source domain whitelist.
class SourceSandboxPolicy {
  SourceSandboxPolicy(this.allowedHosts);
  final Set<String> allowedHosts;
  bool allows(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    final host = uri.host.toLowerCase();
    return allowedHosts.any((a) {
      final h = a.toLowerCase().replaceFirst(RegExp(r'^\*\.'), '');
      return host == h || host.endsWith('.$h');
    });
  }

  static Set<String> derive(Iterable<String> urls) => urls
      .map((u) => Uri.tryParse(u)?.host.toLowerCase() ?? '')
      .where((h) => h.isNotEmpty)
      .toSet();
}

/// 2 Source update detection.
int compareVersions(String a, String b) {
  List<int> p(String v) => v
      .replaceAll(RegExp(r'[^0-9.]'), '')
      .split('.')
      .map((e) => int.tryParse(e) ?? 0)
      .toList();
  final x = p(a), y = p(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

bool sourceHasUpdate(String installed, String latest) =>
    compareVersions(latest, installed) > 0;

/// 3 Engine plugin registry (third-party engines register capabilities).
class EnginePlugin {
  const EnginePlugin(this.id, this.name, this.capabilities);
  final String id, name;
  final Set<String> capabilities;
}

class EnginePluginRegistry {
  final _plugins = <String, EnginePlugin>{};
  void register(EnginePlugin p) => _plugins[p.id] = p;
  void unregister(String id) => _plugins.remove(id);
  List<EnginePlugin> withCapability(String c) =>
      _plugins.values.where((p) => p.capabilities.contains(c)).toList();
  List<EnginePlugin> get all => _plugins.values.toList();
}

/// 4 Request recording / replay (secrets redacted).
class RecordedRequest {
  const RecordedRequest(this.method, this.url, this.headers, this.atMs);
  final String method, url;
  final Map<String, String> headers;
  final int atMs;
  Map<String, dynamic> toJson() => {
        'method': method,
        'url': url,
        'headers': headers.map((k, v) => MapEntry(
            k,
            RegExp(r'cookie|authorization|token|key', caseSensitive: false)
                    .hasMatch(k)
                ? '***'
                : v)),
        'atMs': atMs,
      };
}

class RequestRecorder {
  RequestRecorder({this.capacity = 200});
  final int capacity;
  final _items = <RecordedRequest>[];
  void record(RecordedRequest r) {
    _items.add(r);
    while (_items.length > capacity) {
      _items.removeAt(0);
    }
  }

  List<RecordedRequest> get items => List.unmodifiable(_items);
  String exportJson() => jsonEncode(_items.map((e) => e.toJson()).toList());
}

/// 5 Compatibility score 0-100 with fix hints.
({int score, List<String> hints}) compatScore({
  required int okSteps,
  required int totalSteps,
  required int avgMs,
  required bool hasHeaders,
}) {
  if (totalSteps == 0) return (score: 0, hints: ['no-data']);
  var s = (okSteps / totalSteps * 70).round();
  s += avgMs < 1000 ? 20 : avgMs < 3000 ? 12 : 4;
  s += hasHeaders ? 10 : 0;
  final hints = <String>[
    if (okSteps < totalSteps) 'fix-failing-steps',
    if (avgMs >= 3000) 'slow-source',
    if (!hasHeaders) 'add-headers',
  ];
  return (score: s.clamp(0, 100), hints: hints);
}

/// 6 Multi-engine merge dedupe by normalized title.
String normalizeTitle(String t) =>
    t.toLowerCase().replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');

List<Map<String, dynamic>> mergeEngineResults(
    List<List<Map<String, dynamic>>> groups) {
  final seen = <String, Map<String, dynamic>>{};
  for (final g in groups) {
    for (final item in g) {
      final key = normalizeTitle('${item['title'] ?? ''}');
      if (key.isEmpty) continue;
      final prev = seen[key];
      if (prev == null) {
        seen[key] = {...item, 'sources': [item['source']]};
      } else {
        (prev['sources'] as List).add(item['source']);
      }
    }
  }
  return seen.values.toList();
}

/// 7 Offline snapshot with TTL.
class OfflineSnapshot {
  const OfflineSnapshot(this.key, this.payload, this.savedAtMs, this.ttlMs);
  final String key, payload;
  final int savedAtMs, ttlMs;
  bool freshAt(int nowMs) => nowMs - savedAtMs <= ttlMs;
  String encode() => jsonEncode(
      {'k': key, 'p': payload, 't': savedAtMs, 'ttl': ttlMs});
  static OfflineSnapshot? decode(String s) {
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      return OfflineSnapshot(
          m['k'] as String, m['p'] as String, m['t'] as int, m['ttl'] as int);
    } catch (_) {
      return null;
    }
  }
}

/// 8 Image descramble: tile reorder plan (scramble plugins supply grid).
List<({int src, int dst})> descramblePlan(int cols, int rows,
    {List<int>? permutation}) {
  final n = cols * rows;
  final perm = permutation ?? List.generate(n, (i) => n - 1 - i);
  return [for (var i = 0; i < n; i++) (src: perm[i], dst: i)];
}

/// 9 Smart pre-download scheduling.
List<int> preDownloadPlan({
  required int currentChapter,
  required int totalChapters,
  required bool wifi,
  required int batteryPct,
  int maxCount = 5,
}) {
  if (batteryPct < 20 && !wifi) return const [];
  final count = wifi ? maxCount : (maxCount / 2).ceil();
  return [
    for (var i = 1; i <= count && currentChapter + i < totalChapters; i++)
      currentChapter + i
  ];
}

/// 10 Health patrol backoff.
Duration healthPatrolDelay(int consecutiveFailures) {
  final minutes = [30, 60, 180, 360, 720][consecutiveFailures.clamp(0, 4)];
  return Duration(minutes: minutes);
}

bool healthPatrolDue(int lastCheckMs, int nowMs, int failures) =>
    nowMs - lastCheckMs >= healthPatrolDelay(failures).inMilliseconds;
