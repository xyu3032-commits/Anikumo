import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/episode_summary.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

class EpisodeSummarySheet extends StatefulWidget {
  const EpisodeSummarySheet({
    super.key,
    required this.title,
    required this.episodeLabel,
    this.summary = '',
    this.danmakuEntries = const [],
    this.subtitleFilePath,
  });
  final String title;
  final String episodeLabel;
  final String summary;
  final List<DanmakuEntry> danmakuEntries;
  final String? subtitleFilePath;
  static Future<void> show(
    BuildContext context, {
    required String title,
    required String episodeLabel,
    String summary = '',
    List<DanmakuEntry> danmakuEntries = const [],
    String? subtitleFilePath,
  }) => showModalBottomSheet<void>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: EpisodeSummarySheet(
        title: title,
        episodeLabel: episodeLabel,
        summary: summary,
        danmakuEntries: danmakuEntries,
        subtitleFilePath: subtitleFilePath,
      ),
    ),
  );
  @override
  State<EpisodeSummarySheet> createState() => _EpisodeSummarySheetState();
}

class _EpisodeSummarySheetState extends State<EpisodeSummarySheet> {
  CancelToken? _cancelToken;
  Timer? _ticker;
  int _waitedSeconds = 0;
  bool _running = false;
  String _preview = '';
  EpisodeSummaryResult? _result;
  String? _errorKey;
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

  Future<EpisodeSummaryInput> _buildInput() async {
    var excerpt = '';
    final path = widget.subtitleFilePath;
    if (path != null && path.isNotEmpty) {
      try {
        final bytes = await File(path).readAsBytes();
        excerpt = buildSubtitleExcerpt(
          parseSubtitleDocument(
            p.extension(path).replaceAll('.', ''),
            decodeSubtitleBytes(bytes),
          ),
        );
      } catch (_) {
        excerpt = ''; // unreadable subtitle: no evidence from it
      }
    }
    return EpisodeSummaryInput(
      title: widget.title,
      episodeLabel: widget.episodeLabel,
      summary: widget.summary,
      danmakuWords: episodeSummaryDanmakuWords(widget.danmakuEntries),
      subtitleExcerpt: excerpt,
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
      final result = await EpisodeSummaryService.generate(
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
    AnikumoDialog.showToast(message: S.t('总结已复制'));
  }

  TextStyle? _style(
    ThemeData t,
    TextStyle? base,
    Color c, {
    double? height,
    FontWeight? weight,
  }) => base?.copyWith(color: c, height: height, fontWeight: weight);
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
    final theme = Theme.of(context);
    final result = _result;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              S.t('AI 总结本集'),
              style: _style(
                theme,
                theme.textTheme.titleMedium,
                theme.colorScheme.onSurface,
                weight: FontWeight.w600,
              ),
            ),
            Text(
              S.t('本集简介、弹幕与字幕都可作为总结依据'),
              style: _style(
                theme,
                theme.textTheme.bodySmall,
                theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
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
                  TextButton(onPressed: _cancel, child: Text(S.t('取消生成')))
                else ...[
                  TextButton.icon(
                    onPressed: _generate,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(S.t('AI 总结本集')),
                  ),
                  FilledButton.icon(
                    onPressed: result == null ? null : _copy,
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: Text(S.t('复制总结')),
                  ),
                ],
              ],
            ),
          ],
        ),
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
              '${S.t('正在总结本集…')} ${_waitedSeconds}s',
              style: _style(
                theme,
                theme.textTheme.bodyMedium,
                theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
        if (_preview.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _preview,
            style: _style(
              theme,
              theme.textTheme.bodyMedium,
              theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  Widget _doneBody(ThemeData theme, EpisodeSummaryResult? result) {
    if (_errorKey != null) {
      return Text(
        S.t(_errorKey!),
        style: _style(
          theme,
          theme.textTheme.bodyMedium,
          theme.colorScheme.error,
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
          Text(
            S.t(notice),
            style: _style(
              theme,
              theme.textTheme.bodySmall,
              theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        Text(
          result.text,
          style: _style(
            theme,
            theme.textTheme.bodyMedium,
            theme.colorScheme.onSurface,
            height: 1.6,
          ),
        ),
        if (!result.aiGenerated) ...[
          const SizedBox(height: 8),
          Text(
            S.t('本地整理 · 非 AI 生成'),
            style: _style(
              theme,
              theme.textTheme.labelSmall,
              theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
