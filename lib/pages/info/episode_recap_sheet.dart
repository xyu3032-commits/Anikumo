import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/anime/episode_recap.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Batch 303 (#5): 前情提要 sheet from the detail page.
/// Generates (or reuses the cache) a recap bounded by
/// the watched episode count; AI-written only when the
/// user configured an endpoint, otherwise the labelled
/// local composition.
class EpisodeRecapSheet extends StatefulWidget {
  const EpisodeRecapSheet({
    super.key,
    required this.bangumiItem,
    required this.watchedEpisodes,
  });

  final BangumiItem bangumiItem;
  final int watchedEpisodes;

  static void show(
    BuildContext context, {
    required BangumiItem bangumiItem,
    required int watchedEpisodes,
  }) {
    showAdaptiveBottomSheet<void>(
      immersive: true,
      context: context,
      maxHeightFactor: 0.85,
      builder: (_) => EpisodeRecapSheet(
        bangumiItem: bangumiItem,
        watchedEpisodes: watchedEpisodes,
      ),
    );
  }

  @override
  State<EpisodeRecapSheet> createState() => _EpisodeRecapSheetState();
}

class _EpisodeRecapSheetState extends State<EpisodeRecapSheet> {
  RecapResult? _result;
  bool _loading = true;

  String get _title => widget.bangumiItem.nameCn.isNotEmpty
      ? widget.bangumiItem.nameCn
      : widget.bangumiItem.name;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  Future<void> _generate({bool force = false}) async {
    setState(() => _loading = true);
    var episodes = const <RecapEpisode>[];
    try {
      final list = await BangumiApi.getBangumiEpisodesByID(
        widget.bangumiItem.id,
      );
      episodes = [
        for (final e in list)
          if (e.type == 0)
            RecapEpisode(
              episode: e.episode,
              name: e.nameCn.isNotEmpty ? e.nameCn : e.name,
            ),
      ];
    } catch (_) {}
    final result = await EpisodeRecapService.generate(
      RecapInput(
        subjectId: widget.bangumiItem.id,
        title: _title,
        summary: widget.bangumiItem.summary,
        watchedEpisodes: widget.watchedEpisodes,
        episodes: episodes,
      ),
      force: force,
    );
    if (!mounted) return;
    setState(() {
      _result = result;
      _loading = false;
    });
  }

  Future<void> _configureAi() async {
    final endpoint = TextEditingController(
      text: readSettingOrDefault(SettingsKeys.aiRecapEndpoint),
    );
    final apiKey = TextEditingController(
      text: readSettingOrDefault(SettingsKeys.aiRecapApiKey),
    );
    final model = TextEditingController(
      text: readSettingOrDefault(SettingsKeys.aiRecapModel),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('AI 接口设置')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                S.t('填入你自己的 AI 接口（OpenAI 兼容格式）后，前情提要由 AI 生成；不填则用本地拼接。密钥只保存在本机。'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: endpoint,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: S.t('接口地址'),
                  hintText: 'https://api.example.com/v1',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: apiKey,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: S.t('密钥'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: model,
                decoration: InputDecoration(
                  labelText: S.t('模型名'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (saved == true) {
      await GStorage.putSetting(
        SettingsKeys.aiRecapEndpoint,
        endpoint.text.trim(),
      );
      await GStorage.putSetting(
        SettingsKeys.aiRecapApiKey,
        apiKey.text.trim(),
      );
      await GStorage.putSetting(SettingsKeys.aiRecapModel, model.text.trim());
      if (mounted) await _generate(force: true);
    }
    endpoint.dispose();
    apiKey.dispose();
    model.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final result = _result;
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('前情提要')),
              actions: [
                IconButton(
                  tooltip: S.t('AI 接口设置'),
                  onPressed: _configureAi,
                  icon: const Icon(AnikumoIcons.tune_rounded),
                ),
                IconButton(
                  tooltip: S.t('重新生成'),
                  onPressed: _loading ? null : () => _generate(force: true),
                  icon: const Icon(AnikumoIcons.refresh_rounded),
                ),
              ],
            ),
            body: SafeArea(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                      children: [
                        Text(
                          _title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Chip(
                              label: Text(
                                result?.aiGenerated == true
                                    ? S.t('AI 生成')
                                    : S.t('本地拼接 · 非 AI 生成'),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              widget.watchedEpisodes > 0
                                  ? S.f('回顾到第{}集', [
                                      widget.watchedEpisodes,
                                    ])
                                  : S.t('尚未开始观看'),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SelectableText(
                          result?.text ?? '',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            height: 1.7,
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
}
