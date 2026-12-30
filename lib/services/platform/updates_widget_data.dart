import '../notifications/daily_digest.dart';
import '../notifications/notification_inbox.dart';

/// B384 (#21): pure shaping for the 今日更新 home-screen
/// widget — the last 24 hours of update reminders from
/// the notification inbox, newest first, capped to the
/// lines the widget can show. Kept apart from the
/// publisher so it is unit-testable without plugins.
List<String> updatesWidgetLines(
  List<NotificationInboxEntry> entries,
  DateTime now, {
  int cap = 4,
}) {
  final updates = DailyDigest.todaysUpdates(entries, now).reversed;
  return [
    for (final e in updates.take(cap))
      e.body.isEmpty ? e.title : '${e.title} ${e.body}',
  ];
}
