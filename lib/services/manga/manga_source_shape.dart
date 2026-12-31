import 'dart:convert';

import 'package:anikumo/services/manga/manga_source_headers.dart'
    show MangaSourceHeaders;

/// B402: adapt more source shapes — script export styles,
/// response envelopes (JSON/HTML/JSONP/embedded/mixed),
/// lazy page-image markup, signed-URL expiry, and
/// login/region/rate-limit access blocks. Pure logic.

/// How a user source script exposes itself.
String detectMangaScriptStyle(String code) {
  final c = code.trim();
  if (RegExp(r'class\s+\w+\s+extends\s+ComicSource').hasMatch(c)) {
    return 'venera-class';
  }
  if (RegExp(r'export\s+default\s+').hasMatch(c)) return 'esm-default';
  if (RegExp(r'export\s+(class|const|function)\s+').hasMatch(c)) {
    return 'esm-named';
  }
  if (c.contains('module.exports')) return 'commonjs';
  if (RegExp(r'exports\.\w+\s*=').hasMatch(c)) return 'commonjs-named';
  if (RegExp(r'(globalThis|window|self)\.\w+\s*=').hasMatch(c)) {
    return 'global';
  }
  if (RegExp(r'function\s+\w+\s*\([^)]*callback').hasMatch(c) ||
      c.contains('callback(')) {
    return 'callback';
  }
  if (RegExp(r'async\s+function|=>\s*\{[^}]*await').hasMatch(c)) {
    return 'async-function';
  }
  return 'plain';
}

/// Rewrite foreign export styles onto one slot the engine
/// can read (`globalThis.__mangaSourceExport`). Venera
/// class / plain scripts pass through untouched. Callback
/// sources get a promise adapter note appended as a helper
/// (`__mangaCallbackToPromise`) instead of a rewrite, so
/// their own registration still runs.
String normalizeMangaScript(String code) {
  // B403: a real Venera class passes through byte-for-byte
  // (its body may legitimately contain 'module.exports' etc.
  // in strings); only foreign export styles are rewritten.
  if (detectMangaScriptStyle(code) == 'venera-class' &&
      !RegExp(r'export\s+(default|class|const|function)').hasMatch(code) &&
      !RegExp(r'(^|\n)\s*module\.exports\s*=').hasMatch(code)) {
    return code;
  }
  var out = code;
  out = out.replaceAllMapped(
    RegExp(r'export\s+default\s+'),
    (_) => 'globalThis.__mangaSourceExport = ',
  );
  out = out.replaceAllMapped(
    RegExp(r'export\s+(class|const|let|var|function)\s+(\w+)'),
    (m) => '${m[1]} ${m[2]}',
  );
  // Named ESM exports: remember the last declared name.
  final named = RegExp(
    r'export\s+(?:class|const|function)\s+(\w+)',
  ).allMatches(code).toList();
  if (named.isNotEmpty && !out.contains('__mangaSourceExport')) {
    out = '$out\n;globalThis.__mangaSourceExport = ${named.last[1]};';
  }
  out = out.replaceAll('module.exports', 'globalThis.__mangaSourceExport');
  out = out.replaceAllMapped(
    RegExp(r'(?<![\w.])exports\.(\w+)\s*='),
    (m) => '(globalThis.__mangaSourceExport ??= {}).${m[1]} =',
  );
  if (detectMangaScriptStyle(code) == 'callback') {
    out =
        '$out\n;globalThis.__mangaCallbackToPromise = '
        '(fn) => (...a) => new Promise((res, rej) => '
        'fn(...a, (err, v) => err ? rej(err) : res(v)));';
  }
  return out;
}

