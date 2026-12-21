import 'dart:convert';

/// B338 (#39): unified source speed ranking.
///
/// Rule sources are probed through the B321 health check
/// (`RuleSourceHealthService.probeAll`) and film sources
/// through the existing film speed probe
/// (`probeAllFilmSourceSpeeds`); this file only holds the
/// shared ranking model: response time, success rate over
/// recorded attempts, slow/failed marking and the result
/// cache codec. Marking is display-only — nothing here
/// deletes or disables a source.
enum SourceSpeedKind { rule, film }

/// At or above this response time a source is marked slow.
const int kSourceSlowThresholdMs = 3000;

class SourceSpeedEntry {
  const SourceSpeedEntry({
    required this.kind,
    required this.id,
    required this.name,
    this.ms,
    this.attempts = 0,
    this.successes = 0,
    this.atMs = 0,
  });

  final SourceSpeedKind kind;

  /// Rule name for rule sources, entry id for film sources.
  final String id;
  final String name;

  /// Latest successful response time; null when the latest
  /// probe failed or the source was never measured.
  final int? ms;
  final int attempts;
  final int successes;

  /// When the latest probe finished (epoch ms, 0 = never).
  final int atMs;

  bool get measured => attempts > 0;
  bool get failed => measured && ms == null;
  bool get slow => ms != null && ms! >= kSourceSlowThresholdMs;

  /// Share of successful probes, null when never measured.
  double? get successRate => attempts == 0 ? null : successes / attempts;

  String get cacheKey => '${kind.name}:$id';

  SourceSpeedEntry copyWith({
    String? name,
    int? ms,
    bool clearMs = false,
    int? attempts,
    int? successes,
    int? atMs,
  }) {
    return SourceSpeedEntry(
      kind: kind,
      id: id,
      name: name ?? this.name,
      ms: clearMs ? null : (ms ?? this.ms),
      attempts: attempts ?? this.attempts,
      successes: successes ?? this.successes,
      atMs: atMs ?? this.atMs,
    );
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': id,
    'name': name,
    'ms': ms,
    'attempts': attempts,
    'successes': successes,
    'at': atMs,
  };

  /// Tolerant decode: malformed rows return null.
  static SourceSpeedEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = switch (raw['kind']) {
      'rule' => SourceSpeedKind.rule,
      'film' => SourceSpeedKind.film,
      _ => null,
    };
    final id = raw['id'];
    if (kind == null || id is! String || id.isEmpty) return null;
    int asInt(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
    final attempts = asInt(raw['attempts']).clamp(0, 100000);
    final successes = asInt(raw['successes']).clamp(0, attempts);
    final rawMs = raw['ms'];
    return SourceSpeedEntry(
      kind: kind,
      id: id,
      name: raw['name'] is String && (raw['name'] as String).isNotEmpty
          ? raw['name'] as String
          : id,
      ms: rawMs is num && rawMs >= 0 ? rawMs.toInt() : null,
      attempts: attempts,
      successes: successes,
      atMs: asInt(raw['at']),
    );
  }
}

/// Folds one probe outcome into [entry] (or a fresh entry
/// built from [kind]/[id]/[name] when null). Pure.
SourceSpeedEntry mergeProbeOutcome(
  SourceSpeedEntry? entry, {
  required SourceSpeedKind kind,
  required String id,
  required String name,
  required bool ok,
  required int? ms,
  required int atMs,
}) {
  final base = entry ?? SourceSpeedEntry(kind: kind, id: id, name: name);
  return base.copyWith(
    name: name,
    ms: ok ? ms : null,
    clearMs: !ok,
    attempts: base.attempts + 1,
    successes: base.successes + (ok ? 1 : 0),
    atMs: atMs,
  );
}

/// Ranking order: measured successes fastest first, then
/// never-measured, then failures last. Ties break by
/// success rate (higher first), then name. Pure, stable
/// enough for display; input is not mutated.
List<SourceSpeedEntry> rankSourceSpeeds(List<SourceSpeedEntry> entries) {
  int group(SourceSpeedEntry e) => e.ms != null ? 0 : (e.measured ? 2 : 1);
  final sorted = [...entries];
  sorted.sort((a, b) {
    final ga = group(a), gb = group(b);
    if (ga != gb) return ga.compareTo(gb);
    if (ga == 0 && a.ms != b.ms) return a.ms!.compareTo(b.ms!);
    final ra = a.successRate ?? -1, rb = b.successRate ?? -1;
    if (ra != rb) return rb.compareTo(ra);
    return a.name.compareTo(b.name);
  });
  return sorted;
}

/// Cache codec: JSON list of entries. Bad rows are dropped
/// on decode; duplicate cache keys keep the newer probe.
String encodeSourceSpeedCache(List<SourceSpeedEntry> entries) =>
    jsonEncode([for (final e in entries) e.toJson()]);

List<SourceSpeedEntry> decodeSourceSpeedCache(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final byKey = <String, SourceSpeedEntry>{};
    for (final row in decoded) {
      final entry = SourceSpeedEntry.fromJson(row);
      if (entry == null) continue;
      final old = byKey[entry.cacheKey];
      if (old == null || entry.atMs >= old.atMs) {
        byKey[entry.cacheKey] = entry;
      }
    }
    return byKey.values.toList(growable: false);
  } catch (_) {
    return const [];
  }
}

/// Chinese label key (for S.t) of a source kind. Pure.
String sourceSpeedKindLabelKey(SourceSpeedKind kind) => switch (kind) {
  SourceSpeedKind.rule => '规则源',
  SourceSpeedKind.film => '影视源',
};

/// Chinese status label key (for S.t). Pure.
String sourceSpeedStatusLabelKey(SourceSpeedEntry entry) {
  if (!entry.measured) return '未测速';
  if (entry.failed) return '失效';
  if (entry.slow) return '较慢';
  return '正常';
}
