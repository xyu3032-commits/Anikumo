import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
/// B364 (#63): AI season review from real evidence only
/// (history minutes/episodes, score, tags, summary);
/// beyond-evidence claims must be flagged （推测）.
class SeasonReviewInput {
  const SeasonReviewInput({
    required this.subjectId,
    required this.title,
    this.summary = '',
    this.ratingScore = 0,
    this.tags = const [],
    this.totalEpisodes = 0,
    this.watchedEpisodes = 0,
    this.watchedMinutes = 0,
  });
  final int subjectId, totalEpisodes, watchedEpisodes, watchedMinutes;
  final String title, summary;
  final double ratingScore;
  final List<String> tags;
  bool get hasEvidence =>
      title.trim().isNotEmpty &&
      (summary.trim().isNotEmpty || watchedEpisodes > 0 || ratingScore > 0);
}
class SeasonReview {
  const SeasonReview({
    required this.subjectId,
    required this.title,
    required this.text,
    required this.aiGenerated,
    required this.createdMs,
    this.insufficient = false,
    this.degradedFromAi = false,
  });
  final int subjectId, createdMs;
  final String title, text;
  final bool aiGenerated, insufficient, degradedFromAi;
  Map<String, dynamic> toJson() => {
    'id': subjectId,
    'title': title,
    'text': text,
    'ai': aiGenerated,
    'ms': createdMs,
    'insufficient': insufficient,
    'degraded': degradedFromAi,
  };
  static SeasonReview? fromJson(dynamic value) {
    if (value is! Map) return null;
    final id = value['id'] is num ? (value['id'] as num).toInt() : 0;
    final text = value['text']?.toString() ?? '';
    if (id == 0 || text.isEmpty) return null;
    return SeasonReview(
      subjectId: id,
      title: value['title']?.toString() ?? '',
      text: text,
      aiGenerated: value['ai'] == true,
      createdMs: value['ms'] is num ? (value['ms'] as num).toInt() : 0,
      insufficient: value['insufficient'] == true,
      degradedFromAi: value['degraded'] == true,
    );
  }
}
List<SeasonReview> decodeSeasonReviews(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      final seen = <int>{};
      return [
        for (final e in decoded)
          if (SeasonReview.fromJson(e) case final review?)
            if (seen.add(review.subjectId)) review,
      ];
    }
  } catch (_) {}
  return const [];
}
String encodeSeasonReviews(List<SeasonReview> reviews) =>
    jsonEncode([for (final r in reviews.take(100)) r.toJson()]);
/// Pure: watched works with no review and not yet
/// prompted — the one-time inbox prompt candidates.
List<int> seasonReviewPromptCandidates({
  required List<int> watchedIds,
  required Set<int> reviewedIds,
  required Set<int> promptedIds,
}) => [
  for (final id in watchedIds)
    if (id != 0 && !reviewedIds.contains(id) && !promptedIds.contains(id)) id,
];
const String kSeasonReviewInstructions =
    '你在 Anikumo 里为用户写一篇看完一季动画的整季回顾。只能依据用户提供的观看记录、'
    '评分、标签和简介；不要编造具体剧情、台词或角色命运。超出依据的感想推测必须在句首'
    '标明「（推测）」。写成 600-900 字中文长文，分三段：这一季讲了什么（只按简介）、'
    '我的观看足迹（只按记录数字）、值得记住的点与推荐给谁。纯文本，不要 Markdown 标题。';
