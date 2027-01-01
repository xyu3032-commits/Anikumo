import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import '../../bean/dialog/dialog.dart';
import '../../services/build_info.dart';
import '../../services/gap29/gap29_wiring.dart';
import '../../services/manga/manga_diagnostic_classify.dart';
import '../../services/manga/manga_engine_extras.dart';
import '../../services/manga/manga_load_governor.dart';
import '../../services/manga/manga_source.dart';
import '../../services/manga/manga_source_headers.dart';
import '../../services/manga/manga_source_health.dart';
import '../../services/manga/manga_sources.dart';
import 'manga_verification_page.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Batch 33: manga source diagnostics.
///
/// Two builds in a row, device-only manga failures (home
/// sections stuck, chapters unreadable) could not be reproduced
/// off-device: the JS engine is fine under the QuickJS harness,
/// so the missing evidence is the DEVICE's error text. This
/// page runs the full read path for every installed source —
/// popular → info → chapters → first chapter pages — and shows
/// each step's real result or real error, with a one-tap copy
/// of the whole report.
class MangaDiagnosticsPage extends StatefulWidget {
  const MangaDiagnosticsPage({super.key});

  @override
  State<MangaDiagnosticsPage> createState() => _MangaDiagnosticsPageState();
}

class _MangaDiagnosticsPageState extends State<MangaDiagnosticsPage> {
  bool _running = false;
  String _report = '';
  // B379: per-step timeout + cancel + live progress. A
  // hung source used to stall the whole run with no way
  // out and no partial report.
  bool _cancelRequested = false;
  String _progress = '';
  int _doneSources = 0;
  int _totalSources = 0;
  static const _stepTimeout = Duration(seconds: 30);

  // B398-B: sources whose failure classified as a
  // verification wall, in first-seen order, so the page can
  // offer tappable 完成验证 / 源站网页登录 entries under
  // the buttons instead of only describing them in text.
  final _verificationEntries =
      <({String sourceId, String sourceName, String? url})>[];

  String _stamp() => '${DateTime.now().toIso8601String().substring(11, 19)}';

  String _categoryLabel(MangaDiagnosticCategory category) => switch (category) {
    MangaDiagnosticCategory.verification => S.t('验证拦截（需网页验证）'),
    MangaDiagnosticCategory.engineIncompatible => S.t('引擎不兼容（源脚本报错）'),
    MangaDiagnosticCategory.sourceChanged => S.t('源站变更（地址或页面结构变了）'),
    MangaDiagnosticCategory.emptyResult => S.t('成功但 0 条（可能被过滤或源站变更）'),
    MangaDiagnosticCategory.network => S.t('网络问题（超时或 DNS）'),
    MangaDiagnosticCategory.loginRequired => S.t('需要登录（源站要求账号）'),
    MangaDiagnosticCategory.regionBlocked => S.t('地区限制（源站不对当前地区开放）'),
    MangaDiagnosticCategory.rateLimited => S.t('请求太频繁（源站限流）'),
    MangaDiagnosticCategory.badRequest => S.t('请求被拒（HTTP 400）'),
    MangaDiagnosticCategory.unknown => S.t('未知失败'),
  };

  String _categoryAdvice(
    MangaDiagnosticCategory category,
  ) => switch (category) {
    MangaDiagnosticCategory.verification => S.t(
      '建议：源站要求先在网页完成人机验证。点本页「完成验证」按钮在源站页面过验证（验证后的 cookie 会同步回来），或到「漫画源」列表点该源右侧地球图标「源站网页登录」登录后，再重新诊断。',
    ),
    MangaDiagnosticCategory.engineIncompatible => S.t(
      '建议：源脚本用到了当前引擎不支持的写法，重试一般没用。先到「漫画源」检查该源是否有更新；仍失败请复制本报告反馈给源作者或开发者。',
    ),
    MangaDiagnosticCategory.sourceChanged => S.t(
      '建议：源站地址或页面结构可能已变更。先到「漫画源」检查该源是否有更新；没有更新时复制本报告反馈，等待源适配。',
    ),
    MangaDiagnosticCategory.emptyResult => S.t(
      '建议：请求成功但一条都没解析出来，可能是内容被源站过滤、需要登录，或源站结构已变更。可先到「漫画源」列表点该源右侧地球图标「源站网页登录」后再试；仍为 0 条请检查源更新或复制本报告反馈。',
    ),
    MangaDiagnosticCategory.network => S.t(
      '建议：检查网络与代理后重试；同一源反复超时或 DNS 失败，可能是源站域名已失效，复制本报告反馈。',
    ),
    MangaDiagnosticCategory.loginRequired => S.t(
      '建议：到「漫画源」列表点该源右侧地球图标「源站网页登录」登录后，再重新诊断。',
    ),
    MangaDiagnosticCategory.regionBlocked => S.t(
      '建议：源站限制了访问地区，换请求头和重试都无效；可换其他源，或在网络环境变化后再试。',
    ),
    MangaDiagnosticCategory.rateLimited => S.t(
      '建议：源站限流了，等几分钟再诊断；频繁重试只会延长限制。',
    ),
    MangaDiagnosticCategory.badRequest => S.t(
      '建议：源站拒绝了请求格式（HTTP 400），应用已自动换请求头/编码重试仍失败，多为源参数与源站接口对不上。先检查该源是否有更新；没有更新时复制本报告反馈，等待源适配。',
    ),
    MangaDiagnosticCategory.unknown => S.t('建议：暂时无法归类，复制本报告反馈给开发者，并注明失败的源与步骤。'),
  };

