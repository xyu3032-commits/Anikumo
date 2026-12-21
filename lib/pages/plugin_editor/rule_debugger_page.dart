import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_debugger.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 311 (#12): 规则源调试器 — paste a rule JSON or pick
/// an installed rule, run search → chapters → playback
/// probing, and see each stage's request, response summary,
/// parsed results and fault location. Pasted rules are
/// never saved into the library.
class RuleDebuggerPage extends StatefulWidget {
  const RuleDebuggerPage({super.key, required this.controller});

  final PluginsController controller;

  @override
  State<RuleDebuggerPage> createState() => _RuleDebuggerPageState();
}

class _RuleDebuggerPageState extends State<RuleDebuggerPage> {
  final _pasteController = TextEditingController();
  final _keywordController = TextEditingController();
  Plugin? _selected;
  bool _running = false;
  String _note = '';
  List<RuleDebugStage> _stages = const [];

  @override
  void dispose() {
    _pasteController.dispose();
    _keywordController.dispose();
    super.dispose();
  }

  Plugin? _resolvePlugin() {
    final pasted = _pasteController.text.trim();
    if (pasted.isNotEmpty) return parsePastedRule(pasted);
    return _selected;
  }

  Future<void> _run() async {
    final plugin = _resolvePlugin();
    final keyword = _keywordController.text.trim();
    if (plugin == null) {
      setState(() => _note = S.t('先粘贴规则 JSON 或选择一条已装规则'));
      return;
    }
    if (keyword.isEmpty) {
      setState(() => _note = S.t('请输入一个番剧名称作为测试关键词。'));
      return;
    }
    setState(() {
      _running = true;
      _note = '';
      _stages = const [];
    });
    final stages = <RuleDebugStage>[];
    String? firstSource;
    try {
      final trace = await plugin.traceSearch(keyword);
      stages.add(
        debugSearchStage(plugin: plugin, keyword: keyword, trace: trace),
      );
      if (trace.response.data.isNotEmpty) {
        firstSource = trace.response.data.first.src;
      }
    } catch (e) {
      stages.add(
        debugFailedStage(
          RuleDebugStageKind.search,
          requestLine: plugin.searchURL,
          error: e,
        ),
      );
    }
    String? firstEpisodeUrl;
    if (firstSource != null) {
      try {
        final trace = await plugin.traceChapters(firstSource);
        stages.add(
          debugChapterStage(plugin: plugin, source: firstSource, trace: trace),
        );
        for (final road in trace.roads) {
          if (road.identifier.isNotEmpty) {
            firstEpisodeUrl = plugin.buildFullUrl(road.identifier.first);
            break;
          }
        }
      } catch (e) {
        stages.add(
          debugFailedStage(
            RuleDebugStageKind.chapters,
            requestLine: firstSource,
            error: e,
          ),
        );
      }
    }
    if (firstEpisodeUrl != null) {
      try {
        final response = await Dio().get<String>(
          firstEpisodeUrl,
          options: Options(
            responseType: ResponseType.plain,
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 20),
            headers: plugin.buildHttpHeaders(),
          ),
        );
        stages.add(
          debugPlaybackStage(
            episodeUrl: firstEpisodeUrl,
            html: response.data ?? '',
          ),
        );
      } catch (e) {
        stages.add(
          debugFailedStage(
            RuleDebugStageKind.playback,
            requestLine: firstEpisodeUrl,
            error: e,
          ),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _stages = stages;
    });
  }

  String _stageTitle(RuleDebugStageKind kind) => switch (kind) {
    RuleDebugStageKind.search => S.t('搜索解析'),
    RuleDebugStageKind.chapters => S.t('选集解析'),
    RuleDebugStageKind.playback => S.t('播放解析'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    final installed = widget.controller.pluginList;
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(
          title: Text(S.t('规则源调试器')),
          actions: [
            IconButton(
              tooltip: S.t('规则源检测'),
              onPressed: () => context.pushNamed('/settings/plugin/health'),
              icon: const Icon(AnikumoIcons.sync_problem_rounded),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              S.t(
                '粘贴规则 JSON（不保存、不进规则库），或选择已装规则；'
                '输入关键词后依次跑搜索 / 选集 / 播放解析。',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pasteController,
              minLines: 3,
              maxLines: 6,
              decoration: InputDecoration(
                labelText: S.t('规则 JSON（粘贴）'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<Plugin>(
              // B346: long rule names must truncate
              // inside the field, not overflow it.
              isExpanded: true,
              initialValue: _selected,
              decoration: InputDecoration(
                labelText: S.t('或选择已装规则'),
                border: const OutlineInputBorder(),
              ),
              items: [
                for (final plugin in installed)
                  DropdownMenuItem(
                    value: plugin,
                    child: Text(
                      plugin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() => _selected = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _keywordController,
              decoration: InputDecoration(
                labelText: S.t('测试关键词'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _running ? null : _run,
              icon: _running
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(AnikumoIcons.play_arrow_rounded),
              label: Text(S.t('运行调试')),
            ),
            if (_note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_note, style: theme.textTheme.bodySmall),
            ],
            for (final stage in _stages) ...[
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            stage.ok
                                ? AnikumoIcons.check_circle_rounded
                                : AnikumoIcons.error_outline_rounded,
                            color: stage.ok
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _stageTitle(stage.kind),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        S.f('请求：{}', [stage.requestLine]),
                        style: theme.textTheme.bodySmall,
                      ),
                      if (stage.responseSummary.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          stage.responseSummary,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      for (final result in stage.results) ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          result,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      for (final diagnostic in stage.diagnostics) ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          diagnostic,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
