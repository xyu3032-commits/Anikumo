import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/manga/manga_engine_extras.dart';
import 'package:anikumo/services/manga/manga_header_library.dart';
import 'package:anikumo/services/manga/manga_header_strategies.dart';
import 'package:anikumo/services/wanshu/wanshu_engine.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

/// B398-C: 自动寻找头 — try header combinations against a
/// real image URL (a chapter page when the reader asks, a
/// popular cover from source settings) until one returns
/// actual image bytes, then save that combination as the
/// source's custom headers. Every combination is tried
/// for real; failure reports how many were tried and the
/// last status/error instead of pretending.
class MangaHeaderProbeResult {
  const MangaHeaderProbeResult({
    required this.ok,
    required this.tried,
    this.headers = const {},
    this.targetUrl = '',
    this.lastStatus,
    this.error = '',
    this.verificationWall = false,
    this.cancelled = false,
  });

  final bool ok;
  final int tried;

  /// The winning combination (saved as custom headers).
  final Map<String, String> headers;
  final String targetUrl;
  final int? lastStatus;
  final String error;

  /// B399-B: the target answered with a verification
  /// wall (challenge page / cf-mitigated) — more header
  /// combinations will not pass it; stop and tell the
  /// user to clear it via web login instead of hammering.
  final bool verificationWall;

  /// B399-B: the caller cancelled between combinations.
  final bool cancelled;
}

