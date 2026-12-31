import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/js/js_manga_source.dart';
import 'package:anikumo/services/manga/manga_ai_header_adapt.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_source_health.dart';
import 'package:anikumo/services/manga/manga_sources.dart';

/// B399-B: AI辅助适配 sheet — adapt the current source
/// or every installed source (serial, cancellable, with
/// a 通/不通/需验证 summary). Each source: popular covers
/// are the real test targets, the recent health error
/// feeds the AI prompt / rule ordering, and the winning
/// header combination is saved as custom headers.
Future<void> showMangaAiAdaptSheet(
  BuildContext context, {
  required JsBackedMangaSource source,
  VoidCallback? onAdapted,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (_) => _MangaAiAdaptSheet(source: source, onAdapted: onAdapted),
  );
}

class _MangaAiAdaptSheet extends StatefulWidget {
  const _MangaAiAdaptSheet({required this.source, this.onAdapted});
  final JsBackedMangaSource source;
  final VoidCallback? onAdapted;

  @override
  State<_MangaAiAdaptSheet> createState() => _MangaAiAdaptSheetState();
}

class _MangaAiAdaptSheetState extends State<_MangaAiAdaptSheet> {
  bool _running = false;
  bool _cancel = false;
  bool _finished = false;
  String _status = '';
  final _results = <MangaAiAdaptResult>[];
  CancelToken? _aiToken;

  @override
  void dispose() {
    _cancel = true;
    _aiToken?.cancel();
    super.dispose();
  }

  Future<void> _run(List<MangaSource> sources) async {
    setState(() {
      _running = true;
      _cancel = false;
      _finished = false;
      _results.clear();
      _status = '';
    });
    for (var i = 0; i < sources.length; i++) {
      if (_cancel) break;
      final source = sources[i];
      void status(String text) {
        if (mounted) {
          setState(
            () => _status =
                '${S.f('正在适配 {}（{}/{}）', [source.name, i + 1, sources.length])} $text',
          );
        }
      }

      status('');
      var targets = <String>[];
      var recentError =
          MangaSourceHealth.snapshot()[source.id]?.lastError ?? '';
      try {
        final items = await source
            .popular(limit: 5)
            .timeout(const Duration(seconds: 25));
        targets = [for (final item in items) item.coverUrl];
      } catch (e) {
        // Fresher than the health record; adaptOne still
        // classifies it (verification wall → web login).
        recentError = '$e';
      }
      if (_cancel) break;
      _aiToken = CancelToken();
      final result = await MangaAiHeaderAdapt.adaptOne(
        sourceId: source.id,
        name: source.name,
        siteUrl: source is JsBackedMangaSource ? source.declaredUrl : null,
        targetUrls: targets,
        recentError: recentError,
        isCancelled: () => _cancel,
        aiCancelToken: _aiToken,
        onProgress: (phase, tried, total) => status(
          phase == 'ai'
              ? S.t('正在问 AI 要请求头建议…')
              : S.f('正在实测请求头组合（{}/{}）…', [tried, total]),
        ),
      );
      if (!mounted) return;
      setState(() => _results.add(result));
      if (result.outcome == MangaAiAdaptOutcome.ok &&
          source.id == widget.source.id) {
        widget.onAdapted?.call();
      }
      if (result.outcome == MangaAiAdaptOutcome.cancelled) break;
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _finished = true;
      _status = _cancel ? S.t('已取消适配') : '';
    });
  }

  String _resultText(MangaAiAdaptResult r) {
    final via = r.outcome == MangaAiAdaptOutcome.ok
        ? (r.winnerFromAi ? S.t('AI 建议组合') : S.t('规则引擎组合'))
        : r.viaAi
        ? S.t('AI 与规则组合均已实测')
        : S.t('规则引擎组合');
    final lines = <String>[
      switch (r.outcome) {
        MangaAiAdaptOutcome.ok => S.f('通：{}（试了 {} 组，已保存）', [
          r.winnerSummary,
          r.tried,
        ]),
        MangaAiAdaptOutcome.failed => S.f('不通：试了 {} 组都没通（最后 {}）', [
          r.tried,
          r.error,
        ]),
        MangaAiAdaptOutcome.needsVerification => S.t(
          '需网页验证/登录：先到源站网页登录或完成验证，再回来适配',
        ),
        MangaAiAdaptOutcome.noTarget => S.t('没拿到可测试的图片地址，无法实测'),
        MangaAiAdaptOutcome.cancelled => S.t('已取消适配'),
      },
      if (r.outcome == MangaAiAdaptOutcome.ok ||
          r.outcome == MangaAiAdaptOutcome.failed)
        via,
      if (r.aiFailed) S.t('AI 调用失败，已改用规则引擎'),
      if (r.cookieHint && r.outcome != MangaAiAdaptOutcome.needsVerification)
        S.t('提示：可能需要登录 cookie'),
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ai = MangaAiHeaderAdapt.aiAvailable;
    final ok = _results
        .where((r) => r.outcome == MangaAiAdaptOutcome.ok)
        .length;
    final verify = _results
        .where((r) => r.outcome == MangaAiAdaptOutcome.needsVerification)
        .length;
    final failed = _results
        .where((r) => r.outcome == MangaAiAdaptOutcome.failed)
        .length;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          children: [
            Text(S.t('AI辅助适配'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              S.t('给出请求头组合后逐组实测图片，通的那组自动保存为自定义请求头。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              ai
                  ? S.t('已配置自填 AI：将先问 AI 建议，再逐组实测')
                  : S.t('未配置自填 AI：将用规则引擎组合逐组实测'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton(
                  onPressed: _running ? null : () => _run([widget.source]),
                  child: Text(S.t('适配当前源')),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _running
                      ? null
                      : () => _run([
                          for (final s in MangaSources.all())
                            if (s.id != 'local') s,
                        ]),
                  child: Text(S.t('批量适配全部源')),
                ),
                const Spacer(),
                if (_running)
                  TextButton(
                    onPressed: () {
                      _cancel = true;
                      _aiToken?.cancel();
                    },
                    child: Text(S.t('取消')),
                  ),
              ],
            ),
            if (_status.isNotEmpty) ...[
              const SizedBox(height: 10),
              if (_running) const LinearProgressIndicator(),
              const SizedBox(height: 6),
              Text(_status, style: theme.textTheme.bodySmall),
            ],
            for (final r in _results)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(switch (r.outcome) {
                  MangaAiAdaptOutcome.ok => Icons.check_circle_outline,
                  MangaAiAdaptOutcome.needsVerification => Icons.lock_outline,
                  MangaAiAdaptOutcome.cancelled => Icons.cancel_outlined,
                  _ => Icons.error_outline,
                }, size: 20),
                title: Text(r.name),
                subtitle: Text(_resultText(r)),
              ),
            if (_finished && _results.length > 1) ...[
              const Divider(height: 24),
              Text(
                S.f('汇总：通 {} · 不通 {} · 需验证 {} · 其他 {}', [
                  ok,
                  failed,
                  verify,
                  _results.length - ok - failed - verify,
                ]),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
