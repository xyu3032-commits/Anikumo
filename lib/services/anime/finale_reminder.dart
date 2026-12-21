import 'dart:convert';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 312 (#17): finale reminders — a watching work
/// whose full episode count is known and fully aired
/// (the user has reached the last episode, or marked it
/// watched) posts one notification, ever, per work.
///
/// "Fully aired" is judged from local data only: total
/// episodes known (>0) and the furthest watched episode
/// reached the total. No network guesswork, no repeat.
abstract final class FinaleReminder {
  static bool get enabled {
    try {
      return GStorage.getSetting(SettingsKeys.finaleReminderEnabled);
    } catch (_) {
      return true;
    }
  }

  /// Pure判定: finished = total known and reached.
  static bool isFinished({
    required int totalEpisodes,
    required int furthestWatched,
    required int collectType,
  }) {
    if (totalEpisodes <= 0) return false;
    // 4 = 看过 (manually marked watched counts too).
    if (collectType == 4) return true;
    return furthestWatched >= totalEpisodes;
  }

  static Set<int> loadNotified() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.finaleNotifiedIdsJson);
      if (raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return {};
      return {
        for (final e in decoded)
          if (e is num) e.toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveNotified(Set<int> ids) => GStorage.putSetting(
    SettingsKeys.finaleNotifiedIdsJson,
    jsonEncode(ids.toList()),
  );

  static DateTime? _lastCheck;
  static bool _checking = false;

  /// Throttled check over 在看/看过 collectibles.
  /// Returns how many new reminders were posted.
  static Future<int> check({bool force = false}) async {
    // B348: overlapping checks both read the notified set
    // before either saves it — duplicate reminders.
    if (_checking) return 0;
    _checking = true;
    try {
      return await _check(force: force);
    } finally {
      _checking = false;
    }
  }

  static Future<int> _check({required bool force}) async {
    if (!enabled) return 0;
    final now = DateTime.now();
    if (!force &&
        _lastCheck != null &&
        now.difference(_lastCheck!) < const Duration(hours: 12)) {
      return 0;
    }
    try {
      final notified = loadNotified();
      var posted = 0;
      for (final item in GStorage.collectibles.values) {
        // 1 = 在看, 4 = 看过; others are not finale-worthy.
        if (item.type != 1 && item.type != 4) continue;
        final work = item.bangumiItem;
        if (notified.contains(work.id)) continue;
        var furthest = 0;
        for (final history in GStorage.histories.values) {
          if (history.bangumiItem.id != work.id) continue;
          for (final ep in history.progresses.keys) {
            if (ep > furthest) furthest = ep;
          }
          if (history.lastWatchEpisode > furthest) {
            furthest = history.lastWatchEpisode;
          }
        }
        if (!isFinished(
          totalEpisodes: work.totalEpisodes,
          furthestWatched: furthest,
          collectType: item.type,
        )) {
          continue;
        }
        notified.add(work.id);
        posted++;
        final title = work.nameCn.isNotEmpty ? work.nameCn : work.name;
        await UpdateNotificationService.showExternal(
          key: 'anime:finale:${work.id}',
          title: S.t('剧集已完结'),
          body: S.f('《{}》已完结，共 {} 集', [title, work.totalEpisodes]),
        );
      }
      if (posted > 0) await _saveNotified(notified);
      // B348: throttle stamp only after a completed pass;
      // a throwing pass used to mute reminders for 12 h.
      _lastCheck = now;
      return posted;
    } catch (_) {
      return 0;
    }
  }
}