/// Response envelope kind from headers + body head.
String classifyMangaResponse({
  required String body,
  Map<String, String> headers = const {},
}) {
  // B409 perf: classify on the head only — trimLeft +
  // toLowerCase over a multi-MB body copied it twice on
  // the UI isolate for a prefix decision.
  // B412: body shape wins over transport headers. A
  // chunked JSON reply is JSON (the transport already
  // de-chunked it), and a decoded body under a stale
  // Content-Encoding header is JSON too — labelling
  // either 'chunked'/'compressed' hid the real shape
  // from diagnostics and skipped JSONP unwrapping.
  final head = (body.length > 8192 ? body.substring(0, 8192) : body)
      .replaceFirst(RegExp(r'^[\uFEFF\s]+'), '');
  if (head.startsWith('{') || head.startsWith('[')) return 'json';
  final enc = (headers['content-encoding'] ?? '').toLowerCase();
  if (enc.contains('gzip') || enc.contains('br') || enc.contains('deflate')) {
    return 'compressed';
  }
  if ((headers['transfer-encoding'] ?? '').toLowerCase().contains('chunked')) {
    return 'chunked';
  }
  if (RegExp(r'^[\w$.]+\s*\(').hasMatch(head)) return 'jsonp';
  final lower = head.toLowerCase();
  if (lower.contains('<html') || lower.contains('<!doctype')) {
    return (lower.contains('__next_data__') ||
            lower.contains('window.__') ||
            lower.contains('application/json'))
        ? 'html-embedded-json'
        : 'html';
  }
  if (head.contains('{') && head.contains('<')) return 'mixed';
  return 'text';
}

/// Pull JSON out of JSONP / embedded-script / mixed bodies.
/// Returns null when nothing parseable is found.
dynamic extractMangaJson(String body) {
  final trimmed = body.replaceFirst(RegExp(r'^[\uFEFF\s]+'), '').trimRight();
  try {
    return jsonDecode(trimmed);
  } catch (_) {}
  // JSONP: callback({...});
  final jsonp = RegExp(
    r'^[\w$.]+\s*\((.*)\)\s*;?$',
    dotAll: true,
  ).firstMatch(trimmed);
  if (jsonp != null) {
    try {
      return jsonDecode(jsonp.group(1)!);
    } catch (_) {}
  }
  // Embedded: <script id="__NEXT_DATA__" ...>{...}</script>
  // or window.__DATA__ = {...};
  for (final pattern in [
    RegExp(
      r'<script[^>]*(?:__NEXT_DATA__|application/json)[^>]*>(.*?)</script>',
      dotAll: true,
      caseSensitive: false,
    ),
    RegExp(r'window\.__\w+__?\s*=\s*(\{.*?\})\s*;', dotAll: true),
  ]) {
    final m = pattern.firstMatch(body);
    if (m != null) {
      try {
        return jsonDecode(m.group(1)!.trim());
      } catch (_) {}
    }
  }
  // Mixed: first balanced {...} or [...] span. B412:
  // proper escape state (the old previous-char check
  // misread "\\\"" and ended the string early) and a
  // closer stack (mismatched types are not a span);
  // a junk first candidate retries the next start,
  // bounded at 8 candidates so it stays O(n).
  if (!trimmed.startsWith('<')) {
    var from = 0;
    for (var attempt = 0; attempt < 8; attempt++) {
      final start = trimmed.indexOf(RegExp(r'[\{\[]'), from);
      if (start < 0) break;
      final stack = <String>[trimmed[start] == '{' ? '}' : ']'];
      var inStr = false;
      var esc = false;
      var end = -1;
      for (var i = start + 1; i < trimmed.length; i++) {
        final ch = trimmed[i];
        if (inStr) {
          if (esc) {
            esc = false;
          } else if (ch == r'\') {
            esc = true;
          } else if (ch == '"') {
            inStr = false;
          }
          continue;
        }
        if (ch == '"') {
          inStr = true;
        } else if (ch == '{') {
          stack.add('}');
        } else if (ch == '[') {
          stack.add(']');
        } else if (ch == '}' || ch == ']') {
          if (stack.removeLast() != ch) break;
          if (stack.isEmpty) {
            end = i;
            break;
          }
        }
      }
      if (end > start) {
        try {
          return jsonDecode(trimmed.substring(start, end + 1));
        } catch (_) {}
      }
      from = start + 1;
    }
  }
  return null;
}

