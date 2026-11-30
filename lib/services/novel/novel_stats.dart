import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 286 (#1): novel reading-time statistics — the
/// novel counterpart of MangaReadingStats (Batch 15).
/// The novel reader never recorded time before this
/// batch, so accumulation starts with this version; the
/// stats page labels it as such. Same storage shape as
/// the manga store: a lifetime total plus per-day
/// second buckets.
class NovelReadingStats {
  const NovelReadingStats({
    this.secondsRead = 0,
    this.secondsByDay = const {},
  });

  final int secondsRead;

  /// 'yyyy-MM-dd' → seconds read that day.
  final Map<String, int> secondsByDay;

  Map<String, dynamic> toJson() => {
        'secondsRead': secondsRead,
        'secondsByDay': secondsByDay,
      };

  static NovelReadingStats fromJson(Map<dynamic, dynamic> json) {
    final byDay = <String, int>{};
    final rawDays = json['secondsByDay'];
    if (rawDays is Map) {
      for (final entry in rawDays.entries) {
        byDay[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
      }
    }
    return NovelReadingStats(
      secondsRead: (json['secondsRead'] as num?)?.toInt() ?? 0,
      secondsByDay: byDay,
    );
  }

  /// A copy with [seconds] added to [day]'s bucket and
  /// to the lifetime total. Non-positive input is a
  /// no-op. Buckets older than ~400 days are pruned so
  /// the stored JSON stays small.
  NovelReadingStats withAddedSeconds(int seconds, DateTime day) {
    if (seconds <= 0) return this;
    final byDay = {...secondsByDay};
    final key = dayKey(day);
    byDay[key] = (byDay[key] ?? 0) + seconds;
    final cutoff = dayKey(day.subtract(const Duration(days: 400)));
    byDay.removeWhere((k, _) => k.compareTo(cutoff) < 0);
    return NovelReadingStats(
      secondsRead: secondsRead + seconds,
      secondsByDay: byDay,
    );
  }

  static String dayKey(DateTime day) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${day.year}-${two(day.month)}-${two(day.day)}';
  }
}

class NovelStatsStore {
  NovelStatsStore._();

  static NovelReadingStats load() {
    final raw = GStorage.getSetting(SettingsKeys.novelReadingStatsJson);
    if (raw.isEmpty) return const NovelReadingStats();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const NovelReadingStats();
      return NovelReadingStats.fromJson(decoded.cast<dynamic, dynamic>());
    } catch (_) {
      return const NovelReadingStats();
    }
  }

  static Future<void> recordSeconds(int seconds, DateTime now) async {
    if (seconds <= 0) return;
    try {
      final next = load().withAddedSeconds(seconds, now);
      await GStorage.putSetting(
        SettingsKeys.novelReadingStatsJson,
        jsonEncode(next.toJson()),
      );
    } catch (_) {
      // Statistics must never break reading.
    }
  }
}
