import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/novel/novel_stats.dart';
import 'package:anikumo/services/player/focus_stats.dart';
import 'package:anikumo/services/stats/weekly_report.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
class WeeklyDigestInput {
  const WeeklyDigestInput({
    required this.weekKey,
    required this.episodes,
    required this.minutes,
    required this.activeDays,
    required this.topTitle,
    required this.watchedTitles,
    required this.followingTitles,
    required this.mangaMinutes,
    required this.novelMinutes,
    this.focusMinutes = 0,
  });
  final String weekKey;
  final int episodes;
  final int minutes;
  final int activeDays;
  final String topTitle;
  final List<String> watchedTitles;

  final List<String> followingTitles;
  final int mangaMinutes;
  final int novelMinutes;

  /// B365 (#68): focus-mode minutes this week.
  final int focusMinutes;

  bool get hasEvidence => episodes > 0 || mangaMinutes > 0 || novelMinutes > 0;
}

class WeeklyDigest {
  const WeeklyDigest({
    required this.weekKey,
    required this.text,
    required this.aiGenerated,
    required this.createdMs,
    this.insufficient = false,
    this.degradedFromAi = false,
  });

  final String weekKey;
  final String text;
  final bool aiGenerated;
  final int createdMs;
  final bool insufficient;
  final bool degradedFromAi;

  Map<String, dynamic> toJson() => {
    'week': weekKey,
    'text': text,
    'ai': aiGenerated,
    'ms': createdMs,
    'insufficient': insufficient,
    'degraded': degradedFromAi,
  };

  static WeeklyDigest? fromJson(dynamic value) {
    if (value is! Map) return null;
    final week = value['week']?.toString() ?? '';
    final text = value['text']?.toString() ?? '';
    if (week.isEmpty || text.isEmpty) return null;
    return WeeklyDigest(
      weekKey: week,
      text: text,
      aiGenerated: value['ai'] == true,
      createdMs: value['ms'] is num ? (value['ms'] as num).toInt() : 0,
      insufficient: value['insufficient'] == true,
      degradedFromAi: value['degraded'] == true,
    );
  }
}

String weeklyDigestWeekKey(DateTime now) {
  final start = weekStartOf(now);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${start.year}-${two(start.month)}-${two(start.day)}';
}

bool weeklyDigestDue({
  required bool enabled,
  required String lastWeekKey,
  required DateTime now,
}) => enabled && lastWeekKey != weeklyDigestWeekKey(now);

WeeklyDigestInput buildWeeklyDigestInput({
  required WeeklyReport report,
  required List<String> watchedTitles,
  required List<String> followingTitles,
}) => WeeklyDigestInput(
  weekKey: weeklyDigestWeekKey(report.weekStart),
  episodes: report.episodes,
  minutes: report.minutes,
  activeDays: report.activeDays,
  topTitle: report.topTitle,
  watchedTitles: watchedTitles.take(8).toList(),
  followingTitles: followingTitles.take(8).toList(),
  mangaMinutes: report.mangaSeconds ~/ 60,
  novelMinutes: report.novelSeconds ~/ 60,
  focusMinutes: focusWeekMinutes(FocusStatsStore.load(), report.weekStart),
);

const String kWeeklyDigestInstructions =
    '你是观影周报助手。只能依据用户给出的真实数据写一段简短周报：'
    '本周看了什么、下周可以追什么。不得编造没看过的作品、集数或剧情；'
    '数据里没有的不要提。语气轻松，150字以内，不要标题，不要列表符号。';

String buildWeeklyDigestPrompt(WeeklyDigestInput input) {
  final buffer = StringBuffer()
    ..writeln('本周数据（真实记录）：')
    ..writeln(
      '观看 ${input.episodes} 集，共 ${input.minutes} 分钟，活跃 ${input.activeDays} 天',
    );
  if (input.topTitle.isNotEmpty) {
    buffer.writeln('看得最多：《${input.topTitle}》');
  }
  if (input.watchedTitles.isNotEmpty) {
    buffer.writeln('本周看过：${input.watchedTitles.join('、')}');
  }
  if (input.mangaMinutes > 0) buffer.writeln('漫画阅读 ${input.mangaMinutes} 分钟');
  if (input.novelMinutes > 0) buffer.writeln('小说阅读 ${input.novelMinutes} 分钟');
  if (input.focusMinutes > 0) {
    buffer.writeln('专注模式 ${input.focusMinutes} 分钟');
  }
  if (input.followingTitles.isNotEmpty) {
    buffer.writeln('下周在追：${input.followingTitles.join('、')}');
  }
  return buffer.toString().trim();
}

