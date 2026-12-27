import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B359 (#44): AI watch companion — ask about a meme/setting in
/// the episode currently playing. Evidence is only the work
/// synopsis, episode label, danmaku high-frequency terms and a
/// subtitle excerpt (same sources as the episode summary).
/// Hard rules in the prompt: no spoilers beyond this episode,
/// no invented canon; with no evidence the AI is never called.
class WatchCompanionInput {
  const WatchCompanionInput({
    required this.title,
    required this.episodeLabel,
    required this.question,
    this.summary = '',
    this.danmakuWords = const [],
    this.subtitleExcerpt = '',
    this.positionLabel = '',
  });

  final String title;
  final String episodeLabel;
  final String question;
  final String summary;
  final List<String> danmakuWords;
  final String subtitleExcerpt;

  /// e.g. "12:34" playback position when asked; may be empty.
  final String positionLabel;
}

class WatchCompanionResult {
  const WatchCompanionResult({
    required this.text,
    required this.aiGenerated,
    this.insufficient = false,
    this.degradedFromAi = false,
  });

  final String text;
  final bool aiGenerated;
  final bool insufficient;
  final bool degradedFromAi;
}

bool hasWatchCompanionEvidence(WatchCompanionInput input) =>
    input.summary.trim().isNotEmpty ||
    input.danmakuWords.any((w) => w.trim().isNotEmpty) ||
    input.subtitleExcerpt.trim().isNotEmpty;

const String kWatchCompanionInstructions =
    '你是 Anikumo 的陪看助手，用户正在看一集动画，随时问你本集的梗、设定或看不懂的地方。'
    '只能依据用户提供的资料回答：资料里没有的剧情、角色、设定一律不要编造或猜测，'
    '不知道就直说依据不足。绝对不要剧透本集之后的内容，也不要提及后续集数的发展。'
    '输出纯文本，用中文，150 字以内，不要标题，不要 Markdown。';

/// Prompt from evidence + question; '' when no evidence or no
/// question, so callers skip the AI call. Pure.
String buildWatchCompanionPrompt(WatchCompanionInput input) {
  if (!hasWatchCompanionEvidence(input)) return '';
  if (input.question.trim().isEmpty) return '';
  final lines = <String>[
    '我正在看动画《${input.title}》的${input.episodeLabel}'
        '${input.positionLabel.trim().isEmpty ? '' : '，看到 ${input.positionLabel.trim()} 附近'}。',
    '只依据下面列出的资料回答，不要剧透本集之后的内容；资料不足就直说依据不足。',
  ];
  if (input.summary.trim().isNotEmpty) {
    lines.add('【作品简介】${input.summary.trim()}');
  }
  final words = [
    for (final w in input.danmakuWords)
      if (w.trim().isNotEmpty) w.trim(),
  ];
  if (words.isNotEmpty) lines.add('【本集弹幕高频词】${words.join('、')}');
  if (input.subtitleExcerpt.trim().isNotEmpty) {
    lines.add('【本集字幕节选】${input.subtitleExcerpt.trim()}');
  }
  lines.add('【我的问题】${input.question.trim()}');
  return lines.join('\n');
}

String buildLocalWatchCompanion(WatchCompanionInput input) {
  if (!hasWatchCompanionEvidence(input)) {
    return S.t('本集暂无简介、弹幕或字幕，依据不足，无法回答（不编造设定）。');
  }
  final buffer = StringBuffer()
    ..writeln('《${input.title.trim()}》${input.episodeLabel.trim()}');
  if (input.summary.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..writeln(S.t('作品简介'))
      ..write(input.summary.trim());
  }
  final words = [
    for (final w in input.danmakuWords)
      if (w.trim().isNotEmpty) w.trim(),
  ];
  if (words.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln()
      ..writeln(S.t('本集弹幕高频词'))
      ..write(words.join('、'));
  }
  return buffer.toString().trim();
}

abstract final class WatchCompanionService {
  static Future<WatchCompanionResult> ask(
    WatchCompanionInput input, {
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    if (!hasWatchCompanionEvidence(input)) {
      return WatchCompanionResult(
        text: buildLocalWatchCompanion(input),
        aiGenerated: false,
        insufficient: true,
      );
    }
    if (AiAssistantService.configured) {
      try {
        final text = await AiAssistantService.generateText(
          buildWatchCompanionPrompt(input),
          instructions: kWatchCompanionInstructions,
          onPreview: onPreview,
          cancelToken: cancelToken,
        );
        if (text.trim().isNotEmpty) {
          return WatchCompanionResult(text: text.trim(), aiGenerated: true);
        }
      } on AiAssistantException catch (e) {
        if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      } catch (_) {}
    }
    return WatchCompanionResult(
      text: buildLocalWatchCompanion(input),
      aiGenerated: false,
      degradedFromAi: true,
    );
  }
}
