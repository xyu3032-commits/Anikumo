import '../i18n/app_strings.dart';
import '../logging/logger.dart';
import '../storage/safe_settings.dart';
import '../storage/storage.dart';
import 'notification_inbox.dart';
import 'update_notification_service.dart';

/// B374 (#35): daily update digest.
///
/// Once a day, at a user-chosen local time, the day's
/// update reminders (anime / novel / film / manga lanes
/// already recorded in the inbox) are aggregated into a
/// single report. A day with no updates stays silent —
/// no empty "nothing happened" ping. There is no
/// background executor: the check runs on launch (and
/// the stamp makes it once per day), so opening the app
/// after the chosen time delivers that day's report.
abstract final class DailyDigest {
  static const Set<String> updateCategories = {
    'anime',
    'novel',
    'film',
    'manga',
  };

  static String dayKey(DateTime now) =>
      '${now.year}-${now.month.toString().padLeft(2, '0')}'
      '-${now.day.toString().padLeft(2, '0')}';

  /// Pure gate, unit-tested: enabled, local time reached,
  /// and today not already reported.
  static bool shouldRun({
    required bool enabled,
    required int hour,
    required int minute,
    required String lastDay,
    required DateTime now,
  }) {
    if (!enabled) return false;
    if (lastDay == dayKey(now)) return false;
    final due = DateTime(now.year, now.month, now.day, hour, minute);
    return !now.isBefore(due);
  }

  /// The last 24 hours of update entries, oldest first
  /// for reading — a fixed-time report covers the day
  /// since yesterday's report, not just since midnight.
  static List<NotificationInboxEntry> todaysUpdates(
    List<NotificationInboxEntry> entries,
    DateTime now,
  ) {
    final start = now.subtract(const Duration(days: 1));
    final today = [
      for (final e in entries)
        if (updateCategories.contains(e.category) &&
            e.atMs > start.millisecondsSinceEpoch &&
            e.atMs <= now.millisecondsSinceEpoch)
          e,
    ]..sort((a, b) => a.atMs.compareTo(b.atMs));
    return today;
  }

  /// One-line-per-work summary body, capped so the
  /// notification stays readable; the inbox keeps all.
  static String summarize(List<NotificationInboxEntry> updates) {
    const cap = 6;
    final lines = [
      for (final e in updates.take(cap))
        e.body.isEmpty ? e.title : '${e.title} ${e.body}',
    ];
    if (updates.length > cap) {
      lines.add(S.f('等共 {} 条更新', [updates.length]));
    }
    return lines.join('\n');
  }

  /// Launch entry: reports at most once per day and
  /// only when something actually updated. B375: the
  /// day stamp is written only after the report was
  /// actually sent (or when the day is quiet) — a
  /// failed send leaves the stamp untouched so the
  /// next launch retries instead of losing the day.
  static Future<bool> checkAndNotify({DateTime? nowOverride}) async {
    try {
      final now = nowOverride ?? DateTime.now();
      if (!shouldRun(
        enabled: readSettingOrDefault(SettingsKeys.dailyDigestEnabled),
        hour: readSettingOrDefault(SettingsKeys.dailyDigestHour),
        minute: readSettingOrDefault(SettingsKeys.dailyDigestMinute),
        lastDay: readSettingOrDefault(SettingsKeys.dailyDigestLastDay),
        now: now,
      )) {
        return false;
      }
      final updates = todaysUpdates(NotificationInbox.entries(), now);
      if (updates.isEmpty) {
        // Quiet day: stamp it so it is not re-checked on
        // every launch.
        await GStorage.putSetting(SettingsKeys.dailyDigestLastDay, dayKey(now));
        return false;
      }
      final sent = await UpdateNotificationService.showExternal(
        key: 'digest:${dayKey(now)}',
        title: S.f('今日更新 {} 条', [updates.length]),
        body: summarize(updates),
        requireExternal: true,
      );
      if (!sent) return false;
      await GStorage.putSetting(SettingsKeys.dailyDigestLastDay, dayKey(now));
      return true;
    } catch (e) {
      AnikumoLogger().w('DailyDigest: check failed', error: e);
      return false;
    }
  }
}
