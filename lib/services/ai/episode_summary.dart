import 'dart:async';

import 'package:dio/dio.dart';

import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/danmaku/danmaku_word_cloud.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart'
    show SubtitleCue, stripSubtitleMarkup;

/// Batch 321 (#4): AI 一集总结 — pure prompt/local logic plus
/// the service that rides the existing assistant rotation
/// (user key → relay 6.1 → FreeAI → vireonix direct).
///
/// Evidence is only what is actually on hand this episode:
/// the work synopsis, the episode's high-frequency danmaku
/// terms, and a subtitle excerpt when one is mounted. With
/// no evidence the service never calls AI — it says so and
/// fabricates nothing. Any AI failure degrades to a labelled
/// local composition (non-AI).
class EpisodeSummaryInput {
  const EpisodeSummaryInput({
    required this.title,
    required this.episodeLabel,
    this.summary = '',
    this.danmakuWords = const [],
    this.subtitleExcerpt = '',
  });

  final String title;
  final String episodeLabel;
  final String summary;
  final List<String> danmakuWords;
  final String subtitleExcerpt;
}

class EpisodeSummaryResult {
  const EpisodeSummaryResult({
    required this.text,
    required this.aiGenerated,
    this.insufficient = false,
    this.degradedFromAi = false,
  });

  final String text;
  final bool aiGenerated;

  /// No synopsis / danmaku / subtitle at all — AI was skipped.
  final bool insufficient;

  /// Evidence existed and the AI channel was tried, but failed.
  final bool degradedFromAi;
}

const int kEpisodeSummaryMaxWords = 12;
const int kEpisodeSummarySubtitleBudget = 1200;

/// Top danmaku terms for the episode (bigrams via the same
/// word cloud used by the player). Pure.
List<String> episodeSummaryDanmakuWords(
  Iterable<DanmakuEntry> entries, {
  int limit = kEpisodeSummaryMaxWords,
}) {
  if (limit <= 0) return const [];
  return [
    for (final item in danmakuWordCloud(entries, limit: limit)) item.word,
  ];
}

/// Flattens parsed subtitle cues into a bounded plain-text
/// excerpt (markup stripped, one cue per line). Pure.
String buildSubtitleExcerpt(
  Iterable<SubtitleCue> cues, {
  int maxChars = kEpisodeSummarySubtitleBudget,
}) {
  if (maxChars <= 0) return '';
  final buffer = StringBuffer();
  for (final cue in cues) {
    final text = stripSubtitleMarkup(cue.text)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) continue;
    if (buffer.length + text.length > maxChars) break;
    buffer.writeln(text);
  }
  return buffer.toString().trim();
}

/// True when at least one evidence source has content. Pure.
bool hasEpisodeSummaryEvidence(EpisodeSummaryInput input) =>
    input.summary.trim().isNotEmpty ||
    input.danmakuWords.any((w) => w.trim().isNotEmpty) ||
    input.subtitleExcerpt.trim().isNotEmpty;

/// System instructions for the free-text episode summary.
/// Pure.
const String kEpisodeSummaryInstructions =
    '你是 Anikumo 的追番助手，负责根据用户提供的资料总结一集动画。'
    '只能依据用户给出的资料写作：资料里没有的剧情、角色、设定一律不要编造或猜测。'
    '如果资料不足以概括本集，请直接说明资料不足、无法总结。'
    '输出纯文本自然段，用中文，200 字以内，不要标题，不要 Markdown。';

/// The prompt assembled from whatever evidence exists. Returns
/// '' when there is no evidence, so callers skip the AI call
/// and show the honest insufficient notice. Pure.
String buildEpisodeSummaryPrompt(EpisodeSummaryInput input) {
  if (!hasEpisodeSummaryEvidence(input)) return '';
  final lines = <String>[
    '请总结动画《${input.title}》的${input.episodeLabel}。',
    '只依据下面列出的资料，不要编造资料中没有的剧情、角色或设定；资料不足就直说资料不足。',
  ];
  if (input.summary.trim().isNotEmpty) {
    lines.add('【作品简介】${input.summary.trim()}');
  }
  final words = [
    for (final w in input.danmakuWords)
      if (w.trim().isNotEmpty) w.trim(),
  ];
  if (words.isNotEmpty) {
    lines.add('【本集弹幕高频词】${words.join('、')}');
  }
  if (input.subtitleExcerpt.trim().isNotEmpty) {
    lines.add('【本集字幕节选】${input.subtitleExcerpt.trim()}');
  }
  lines.add('请用中文写一段自然的本集总结，200 字以内，不要加标题。');
  return lines.join('\n');
}

/// Local non-AI composition: lists only the evidence that
/// exists, labelled as non-AI by the UI. Pure.
String buildLocalEpisodeSummary(EpisodeSummaryInput input) {
  if (!hasEpisodeSummaryEvidence(input)) {
    return S.t('本集暂无简介、弹幕或字幕，依据不足，无法总结（不编造剧情）。');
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
  if (input.subtitleExcerpt.trim().isNotEmpty) {
    buffer
      ..writeln()
      ..writeln()
      ..writeln(S.t('本集字幕节选'))
      ..write(input.subtitleExcerpt.trim());
  }
  return buffer.toString().trim();
}

abstract final class EpisodeSummaryService {
  /// AI first (through the assistant's existing rotation),
  /// then honest degradation:
  /// - no evidence → insufficient notice, zero network calls;
  /// - AI failed → local labelled composition (`degradedFromAi`);
  /// - cancellation propagates as [AiAssistantException].
  static Future<EpisodeSummaryResult> generate(
    EpisodeSummaryInput input, {
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    if (!hasEpisodeSummaryEvidence(input)) {
      return EpisodeSummaryResult(
        text: buildLocalEpisodeSummary(input),
        aiGenerated: false,
        insufficient: true,
      );
    }
    if (AiAssistantService.configured) {
      try {
        final text = await AiAssistantService.generateText(
          buildEpisodeSummaryPrompt(input),
          instructions: kEpisodeSummaryInstructions,
          onPreview: onPreview,
          cancelToken: cancelToken,
        );
        if (text.trim().isNotEmpty) {
          return EpisodeSummaryResult(
            text: text.trim(),
            aiGenerated: true,
          );
        }
      } on AiAssistantException catch (e) {
        if (e.kind == AiAssistantErrorKind.cancelled) rethrow;
      } catch (_) {
        // Fall through to the labelled local composition.
      }
    }
    return EpisodeSummaryResult(
      text: buildLocalEpisodeSummary(input),
      aiGenerated: false,
      degradedFromAi: true,
    );
  }
}