String buildLocalWeeklyDigest(WeeklyDigestInput input) {
  if (!input.hasEvidence) {
    return S.t('本周还没有观看或阅读记录，周报先空着。看完一集再来生成吧。');
  }
  final parts = <String>[
    S.f('本周看了 {} 集、{} 分钟，活跃 {} 天。', [
      input.episodes,
      input.minutes,
      input.activeDays,
    ]),
  ];
  if (input.topTitle.isNotEmpty) {
    parts.add(S.f('看得最多的是《{}》。', [input.topTitle]));
  }
  if (input.mangaMinutes > 0 || input.novelMinutes > 0) {
    parts.add(
      S.f('阅读方面：漫画 {} 分钟、小说 {} 分钟。', [input.mangaMinutes, input.novelMinutes]),
    );
  }
  if (input.focusMinutes > 0) {
    parts.add(S.f('专注模式用了 {} 分钟。', [input.focusMinutes]));
  }
  if (input.followingTitles.isNotEmpty) {
    parts.add(S.f('下周继续追：{}。', [input.followingTitles.take(4).join('、')]));
  }
  return parts.join();
}

abstract final class WeeklyDigestService {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.weeklyDigestEnabled);

  static WeeklyDigest? loadStored() {
    try {
      final raw = readSettingOrDefault(SettingsKeys.weeklyDigestJson);
      if (raw.isEmpty) return null;
      return WeeklyDigest.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _store(WeeklyDigest digest) => GStorage.putSetting(
    SettingsKeys.weeklyDigestJson,
    jsonEncode(digest.toJson()),
  );

  static WeeklyDigestInput gatherInput({DateTime? now}) {
    final at = now ?? DateTime.now();
    final histories = GStorage.histories.values.toList();
    final report = computeWeeklyReport(
      histories,
      now: at,
      mangaSecondsByDay: MangaStatsStore.load().secondsByDay,
      novelSecondsByDay: NovelStatsStore.load().secondsByDay,
    );
    final start = report.weekStart;
    final end = start.add(const Duration(days: 7));
    final titleMinutes = <String, int>{};
    for (final History history in histories) {
      final title = history.bangumiItem.nameCn.isNotEmpty
          ? history.bangumiItem.nameCn
          : history.bangumiItem.name;
      if (title.isEmpty) continue;
      for (final progress in history.progresses.values) {
        final updated = DateTime.fromMillisecondsSinceEpoch(
          progress.effectiveUpdatedAtMs(history.lastWatchTime),
        );
        if (!updated.isBefore(start) && updated.isBefore(end)) {
          titleMinutes[title] =
              (titleMinutes[title] ?? 0) + progress.progress.inMinutes;
        }
      }
    }
    final watched = titleMinutes.keys.toList()
      ..sort((a, b) => titleMinutes[b]!.compareTo(titleMinutes[a]!));
    final following = <String>[
      for (final item in GStorage.collectibles.values)
        if (item.type == 1)
          item.bangumiItem.nameCn.isNotEmpty
              ? item.bangumiItem.nameCn
              : item.bangumiItem.name,
    ]..removeWhere((t) => t.isEmpty);
    return buildWeeklyDigestInput(
      report: report,
      watchedTitles: watched,
      followingTitles: following,
    );
  }

  static Future<WeeklyDigest> generate({
    WeeklyDigestInput? input,
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    final data = input ?? gatherInput();
    WeeklyDigest make(
      String text,
      bool ai, {
      bool ins = false,
      bool deg = false,
    }) => WeeklyDigest(
      weekKey: data.weekKey,
      text: text,
      aiGenerated: ai,
      createdMs: DateTime.now().millisecondsSinceEpoch,
      insufficient: ins,
      degradedFromAi: deg,
    );
    if (!data.hasEvidence) {
      final digest = make(buildLocalWeeklyDigest(data), false, ins: true);
      await _store(digest);
      return digest;
    }
    if (AiAssistantService.configured) {
      try {
        final text = await AiAssistantService.generateText(
          buildWeeklyDigestPrompt(data),
          instructions: kWeeklyDigestInstructions,
          onPreview: onPreview,
          cancelToken: cancelToken,
        );
        if (text.trim().isNotEmpty) {
          final digest = make(text.trim(), true);
          await _store(digest);
          return digest;
        }
      } on AiAssistantException catch (e) {
        if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      } catch (_) {
        // Fall through to the labelled local composition.
      }
    }
    final digest = make(buildLocalWeeklyDigest(data), false, deg: true);
    await _store(digest);
    return digest;
  }

  static bool _checking = false;

  static Future<void> checkAndNotify() async {
    if (_checking) return;
    _checking = true;
    try {
      final now = DateTime.now();
      if (!weeklyDigestDue(
        enabled: enabled,
        lastWeekKey: readSettingOrDefault(SettingsKeys.weeklyDigestLastWeek),
        now: now,
      )) {
        return;
      }
      final digest = await generate();
      await GStorage.putSetting(
        SettingsKeys.weeklyDigestLastWeek,
        digest.weekKey,
      );
      if (digest.insufficient) return;
      await UpdateNotificationService.showExternal(
        key: 'digest:weekly:${digest.weekKey}',
        title: S.t('AI 观影周报'),
        body: digest.text,
      );
    } catch (_) {
      // A failed digest never blocks launch; next launch retries.
    } finally {
      _checking = false;
    }
  }
}
