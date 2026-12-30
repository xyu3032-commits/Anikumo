import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/player/skip_subscription.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B395 (#37): offline-pack update check against a
/// user-supplied index address. The app ships no
/// built-in source; the index is a JSON document the
/// user hosts themselves:
///
/// {"packs":[{"bangumiId":1,"pluginName":"src",
///   "name":"Title","episodes":[1,2,3],
///   "updatedAt":1730000000000,
///   "url":"https://example.com/pack.zip"}]}
///
/// A bare list of the same rows is also accepted.
/// Checking only reads the index; downloading a pack
/// zip happens solely from the explicit button in the
/// sheet, then goes through the normal pack import.
class OfflinePackIndexEntry {
  const OfflinePackIndexEntry({
    required this.bangumiId,
    required this.pluginName,
    required this.name,
    required this.episodes,
    required this.updatedAtMs,
    required this.packUrl,
  });

  final int bangumiId;
  final String pluginName;
  final String name;
  final List<int> episodes;
  final int updatedAtMs;

  /// Direct zip address, '' when the index lists none
  /// (then the update is informational only).
  final String packUrl;

  String get key => '${pluginName}_$bangumiId';
}

class OfflinePackUpdate {
  const OfflinePackUpdate({
    required this.entry,
    required this.newEpisodes,
    required this.isNewWork,
  });

  final OfflinePackIndexEntry entry;

  /// Episodes the index has that the local record
  /// lacks (all of them for a new work).
  final List<int> newEpisodes;
  final bool isNewWork;
}

abstract final class OfflinePackUpdateCheck {
  static const int maxIndexBytes = 1024 * 1024;

  /// B396 (#9): hard cap on a downloaded pack zip.
  /// A season pack is large but not unbounded; past
  /// this the download is cancelled and nothing is
  /// imported.
  static const int maxPackBytes = 8 * 1024 * 1024 * 1024;

  /// B396 (#9): overall deadline for one pack
  /// download (connect timeout is separate, in the
  /// sheet's Dio options).
  static const Duration packDownloadTimeout = Duration(minutes: 30);

  /// B396 (#9): a downloaded pack is accepted only
  /// when its manifest identity — work id AND
  /// source/plugin name — matches the index entry
  /// the user confirmed. Pure.
  static bool packMatchesEntry(
    OfflinePackIndexEntry entry, {
    required int manifestBangumiId,
    required String manifestPluginName,
  }) =>
      manifestBangumiId == entry.bangumiId &&
      manifestPluginName == entry.pluginName;
  static const Duration autoCheckInterval = Duration(hours: 24);

  static String get url =>
      readSettingOrDefault(SettingsKeys.offlinePackUpdateUrl);

  static bool get autoCheck =>
      readSettingOrDefault(SettingsKeys.offlinePackUpdateAutoCheck);

  static int get lastCheckMs =>
      readSettingOrDefault(SettingsKeys.offlinePackUpdateLastCheckMs);

  static Future<void> saveUrl(String raw) => GStorage.putSetting(
    SettingsKeys.offlinePackUpdateUrl,
    SkipSubscription.normalizeUrl(raw) ?? '',
  );

  /// Pure throttle decision for the automatic check.
  static bool shouldAutoCheck({
    required bool enabled,
    required String url,
    required int lastCheckMs,
    required int nowMs,
  }) {
    if (!enabled || SkipSubscription.normalizeUrl(url) == null) {
      return false;
    }
    return nowMs - lastCheckMs >= autoCheckInterval.inMilliseconds;
  }

  /// Parses the index document; invalid rows drop,
  /// credential-bearing pack URLs drop to ''.
  static List<OfflinePackIndexEntry> parseIndex(String raw) {
    try {
      final decoded = jsonDecode(raw);
      final list = decoded is Map ? decoded['packs'] : decoded;
      if (list is! List) return const [];
      final out = <OfflinePackIndexEntry>[];
      for (final row in list) {
        if (row is! Map) continue;
        final id = row['bangumiId'];
        final plugin = row['pluginName'];
        if (id is! num || id.toInt() <= 0) continue;
        if (plugin is! String || plugin.trim().isEmpty) continue;
        if (plugin.codeUnits.any((c) => c < 0x20 || c == 0x7F)) continue;
        final episodes = <int>{
          if (row['episodes'] is List)
            for (final e in row['episodes'] as List)
              if (e is num && e.toInt() > 0) e.toInt(),
        }.toList()..sort();
        if (episodes.isEmpty) continue;
        out.add(
          OfflinePackIndexEntry(
            bangumiId: id.toInt(),
            pluginName: plugin,
            name: row['name']?.toString() ?? '',
            episodes: episodes,
            updatedAtMs: row['updatedAt'] is num
                ? (row['updatedAt'] as num).toInt()
                : 0,
            packUrl:
                SkipSubscription.normalizeUrl(row['url']?.toString() ?? '') ??
                '',
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Pure diff: index rows carrying episodes the local
  /// library (record key -> episode numbers) lacks.
  static List<OfflinePackUpdate> diffUpdates(
    List<OfflinePackIndexEntry> index,
    Map<String, Set<int>> localEpisodes,
  ) {
    final out = <OfflinePackUpdate>[];
    for (final entry in index) {
      final local = localEpisodes[entry.key];
      final fresh = [
        for (final ep in entry.episodes)
          if (local == null || !local.contains(ep)) ep,
      ];
      if (fresh.isEmpty) continue;
      out.add(
        OfflinePackUpdate(
          entry: entry,
          newEpisodes: fresh,
          isNewWork: local == null,
        ),
      );
    }
    out.sort((a, b) => b.entry.updatedAtMs.compareTo(a.entry.updatedAtMs));
    return out;
  }

  /// Fetches the index and diffs it. Returns null on
  /// any failure (no URL, network, oversize, garbage).
  static Future<List<OfflinePackUpdate>?> check(
    Map<String, Set<int>> localEpisodes, {
    Future<String> Function(String url)? fetch,
    int? nowMs,
  }) async {
    final target = SkipSubscription.normalizeUrl(url);
    if (target == null) return null;
    final String body;
    try {
      body = await (fetch ?? _fetch)(target);
    } catch (_) {
      return null;
    }
    if (body.length > maxIndexBytes) return null;
    final index = parseIndex(body);
    if (index.isEmpty) return null;
    await GStorage.putSetting(
      SettingsKeys.offlinePackUpdateLastCheckMs,
      nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    return diffUpdates(index, localEpisodes);
  }

  static Future<String> _fetch(String url) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 3,
        validateStatus: (status) => status != null && status < 300,
      ),
    );
    final response = await dio.get<String>(url);
    return response.data ?? '';
  }
}
