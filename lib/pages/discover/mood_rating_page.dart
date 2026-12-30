import 'package:flutter/material.dart';

import 'package:anikumo/pages/discover/bangumi_picker.dart';
import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/stats/mood_genre.dart';
import 'package:anikumo/services/stats/mood_log.dart';
import 'package:anikumo/services/stats/mood_rating_correlation.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B385 (#31): mood vs my ratings — Pearson r over
/// per-work mean mood vs user rating (anime 1..10,
/// manga stars rescaled x2), high/low rating group
/// mean mood, and entry-level mean rating behind
/// positive vs negative moods. Sample sizes are
/// always shown; below kMoodRatingMinWorks paired
/// works no coefficient is presented. [entries] are
/// the diary page's already privacy-filtered list.
class MoodRatingPage extends StatelessWidget {
  const MoodRatingPage({super.key, required this.entries});

  final List<MoodEntry> entries;

  String _num(double? v, {int digits = 2}) =>
      v == null ? '—' : v.toStringAsFixed(digits);

  String _verdict(MoodRatingAnalysis a) => switch (a.strength) {
    MoodRatingStrength.insufficient => S.f(
      '样本不足：同时有心情记录和评分的作品只有 {} 部，至少 {} 部才计算相关系数。继续记录和评分后再来看。',
      [a.pairedWorks, kMoodRatingMinWorks],
    ),
    MoodRatingStrength.noVariance => S.t('心情或评分几乎没有变化（例如都打了同一个分），算不出相关系数。'),
    MoodRatingStrength.strong =>
      a.pearson! >= 0 ? S.t('心情越好，评分明显越高（强正相关）。') : S.t('心情越好，评分反而明显越低（强负相关）。'),
    MoodRatingStrength.moderate =>
      a.pearson! >= 0
          ? S.t('心情越好，评分倾向于越高（中等正相关）。')
          : S.t('心情越好，评分倾向于越低（中等负相关）。'),
    MoodRatingStrength.weak => S.t('心情和评分关系很弱，基本看不出规律。'),
  };

  @override
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('情绪与评分关联'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    // B387 (low): totals re-filter here too — entries
    // were filtered when the diary built them, but the
    // space may have locked since, and the rating maps
    // still carry hidden works.
    final hidden = PrivacySpace.hiddenChecker();
    // Manga mood keys are bare 'source:id'; hidden keys
    // carry the zone prefix.
    String normalize(String workKey) {
      if (workKey.startsWith('bangumi:')) {
        return 'anime:${workKey.substring(8)}';
      }
      if (workKey.startsWith('anime:') ||
          workKey.startsWith('manga:') ||
          workKey.startsWith('novel:') ||
          workKey.startsWith('film:') ||
          workKey.startsWith('diary:')) {
        return workKey;
      }
      return 'manga:$workKey';
    }
    final a = analyzeMoodRating(
      [
        for (final e in entries)
          if (!hidden(normalize(e.workKey))) e,
      ],
      animeRatings: {
        for (final e in LocalRatings.all().entries)
          if (!hidden('anime:${e.key}')) e.key: e.value,
      },
      mangaStars: {
        for (final e in MangaExtrasStore.loadRatings().entries)
          if (!hidden('manga:${e.key}')) e.key: e.value.stars,
      },
    );
    // B394 (#29): mood x genre, tags from the same
    // privacy-filtered candidate set; hidden works
    // contribute neither mood nor tags.
    final genre = analyzeMoodGenres(
      [
        for (final e in entries)
          if (!hidden(normalize(e.workKey))) e,
      ],
      tagsByWorkKey: {
        for (final item in loadBangumiCandidates())
          if (!hidden('anime:${item.id}'))
            'anime:${item.id}': [for (final t in item.tags) t.name],
      },
    );
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          Widget row(String label, String value) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(child: Text(label)),
                Text(
                  value,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          );
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('情绪与评分关联')),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Text(_verdict(a), style: theme.textTheme.titleMedium),
                  const SizedBox(height: 16),
                  Text(
                    S.t('样本'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  row(S.t('同时有心情与评分的作品'), S.f('{} 部', [a.pairedWorks])),
                  row(S.t('配对的心情记录'), S.f('{} 条', [a.pairedEntries])),
                  row(S.t('心情记录总数'), S.f('{} 条', [a.totalMoodEntries])),
                  row(S.t('已评分作品'), S.f('{} 部', [a.ratedWorks])),
                  row(S.t('无评分可配对的心情记录'), S.f('{} 条', [a.unmatchedEntries])),
                  const Divider(height: 32),
                  Text(
                    S.t('相关系数'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  row(
                    S.t('Pearson 相关系数 r'),
                    a.pearson == null ? '—' : _num(a.pearson),
                  ),
                  const Divider(height: 32),
                  Text(
                    S.t('高分与低分作品的心情'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  row(
                    S.f('评分 ≥8 的作品（{} 部）平均心情', [a.highCount]),
                    _num(a.highMeanMood),
                  ),
                  row(
                    S.f('评分 ≤5 的作品（{} 部）平均心情', [a.lowCount]),
                    _num(a.lowMeanMood),
                  ),
                  const Divider(height: 32),
                  Text(
                    S.t('好心情与坏心情背后的评分'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  row(
                    S.f('正向心情记录（{} 条）对应平均评分', [a.positiveEntries]),
                    _num(a.positiveMeanRating, digits: 1),
                  ),
                  row(
                    S.f('负向心情记录（{} 条）对应平均评分', [a.negativeEntries]),
                    _num(a.negativeMeanRating, digits: 1),
                  ),
                  const Divider(height: 32),
                  Text(
                    S.t('情绪与题材关联'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (genre.insufficient)
                    Text(
                      S.f(
                        '样本不足：有题材信息的心情作品 {} 部；同一题材至少 {} 部且平均心情明显为正才推荐，继续记录后再来看。',
                        [genre.pairedWorks, kMoodGenreMinWorks],
                      ),
                      style: theme.textTheme.bodyMedium,
                    )
                  else
                    Text(
                      S.f('心情好时常看的题材：{}', [
                        genre.recommended
                            .take(3)
                            .map((g) => g.tag)
                            .join('、'),
                      ]),
                      style: theme.textTheme.bodyMedium,
                    ),
                  for (final stat in genre.stats.take(6))
                    row(
                      S.f('{}（{} 部 · {} 条）', [
                        stat.tag,
                        stat.works,
                        stat.entries,
                      ]),
                      _num(stat.meanMood),
                    ),
                  if (genre.unmatchedEntries > 0)
                    Text(
                      S.f('另有 {} 条心情记录的作品没有题材信息，未参与题材统计。', [
                        genre.unmatchedEntries,
                      ]),
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 16),
                  Text(
                    S.t(
                      '口径：以作品为单位，每部作品的心情先取平均再与评分算相关，避免长篇作品刷屏；'
                      '动漫评分为 1–10 分，漫画星级按 ×2 换算到 10 分制；'
                      '影视、小说与手动日记没有评分库，不参与配对。'
                      '心情分 -2 到 2。相关不等于因果，样本越少结论越不可靠。',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
