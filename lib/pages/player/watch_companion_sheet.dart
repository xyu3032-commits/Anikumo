import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/episode_summary.dart';
import 'package:anikumo/services/ai/watch_companion.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// B359 (#44): ask the AI about the current episode while
/// watching. Evidence = synopsis + danmaku terms + subtitle
/// excerpt; no spoilers beyond this episode (prompt-enforced,
/// stated in the sheet).
class WatchCompanionSheet extends StatefulWidget {
  const WatchCompanionSheet({
    super.key,
    required this.title,
    required this.episodeLabel,
    this.summary = '',
    this.danmakuEntries = const [],
    this.subtitleFilePath,
    this.positionLabel = '',
  });

  final String title;
  final String episodeLabel;
  final String summary;
  final List<DanmakuEntry> danmakuEntries;
  final String? subtitleFilePath;
  final String positionLabel;

  static Future<void> show(
    BuildContext context, {
    required String title,
    required String episodeLabel,
    String summary = '',
    List<DanmakuEntry> danmakuEntries = const [],
    String? subtitleFilePath,
    String positionLabel = '',
  }) => showModalBottomSheet<void>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: WatchCompanionSheet(
        title: title,
        episodeLabel: episodeLabel,
        summary: summary,
        danmakuEntries: danmakuEntries,
        subtitleFilePath: subtitleFilePath,
        positionLabel: positionLabel,
      ),
    ),
  );

  @override
  State<WatchCompanionSheet> createState() => _WatchCompanionSheetState();
}

class _WatchCompanionSheetState extends State<WatchCompanionSheet> {
  final _controller = TextEditingController();
  CancelToken? _cancelToken;
  Timer? _ticker;
  int _waitedSeconds = 0;
  bool _running = false;
  String _preview = '';
  WatchCompanionResult? _result;
  String? _errorKey;

  @override
  void dispose() {
    _controller.dispose();
    _ticker?.cancel();
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<String> _subtitleExcerpt() async {
    final path = widget.subtitleFilePath;
    if (path == null || path.isEmpty) return '';
    try {
      final bytes = await File(path).readAsBytes();
      return buildSubtitleExcerpt(
        parseSubtitleDocument(
          p.extension(path).replaceAll('.', ''),
          decodeSubtitleBytes(bytes),
        ),
      );
    } catch (_) {
      return '';
    }
  }

  Future<void> _ask() async {
    final question = _controller.text.trim();
    if (question.isEmpty || _running) return;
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
      final result = await WatchCompanionService.ask(
        WatchCompanionInput(
          title: widget.title,
          episodeLabel: widget.episodeLabel,
          question: question,
          summary: widget.summary,
          danmakuWords: episodeSummaryDanmakuWords(widget.danmakuEntries),
          subtitleExcerpt: await _subtitleExcerpt(),
          positionLabel: widget.positionLabel,
        ),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = _result;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              S.t('AI 陪看助手'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              S.t('问本集的梗或设定；只依据简介、弹幕与字幕回答，不剧透后面'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: _running
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(S.f('AI 思考中… 已等待 {} 秒', [_waitedSeconds])),
                            ],
                          ),
                          if (_preview.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(_preview),
                          ],
                        ],
                      )
                    : _errorKey != null
                    ? Text(
                        S.t(_errorKey!),
                        style: TextStyle(color: theme.colorScheme.error),
                      )
                    : result == null
                    ? const SizedBox.shrink()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!result.aiGenerated)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                S.t(
                                  result.insufficient
                                      ? '依据不足，未调用 AI；以下仅整理已有资料，不编造设定。'
                                      : 'AI 服务暂不可用，已改为本地整理（非 AI 生成）',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          Text(result.text),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    enabled: !_running,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _ask(),
                    decoration: InputDecoration(
                      hintText: S.t('这个梗是什么意思？'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_running)
                  TextButton(onPressed: _cancel, child: Text(S.t('取消生成')))
                else
                  FilledButton(onPressed: _ask, child: Text(S.t('提问'))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
