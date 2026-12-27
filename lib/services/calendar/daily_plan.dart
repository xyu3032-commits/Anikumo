import 'dart:convert';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B361 (#49): AI 追番管家每日计划 — a local rule-based
/// scheduler: today's broadcasts first, then manga/novel
/// updates, packed into the user's free-time budget.
/// Optional AI polish only rewords the summary line; the
/// plan itself is always computed locally and never
/// invents episodes that are not in the inputs.
enum DailyPlanKind { anime, manga, novel }

class DailyPlanCandidate {
  const DailyPlanCandidate({
    required this.id,
    required this.kind,
    required this.title,
    required this.detail,
    required this.minutes,
    this.priority = 0,
  });

  final String id;
  final DailyPlanKind kind;
  final String title;
  final String detail;
  final int minutes;

  /// Higher runs earlier within the same kind.
  final int priority;
}

class DailyPlan {
  const DailyPlan({
    required this.items,
    required this.totalMinutes,
    required this.freeMinutes,
  });

  final List<DailyPlanCandidate> items;
  final int totalMinutes;
  final int freeMinutes;

  int get remainingMinutes => freeMinutes - totalMinutes;
}

/// Greedy packing: anime (today's broadcasts) first, then
/// manga, then novel; inside a kind higher priority first.
/// Items that do not fit are skipped, smaller later items
/// may still fit. Done ids are excluded.
DailyPlan buildDailyPlan({
  required List<DailyPlanCandidate> candidates,
  required int freeMinutes,
  Set<String> doneIds = const {},
}) {
  final budget = freeMinutes < 0 ? 0 : freeMinutes;
  final sorted =
      [
        for (final c in candidates)
          if (!doneIds.contains(c.id) && c.minutes > 0) c,
      ]..sort((a, b) {
        final byKind = a.kind.index.compareTo(b.kind.index);
        if (byKind != 0) return byKind;
        final byPriority = b.priority.compareTo(a.priority);
        return byPriority != 0 ? byPriority : a.title.compareTo(b.title);
      });
  final items = <DailyPlanCandidate>[];
  var used = 0;
  for (final c in sorted) {
    if (used + c.minutes > budget) continue;
    items.add(c);
    used += c.minutes;
  }
  return DailyPlan(items: items, totalMinutes: used, freeMinutes: budget);
}

String dailyPlanDayKey(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

/// Done-state codec: {day, ids}; a stale day decodes empty.
Set<String> decodeDailyPlanDone(String raw, DateTime now) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map && decoded['day'] == dailyPlanDayKey(now)) {
      final ids = decoded['ids'];
      if (ids is List) return {for (final e in ids) e.toString()};
    }
  } catch (_) {}
  return {};
}

String encodeDailyPlanDone(Set<String> ids, DateTime now) =>
    jsonEncode({'day': dailyPlanDayKey(now), 'ids': ids.toList()..sort()});

abstract final class DailyPlanStore {
  static int freeMinutes() {
    final v = readSettingOrDefault(SettingsKeys.dailyPlanFreeMinutes);
    return v.clamp(0, 1440);
  }

  static Future<void> setFreeMinutes(int minutes) => GStorage.putSetting(
    SettingsKeys.dailyPlanFreeMinutes,
    minutes.clamp(0, 1440),
  );

  static Set<String> doneIds(DateTime now) => decodeDailyPlanDone(
    readSettingOrDefault(SettingsKeys.dailyPlanDoneJson),
    now,
  );

  static Future<void> setDone(String id, bool done, DateTime now) async {
    final ids = doneIds(now);
    done ? ids.add(id) : ids.remove(id);
    await GStorage.putSetting(
      SettingsKeys.dailyPlanDoneJson,
      encodeDailyPlanDone(ids, now),
    );
  }
}
