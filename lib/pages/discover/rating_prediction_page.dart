import 'package:flutter/material.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/services/collect/rating_prediction.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B365 (#66): predicted scores for 想看 titles, from
/// the user's own local ratings. The basis (sample
/// count, personal bias, matched tags) is shown on
/// every row; too little data shows an honest empty
/// state instead of a guess.
class RatingPredictionPage extends StatelessWidget {
  const RatingPredictionPage({super.key});

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('评分预测'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final ratedCount = ratedSamplesFromLocal().length;
    final predictions = predictForWantToWatch();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('评分预测')),
            ),
            body: SafeArea(
              child: ratedCount < ratingPredictionMinSamples
                  ? _empty(
                      theme,
                      S.f('已评分 {} 部，至少评 {} 部才能预测你的口味。先去给看过的作品打分吧。', [
                        ratedCount,
                        ratingPredictionMinSamples,
                      ]),
                    )
                  : predictions.isEmpty
                  ? _empty(theme, S.t('想看列表里没有未评分的作品。'))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            S.f('依据你评过的 {} 部作品本地推算，不联网。', [ratedCount]),
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        for (final item in predictions)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: NetworkImgLayer(
                                src: item.image,
                                width: 45,
                                height: 60,
                                fit: BoxFit.cover,
                              ),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                if (item.communityScore > 0)
                                  S.f('社区评分 {}', [
                                    item.communityScore.toStringAsFixed(1),
                                  ]),
                                if (item.prediction.matchedTags.isNotEmpty)
                                  S.f('你喜欢的标签：{}', [
                                    item.prediction.matchedTags
                                        .take(3)
                                        .join('、'),
                                  ]),
                                S.f('把握 {}%', [
                                  (item.prediction.confidence * 100).round(),
                                ]),
                              ].join(' · '),
                              maxLines: 2,
                            ),
                            trailing: Text(
                              item.prediction.score.toStringAsFixed(1),
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: ImmersivePalette.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _empty(ThemeData theme, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        text,
        style: theme.textTheme.bodyLarge,
        textAlign: TextAlign.center,
      ),
    ),
  );
}
