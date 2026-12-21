import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B328 (#19): AI 选集导演 — recommends where to start,
/// what may be skipped and must-watch episodes, riding
/// the existing assistant rotation (user key → relay →
/// FreeAI → vireonix direct). Evidence is only episode
/// count/titles, synopsis, rating and watch progress;
/// with no evidence AI is never called and nothing is
/// fabricated. AI failure degrades to a labelled local
/// composition (non-AI).
class DirectorEpisode {
const DirectorEpisode({required this.episode, this.name = ''});

final int episode;
final String name;
}

class EpisodeDirectorInput {
const EpisodeDirectorInput({
required this.title,
this.totalEpisodes = 0,
this.summary = '',
this.ratingScore = 0,
this.votes = 0,
this.watchedEpisodes = 0,
this.episodes = const [],
});

final String title;
final int totalEpisodes;
final String summary;
final double ratingScore;
final int votes;
final int watchedEpisodes;
final List<DirectorEpisode> episodes;

int get effectiveTotal => totalEpisodes > 0
? totalEpisodes
: episodes.fold(0, (m, e) => e.episode > m? e.episode: m);
}

class EpisodeDirectorResult {
const EpisodeDirectorResult({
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

/// Evidence = synopsis or episode list/titles. Rating or
/// progress alone cannot justify skip/must-watch advice.
/// Pure.
bool hasEpisodeDirectorEvidence(EpisodeDirectorInput input) =>
input.summary.trim().isNotEmpty ||
input.episodes.any((e) => e.name.trim().isNotEmpty) ||
input.effectiveTotal > 0;

const String kEpisodeDirectorInstructions =
'你是 Anikumo 的选集导演，负责根据用户提供的资料给出观看顺序建议。'
'只能依据用户给出的资料：资料里没有的剧情、集数内容一律不要编造或猜测；'
'没有把握判断可跳过或必看时，明确说依据不足、不要硬编。'
'输出纯文本，用中文，分三部分：从哪集开始、可跳过、必看集；不要 Markdown 标题。';

const int kDirectorMaxEpisodeTitles = 60;

/// Prompt from available evidence; '' when insufficient so
/// callers skip AI. Pure.
String buildEpisodeDirectorPrompt(EpisodeDirectorInput input) {
if (!hasEpisodeDirectorEvidence(input)) return '';
final lines = <String>[
'请为动画《${input.title}》做选集导演建议：从哪集开始看、哪些集可跳过、哪些是必看集。',
'只依据下面列出的资料，不要编造资料中没有的剧情；判断不了就直说依据不足。',
];
if (input.effectiveTotal > 0) {
lines.add('${input.effectiveTotal}');
}
if (input.summary.trim().isNotEmpty) {
lines.add('${input.summary.trim()}');
}
if (input.ratingScore > 0) {
lines.add(
'${input.ratingScore.toStringAsFixed(1)}'
'${input.votes > 0? '（${input.votes} 人评分）': ''}',
);
}
lines.add(
input.watchedEpisodes > 0
? '已看到第 ${input.watchedEpisodes} 集'
: '尚未开始观看',
);
final titled = [
for (final e in input.episodes)
if (e.name.trim().isNotEmpty) '第${e.episode}集 ${e.name.trim()}',
].take(kDirectorMaxEpisodeTitles).toList();
if (titled.isNotEmpty) {
lines.add('${titled.join('；')}');
}
lines.add('请用中文分三部分输出：从哪集开始、可跳过、必看集；每部分一两句说明依据。');
return lines.join('\n');
}

/// Local non-AI composition: only restates known facts and
/// the conservative default (start at 1 / continue), no
/// invented skip or must-watch claims. Pure.
String buildLocalEpisodeDirector(EpisodeDirectorInput input) {
if (!hasEpisodeDirectorEvidence(input)) {
return S.t('暂无简介与集数资料，依据不足，无法给出选集建议（不编造剧情）。');
}
final buffer = StringBuffer()..writeln('《${input.title.trim()}》');
if (input.effectiveTotal > 0) {
buffer.writeln(S.f('共 {} 集', [input.effectiveTotal]));
}
if (input.ratingScore > 0) {
buffer.writeln(
S.f('评分 {}', [input.ratingScore.toStringAsFixed(1)]),
);
}
buffer.writeln(
input.watchedEpisodes > 0
? S.f('已看到第 {} 集，建议从下一集继续。', [input.watchedEpisodes])
: S.t('尚未开始观看，建议从第 1 集开始。'),
);
buffer.write(S.t('无 AI 判断时不臆测可跳过或必看集。'));
return buffer.toString().trim();
}

abstract final class EpisodeDirectorService {
static Future<EpisodeDirectorResult> generate(
EpisodeDirectorInput input, {
void Function(String preview)? onPreview,
CancelToken? cancelToken,
}) async {
if (!hasEpisodeDirectorEvidence(input)) {
return EpisodeDirectorResult(
text: buildLocalEpisodeDirector(input),
aiGenerated: false,
insufficient: true,
);
}
if (AiAssistantService.configured) {
try {
final text = await AiAssistantService.generateText(
buildEpisodeDirectorPrompt(input),
instructions: kEpisodeDirectorInstructions,
onPreview: onPreview,
cancelToken: cancelToken,
);
if (text.trim().isNotEmpty) {
return EpisodeDirectorResult(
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
return EpisodeDirectorResult(
text: buildLocalEpisodeDirector(input),
aiGenerated: false,
degradedFromAi: true,
);
}
}
