import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/ai/ai_text_client.dart';
import 'package:anikumo/services/ai/local_inference_engine.dart';
import 'package:anikumo/services/ai/local_model.dart';
import 'package:anikumo/services/manga/manga_ai_header_suggest.dart';
import 'package:anikumo/services/manga/manga_header_probe.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B399-B: AI-assisted header adaptation for one manga
/// source. Collects name / site / recent error / current
/// header NAMES, asks the user's OWN AI channel (self-
/// filled assistant key, else B399-A local inference
/// when an engine is bundled, else self-filled text
/// endpoint — never the built-in relay) for header
/// combinations, then really probes each against a
/// cover image and saves the winner as custom headers.
/// Without AI (or when it fails) the rule engine takes
/// over, labelled. Verification walls are reported for
/// web login, never hammered. Keys/cookie values never
/// enter the prompt, results or persisted state.
enum MangaAiAdaptOutcome { ok, failed, needsVerification, noTarget, cancelled }

class MangaAiAdaptResult {
  const MangaAiAdaptResult({
    required this.sourceId,
    required this.name,
    required this.outcome,
    this.tried = 0,
    this.viaAi = false,
    this.winnerFromAi = false,
    this.aiFailed = false,
    this.cookieHint = false,
    this.winnerSummary = '',
    this.headerNames = const [],
    this.error = '',
  });
  final String sourceId;
  final String name;
  final MangaAiAdaptOutcome outcome;
  final int tried;

  /// AI suggestions were among the probed combinations
  /// (false = rule engine only).
  final bool viaAi;

  /// The winning combination itself came from AI (not
  /// merely attempted before a rule combination won).
  final bool winnerFromAi;

  /// AI was configured but the call/parse failed and the
  /// rule engine took over (labelled, not silent).
  final bool aiFailed;

  /// A login cookie is likely required; no cookie value
  /// was invented.
  final bool cookieHint;

  /// Language-neutral winner description: UA kind,
  /// Referer host, extra header names. No secret values.
  final String winnerSummary;
  final List<String> headerNames;
  final String error;
}

abstract final class MangaAiHeaderAdapt {
  /// Self-filled / on-device channels only; the
  /// assistant relay is deliberately NOT used here.
  static LocalModel? get _localModel {
    final engine = LocalInferenceEngines.current;
    if (!engine.isAvailable) return null;
    for (final m in LocalModelStore.load()) {
      if (m.isReady &&
          engine.supportedExtensions.contains(localModelExtension(m))) {
        return m;
      }
    }
    return null;
  }

  static bool get aiAvailable =>
      AiAssistantService.usingUserKey ||
      _localModel != null ||
      AiTextClient.configured;

  static String _prompt({
    required String name,
    String? siteUrl,
    required String recentError,
    required Map<String, String> current,
  }) {
    final ua = current.entries
        .where((e) => e.key.toLowerCase() == 'user-agent')
        .map((e) => e.value)
        .firstOrNull;
    return '漫画源图片请求被防盗链/CDN拦截，请给出请求头组合建议。\n'
        '源名称：$name\n源站：${siteUrl ?? '未知'}\n'
        '最近错误：${recentError.isEmpty ? '无' : MangaAiHeaderSuggest.sanitizeError(recentError)}\n'
        '当前已设置请求头名称：${current.isEmpty ? '无' : current.keys.join(', ')}'
        '${ua == null ? '' : '\n当前 User-Agent：$ua'}\n'
        '只输出 JSON 数组，最多 6 组，格式：'
        '[{"headers":{"User-Agent":"...","Referer":"...","Accept":"...",'
        '"Accept-Language":"..."},"cookieHint":false}]\n'
        '不要编造 Cookie 值；若判断必须登录 cookie 才能通，把 cookieHint 设为 true。'
        'Referer 用源站完整地址。不要输出 JSON 以外的内容。';
  }

  static Future<String?> _askAi(String prompt, CancelToken? token) async {
    if (AiAssistantService.usingUserKey) {
      return AiAssistantService.generateText(
        prompt,
        instructions: '你只输出 JSON 数组，不输出解释。',
        cancelToken: token,
      );
    }
    final local = _localModel;
    if (local != null) {
      return LocalInferenceEngines.current.generate(
        model: local,
        prompt: prompt,
      );
    }
    if (AiTextClient.configured) return AiTextClient.generateText(prompt);
    return null;
  }

