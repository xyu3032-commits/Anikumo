import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/episode_director.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B328 (#19): AI 选集导演 sheet from the detail page.
/// Waiting/cancel/copy mirror the episode summary sheet.
class EpisodeDirectorSheet extends StatefulWidget {
  const EpisodeDirectorSheet({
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
      builder: (_) => EpisodeDirectorSheet(
        bangumiItem: bangumiItem,
        watchedEpisodes: watchedEpisodes,
      ),
    );
  }

  @override
  State<EpisodeDirectorSheet> createState() => _EpisodeDirectorSheetState();
}

class _EpisodeDirectorSheetState extends State<EpisodeDirectorSheet> {
  CancelToken? _cancelToken;
  Timer? _ticker;
  int _waitedSeconds = 0;
  bool _running = false;
  String _preview = '';
  EpisodeDirectorResult? _result;
  String? _errorKey;

  String get _title => widget.bangumiItem.nameCn.isNotEmpty
      ? widget.bangumiItem.nameCn
      : widget.bangumiItem.name;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<EpisodeDirectorInput> _buildInput() async {
    var episodes = const <DirectorEpisode>[];
    try {
      final list = await BangumiApi.getBangumiEpisodesByID(
        widget.bangumiItem.id,
      );
      episodes = [
        for (final e in list)
          if (e.type == 0)
            DirectorEpisode(
              episode: e.episode.toInt(),
              name: e.nameCn.isNotEmpty ? e.nameCn : e.name,
            ),
      ];
    } catch (_) {}
    final item = widget.bangumiItem;
    return EpisodeDirectorInput(
      title: _title,
      totalEpisodes: item.totalEpisodes,
      summary: item.summary,
      ratingScore: item.ratingScore,
      votes: item.votes,
      watchedEpisodes: widget.watchedEpisodes,
      episodes: episodes,
    );
  }

  Future<void> _generate() async {
    final token = CancelToken();
    setState(() {
      _cancelToken = token;
      _running = true;
      _waitedSeconds = 0;
      _preview = '';
      _result = null;
      _errorKey = null;
    });
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _running) setState(() => _waitedSeconds++);
    });
    try {
      final result = await EpisodeDirectorService.generate(
        await _buildInput(),
        cancelToken: token,
        onPreview: (preview) {
          if (mounted && _running) setState(() => _preview = preview);
        },
      );
      if (!mounted || token.isCancelled) return;
      setState(() => _result = result);
    } on AiAssistantException catch (e) {
      if (!mounted || token.isCancelled) return;
      if (e.kind != AiAssistantErrorKind.cancelled) {
        setState(
          () => _errorKey = e.kind == AiAssistantErrorKind.quota
              ? (e.quotaMessageKey ?? kAiQuotaMessageKey)
              : e.kind == AiAssistantErrorKind.timeout
              ? 'AI 响应超时，请重试'
              : '连不上 AI 服务，请检查网络后重试',
        );
      }
    } catch (_) {
      if (mounted && !token.isCancelled) {
        setState(() => _errorKey = '连不上 AI 服务，请检查网络后重试');
      }
    } finally {
      _ticker?.cancel();
      if (mounted) setState(() => _running = false);
    }
  }

  void _cancel() {
    _cancelToken?.cancel();
    _ticker?.cancel();
    if (mounted) {
      setState(() {
        _running = false;
        _preview = '';
      });
    }
  }

  Future<void> _copy() async {
    final text = _result?.text ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    AnikumoDialog.showToast(message: S.t('建议已复制'));
  }

  String? get _noticeKey {
    final result = _result;
    if (result == null || result.aiGenerated) return null;
    if (result.insufficient) {
      return '依据不足，未调用 AI；以下仅整理已有资料，不编造剧情。';
    }
    return 'AI 服务暂不可用，已改为本地整理（非 AI 生成）';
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
              title: Text(S.t('AI 选集导演')),
              actions: [
                IconButton(
                  tooltip: S.t('重新生成'),
                  onPressed: _running ? null : _generate,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      S.t('根据集数、简介、评分与观看进度建议从哪集开始、哪些可跳过、哪些必看'),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: SingleChildScrollView(
                        child: _running
                            ? _waitingBody(theme)
                            : _doneBody(theme, result),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (_running)
                          TextButton(
                            onPressed: _cancel,
                            child: Text(S.t('取消生成')),
                          )
                        else
                          FilledButton.icon(
                            onPressed: result == null ? null : _copy,
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: Text(S.t('复制建议')),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _waitingBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Text(
              '${S.t('正在生成选集建议…')} ${_waitedSeconds}s',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
        if (_preview.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_preview, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }

  Widget _doneBody(ThemeData theme, EpisodeDirectorResult? result) {
    if (_errorKey != null) {
      return Text(
        S.t(_errorKey!),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.error,
          height: 1.5,
        ),
      );
    }
    if (result == null) return const SizedBox.shrink();
    final notice = _noticeKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (notice != null) ...[
          Text(S.t(notice), style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
        ],
        SelectableText(
          result.text,
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
        ),
        if (!result.aiGenerated) ...[
          const SizedBox(height: 8),
          Text(S.t('本地整理 · 非 AI 生成'), style: theme.textTheme.labelSmall),
        ],
      ],
    );
  }
}
