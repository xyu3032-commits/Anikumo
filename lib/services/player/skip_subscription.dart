import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/player/skip_library.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/user_url_guard.dart';

/// B386 (#35): OP/ED skip-mark subscription. The URL is
/// user-supplied only — the app ships no built-in source
/// and no market. The document format is the same JSON
/// [SkipLibrary.encodeExport] produces (a bare entry list
/// is also accepted). A failed refresh keeps every
/// existing mark; merging keeps the newer mark per work,
/// so a stale subscription can never overwrite a mark
/// the user made themselves afterwards.

/// B395 (#33): one work where subscription sources (or a
/// source vs the local mark) disagree. [kept] is what
/// the merge rule retained; [dropped] lists the losers
/// so the UI can show the conflict instead of hiding it.
class SkipMergeConflict {
  const SkipMergeConflict({
    required this.bangumiId,
    required this.title,
    required this.kept,
    required this.dropped,
  });
  final int bangumiId;
  final String title;
  final SkipLibraryEntry kept;
  final List<SkipLibraryEntry> dropped;
}

/// B395 (#33): outcome of merging every subscription.
class SkipMergeReport {
  const SkipMergeReport({
    required this.sourcesOk,
    required this.sourcesFailed,
    required this.marks,
    required this.conflicts,
  });
  final int sourcesOk;
  final int sourcesFailed;

  /// Marks carried by the merged incoming set.
  final int marks;
  final List<SkipMergeConflict> conflicts;
}

abstract final class SkipSubscription {
  /// Hard cap on the fetched document; a mark list is
  /// small, anything bigger is not one.
  static const int maxBytes = 2 * 1024 * 1024;

  /// Normalizes a user-typed subscription URL, or null
  /// when it is not a plain http(s) address. Credentials
  /// in the URL are refused so they never land in
  /// settings/logs.
  static String? normalizeUrl(String raw) =>
      // B396 (#10): shared guard — query credentials
      // (?token= / ?api_key= / …) are refused too, not
      // just user:pass@host.
      normalizeUserHttpUrl(raw);

  static String get url =>
      readSettingOrDefault(SettingsKeys.skipSubscriptionUrl);

  static int get lastSyncMs =>
      readSettingOrDefault(SettingsKeys.skipSubscriptionLastSyncMs);

  static Future<void> saveUrl(String raw) async {
    final normalized = normalizeUrl(raw);
    await GStorage.putSetting(
      SettingsKeys.skipSubscriptionUrl,
      normalized ?? '',
    );
  }