String _srcsetBest(String srcset) {
  var best = '';
  var bestW = -1;
  for (final part in srcset.split(',')) {
    final bits = part.trim().split(RegExp(r'\s+'));
    if (bits.isEmpty || bits.first.isEmpty) continue;
    var w = 0;
    if (bits.length > 1) {
      final d = bits[1];
      w = d.endsWith('w')
          ? int.tryParse(d.substring(0, d.length - 1)) ?? 0
          : ((double.tryParse(d.replaceAll('x', '')) ?? 1) * 1000).round();
    }
    if (w >= bestW) {
      bestW = w;
      best = bits.first;
    }
  }
  return best;
}

/// Page-image URLs from chapter HTML: lazy attributes
/// (data-src/data-original/data-lazy-src), srcset (widest),
/// CSS background-image, <noscript> fallbacks. Order kept,
/// duplicates and tracking pixels dropped.
List<String> extractMangaPageUrlsFromHtml(String html, {String? baseUrl}) {
  final found = <String>[];
  final seen = <String>{};
  void add(String? raw) {
    if (raw == null) return;
    final url = MangaSourceHeaders.normalizeUrl(raw, baseUrl: baseUrl);
    if (url.isEmpty || url.startsWith('data:')) return;
    if (RegExp(
      r'(pixel|spacer|blank|1x1|tracking)',
      caseSensitive: false,
    ).hasMatch(url)) {
      return;
    }
    if (seen.add(url)) found.add(url);
  }

  for (final tag in RegExp(
    r'<img\b[^>]*>',
    caseSensitive: false,
  ).allMatches(html)) {
    final t = tag.group(0)!;
    String? attr(String name) => RegExp(
      '$name\\s*=\\s*["\']([^"\']+)["\']',
      caseSensitive: false,
    ).firstMatch(t)?.group(1);
    final srcset = attr('data-srcset') ?? attr('srcset');
    add(
      attr('data-src') ??
          attr('data-original') ??
          attr('data-lazy-src') ??
          attr('data-url') ??
          (srcset != null ? _srcsetBest(srcset) : null) ??
          attr('src'),
    );
  }
  for (final m in RegExp(
    r"""background(?:-image)?\s*:\s*url\(["']?([^"')]+)""",
    caseSensitive: false,
  ).allMatches(html)) {
    add(m.group(1));
  }
  return found;
}

/// Signed/expiring page URL? Returns expiry epoch seconds
/// when a known param carries one, else null. Callers
/// refetch the chapter instead of caching a dead URL.
int? mangaSignedUrlExpiry(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  for (final key in const [
    'expires',
    'expire',
    'exp',
    'e',
    'deadline',
    'validuntil',
  ]) {
    final v = int.tryParse(uri.queryParameters[key] ?? '');
    if (v != null && v > 1000000000) {
      return v > 100000000000 ? v ~/ 1000 : v;
    }
  }
  final hasSign = uri.queryParameters.keys.any(
    (k) => const {
      'sign',
      'signature',
      'token',
      'auth_key',
      'key-pair-id',
    }.contains(k.toLowerCase()),
  );
  return hasSign ? -1 : null; // signed, expiry unknown
}

/// Access block kind: 'login' | 'region' | 'cloudflare' |
/// 'rate-limit' | 'none'. Drives a plain-language hint
/// instead of an empty list / black reader.
String detectMangaAccessBlock({
  required int status,
  String body = '',
  Map<String, String> headers = const {},
}) {
  final lower = body.toLowerCase();
  final server = (headers['server'] ?? '').toLowerCase();
  if (status == 429 || lower.contains('too many requests')) {
    return 'rate-limit';
  }
  if (server.contains('cloudflare') &&
      (status == 403 || status == 503) &&
      (lower.contains('challenge') ||
          lower.contains('just a moment') ||
          lower.contains('cf-'))) {
    return 'cloudflare';
  }
  if (RegExp(
    r'not available in your (country|region)|'
    r'geo.?block|region.?lock|地区限制|所在地区|'
    r'仅限.{0,6}地区|unavailable in your location',
  ).hasMatch(lower)) {
    return 'region';
  }
  if (status == 401 ||
      RegExp(
        r'please (log ?in|sign ?in)|login required|'
        r'请先登录|需要登录|未登录|会员专享|vip.{0,4}only',
      ).hasMatch(lower)) {
    return 'login';
  }
  return 'none';
}
