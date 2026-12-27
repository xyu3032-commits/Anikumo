import 'dart:convert';

import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B361 (#51): 漫画追更提醒加强 — on top of the existing
/// favorites update check (mangaUpdatesFor): notify on new
/// chapters, or hold the ping until N chapters have piled
/// up （攒话）. State remembers how many new chapters were
/// already announced per favorite so nothing repeats.
class MangaAlertDecision {
  const MangaAlertDecision({required this.notify, required this.pending});

  /// favorite key → new chapters to announce now.
  final Map<String, int> notify;

  /// favorite key → new chapters still held back.
  final Map<String, int> pending;
}

/// Pure decision: [updates] is key → total new chapters
/// since the known baseline; [announced] is what was
/// already pinged. With threshold <= 1 every growth pings;
/// otherwise a ping fires only once the unannounced pile
/// reaches the threshold.
MangaAlertDecision decideMangaAlerts({
  required Map<String, int> updates,
  required Map<String, int> announced,
  required int threshold,
}) {
  final notify = <String, int>{};
  final pending = <String, int>{};
  for (final entry in updates.entries) {
    final unannounced = entry.value - (announced[entry.key] ?? 0);
    if (unannounced <= 0) continue;
    if (threshold <= 1 || unannounced >= threshold) {
      notify[entry.key] = unannounced;
    } else {
      pending[entry.key] = unannounced;
    }
  }
  return MangaAlertDecision(notify: notify, pending: pending);
}

Map<String, int> decodeAnnouncedCounts(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return {
        for (final e in decoded.entries)
          e.key.toString(): (e.value as num?)?.toInt() ?? 0,
      };
    }
  } catch (_) {}
  return {};
}

abstract final class MangaUpdateAlerts {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.mangaUpdateAlertEnabled);

  static int get threshold =>
      readSettingOrDefault(SettingsKeys.mangaUpdateAlertThreshold).clamp(1, 50);

  /// Feeds one update-check result in; records inbox
  /// notifications for whatever crosses the threshold.
  /// [titleOf] resolves a favorite key to its title.
  static Future<MangaAlertDecision> onUpdates(
    Map<String, int> updates, {
    required String Function(String key) titleOf,
  }) async {
    final announced = decodeAnnouncedCounts(
      readSettingOrDefault(SettingsKeys.mangaUpdateAnnouncedJson),
    );
    if (!enabled) {
      return MangaAlertDecision(notify: const {}, pending: updates);
    }
    final decision = decideMangaAlerts(
      updates: updates,
      announced: announced,
      threshold: threshold,
    );
    for (final entry in decision.notify.entries) {
      announced[entry.key] = updates[entry.key] ?? entry.value;
      await NotificationInbox.record(
        title: titleOf(entry.key),
        body: '更新 ${entry.value} 话',
        category: 'manga',
      );
    }
    // Favorites no longer updated drop out of the ledger.
    announced.removeWhere((key, _) => !updates.containsKey(key));
    await GStorage.putSetting(
      SettingsKeys.mangaUpdateAnnouncedJson,
      jsonEncode(announced),
    );
    return decision;
  }
}
