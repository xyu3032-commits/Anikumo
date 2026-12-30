import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B383 (#20): notification groups + quiet-hours queue.
///
/// Categories recorded in the inbox (anime / novel / film /
/// download / digest / sync / backup / misc) fold into four
/// user-facing groups, each with its own switch. A disabled
/// group still records into the in-app inbox — only the
/// system ping is suppressed, and the settings copy says so.
///
/// During quiet hours a ping is queued (key/title/body)
/// instead of dropped; the queue flushes on the next
/// notification attempt outside quiet hours, or when the
/// user turns quiet hours off. Queue is capped; the oldest
/// entries drop first and the cap is stated in settings.
abstract final class NotificationGroups {
  static const String updates = 'updates';
  static const String downloads = 'downloads';
  static const String digest = 'digest';
  static const String other = 'other';
  static const List<String> all = [updates, downloads, digest, other];
  static const int queueCap = 50;

  /// Folds an inbox category into its switch group.
  static String groupOf(String category) => switch (category) {
    'anime' || 'novel' || 'film' => updates,
    'download' => downloads,
    'digest' => digest,
    _ => other,
  };

  /// Pure codec: only explicit `false` disables a group;
  /// missing/corrupt data means every group is on.
  static Map<String, bool> decodeSwitches(String raw) {
    final out = {for (final g in all) g: true};
    if (raw.isEmpty) return out;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final g in all) {
          if (decoded[g] == false) out[g] = false;
        }
      }
    } catch (_) {}
    return out;
  }

  static String encodeSwitches(Map<String, bool> switches) => jsonEncode({
    for (final g in all)
      if (switches[g] == false) g: false,
  });

  static bool groupEnabled(String group) =>
      decodeSwitches(
        readSettingOrDefault(SettingsKeys.notificationGroupsJson),
      )[group] ??
      true;

  static bool categoryEnabled(String category) =>
      groupEnabled(groupOf(category));

  static Future<void> setGroupEnabled(String group, bool enabled) async {
    final switches = decodeSwitches(
      readSettingOrDefault(SettingsKeys.notificationGroupsJson),
    );
    switches[group] = enabled;
    await GStorage.putSetting(
      SettingsKeys.notificationGroupsJson,
      encodeSwitches(switches),
    );
  }

  // ---- quiet-hours queue ----

  static List<Map<String, String>> decodeQueue(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map && item['k'] is String && item['t'] is String)
              {
                'k': item['k'] as String,
                't': item['t'] as String,
                'b': item['b']?.toString() ?? '',
              },
        ];
      }
    } catch (_) {}
    return const [];
  }

  static String encodeQueue(List<Map<String, String>> queue) =>
      jsonEncode(queue);

  /// Appends, de-duplicating by key (newest wins), capped.
  static List<Map<String, String>> enqueue(
    List<Map<String, String>> queue,
    Map<String, String> entry, {
    int cap = queueCap,
  }) {
    final next = [
      for (final e in queue)
        if (e['k'] != entry['k']) e,
      entry,
    ];
    return next.length > cap ? next.sublist(next.length - cap) : next;
  }

  static List<Map<String, String>> queued() =>
      decodeQueue(readSettingOrDefault(SettingsKeys.notificationQueueJson));

  static Future<void> queuePing({
    required String key,
    required String title,
    required String body,
  }) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.notificationQueueJson,
        encodeQueue(enqueue(queued(), {'k': key, 't': title, 'b': body})),
      );
    } catch (_) {}
  }

  /// Takes the whole queue out (caller posts each entry).
  static Future<List<Map<String, String>>> drainQueue() async {
    final queue = queued();
    if (queue.isEmpty) return const [];
    try {
      await GStorage.putSetting(SettingsKeys.notificationQueueJson, '');
    } catch (_) {}
    return queue;
  }
}