class MangaHeaderProbe {
  MangaHeaderProbe._();

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
      followRedirects: true,
      maxRedirects: 5,
      validateStatus: (_) => true,
    ),
  );

  static String _rootOf(String? url) {
    final uri = Uri.tryParse((url ?? '').trim());
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}/';
  }

  /// Candidate combinations, most-likely first: desktop /
  /// mobile UA × Referer (source root / detail page /
  /// image host root / none), plus a bare no-UA attempt.
  /// The user's existing non-UA/Referer custom headers
  /// (Cookie etc.) ride on every candidate and survive
  /// into the saved winner.
  static List<Map<String, String>> candidates({
    required String sourceId,
    required String targetUrl,
    String? sourceRoot,
    String? detailUrl,
  }) {
    final keep = <String, String>{
      for (final e in MangaSourceHeaders.forSource(sourceId).entries)
        if (e.key.toLowerCase() != 'user-agent' &&
            e.key.toLowerCase() != 'referer')
          e.key: e.value,
    };
    if (!keep.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final cookie = MangaSourceHeaders.cookieHeaderFor(targetUrl);
      if (cookie.isNotEmpty) keep['Cookie'] = cookie;
    }
    final referers = <String>{
      _rootOf(sourceRoot),
      (detailUrl ?? '').trim(),
      _rootOf(targetUrl),
      '',
    }..removeWhere((r) => r.isNotEmpty && !r.startsWith('http'));
    // B419: staged library (B401 tiers + extra UAs /
    // groups / app shapes), capped at 48 real tries.
    final staged = stagedHeaderCandidates(
      keep: keep,
      referers: referers.toList(),
    );
    // B426: WanShu headers.discover candidates go first
    // (deduped, keep-headers merged); failure = staged only.
    final discovered = WanShuEngine.discoverHeaders(
      targetUrl,
      baseUrl: _rootOf(sourceRoot),
    )?['candidates'];
    if (discovered is! List) return staged;
    final seen = <String>{};
    final out = <Map<String, String>>[];
    void add(Map<String, String> combo) {
      final key = (combo.entries.map((e) => '${e.key}=${e.value}').toList()
            ..sort())
          .join('&');
      if (seen.add(key)) out.add(combo);
    }

    for (final c in discovered) {
      if (c is Map && c['headers'] is Map) {
        add({
          ...keep,
          for (final e in (c['headers'] as Map).entries)
            '${e.key}': '${e.value}',
        });
      }
    }
    staged.forEach(add);
    return out.take(48).toList();
  }

  /// Probes [targetUrls] in order (first usable image URL
  /// wins as the test target) and saves the winning
  /// combination for [sourceId]. [onProgress] reports
  /// (tried, total) for the UI. A target counts as
  /// working only on a 2xx whose bytes are really an
  /// image — a 200 HTML challenge page is a failure.
  static Future<MangaHeaderProbeResult> probe({
    required String sourceId,
    required List<String> targetUrls,
    String? sourceRoot,
    String? detailUrl,
    void Function(int tried, int total)? onProgress,
  }) => probeCombos(
    sourceId: sourceId,
    targetUrls: targetUrls,
    sourceRoot: sourceRoot,
    onProgress: onProgress,
    combosFor: (target) => candidates(
      sourceId: sourceId,
      targetUrl: target,
      sourceRoot: sourceRoot,
      detailUrl: detailUrl,
    ),
  );

  /// B399-B: same real-request validation as [probe] but
  /// with caller-supplied combinations (AI suggestions /
  /// rule-engine extensions), built per target so Referer
  /// and cookie-jar values fit the actual image host.
  /// Stops early on a verification wall or cancellation;
  /// the winning combination is saved as custom headers.
  // B403: at most two probes (reader 换头 / editor / AI
  // adapt) run at once; combinations inside one probe stay
  // sequential so early-stop and save-winner stay exact.
  static final _probeLimiter = MangaConcurrencyLimiter(2);

  static Future<MangaHeaderProbeResult> probeCombos({
    required String sourceId,
    required List<String> targetUrls,
    required List<Map<String, String>> Function(String target) combosFor,
    String? sourceRoot,
    void Function(int tried, int total)? onProgress,
    bool Function()? isCancelled,
  }) => _probeLimiter.run(
    () => _probeCombosInner(
      sourceId: sourceId,
      targetUrls: targetUrls,
      combosFor: combosFor,
      sourceRoot: sourceRoot,
      onProgress: onProgress,
      isCancelled: isCancelled,
    ),
  );

  static Future<MangaHeaderProbeResult> _probeCombosInner({
    required String sourceId,
    required List<String> targetUrls,
    required List<Map<String, String>> Function(String target) combosFor,
    String? sourceRoot,
    void Function(int tried, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final targets = [
      for (final url in targetUrls)
        MangaSourceHeaders.normalizeUrl(url, baseUrl: sourceRoot),
    ].where((u) => u.startsWith('http')).take(3).toList();
    if (targets.isEmpty) {
      return const MangaHeaderProbeResult(
        ok: false,
        tried: 0,
        error: 'no-target',
      );
    }
    // B420: caller/AI combos get the same forbidden-header
    // strip as staged ones (a manual Accept-Encoding here
    // would kill auto-decompression and fake a failure).
    final perTarget = [
      for (final t in targets)
        [for (final c in combosFor(t)) stripForbiddenHeaders(c)],
    ];
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    var rateLimitedHits = 0;
    var networkHits = 0;
    final total = perTarget.fold(0, (sum, c) => sum + c.length);
    var tried = 0;
    int? lastStatus;
    var lastError = '';
    for (var i = 0; i < targets.length; i++) {
      final target = targets[i];
      final queue = List<Map<String, String>>.of(perTarget[i]);
      final reorderedFor = <MangaProbeFailure>{};
      while (queue.isNotEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          return MangaHeaderProbeResult(
            ok: false,
            tried: tried,
            targetUrl: target,
            lastStatus: lastStatus,
            error: 'probe-timeout',
          );
        }
        final combo = queue.removeAt(0);
        if (isCancelled?.call() ?? false) {
          return MangaHeaderProbeResult(
            ok: false,
            tried: tried,
            targetUrl: target,
            lastStatus: lastStatus,
            error: 'cancelled',
            cancelled: true,
          );
        }
        tried++;
        onProgress?.call(tried, total);
        try {
          // Stream and stop after the first 64KB: only the
          // image magic is needed to prove a combination,
          // a full page download per candidate is waste.
          final response = await _dio.get<ResponseBody>(
            target,
            options: Options(headers: combo, responseType: ResponseType.stream),
          );
          lastStatus = response.statusCode;
          final bytes = <int>[];
          await for (final chunk in response.data!.stream) {
            bytes.addAll(chunk);
            if (bytes.length >= 65536) break;
          }
          if (response.statusCode != null &&
              response.statusCode! >= 200 &&
              response.statusCode! < 300 &&
              looksLikeImageBytes(bytes)) {
            // B420: the jar cookie rode along for probing;
            // persisting it as a custom header freezes a
            // session that will expire and then shadow the
            // fresh jar value. Save the combo without it
            // (merge() re-adds the live jar cookie).
            final jarCookie = MangaSourceHeaders.cookieHeaderFor(target);
            final toSave = {
              for (final e in combo.entries)
                if (!(e.key.toLowerCase() == 'cookie' &&
                    jarCookie.isNotEmpty &&
                    e.value == jarCookie))
                  e.key: e.value,
            };
            await MangaSourceHeaders.save(sourceId, toSave);
            return MangaHeaderProbeResult(
              ok: true,
              tried: tried,
              headers: toSave,
              targetUrl: target,
              lastStatus: lastStatus,
            );
          }
          lastError = 'HTTP ${response.statusCode}';
          if (response.statusCode != null &&
              response.statusCode! >= 200 &&
              response.statusCode! < 300) {
            lastError = 'not-image';
          }
          // B399-B: a challenge page will not yield to
          // another UA/Referer pair — stop, do not hammer.
          if (_isVerificationWall(response, bytes)) {
            return MangaHeaderProbeResult(
              ok: false,
              tried: tried,
              targetUrl: target,
              lastStatus: lastStatus,
              error: 'verification-wall',
              verificationWall: true,
            );
          }
        } catch (e) {
          lastStatus = null;
          lastError = '$e';
        }
        // B419: first failure of each kind reorders the
        // remaining combinations for that failure type
        // (403→Referer/Sec-Fetch, 400→minimal, ...).
        final failure = classifyProbeFailure(
          status: lastStatus,
          error: lastError,
        );
        // B420: hammering a 429 or a dead network with 48
        // combinations only deepens the limit / wastes the
        // user's time. Two 429s or six straight network
        // errors end the probe with an honest error.
        if (failure == MangaProbeFailure.rateLimited) {
          rateLimitedHits++;
          if (rateLimitedHits >= 2) {
            return MangaHeaderProbeResult(
              ok: false,
              tried: tried,
              targetUrl: target,
              lastStatus: lastStatus,
              error: 'rate-limited',
            );
          }
        }
        if (failure == MangaProbeFailure.network) {
          networkHits++;
          if (networkHits >= 6) {
            return MangaHeaderProbeResult(
              ok: false,
              tried: tried,
              targetUrl: target,
              lastStatus: lastStatus,
              error: lastError,
            );
          }
        } else {
          networkHits = 0;
        }
        if (queue.isNotEmpty && reorderedFor.add(failure)) {
          final reordered = reorderCombosForFailure(queue, failure);
          queue
            ..clear()
            ..addAll(reordered);
        }
      }
      // A target that 404s under every combination is a
      // dead URL, not a header problem — try the next
      // target; a 403/401 target is exactly the header
      // problem, but other targets may still prove a
      // combination, so fall through either way.
    }
    return MangaHeaderProbeResult(
      ok: false,
      tried: tried,
      targetUrl: targets.first,
      lastStatus: lastStatus,
      error: lastError,
    );
  }

  static bool _isVerificationWall(
    Response<ResponseBody> response,
    List<int> bytes,
  ) {
    final mitigated =
        response.headers.value('cf-mitigated')?.toLowerCase() ?? '';
    if (mitigated.contains('challenge')) return true;
    if (bytes.isEmpty || looksLikeImageBytes(bytes)) return false;
    // Challenge pages are HTML; scan the head only.
    // B420: decode as UTF-8 (lossy) — the old latin1-ish
    // scan replaced every non-ASCII byte, so the Chinese
    // verification markers could never match.
    final head = utf8
        .decode(bytes.take(8192).toList(), allowMalformed: true)
        .toLowerCase();
    return head.contains('just a moment') ||
        head.contains('attention required') ||
        head.contains('cf-challenge') ||
        head.contains('challenge-platform') ||
        head.contains('captcha') ||
        head.contains('人机验证') ||
        head.contains('请完成验证');
  }
}
