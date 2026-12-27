import 'dart:convert';

/// Batch 352 (#15): offline smart prefetch — while an
/// episode plays, the next one is downloaded in the
/// background so it is ready offline. Pure policy +
/// registry codec here; the player hook performs the
/// download through the normal download controller at
/// low queue priority (#14), so manual downloads always
/// go first.
///
/// Space discipline: prefetched episodes are registered
/// (recordKey + episode + when). When the registered
/// bytes pass the cap, the OLDEST prefetched episodes
/// are evicted first. Manual downloads are never in the
/// registry, so eviction can never touch them.

class PrefetchEntry {
  const PrefetchEntry({
    required this.recordKey,
    required this.bangumiId,
    required this.pluginName,
    required this.episodeNumber,
    required this.registeredAtMs,
  });

  final String recordKey;
  final int bangumiId;
  final String pluginName;
  final int episodeNumber;
  final int registeredAtMs;

  String get key => '$recordKey:$episodeNumber';

  Map<String, Object?> toJson() => {
    'r': recordKey,
    'b': bangumiId,
    'p': pluginName,
    'e': episodeNumber,
    't': registeredAtMs,
  };

  static PrefetchEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final recordKey = raw['r'];
    final bangumiId = raw['b'];
    final pluginName = raw['p'];
    final episode = raw['e'];
    final at = raw['t'];
    if (recordKey is! String || recordKey.isEmpty) return null;
    if (bangumiId is! int || pluginName is! String) return null;
    if (episode is! int || at is! int) return null;
    return PrefetchEntry(
      recordKey: recordKey,
      bangumiId: bangumiId,
      pluginName: pluginName,
      episodeNumber: episode,
      registeredAtMs: at,
    );
  }
}

abstract final class OfflinePrefetch {
  /// Tolerant decode: bad rows dropped, duplicates by
  /// key keep the newest registration.
  static List<PrefetchEntry> decodeRegistry(String raw) {
    if (raw.trim().isEmpty) return const [];
    Object? parsed;
    try {
      parsed = jsonDecode(raw);
    } catch (_) {
      return const [];
    }
    if (parsed is! List) return const [];
    final byKey = <String, PrefetchEntry>{};
    for (final row in parsed) {
      final entry = PrefetchEntry.fromJson(row);
      if (entry == null) continue;
      final old = byKey[entry.key];
      if (old == null || entry.registeredAtMs >= old.registeredAtMs) {
        byKey[entry.key] = entry;
      }
    }
    return byKey.values.toList()
      ..sort((a, b) => a.registeredAtMs.compareTo(b.registeredAtMs));
  }

  static String encodeRegistry(List<PrefetchEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);

  /// Whether a prefetch may start now. [alreadyHave]
  /// covers downloaded / downloading / registered.
  static bool shouldPrefetch({
    required bool enabled,
    required bool wifiOnly,
    required bool metered,
    required bool hasNext,
    required bool alreadyHave,
    required bool offlineMode,
  }) =>
      enabled &&
      hasNext &&
      !alreadyHave &&
      !offlineMode &&
      (!wifiOnly || !metered);

  /// B367 (#2): DownloadStatus values that mean a task is
  /// still working on the episode (pending 0 / resolving 1 /
  /// downloading 2 in download_module.dart). Kept as raw ints
  /// so this policy file stays dependency-free. A missing
  /// record (null) is stale registry residue, not active.
  static bool isActiveDownloadStatus(int? status) =>
      status == 0 || status == 1 || status == 2;

  /// B367 (#2): registry without one episode — a manual
  /// (re)download adopts the episode, so eviction must never
  /// touch it again.
  static List<PrefetchEntry> withoutEpisode(
    List<PrefetchEntry> entries, {
    required String recordKey,
    required int episodeNumber,
  }) => [
    for (final e in entries)
      if (e.recordKey != recordKey || e.episodeNumber != episodeNumber) e,
  ];

  /// Eviction plan: oldest prefetched entries to remove
  /// so registered bytes fit [capBytes]. [bytesOf]
  /// reports each entry's current size (0 when the file
  /// is gone — such entries are dropped from the
  /// registry first, they hold no space). Never returns
  /// entries outside [entries], so manual downloads are
  /// untouchable by construction.
  ///
  /// B367 (#2): [isEvictable] vetoes entries whose download
  /// is still active (or which turned manual); vetoed bytes
  /// still count toward the total, so other entries are
  /// evicted harder, but a vetoed entry itself is never
  /// planned for deletion mid-download.
  static List<PrefetchEntry> evictionPlan({
    required List<PrefetchEntry> entries,
    required int Function(PrefetchEntry entry) bytesOf,
    required int capBytes,
    String? keepKey,
    bool Function(PrefetchEntry entry)? isEvictable,
  }) {
    if (capBytes <= 0) return const [];
    final sorted = [...entries]
      ..sort((a, b) => a.registeredAtMs.compareTo(b.registeredAtMs));
    var total = 0;
    for (final e in sorted) {
      total += bytesOf(e).clamp(0, 1 << 62);
    }
    final plan = <PrefetchEntry>[];
    for (final e in sorted) {
      if (total <= capBytes) break;
      if (e.key == keepKey) continue;
      if (isEvictable != null && !isEvictable(e)) continue;
      plan.add(e);
      total -= bytesOf(e).clamp(0, 1 << 62);
    }
    return plan;
  }
}