  /// Plain-text classification + advice lines appended to a
  /// step line, so the copied report stays self-contained.
  String _findingLines(MangaDiagnosticFinding finding) =>
      '\n    ${S.f('分类：{}', [_categoryLabel(finding.category)])}'
      '\n    ${_categoryAdvice(finding.category)}';

  void _recordVerification(String sourceId, String sourceName, String? url) {
    final index = _verificationEntries.indexWhere(
      (entry) => entry.sourceId == sourceId,
    );
    if (index < 0) {
      _verificationEntries.add((
        sourceId: sourceId,
        sourceName: sourceName,
        url: url,
      ));
    } else if (_verificationEntries[index].url == null && url != null) {
      _verificationEntries[index] = (
        sourceId: sourceId,
        sourceName: sourceName,
        url: url,
      );
    }
  }

  Future<String> _step({
    required String sourceId,
    required String sourceName,
    required String label,
    required Future<dynamic> Function() run,
    required String Function(dynamic value) describe,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final value = await run().timeout(
        _stepTimeout,
        onTimeout: () =>
            throw TimeoutException('步骤超时（${_stepTimeout.inSeconds} 秒）'),
      );
      watch.stop();
      final line =
          '  [$label] 成功 · ${describe(value)} · '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s';
      // B398-B: a successful step with zero items is its
      // own finding (filtered / login-gated / site changed),
      // annotated like a failure.
      if (value is List && value.isEmpty) {
        return line + _findingLines(classifyMangaDiagnostic(resultCount: 0));
      }
      return line;
    } catch (e, stack) {
      watch.stop();
      // B418: a bare Dart type error with no stack is
      // unlocatable (ManHuaGui/mxs index error); carry
      // the first frames in the report.
      final frames = stack
          .toString()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .take(3)
          .join(' | ');
      final finding = classifyMangaDiagnostic(errorText: '$e');
      if (finding.category == MangaDiagnosticCategory.verification ||
          finding.category == MangaDiagnosticCategory.loginRequired) {
        _recordVerification(sourceId, sourceName, finding.verificationUrl);
      }
      return '  [$label] 失败 · '
          '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}s · $e'
          '${frames.isEmpty ? '' : '\n    at $frames'}'
          '${_findingLines(finding)}';
    }
  }

  void _publish(List<String> lines) {
    if (!mounted) return;
    setState(() => _report = lines.join('\n'));
  }

  Future<void> _run() async {
    final sources = MangaSources.all();
    setState(() {
      _running = true;
      _cancelRequested = false;
      _report = '';
      _doneSources = 0;
      _totalSources = sources.length;
      _verificationEntries.clear();
      _progress = '';
    });
    final lines = <String>[
      'anikumo 漫画源诊断 · 构建 $kAnikumoBuildStamp · ${_stamp()}',
      '已装源 ${sources.length} 个',
    ];
    _publish(lines);
    var cancelled = false;
    // B403: batch diagnostics run in chunks — at most
    // mangaDiagnosticsParallelism sources at once through
    // the shared limiter, yielding between chunks so the
    // report/progress paint and cancel lands promptly.
    // Report order stays source order regardless of which
    // source in a chunk finishes first.
    final parallelism = mangaDiagnosticsParallelism(
      sourceCount: sources.length,
    );
    final limiter = MangaConcurrencyLimiter(parallelism);
    for (final chunk in mangaChunkPlan(
      sources.length,
      chunk: parallelism,
    )) {
      if (_cancelRequested) {
        cancelled = true;
        break;
      }
      if (mounted) {
        setState(() {
          _progress = S.f('正在诊断 {}（{}/{}）', [
            sources[chunk.start].name,
            chunk.start + 1,
            sources.length,
          ]);
        });
      }
      final chunkLines = await limiter.mapAll([
        for (var i = chunk.start; i < chunk.end; i++)
          () => _diagnoseSource(sources[i]),
      ]);
      for (final part in chunkLines) {
        lines.addAll(part);
      }
      _doneSources = chunk.end;
      _publish(lines);
      await Future<void>.delayed(Duration.zero);
    }
    if (_cancelRequested) cancelled = true;
    lines.add('');
    lines.add(cancelled ? '（已取消，以上为已完成部分）' : '（完）');
    if (!mounted) return;
    setState(() {
      _running = false;
      _progress = '';
      _report = lines.join('\n');
    });
  }


