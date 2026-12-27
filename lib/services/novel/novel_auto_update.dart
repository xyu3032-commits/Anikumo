import 'dart:convert';

import '../storage/storage.dart';
import 'local_books.dart';
import 'novel_api.dart';
import 'novel_features.dart';
import 'novel_library.dart';
import 'novel_update_tracking.dart';
import '../notifications/notification_inbox.dart';
import '../privacy/app_lock.dart';
import '../privacy/privacy_space.dart';
import '../storage/safe_settings.dart';
import '../../models/novel_item.dart';

/// B367 (#4): a novel-update notification may be recorded
/// only when BOTH switches allow it — the legacy
/// 「小说追更通知」 (notifyNovelUpdates) and the inbox alert
/// switch (novelUpdateAlertEnabled). Either one off silences
/// the notification center write.
bool novelUpdateAlertAllowed({
  required bool legacyEnabled,
  required bool alertEnabled,
}) => legacyEnabled && alertEnabled;

/// Batch 235 （追书自动更新 pack): checks favorited books
/// against their sources' current chapter counts and
/// remembers which ones grew. State: per-book last-known
/// chapter counts keyed by storageKey, plus unack'd
/// update messages. The first check only seeds counts;
/// local books never change and are skipped.
abstract final class NovelAutoUpdate {
  static const throttle = Duration(hours: 6);

  static Map<String, dynamic> _state() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.novelUpdateCheckJson);
      if (raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }

  static Future<void> _save(Map<String, dynamic> state) =>
      GStorage.putSetting(SettingsKeys.novelUpdateCheckJson, jsonEncode(state));

  /// B376 (M2): the update banner never shows in guest
  /// mode, and lines naming a privacy-hidden book are
  /// filtered out (pending lines embed the title).
  static List<String> pendingUpdates() {
    if (!NovelFeatures.isInstalled(NovelFeatures.autoUpdateId)) {
      return const [];
    }
    if (PrivacyGate.guestMode) return const [];
    final pending = _state()['pending'];
    if (pending is! List) return const [];
    final lines = [for (final e in pending) e.toString()];
    final hidden = PrivacySpace.hiddenChecker();
    final hiddenTitles = <String>{
      for (final n in NovelLibraryStore.loadFavorites())
        if (hidden('novel:${n.storageKey}') && n.title.isNotEmpty)
          n.title,
    };
    if (hiddenTitles.isEmpty) return lines;
    return [
      for (final line in lines)
        if (!hiddenTitles.any((t) => line.contains('《$t》'))) line,
    ];
  }

  static Future<void> clearPending() async {
    final state = _state();
    state['pending'] = const [];
    await _save(state);
  }

  /// One check round over [favorites].
  /// [chapterCountOf] resolves a book's current chapter
  /// count in production via the zone's API.
  static Future<List<String>> checkNow({
    required List<NovelItem> favorites,
    required Future<int> Function(NovelItem item) chapterCountOf,
    DateTime? now,
  }) async {
    final clock = now ?? DateTime.now();
    final state = _state();
    final seeded = state.containsKey('stamps');
    final stamps = <String, int>{
      if (state['stamps'] is Map)
        for (final e in (state['stamps'] as Map).entries)
          e.key.toString(): (e.value as num?)?.toInt() ?? 0,
    };
    final fresh = <String>[];
    final hidden = PrivacySpace.hiddenChecker();
    for (final item in favorites) {
      if (item.source == LocalNovelSource.sourceId) continue;
      // B376 (M2): hidden books generate no banner line
      // or inbox notification (stamp kept for unlock).
      if (hidden('novel:${item.storageKey}')) continue;
      int count;
      try {
        count = await chapterCountOf(item);
      } catch (_) {
        continue;
      }
      if (count <= 0) continue;
      final key = item.storageKey;
      final known = stamps[key];
      stamps[key] = count;
      // B361 (#52): word-count growth rides along when the
      // source reports it; unknown stays unmentioned.
      final words = <String, int>{
        if (state['words'] is Map)
          for (final e in (state['words'] as Map).entries)
            e.key.toString(): (e.value as num?)?.toInt() ?? 0,
      };
      final oldWords = words[key];
      final newWords = parseNovelWordCount(item.wordCount);
      if (newWords != null) words[key] = newWords;
      state['words'] = words;
      if (seeded && known != null && count > known) {
        final line = novelUpdateSummary(
          title: item.title,
          oldChapters: known,
          newChapters: count,
          oldWords: oldWords,
          newWords: newWords,
        );
        fresh.add(line);
        if (novelUpdateAlertAllowed(
          legacyEnabled: readSettingOrDefault(
            SettingsKeys.notifyNovelUpdates,
          ),
          alertEnabled: readSettingOrDefault(
            SettingsKeys.novelUpdateAlertEnabled,
          ),
        )) {
          await NotificationInbox.record(
            title: item.title,
            body: line,
            category: 'novel',
          );
        }
      }
    }
    state['stamps'] = stamps;
    state['lastAtMs'] = clock.millisecondsSinceEpoch;
    if (fresh.isNotEmpty) {
      final pending = state['pending'];
      state['pending'] = [
        if (pending is List) ...pending.map((e) => e.toString()),
        ...fresh,
      ];
    }
    await _save(state);
    return fresh;
  }

  /// Zone-entry trigger: fire-and-forget, throttled.
  static Future<void> maybeCheck({DateTime? now}) async {
    try {
      if (!NovelFeatures.isInstalled(NovelFeatures.autoUpdateId)) return;
      final clock = now ?? DateTime.now();
      final lastAtMs = (_state()['lastAtMs'] as num?)?.toInt() ?? 0;
      if (clock.millisecondsSinceEpoch - lastAtMs <
          throttle.inMilliseconds) {
        return;
      }
      final favorites = NovelLibraryStore.loadFavorites();
      if (favorites.isEmpty) {
        final state = _state();
        state['lastAtMs'] = clock.millisecondsSinceEpoch;
        await _save(state);
        return;
      }
      await checkNow(
        favorites: favorites,
        chapterCountOf: (item) async =>
            (await NovelApi.chapters(item)).length,
        now: clock,
      );
    } catch (_) {
      // Best-effort: update checks never disturb the zone.
    }
  }
}
