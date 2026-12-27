import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/collect/rating_prediction.dart';

/// B370 (#18): season guide. This season's calendar
/// titles ranked by taste: the B365 rating prediction
/// when the user has rated enough, otherwise community
/// score. Every row carries its basis; the AI one-liner
/// is optional and falls back to a local reason built
/// from matched tags / community score — never invented
/// plot claims.

class SeasonGuideEntry {
  const SeasonGuideEntry({
    required this.item,
    required this.score,
    required this.predicted,
    required this.matchedTags,
    required this.localReason,
  });

  final BangumiItem item;

  /// Predicted user score, or community score fallback.
  final double score;
  final bool predicted;
  final List<String> matchedTags;
  final String localReason;

  String get title =>
      item.nameCn.isNotEmpty ? item.nameCn : item.name;
}

/// Pure ranking over already-fetched calendar items.
List<SeasonGuideEntry> rankSeasonGuide(
  List<BangumiItem> items, {
  required List<RatedSample> rated,
}) {
  final seen = <int>{};
  final entries = <SeasonGuideEntry>[];
  for (final item in items) {
    if (item.id <= 0 || !seen.add(item.id)) continue;
    final tags = [for (final t in item.tags) t.name];
    final prediction = predictUserRating(
      rated: rated,
      candidateTags: tags,
      candidateCommunityScore: item.ratingScore,
    );
    final matched = prediction?.matchedTags ?? const <String>[];
    entries.add(
      SeasonGuideEntry(
        item: item,
        score: prediction?.score ?? item.ratingScore,
        predicted: prediction != null,
        matchedTags: matched,
        localReason: matched.isNotEmpty
            ? '含你喜欢的标签：${matched.take(3).join('、')}'
            : item.ratingScore > 0
            ? '社区评分 ${item.ratingScore.toStringAsFixed(1)}'
            : '本季新番，暂无评分',
      ),
    );
  }
  entries.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0
        ? byScore
        : b.item.votes.compareTo(a.item.votes);
  });
  return entries;
}

/// Prompt for one AI line per title; the model must
/// answer `id|理由` lines and may only use the given
/// tags/scores (no plot invention).
String seasonGuideAiPrompt(List<SeasonGuideEntry> entries) {
  final lines = [
    for (final e in entries)
      '${e.item.id}|${e.title}|标签:${e.item.tags.map((t) => t.name).take(6).join(',')}'
          '|社区分:${e.item.ratingScore.toStringAsFixed(1)}'
          '${e.matchedTags.isEmpty ? '' : '|用户喜欢:${e.matchedTags.take(3).join(',')}'}',
  ];
  return '为下面每部本季新番写一句推荐理由，只能依据给出的标签与评分，'
      '不要编造剧情。每行格式：id|一句话。\n${lines.join('\n')}';
}

/// Pure parse of the AI reply; unknown ids and empty
/// reasons are dropped.
Map<int, String> parseSeasonGuideAiReply(
  String reply,
  Set<int> validIds,
) {
  final out = <int, String>{};
  for (final line in reply.split('\n')) {
    final sep = line.indexOf('|');
    if (sep <= 0) continue;
    final id = int.tryParse(line.substring(0, sep).trim());
    final reason = line.substring(sep + 1).trim();
    if (id == null || reason.isEmpty || !validIds.contains(id)) {
      continue;
    }
    out[id] = reason.length > 80 ? reason.substring(0, 80) : reason;
  }
  return out;
}