  /// B403: one source's diagnostic lines (popular →
  /// chapters → pages), run under the chunk limiter.
  Future<List<String>> _diagnoseSource(MangaSource source) async {
    final lines = <String>[];
      lines.add('');
      lines.add('== ${source.name}（${source.id}）==');
      // B398: diagnostics run the source through the same
      // engine transports as reading, so per-source custom
      // headers are injected into its internal requests
      // too — say so in the report (header NAMES only;
      // values may be cookies/tokens and never print).
      final customHeaders = MangaSourceHeaders.forSource(source.id);
      lines.add(
        customHeaders.isEmpty
            ? '  ${S.t('自定义请求头：无（诊断经引擎请求，未注入自定义头）')}'
            : '  ${S.f('自定义请求头：已注入 {} 个（{}），诊断经引擎请求时携带', [customHeaders.length, customHeaders.keys.join(', ')])}',
      );
      dynamic first;
      lines.add(
        await _step(
          sourceId: source.id,
          sourceName: source.name,
          label: '热门/推荐',
          run: () async {
            final items = await source.popular(limit: 3);
            if (items.isNotEmpty) first = items.first;
            return items;
          },
          describe: (v) => '${(v as List).length} 条',
        ),
      );
      if (_cancelRequested) return _withScore(lines);
      if (first == null) {
        lines.add('  （无条目，后续步骤跳过）');
          return _withScore(lines);
      }
      dynamic chapters;
      lines.add(
        await _step(
          sourceId: source.id,
          sourceName: source.name,
          label: '章节列表',
          run: () async {
            chapters = await source.chapters(first);
            return chapters;
          },
          describe: (v) => '${(v as List).length} 章',
        ),
      );
      if (_cancelRequested) return _withScore(lines);
      if (chapters == null || (chapters as List).isEmpty) {
        lines.add('  （无章节，后续步骤跳过）');
          return _withScore(lines);
      }
      lines.add(
        await _step(
          sourceId: source.id,
          sourceName: source.name,
          label: '第一章页图',
          run: () async {
            final chapter = (chapters as List).first;
            return source.pages(first, chapter);
          },
          describe: (v) => '${(v as List).length} 页',
        ),
      );
    return _withScore(lines);
  }

  /// B414: compat score from this source's step lines.
  List<String> _withScore(List<String> lines) {
    final steps = lines.where((l) => l.contains('] 成功') || l.contains('] 失败')).toList();
    if (steps.isEmpty) return lines;
    final ok = steps.where((l) => l.contains('] 成功')).length;
    final secs = steps.map((l) => double.tryParse(RegExp(r'([0-9.]+)s').firstMatch(l)?.group(1) ?? '') ?? 0).toList();
    final avgMs = secs.isEmpty ? 0 : (secs.reduce((a, b) => a + b) / secs.length * 1000).round();
    return [...lines, gapCompatLine(okSteps: ok, totalSteps: steps.length, avgMs: avgMs, hasHeaders: lines.any((l) => l.contains('已注入')))];
  }

