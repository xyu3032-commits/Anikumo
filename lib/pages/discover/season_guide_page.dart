import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/collect/rating_prediction.dart';
import 'package:anikumo/services/discover/season_guide.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B370 (#18): season guide — this season's calendar
/// ranked by taste (rating prediction, else community
/// score), local reason per row, optional AI one-liners
/// on demand (failure keeps the local reasons).
class SeasonGuidePage extends StatefulWidget {
  const SeasonGuidePage({super.key});

  @override
  State<SeasonGuidePage> createState() => _SeasonGuidePageState();
}

class _SeasonGuidePageState extends State<SeasonGuidePage> {
  List<SeasonGuideEntry>? _entries;
  Map<int, String> _aiReasons = const {};
  bool _failed = false;
  bool _aiBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final calendar = await BangumiApi.getCalendar();
      final items = [for (final day in calendar) ...day];
      if (!mounted) return;
      setState(
        () => _entries = rankSeasonGuide(
          items,
          rated: ratedSamplesFromLocal(),
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _generateAi() async {
    final entries = _entries;
    if (entries == null || entries.isEmpty || _aiBusy) return;
    setState(() => _aiBusy = true);
    try {
      final top = entries.take(15).toList();
      final reply = await AiAssistantService.generateText(
        seasonGuideAiPrompt(top),
        instructions: '你是新番导视编辑，只依据给定标签与评分写推荐语。',
      );
      final parsed = parseSeasonGuideAiReply(reply, {
        for (final e in top) e.item.id,
      });
      if (!mounted) return;
      setState(() => _aiReasons = parsed);
      if (parsed.isEmpty) {
        AnikumoDialog.showToast(message: S.t('AI 推荐语生成失败，已保留本地理由。'));
      }
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('AI 推荐语生成失败，已保留本地理由。'));
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final entries = _entries;
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('季度新番导视')),
              actions: [
                IconButton(
                  tooltip: S.t('生成AI推荐语'),
                  icon: _aiBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.auto_awesome_outlined),
                  onPressed: _aiBusy ? null : _generateAi,
                ),
              ],
            ),
            body: SafeArea(
              child: _failed
                  ? _center(theme, S.t('本季新番加载失败，请稍后重试。'))
                  : entries == null
                  ? const Center(child: CircularProgressIndicator())
                  : entries.isEmpty
                  ? _center(theme, S.t('本季暂无新番数据。'))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            entries.first.predicted
                                ? S.t('按你的打分习惯预测排序，点右上角生成 AI 推荐语。')
                                : S.t('评分数据不足，暂按社区评分排序；多给看过的作品打分后会按口味排序。'),
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        for (final entry in entries)
                          _row(theme, entry),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _center(ThemeData theme, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, style: theme.textTheme.bodyMedium),
    ),
  );

  Widget _row(ThemeData theme, SeasonGuideEntry entry) {
    final reason =
        _aiReasons[entry.item.id] ??
        (entry.matchedTags.isNotEmpty
            ? S.f('含你喜欢的标签：{}', [
                entry.matchedTags.take(3).join('、'),
              ])
            : entry.item.ratingScore > 0
            ? S.f('社区评分 {}', [
                entry.item.ratingScore.toStringAsFixed(1),
              ])
            : S.t('本季新番，暂无评分'));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: NetworkImgLayer(
          src: entry.item.images['large']?.toString() ?? '',
          width: 45,
          height: 60,
          fit: BoxFit.cover,
        ),
      ),
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (entry.score > 0)
            entry.predicted
                ? S.f('预测你会打 {}', [entry.score.toStringAsFixed(1)])
                : S.f('社区评分 {}', [entry.score.toStringAsFixed(1)]),
          reason,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () =>
          context.pushNamed('/info/', arguments: entry.item),
    );
  }
}