String buildSeasonReviewPrompt(SeasonReviewInput input) {
  if (!input.hasEvidence) return '';
  final lines = <String>[
    '请为《${input.title.trim()}》写整季回顾，只依据下面资料，超出部分标明「（推测）」。',
  ];
  if (input.totalEpisodes > 0) lines.add('【总集数】${input.totalEpisodes}');
  if (input.watchedEpisodes > 0) {
    lines.add('【我看过的集数】${input.watchedEpisodes}');
  }
  if (input.watchedMinutes > 0) {
    lines.add('【观看时长】约 ${input.watchedMinutes} 分钟');
  }
  if (input.ratingScore > 0) {
    lines.add('【Bangumi 评分】${input.ratingScore.toStringAsFixed(1)}');
  }
  if (input.tags.isNotEmpty) lines.add('【标签】${input.tags.take(8).join('、')}');
  if (input.summary.trim().isNotEmpty) {
    lines.add('【简介】${input.summary.trim()}');
  }
  return lines.join('\n');
}
String buildLocalSeasonReview(SeasonReviewInput input) {
  if (!input.hasEvidence) {
    return S.t('这部作品暂无简介与观看记录，依据不足，无法生成回顾（不编造剧情）。');
  }
  final buffer = StringBuffer()
    ..writeln(S.f('《{}》整季回顾', [input.title.trim()]))
    ..writeln()
    ..writeln(S.t('（本地整理，非 AI 生成）'));
  if (input.summary.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(input.summary.trim());
  }
  buffer.writeln();
  if (input.watchedEpisodes > 0) {
    buffer.writeln(
      S.f('观看足迹：看过 {} 集{}。', [
        input.watchedEpisodes,
        input.watchedMinutes > 0 ? S.f('，约 {} 分钟', [input.watchedMinutes]) : '',
      ]),
    );
  }
  if (input.ratingScore > 0) {
    buffer.writeln(
      S.f('Bangumi 评分 {}。', [input.ratingScore.toStringAsFixed(1)]),
    );
  }
  if (input.tags.isNotEmpty) {
    buffer.writeln(S.f('标签：{}。', [input.tags.take(8).join('、')]));
  }
  return buffer.toString().trim();
}
abstract final class SeasonReviewStore {
  static List<SeasonReview> reviews() =>
      decodeSeasonReviews(readSettingOrDefault(SettingsKeys.seasonReviewsJson));
  static SeasonReview? reviewFor(int subjectId) {
    for (final review in reviews()) {
      if (review.subjectId == subjectId) return review;
    }
    return null;
  }
  static Future<void> _store(SeasonReview review) async {
    final list = [
      review,
      for (final r in reviews())
        if (r.subjectId != review.subjectId) r,
    ];
    await GStorage.putSetting(
      SettingsKeys.seasonReviewsJson,
      encodeSeasonReviews(list),
    );
  }
  static Future<void> delete(int subjectId) async {
    await GStorage.putSetting(
      SettingsKeys.seasonReviewsJson,
      encodeSeasonReviews([
        for (final r in reviews())
          if (r.subjectId != subjectId) r,
      ]),
    );
  }
  static SeasonReviewInput? gatherInput(int subjectId) {
    for (final item in GStorage.collectibles.values) {
      if (item.bangumiItem.id != subjectId) continue;
      final bangumi = item.bangumiItem;
      var episodes = 0;
      var minutes = 0;
      for (final history in GStorage.histories.values) {
        if (history.bangumiItem.id != subjectId) continue;
        episodes += history.progresses.length;
        for (final progress in history.progresses.values) {
          minutes += progress.progress.inMinutes;
        }
      }
      return SeasonReviewInput(
        subjectId: subjectId,
        title: bangumi.nameCn.isNotEmpty ? bangumi.nameCn : bangumi.name,
        summary: bangumi.summary,
        ratingScore: bangumi.ratingScore,
        tags: [for (final tag in bangumi.tags) tag.name],
        totalEpisodes: bangumi.totalEpisodes,
        watchedEpisodes: episodes,
        watchedMinutes: minutes,
      );
    }
    return null;
  }
  static List<SeasonReviewInput> watchedInputs() => [
    for (final item in GStorage.collectibles.values)
      if (item.type == 4) ?gatherInput(item.bangumiItem.id),
  ];
  static Future<SeasonReview> generate(
    SeasonReviewInput input, {
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    SeasonReview make(
      String text,
      bool ai, {
      bool ins = false,
      bool deg = false,
    }) => SeasonReview(
      subjectId: input.subjectId,
      title: input.title,
      text: text,
      aiGenerated: ai,
      createdMs: DateTime.now().millisecondsSinceEpoch,
      insufficient: ins,
      degradedFromAi: deg,
    );
    if (!input.hasEvidence) {
      final review = make(buildLocalSeasonReview(input), false, ins: true);
      await _store(review);
      return review;
    }
    if (AiAssistantService.configured) {
      try {
        final text = await AiAssistantService.generateText(
          buildSeasonReviewPrompt(input),
          instructions: kSeasonReviewInstructions,
          onPreview: onPreview,
          cancelToken: cancelToken,
        );
        if (text.trim().isNotEmpty) {
          final review = make(text.trim(), true);
          await _store(review);
          return review;
        }
      } on AiAssistantException catch (e) {
        if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      } catch (_) {}
    }
    final review = make(buildLocalSeasonReview(input), false, deg: true);
    await _store(review);
    return review;
  }
  /// Launch hook: one inbox prompt, no automatic AI.
  static Future<void> checkAndPrompt() async {
    try {
      final watchedIds = [
        for (final item in GStorage.collectibles.values)
          if (item.type == 4) item.bangumiItem.id,
      ];
      final promptedRaw = readSettingOrDefault(
        SettingsKeys.seasonReviewPromptedIdsJson,
      );
      final prompted = <int>{
        if (promptedRaw.isNotEmpty)
          for (final e in jsonDecode(promptedRaw) as List? ?? const [])
            if (e is num) e.toInt(),
      };
      final candidates = seasonReviewPromptCandidates(
        watchedIds: watchedIds,
        reviewedIds: {for (final r in reviews()) r.subjectId},
        promptedIds: prompted,
      );
      if (candidates.isEmpty) return;
      final input = gatherInput(candidates.first);
      await UpdateNotificationService.showExternal(
        key: 'season-review:${candidates.first}',
        title: S.t('整季回顾可以生成了'),
        body: input == null
            ? S.t('你刚看完一部作品，去「整季回顾」生成回顾长文吧')
            : S.f('《{}》看完了，去「整季回顾」生成回顾长文吧', [input.title]),
      );
      await GStorage.putSetting(
        SettingsKeys.seasonReviewPromptedIdsJson,
        jsonEncode([...prompted, ...candidates].take(500).toList()),
      );
    } catch (_) {}
  }
}