  /// Batch 271: accumulated health from real usage
  /// (MangaSourceHealth), one row per source that has
  /// served at least one measured call.
  List<Widget> _buildHealthSection(BuildContext context) {
    final snapshot = MangaSourceHealth.snapshot();
    if (snapshot.isEmpty) return const [];
    final sources = {for (final source in MangaSources.all()) source.id: source.name};
    final entries = snapshot.entries
        .where((entry) => sources.containsKey(entry.key) && entry.value.total > 0)
        .toList()
      ..sort(MangaSourceHealth.compareForReading);
    if (entries.isEmpty) return const [];
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              S.t('源健康度（实际使用统计）'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton(
            onPressed: () {
              MangaSourceHealth.clear();
              setState(() {});
            },
            child: Text(S.t('清空统计')),
          ),
        ],
      ),
      Text(
        S.t('建议优先试用成功率高、耗时短的源。统计不足 3 次的源排在最后。'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      for (final entry in entries)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            sources[entry.key]!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            _healthLine(entry.value),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: entry.value.successRate == null
              ? null
              : Text(
                  '${(entry.value.successRate! * 100).toStringAsFixed(0)}%',
                  style: TextStyle(
                    color: entry.value.successRate! >= 0.8
                        ? Colors.green
                        : Colors.orange,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
    ];
  }

  String _healthLine(SourceHealthStats stats) {
    final parts = <String>[
      S.f('成功 {} · 失败 {}', [stats.okCount, stats.failCount]),
      if (stats.averageMs != null) S.f('平均 {} ms', [stats.averageMs!]),
    ];
    if (stats.lastError.isNotEmpty) {
      parts.add(S.f('最近错误：{}', [stats.lastError]));
    }
    return parts.join(' · ');
  }

  /// B398-B: tappable entries for sources stopped by a
  /// verification wall. 完成验证 opens the existing
  /// verification WebView (MangaVerification.solve, no
  /// named route) on the URL from the error text when one
  /// was present; 源站网页登录 pushes the existing
  /// /manga/web-login route with the source id, exactly
  /// like the sources list's globe button.
  List<Widget> _buildVerificationSection(BuildContext context) {
    if (_verificationEntries.isEmpty) return const [];
    return [
      const SizedBox(height: 16),
      Text(S.t('需要网页验证的源'), style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(
        S.t('点按钮直接打开对应入口；完成验证或登录后，重新运行诊断确认是否恢复。'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      for (final entry in _verificationEntries)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (entry.url != null)
                FilledButton.icon(
                  onPressed: () => MangaVerification.solve(url: entry.url!),
                  icon: const Icon(
                    AnikumoIcons.verified_user_outlined,
                    size: 18,
                  ),
                  label: Text(S.f('完成验证：{}', [entry.sourceName])),
                ),
              OutlinedButton.icon(
                onPressed: () => context.pushNamed(
                  '/manga/web-login',
                  arguments: entry.sourceId,
                ),
                icon: const Icon(AnikumoIcons.language_rounded, size: 18),
                label: Text(S.f('源站网页登录：{}', [entry.sourceName])),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildRequestLogSection(BuildContext context) {
    final theme = Theme.of(context);
    final summary = MangaRequestLog.summary();
    final entries = MangaRequestLog.entries.take(20).toList();
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              S.t('请求日志（仅本机内存）'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: entries.isEmpty
                ? null
                : () => setState(MangaRequestLog.clear),
            child: Text(S.t('清空日志')),
          ),
        ],
      ),
      Text(
        summary.total == 0
            ? S.t('暂无请求记录，打开漫画源浏览后这里会显示。')
            : S.f('共 {} 条 · 失败 {} 条（{}%）· 平均 {}ms · P95 {}ms', [
                summary.total,
                summary.errors,
                (summary.errorRate * 100).toStringAsFixed(0),
                summary.avgMs,
                summary.p95Ms,
              ]),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      for (final e in entries)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${e.method} ${e.status ?? '-'} ${e.elapsedMs}ms ${e.url}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: e.ok
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.error,
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.t('漫画源诊断'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            S.f('构建 {}', [kAnikumoBuildStamp]),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          ..._buildHealthSection(context),
          const SizedBox(height: 8),
          ..._buildRequestLogSection(context),
          const SizedBox(height: 8),
          Text(
            S.t(
              '逐个源跑完整阅读链（热门 → 详情 → 章节 → 页图），每步显示真实结果或真实错误。跑完可点「复制报告」，把报告发给开发者协助排查。',
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              FilledButton.icon(
                onPressed: _running ? null : _run,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(AnikumoIcons.play_arrow_rounded),
                label: Text(_running ? S.t('诊断中…') : S.t('开始诊断')),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _report.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: _report));
                        AnikumoDialog.showToast(message: S.t('报告已复制'));
                      },
                icon: const Icon(AnikumoIcons.copy_rounded),
                label: Text(S.t('复制报告')),
              ),
              if (_running) ...[
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: _cancelRequested
                      ? null
                      : () => setState(() => _cancelRequested = true),
                  child: Text(S.t('取消诊断')),
                ),
              ],
            ],
          ),
          if (_running) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: _totalSources == 0 ? null : _doneSources / _totalSources,
            ),
            if (_progress.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                _cancelRequested ? S.t('正在取消…') : _progress,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
          ..._buildVerificationSection(context),
          const SizedBox(height: 16),
          if (_report.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                _report,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
