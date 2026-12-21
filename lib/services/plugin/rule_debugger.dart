import 'dart:convert';

import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/plugin/rule_engine_models.dart'
    show RuleChapterTrace, RuleSearchTrace;
import 'package:anikumo/services/i18n/app_strings.dart';

/// Batch 311 (#12): 规则源调试器 — run a rule (pasted JSON
/// or an installed one) through search / chapters /
/// playback probing without saving or polluting the rule
/// library. Each stage reports the request target, a
/// response summary, parsed results and where it broke
/// (which XPath/regex matched nothing, from the engine's
/// own diagnostics).

enum RuleDebugStageKind { search, chapters, playback }

class RuleDebugStage {
  const RuleDebugStage({
    required this.kind,
    required this.ok,
    required this.requestLine,
    required this.responseSummary,
    required this.results,
    required this.diagnostics,
  });

  final RuleDebugStageKind kind;
  final bool ok;

  /// What was requested (URL / source), for locating faults.
  final String requestLine;

  /// Size + head of the raw response, never the whole page.
  final String responseSummary;
  final List<String> results;
  final List<String> diagnostics;
}

/// Parses pasted rule JSON: a single rule object, or a
/// list whose first object is used. Null on bad shape —
/// the pasted rule is never saved. Pure.
Plugin? parsePastedRule(String raw) {
  try {
    final decoded = jsonDecode(raw.trim());
    Map<String, dynamic>? map;
    if (decoded is Map) {
      map = Map<String, dynamic>.from(decoded);
    } else if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      map = Map<String, dynamic>.from(decoded.first as Map);
    }
    if (map == null) return null;
    final plugin = Plugin.fromJson(map);
    if (plugin.baseUrl.isEmpty && plugin.searchURL.isEmpty) return null;
    return plugin;
  } catch (_) {
    return null;
  }
}

/// One-line response summary: byte size + first meaningful
/// text. Pure.
String summarizeDebugResponse(String raw) {
  final flat = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  final head = flat.length > 160 ? '${flat.substring(0, 160)}…' : flat;
  return S.f('响应 {} 字符：{}', [raw.length, head]);
}

/// Media URLs found in a playback page (m3u8/mp4/flv…),
/// de-duplicated, capped. Pure.
List<String> extractPlaybackMediaUrls(String html) {
  final pattern = RegExp(
    r'''https?://[^\s"'<>\\]+?\.(?:m3u8|mp4|flv|mkv|webm)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  );
  final seen = <String>{};
  final urls = <String>[];
  // JSON-embedded URLs escape slashes (https:\/\/…).
  final normalized = html.replaceAll(r'\/', '/');
  for (final match in pattern.allMatches(normalized)) {
    final url = match.group(0)!;
    if (seen.add(url)) urls.add(url);
    if (urls.length >= 20) break;
  }
  return urls;
}

/// Assembles the search stage from an engine trace. Pure.
RuleDebugStage debugSearchStage({
  required Plugin plugin,
  required String keyword,
  required RuleSearchTrace trace,
}) {
  final items = trace.response.data;
  return RuleDebugStage(
    kind: RuleDebugStageKind.search,
    ok: items.isNotEmpty,
    requestLine: plugin.searchURL.isEmpty
        ? plugin.baseUrl
        : '${plugin.searchURL}  ←  $keyword',
    responseSummary: summarizeDebugResponse(trace.rawResponse),
    results: [
      for (final item in items.take(20)) '${item.name}  →  ${item.src}',
    ],
    diagnostics: [
      ...trace.diagnostics,
      if (items.isEmpty)
        S.f('搜索无结果：检查 searchList「{}」/ searchName「{}」是否匹配', [
          plugin.searchList,
          plugin.searchName,
        ]),
    ],
  );
}

/// Assembles the chapters stage from an engine trace. Pure.
RuleDebugStage debugChapterStage({
  required Plugin plugin,
  required String source,
  required RuleChapterTrace trace,
}) {
  final roads = trace.roads;
  final episodeCount = roads.fold<int>(
    0,
    (sum, road) => sum + road.data.length,
  );
  return RuleDebugStage(
    kind: RuleDebugStageKind.chapters,
    ok: episodeCount > 0,
    requestLine: source,
    responseSummary: summarizeDebugResponse(trace.rawResponse),
    results: [
      for (final road in roads)
        S.f('线路 {}：{} 集', [road.name, road.data.length]),
      if (roads.isNotEmpty && roads.first.data.isNotEmpty)
        S.f('首集：{} → {}', [
          roads.first.data.first,
          roads.first.identifier.first,
        ]),
    ],
    diagnostics: [
      ...trace.diagnostics,
      if (episodeCount == 0)
        S.f('选集无结果：检查 chapterRoads「{}」/ chapterResult「{}」是否匹配', [
          plugin.chapterRoads,
          plugin.chapterResult,
        ]),
    ],
  );
}

/// Assembles the playback probe stage. Pure.
RuleDebugStage debugPlaybackStage({
  required String episodeUrl,
  required String html,
}) {
  final urls = extractPlaybackMediaUrls(html);
  return RuleDebugStage(
    kind: RuleDebugStageKind.playback,
    ok: urls.isNotEmpty,
    requestLine: episodeUrl,
    responseSummary: summarizeDebugResponse(html),
    results: urls,
    diagnostics: [
      if (urls.isEmpty)
        S.t(
          '播放页未直接暴露媒体地址（可能需网页解析/脚本解密，'
          '应用内播放仍可能成功）',
        ),
    ],
  );
}

/// A failed stage with the error located. Pure.
RuleDebugStage debugFailedStage(
  RuleDebugStageKind kind, {
  required String requestLine,
  required Object error,
}) {
  return RuleDebugStage(
    kind: kind,
    ok: false,
    requestLine: requestLine,
    responseSummary: '',
    results: const [],
    diagnostics: [error.toString()],
  );
}
