import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/anime/finale_reminder.dart';
import 'package:anikumo/services/calendar/calendar_ics.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B355 (#28): 完结撒花 + 补番计划.
///
/// A followed work that has finished airing (or that
/// the user just finished) gets a celebration card;
/// works still behind get a catch-up schedule — the
/// remaining episodes spread at N per day from a start
/// date — exportable as an .ics calendar. Remaining
/// counts only ever come from known totals and real
/// watch progress; unknown totals are stated, not
/// invented.

class CatchupCandidate {
  const CatchupCandidate({
    required this.bangumiId,
    required this.title,
    required this.cover,
    required this.totalEpisodes,
    required this.watchedEpisodes,
    required this.collectType,
  });

  final int bangumiId;
  final String title;
  final String cover;

  /// 0 = unknown total.
  final int totalEpisodes;
  final int watchedEpisodes;

  /// 1 在看 / 2 想看 / 4 看过 …
  final int collectType;

  int get remaining => totalEpisodes <= 0
      ? 0
      : (totalEpisodes - watchedEpisodes).clamp(0, 1 << 30);

  bool get finished => FinaleReminder.isFinished(
    totalEpisodes: totalEpisodes,
    furthestWatched: watchedEpisodes,
    collectType: collectType,
  );

  bool get needsCatchup => totalEpisodes > 0 && remaining > 0 && !finished;
}

class CatchupDay {
  const CatchupDay({
    required this.date,
    required this.fromEpisode,
    required this.toEpisode,
  });

  final DateTime date;
  final int fromEpisode;
  final int toEpisode;

  int get count => toEpisode - fromEpisode + 1;
}

/// Pure schedule: [remaining] episodes starting after
/// [watchedEpisodes], [perDay] a day from [startDate]
/// (date only). Empty when nothing remains.
List<CatchupDay> buildCatchupSchedule({
  required int watchedEpisodes,
  required int totalEpisodes,
  required int perDay,
  required DateTime startDate,
}) {
  if (totalEpisodes <= 0 || perDay <= 0) return const [];
  var next = watchedEpisodes + 1;
  if (next > totalEpisodes) return const [];
  final days = <CatchupDay>[];
  var date = DateTime(startDate.year, startDate.month, startDate.day);
  while (next <= totalEpisodes) {
    final to = (next + perDay - 1).clamp(next, totalEpisodes);
    days.add(CatchupDay(date: date, fromEpisode: next, toEpisode: to));
    next = to + 1;
    date = date.add(const Duration(days: 1));
  }
  return days;
}

class CatchupPlan {
  const CatchupPlan({
    required this.bangumiId,
    required this.title,
    required this.perDay,
    required this.startDateMs,
    required this.watchedAtStart,
    required this.totalEpisodes,
  });

  final int bangumiId;
  final String title;
  final int perDay;
  final int startDateMs;
  final int watchedAtStart;
  final int totalEpisodes;

  List<CatchupDay> get schedule => buildCatchupSchedule(
    watchedEpisodes: watchedAtStart,
    totalEpisodes: totalEpisodes,
    perDay: perDay,
    startDate: DateTime.fromMillisecondsSinceEpoch(startDateMs),
  );

  DateTime? get finishDate => schedule.isEmpty ? null : schedule.last.date;

  Map<String, dynamic> toJson() => {
    'id': bangumiId,
    'title': title,
    'perDay': perDay,
    'startMs': startDateMs,
    'watched': watchedAtStart,
    'total': totalEpisodes,
  };

  static CatchupPlan? fromJson(dynamic value) {
    if (value is! Map) return null;
    int numOf(String key) =>
        value[key] is num ? (value[key] as num).toInt() : 0;
    if (numOf('id') == 0) return null;
    return CatchupPlan(
      bangumiId: numOf('id'),
      title: value['title']?.toString() ?? '',
      perDay: numOf('perDay').clamp(1, 50),
      startDateMs: numOf('startMs'),
      watchedAtStart: numOf('watched'),
      totalEpisodes: numOf('total'),
    );
  }
}