  /// Adapts one source. [targetUrls] are real cover
  /// image URLs (from popular); [onProgress] phase is
  /// 'ai' or 'probe'. The winning combination is saved
  /// as the source's custom headers inside the probe.
  static Future<MangaAiAdaptResult> adaptOne({
    required String sourceId,
    required String name,
    String? siteUrl,
    required List<String> targetUrls,
    String recentError = '',
    void Function(String phase, int tried, int total)? onProgress,
    bool Function()? isCancelled,
    CancelToken? aiCancelToken,
    Future<String?> Function(String prompt)? aiOverride,
  }) async {
    MangaAiAdaptResult done(MangaAiAdaptResult r) {
      _record(r);
      return r;
    }

    final hasCookie =
        MangaSourceHeaders.forSource(
          sourceId,
        ).keys.any((k) => k.toLowerCase() == 'cookie') ||
        (siteUrl != null &&
            MangaSourceHeaders.cookieHeaderFor(siteUrl).isNotEmpty) ||
        targetUrls.any((u) => MangaSourceHeaders.cookieHeaderFor(u).isNotEmpty);
    if (MangaAiHeaderSuggest.isVerificationWall(recentError) && !hasCookie) {
      return done(
        MangaAiAdaptResult(
          sourceId: sourceId,
          name: name,
          outcome: MangaAiAdaptOutcome.needsVerification,
          cookieHint: true,
          error: MangaAiHeaderSuggest.sanitizeError(recentError),
        ),
      );
    }
    if (targetUrls.where((u) => u.trim().startsWith('http')).isEmpty) {
      return done(
        MangaAiAdaptResult(
          sourceId: sourceId,
          name: name,
          outcome: MangaAiAdaptOutcome.noTarget,
          error: MangaAiHeaderSuggest.sanitizeError(recentError),
        ),
      );
    }
    var suggestions = const <MangaAiSuggestion>[];
    var aiFailed = false;
    if (aiOverride != null || aiAvailable) {
      onProgress?.call('ai', 0, 0);
      try {
        final prompt = _prompt(
          name: name,
          siteUrl: siteUrl,
          recentError: recentError,
          current: MangaSourceHeaders.forSource(sourceId),
        );
        final raw = aiOverride != null
            ? await aiOverride(prompt)
            : await _askAi(prompt, aiCancelToken);
        suggestions = raw == null ? const [] : MangaAiHeaderSuggest.parse(raw);
        aiFailed = suggestions.isEmpty;
      } catch (_) {
        aiFailed = true; // labelled fallback to rules
      }
    }
    if (isCancelled?.call() ?? false) {
      return done(
        MangaAiAdaptResult(
          sourceId: sourceId,
          name: name,
          outcome: MangaAiAdaptOutcome.cancelled,
          viaAi: suggestions.isNotEmpty,
          aiFailed: aiFailed,
        ),
      );
    }
    final cookieHint = suggestions.any((s) => s.cookieHint);
    List<Map<String, String>> aiCombos(String target) => [
      for (final s in suggestions)
        {
          ...MangaAiHeaderSuggest.keepFor(sourceId, target),
          'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
          for (final e in s.headers.entries)
            e.key: e.key.toLowerCase() == 'referer'
                ? MangaSourceHeaders.normalizeUrl(e.value, baseUrl: siteUrl)
                : e.value,
        },
    ];
    final probe = await MangaHeaderProbe.probeCombos(
      sourceId: sourceId,
      targetUrls: targetUrls,
      sourceRoot: siteUrl,
      isCancelled: isCancelled,
      onProgress: (tried, total) => onProgress?.call('probe', tried, total),
      combosFor: (target) => MangaAiHeaderSuggest.dedupe([
        ...aiCombos(target),
        ...MangaAiHeaderSuggest.ruleCandidates(
          sourceId: sourceId,
          targetUrl: target,
          sourceRoot: siteUrl,
          recentError: recentError,
        ),
      ]),
    );
    final outcome = probe.ok
        ? MangaAiAdaptOutcome.ok
        : probe.cancelled
        ? MangaAiAdaptOutcome.cancelled
        : probe.verificationWall || (cookieHint && !hasCookie)
        ? MangaAiAdaptOutcome.needsVerification
        : probe.error == 'no-target'
        ? MangaAiAdaptOutcome.noTarget
        : MangaAiAdaptOutcome.failed;
    return done(
      MangaAiAdaptResult(
        sourceId: sourceId,
        name: name,
        outcome: outcome,
        tried: probe.tried,
        viaAi: suggestions.isNotEmpty,
        winnerFromAi:
            probe.ok &&
            aiCombos(probe.targetUrl).any(
              (c) =>
                  c.length == probe.headers.length &&
                  c.entries.every(
                    (e) => probe.headers.entries.any(
                      (w) =>
                          w.key.toLowerCase() == e.key.toLowerCase() &&
                          w.value == e.value,
                    ),
                  ),
            ),
        aiFailed: aiFailed,
        cookieHint: cookieHint,
        winnerSummary: probe.ok
            ? MangaAiHeaderSuggest.winnerSummary(probe.headers)
            : '',
        headerNames: probe.headers.keys.toList(),
        error: MangaAiHeaderSuggest.sanitizeError(probe.error),
      ),
    );
  }

  static void _record(MangaAiAdaptResult r) {
    try {
      final raw = GStorage.getSetting(SettingsKeys.mangaAiAdaptLastJson);
      final all = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      if (all is! Map) return;
      all[r.sourceId] = {
        'outcome': r.outcome.name,
        'tried': r.tried,
        'viaAi': r.viaAi,
        'headers': r.headerNames,
        'at': DateTime.now().millisecondsSinceEpoch,
      };
      GStorage.putSetting(SettingsKeys.mangaAiAdaptLastJson, jsonEncode(all));
    } catch (_) {}
  }
}