  /// Fetches and merges the subscription. Returns the
  /// number of marks the document carried, or -1 on any
  /// failure (existing marks untouched). [fetch] is
  /// injectable for tests.
  static Future<int> refresh({
    Future<String> Function(String url)? fetch,
    int? nowMs,
  }) async {
    final target = normalizeUrl(url);
    if (target == null) return -1;
    final String body;
    try {
      body = await (fetch ?? _fetch)(target);
    } catch (_) {
      return -1;
    }
    if (body.length > maxBytes) return -1;
    final incoming = SkipLibrary.decodeExport(body);
    if (incoming.isEmpty) return -1;
    final count = await SkipLibrary.importJson(body);
    if (count <= 0) return -1;
    await GStorage.putSetting(
      SettingsKeys.skipSubscriptionLastSyncMs,
      nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    return count;
  }

  /// B395 (#33): every subscription URL. The legacy
  /// single-URL key stays the first entry so older
  /// builds keep syncing it; extras live in the JSON key.
  static List<String> get urls {
    final out = <String>[];
    void add(String raw) {
      final normalized = normalizeUrl(raw);
      if (normalized != null && !out.contains(normalized)) {
        out.add(normalized);
      }
    }

    add(url);
    try {
      final decoded = jsonDecode(
        readSettingOrDefault(SettingsKeys.skipSubscriptionUrlsJson),
      );
      if (decoded is List) {
        for (final e in decoded) {
          add(e.toString());
        }
      }
    } catch (_) {}
    return out;
  }

  /// Saves [rawUrls] (invalid/duplicate lines dropped,
  /// at most 8 kept). Returns how many were kept.
  static Future<int> saveUrls(List<String> rawUrls) async {
    final kept = <String>[];
    for (final raw in rawUrls) {
      final normalized = normalizeUrl(raw);
      if (normalized != null && !kept.contains(normalized)) {
        kept.add(normalized);
      }
      if (kept.length >= 8) break;
    }
    await GStorage.putSetting(
      SettingsKeys.skipSubscriptionUrl,
      kept.isEmpty ? '' : kept.first,
    );
    await GStorage.putSetting(
      SettingsKeys.skipSubscriptionUrlsJson,
      jsonEncode(kept.skip(1).toList()),
    );
    return kept.length;
  }

  /// Pure multi-source merge analysis: newest mark wins
  /// per work (ties keep the earlier source, then the
  /// local mark); every disagreement is reported.
  static ({List<SkipLibraryEntry> merged, List<SkipMergeConflict> conflicts})
  analyzeMerge(
    List<List<SkipLibraryEntry>> sources,
    List<SkipLibraryEntry> existing,
  ) {
    final byId = <int, List<SkipLibraryEntry>>{};
    for (final source in sources) {
      for (final e in source) {
        byId.putIfAbsent(e.bangumiId, () => []).add(e);
      }
    }
    final local = {for (final e in existing) e.bangumiId: e};
    final merged = <SkipLibraryEntry>[];
    final conflicts = <SkipMergeConflict>[];
    for (final entry in byId.entries) {
      final candidates = entry.value;
      var winner = candidates.first;
      for (final c in candidates.skip(1)) {
        if (c.updatedAtMs > winner.updatedAtMs) winner = c;
      }
      final mine = local[entry.key];
      final keptLocal = mine != null && mine.updatedAtMs >= winner.updatedAtMs;
      final kept = keptLocal ? mine : winner;
      merged.add(winner);
      bool differs(SkipLibraryEntry e) =>
          e.opSeconds != kept.opSeconds || e.edSeconds != kept.edSeconds;
      final dropped = [
        for (final c in candidates)
          if (!identical(c, kept) && differs(c)) c,
        if (mine != null && !keptLocal && differs(mine)) mine,
      ];
      if (dropped.isNotEmpty) {
        conflicts.add(
          SkipMergeConflict(
            bangumiId: entry.key,
            title: kept.title.isNotEmpty ? kept.title : (dropped.first.title),
            kept: kept,
            dropped: dropped,
          ),
        );
      }
    }
    conflicts.sort((a, b) => a.bangumiId.compareTo(b.bangumiId));
    return (merged: merged, conflicts: conflicts);
  }

  /// Fetches every subscription, merges once, reports
  /// conflicts. A failed source never blocks the rest;
  /// all-failed keeps existing marks untouched.
  static Future<SkipMergeReport> refreshAll({
    Future<String> Function(String url)? fetch,
    int? nowMs,
  }) async {
    final targets = urls;
    final sources = <List<SkipLibraryEntry>>[];
    var failed = 0;
    for (final target in targets) {
      try {
        final body = await (fetch ?? _fetch)(target);
        if (body.length > maxBytes) {
          failed++;
          continue;
        }
        final incoming = SkipLibrary.decodeExport(body);
        if (incoming.isEmpty) {
          failed++;
          continue;
        }
        sources.add(incoming);
      } catch (_) {
        failed++;
      }
    }
    if (sources.isEmpty) {
      return SkipMergeReport(
        sourcesOk: 0,
        sourcesFailed: failed,
        marks: 0,
        conflicts: const [],
      );
    }
    final analysis = analyzeMerge(sources, SkipLibrary.entries());
    final count = await SkipLibrary.importJson(
      SkipLibrary.encodeExport(analysis.merged),
    );
    if (count <= 0) {
      return SkipMergeReport(
        sourcesOk: 0,
        sourcesFailed: targets.length,
        marks: 0,
        conflicts: const [],
      );
    }
    await GStorage.putSetting(
      SettingsKeys.skipSubscriptionLastSyncMs,
      nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    return SkipMergeReport(
      sourcesOk: sources.length,
      sourcesFailed: failed,
      marks: count,
      conflicts: analysis.conflicts,
    );
  }

  static Future<String> _fetch(String url) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.plain,
        // A redirect to a non-http(s) scheme or a login
        // page must fail loudly, not merge garbage.
        followRedirects: true,
        maxRedirects: 3,
        validateStatus: (status) => status != null && status < 300,
      ),
    );
    final response = await dio.get<String>(url);
    return response.data ?? '';
  }
}
