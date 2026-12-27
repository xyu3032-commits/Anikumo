import 'dart:convert';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B365 (#67): win back shelved / dropped titles.
/// At most one reminder a week, at most three titles,
/// and a title reminded about stays quiet for 30 days.
/// The one-line pitch comes from the AI channel when it
/// answers and falls back to a local line built from
/// the title's real tags/rating — never invented plot.
/// Toggle lives on the win-back page; default on.

class WinbackCandidate {
  const WinbackCandidate({
    required this.bangumiId,
    required this.title,
    required this.type,
    required this.touchedMs,
    required this.tags,
    required this.communityScore,
  });
  final int bangumiId;
  final String title;

  /// 3 = 搁置， 5 = 抛弃.
  final int type;
  final int touchedMs;
  final List<String> tags;
  final double communityScore;
}

const Duration winbackInterval = Duration(days: 7);
const Duration winbackTitleCooldown = Duration(days: 30);
const int winbackMaxTitles = 3;

/// Pure: weekly gate.
bool winbackDue({
  required bool enabled,
  required int lastCheckMs,
  required DateTime now,
}) =>
    enabled &&
    (lastCheckMs <= 0 ||
        now.millisecondsSinceEpoch - lastCheckMs >=
            winbackInterval.inMilliseconds);

/// Pure: oldest-touched shelved/dropped titles first,
/// skipping any reminded within the cooldown.
List<WinbackCandidate> pickWinbackCandidates(
  List<WinbackCandidate> all, {
  required Map<int, int> notifiedMs,
  required DateTime now,
  int max = winbackMaxTitles,
}) {
  final eligible = [
    for (final c in all)
      if ((c.type == 3 || c.type == 5) &&
          now.millisecondsSinceEpoch - (notifiedMs[c.bangumiId] ?? 0) >=
              winbackTitleCooldown.inMilliseconds)
        c,
  ]..sort((a, b) => a.touchedMs.compareTo(b.touchedMs));
  return eligible.take(max).toList();
}

/// Pure codec for the per-title reminded ledger.
Map<int, int> decodeWinbackNotified(String raw) {
  if (raw.trim().isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return {
        for (final e in decoded.entries)
          if (int.tryParse(e.key.toString()) != null && e.value is num)
            int.parse(e.key.toString()): (e.value as num).toInt(),
      };
    }
  } catch (_) {}
  return {};
}

String encodeWinbackNotified(Map<int, int> notified) {
  final keys = notified.keys.toList()..sort();
  return jsonEncode({for (final k in keys) '$k': notified[k]});
}

/// Pure: split an AI reply into one pitch per title,
/// in order; missing lines stay empty for local fallback.
List<String> parseWinbackLines(String reply, int count) {
  final lines = [
    for (final line in reply.split('\n'))
      if (line.trim().isNotEmpty)
        line.trim().replaceFirst(RegExp(r'^\d+[.、)]\s*'), ''),
  ];
  return [
    for (var i = 0; i < count; i++) i < lines.length ? lines[i] : '',
  ];
}

/// Local pitch from real metadata only.
String localWinbackLine(WinbackCandidate candidate) {
  final bits = <String>[
    if (candidate.tags.isNotEmpty) candidate.tags.take(2).join('、'),
    if (candidate.communityScore > 0)
      S.f('评分 {}', [candidate.communityScore.toStringAsFixed(1)]),
  ];
  return bits.isEmpty
      ? S.t('它还在你的收藏里躺着，找个晚上续上吧。')
      : S.f('{}，值得再给它一次机会。', [bits.join(' · ')]);
}

abstract final class AbandonedWinback {
  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.abandonedWinbackEnabled);

  static List<WinbackCandidate> candidates() => [
    for (final item in GStorage.collectibles.values)
      if (item.type == 3 || item.type == 5)
        WinbackCandidate(
          bangumiId: item.bangumiItem.id,
          title: item.bangumiItem.nameCn.isNotEmpty
              ? item.bangumiItem.nameCn
              : item.bangumiItem.name,
          type: item.type,
          touchedMs: item.time.millisecondsSinceEpoch,
          tags: [for (final t in item.bangumiItem.tags.take(3)) t.name],
          communityScore: item.bangumiItem.ratingScore,
        ),
  ];

  /// Launch check (weekly gate inside) or forced from
  /// the page. Returns how many titles were reminded.
  static Future<int> checkAndNotify({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        !winbackDue(
          enabled: enabled,
          lastCheckMs: readSettingOrDefault(
            SettingsKeys.abandonedWinbackLastMs,
          ),
          now: now,
        )) {
      return 0;
    }
    final notified = decodeWinbackNotified(
      readSettingOrDefault(SettingsKeys.abandonedWinbackNotifiedJson),
    );
    final picked = pickWinbackCandidates(
      candidates(),
      notifiedMs: notified,
      now: now,
    );
    await GStorage.putSetting(
      SettingsKeys.abandonedWinbackLastMs,
      now.millisecondsSinceEpoch,
    );
    if (picked.isEmpty) return 0;

    var lines = List<String>.filled(picked.length, '');
    try {
      final reply = await AiAssistantService.generateText(
        [
          for (var i = 0; i < picked.length; i++)
            '${i + 1}. 《${picked[i].title}》'
                '${picked[i].tags.isEmpty ? '' : ' 标签：${picked[i].tags.join('、')}'}'
                '${picked[i].communityScore > 0 ? ' 评分：${picked[i].communityScore.toStringAsFixed(1)}' : ''}',
        ].join('\n'),
        instructions:
            '用户搁置了几部作品。为每部写一句不超过30字的挽回理由，'
            '只能依据给出的标题、标签和评分，不得编造剧情。'
            '每部一行，按序号输出，不要多余文字。',
      );
      lines = parseWinbackLines(reply, picked.length);
    } catch (_) {
      // AI unavailable: local lines below, labelled by
      // their plain metadata wording.
    }
    final body = [
      for (var i = 0; i < picked.length; i++)
        '《${picked[i].title}》${lines[i].isNotEmpty ? lines[i] : localWinbackLine(picked[i])}',
    ].join('\n');
    await UpdateNotificationService.showExternal(
      key: 'winback:${now.millisecondsSinceEpoch}',
      title: S.t('要不要把它们捡回来？'),
      body: body,
    );
    for (final c in picked) {
      notified[c.bangumiId] = now.millisecondsSinceEpoch;
    }
    await GStorage.putSetting(
      SettingsKeys.abandonedWinbackNotifiedJson,
      encodeWinbackNotified(notified),
    );
    return picked.length;
  }
}