List<CatchupPlan> decodeCatchupPlans(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [for (final e in decoded) ?CatchupPlan.fromJson(e)];
    }
  } catch (_) {}
  return const [];
}

String encodeCatchupPlans(List<CatchupPlan> plans) =>
    jsonEncode([for (final plan in plans) plan.toJson()]);

/// Pure: one all-day ICS event per schedule day.
List<IcsEvent> catchupIcsEvents(CatchupPlan plan) => [
  for (final day in plan.schedule)
    IcsEvent(
      uid:
          'anikumo-catchup-${plan.bangumiId}-'
          '${day.date.year}${day.date.month}${day.date.day}@anikumo',
      summary: S.f('补番《{}》第 {}-{} 集', [
        plan.title,
        day.fromEpisode,
        day.toEpisode,
      ]),
      start: day.date,
      allDay: true,
    ),
];

abstract final class CatchupPlanStore {
  static List<CatchupPlan> plans() =>
      decodeCatchupPlans(readSettingOrDefault(SettingsKeys.catchupPlanJson));

  static Future<void> savePlan(CatchupPlan plan) async {
    final current = [
      for (final p in plans())
        if (p.bangumiId != plan.bangumiId) p,
      plan,
    ];
    await GStorage.putSetting(
      SettingsKeys.catchupPlanJson,
      encodeCatchupPlans(current),
    );
  }

  static Future<void> removePlan(int bangumiId) => GStorage.putSetting(
    SettingsKeys.catchupPlanJson,
    encodeCatchupPlans([
      for (final p in plans())
        if (p.bangumiId != bangumiId) p,
    ]),
  );

  static Set<int> celebratedIds() {
    try {
      final raw = readSettingOrDefault(SettingsKeys.catchupCelebratedIdsJson);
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

  static Future<void> markCelebrated(int bangumiId) async {
    final ids = celebratedIds()..add(bangumiId);
    await GStorage.putSetting(
      SettingsKeys.catchupCelebratedIdsJson,
      jsonEncode(ids.toList()),
    );
  }

  /// Candidates from collectibles + real progress:
  /// 在看/想看/看过 works with a known total.
  static List<CatchupCandidate> candidates() {
    final furthestById = <int, int>{};
    for (final history in GStorage.histories.values) {
      var furthest = furthestById[history.bangumiItem.id] ?? 0;
      for (final ep in history.progresses.keys) {
        if (ep > furthest) furthest = ep;
      }
      if (history.lastWatchEpisode > furthest) {
        furthest = history.lastWatchEpisode;
      }
      furthestById[history.bangumiItem.id] = furthest;
    }
    final out = <CatchupCandidate>[];
    for (final item in GStorage.collectibles.values) {
      if (item.type != 1 && item.type != 2 && item.type != 4) continue;
      final work = item.bangumiItem;
      out.add(
        CatchupCandidate(
          bangumiId: work.id,
          title: work.nameCn.isNotEmpty ? work.nameCn : work.name,
          cover: work.images['large'] ?? work.images['common'] ?? '',
          totalEpisodes: work.totalEpisodes,
          watchedEpisodes: furthestById[work.id] ?? 0,
          collectType: item.type,
        ),
      );
    }
    out.sort((a, b) => a.title.compareTo(b.title));
    return out;
  }

  /// Writes the plan calendar to documents; returns the
  /// file so the page can report its path.
  static Future<File> exportIcsFile(CatchupPlan plan) async {
    final docs = await getApplicationDocumentsDirectory();
    final file = File(
      p.join(docs.path, 'anikumo_catchup_${plan.bangumiId}.ics'),
    );
    await file.writeAsString(
      IcsBuilder.buildCalendar(
        events: catchupIcsEvents(plan),
        dtstamp: DateTime.now(),
      ),
    );
    return file;
  }
}
