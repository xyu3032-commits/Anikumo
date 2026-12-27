import 'package:dio/dio.dart';

import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/rule_debugger.dart';

/// B366 (#72): rule-source sandbox preview — before a
/// new source is imported/enabled, trial-run it through
/// search → chapters → playback probing (the B311
/// debugger stages) without saving anything. A source
/// whose search or chapters stage fails is blocked from
/// import; a playback stage that exposes no direct media
/// URL only warns (in-app playback may still work via
/// web parsing), matching the debugger's own honesty.

enum RuleSandboxVerdict { pass, warn, blocked }

/// Static field problems that make a rule unusable
/// before any network trial. Pure.
List<String> ruleSandboxFieldIssues(Plugin plugin) => [
  if (plugin.name.trim().isEmpty) S.t('规则没有名称'),
  if (plugin.baseUrl.trim().isEmpty && plugin.searchURL.trim().isEmpty)
    S.t('规则没有站点地址'),
  if (plugin.searchURL.trim().isEmpty) S.t('规则没有搜索地址'),
];

/// Verdict from trial stages. Search/chapters failure
/// blocks; playback-only failure warns; no stages at
/// all (trial never ran) blocks. Pure.
RuleSandboxVerdict ruleSandboxVerdict(List<RuleDebugStage> stages) {
  if (stages.isEmpty) return RuleSandboxVerdict.blocked;
  var warned = false;
  for (final stage in stages) {
    if (stage.ok) continue;
    if (stage.kind == RuleDebugStageKind.playback) {
      warned = true;
    } else {
      return RuleSandboxVerdict.blocked;
    }
  }
  return warned ? RuleSandboxVerdict.warn : RuleSandboxVerdict.pass;
}

/// Whether a verdict may be imported at all. Pure.
bool ruleSandboxImportable(RuleSandboxVerdict verdict) =>
    verdict != RuleSandboxVerdict.blocked;

/// One-line stage summary for the preview list. Pure.
String ruleSandboxStageLine(RuleDebugStage stage) {
  final name = switch (stage.kind) {
    RuleDebugStageKind.search => S.t('搜索解析'),
    RuleDebugStageKind.chapters => S.t('选集解析'),
    RuleDebugStageKind.playback => S.t('播放解析'),
  };
  final mark = stage.ok ? '✓' : '✗';
  final detail = stage.results.isEmpty
      ? (stage.diagnostics.firstOrNull ?? '')
      : S.f('{} 条结果', [stage.results.length]);
  return '$mark $name $detail'.trim();
}

/// Trial-runs [plugin] without saving it. Network
/// failures land as failed stages, never throws.
Future<List<RuleDebugStage>> runRuleSandbox(
  Plugin plugin, {
  required String keyword,
}) async {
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
  return stages;
}
