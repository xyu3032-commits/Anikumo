import 'dart:convert';

import 'package:anikumo/services/manga/manga_header_probe.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

/// B399-B: pure helpers for AI-assisted header adaptation
/// — tolerant parsing of AI suggestions, the rule-engine
/// candidate set, verification-wall detection and error
/// redaction. No AI call and no probing happens here
/// (see manga_ai_header_adapt.dart). Cookie values from
/// AI are never trusted: the model cannot know a real
/// one, so they become a login hint instead.
typedef MangaAiSuggestion = ({Map<String, String> headers, bool cookieHint});

abstract final class MangaAiHeaderSuggest {
  static const _wallWords = [
    'cloudflare',
    'captcha',
    'just a moment',
    'attention required',
    'verification required',
    'mk_verification_required',
    '人机验证',
    '验证码',
    '请完成验证',
    '需要验证',
    '请先登录',
    'login required',
  ];

  /// Explicit verification wall (a bare 403 is NOT one —
  /// that is the Referer/UA case probing can fix).
  static bool isVerificationWall(String error) =>
      _wallWords.any(error.toLowerCase().contains);

  /// Redacts credential-looking fragments before an error
  /// reaches a prompt or a report.
  static String sanitizeError(String raw) {
    var text = raw.replaceAll(
      RegExp(
        r'(cookie|authorization|token|api[-_ ]?key|password)\s*[:=]\s*\S+',
        caseSensitive: false,
      ),
      r'$1=***',
    );
    text = text.replaceAll(
      RegExp(r'Bearer\s+\S+', caseSensitive: false),
      'Bearer ***',
    );
    return text.length > 300 ? text.substring(0, 300) : text;
  }

  static const _blocked = {
    'host',
    'content-length',
    'connection',
    'transfer-encoding',
    'authorization',
    'proxy-authorization',
    'set-cookie',
  };

  /// Tolerant parse of an AI reply: bare array,
  /// {suggestions:[...]}, {headers:{...}}, flat header
  /// maps, code fences and prose around the JSON are all
  /// accepted. Dangerous / malformed headers are dropped
  /// and caps applied (6 combos, 8 headers each).
  static List<MangaAiSuggestion> parse(String raw) {
    dynamic decoded;
    for (final slice in _jsonSlices(raw)) {
      try {
        decoded = jsonDecode(slice);
        break;
      } catch (_) {}
    }
    final items = switch (decoded) {
      List list => list,
      Map map when map['suggestions'] is List => map['suggestions'] as List,
      Map map when map['combos'] is List => map['combos'] as List,
      Map map when map['candidates'] is List => map['candidates'] as List,
      Map map => [map],
      _ => const [],
    };
    final out = <MangaAiSuggestion>[];
    for (final item in items) {
      if (item is! Map || out.length >= 6) continue;
      final rawHeaders = item['headers'] is Map ? item['headers'] as Map : item;
      var hint = item['cookieHint'] == true || item['needsCookie'] == true;
      final headers = <String, String>{};
      rawHeaders.forEach((k, v) {
        final name = k.toString().trim();
        final value = v.toString().trim();
        if (name.toLowerCase() == 'cookie') {
          if (value.isNotEmpty) hint = true;
          return;
        }
        if (headers.length >= 8 ||
            !RegExp(r'^[A-Za-z0-9-]+$').hasMatch(name) ||
            _blocked.contains(name.toLowerCase()) ||
            value.isEmpty ||
            value.length > 512 ||
            value.contains('\n') ||
            value.contains('\r') ||
            value.contains('<')) {
          return;
        }
        headers[name] = value;
      });
      if (headers.isNotEmpty || hint) {
        out.add((headers: headers, cookieHint: hint));
      }
    }
    return out;
  }

  static Iterable<String> _jsonSlices(String raw) sync* {
    final text = raw.replaceAll(RegExp(r'```(?:json)?'), '').trim();
    yield text;
    final a = text.indexOf('['), b = text.lastIndexOf(']');
    if (a >= 0 && b > a) yield text.substring(a, b + 1);
    final c = text.indexOf('{'), d = text.lastIndexOf('}');
    if (c >= 0 && d > c) yield text.substring(c, d + 1);
  }

  /// Headers that ride on every candidate: the user's
  /// existing non-UA/Referer custom headers (Cookie etc.)
  /// plus the shared cookie jar for [target].
  static Map<String, String> keepFor(String sourceId, String target) {
    final keep = <String, String>{
      for (final e in MangaSourceHeaders.forSource(sourceId).entries)
        if (e.key.toLowerCase() != 'user-agent' &&
            e.key.toLowerCase() != 'referer')
          e.key: e.value,
    };
    if (!keep.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final cookie = MangaSourceHeaders.cookieHeaderFor(target);
      if (cookie.isNotEmpty) keep['Cookie'] = cookie;
    }
    return keep;
  }

  /// Rule-engine combinations: the B398 probe set plus
  /// Accept-Language / Sec-Fetch / Origin / Safari /
  /// Firefox variants, ordered by error class (401/403
  /// puts Referer-bearing extras first).
  static List<Map<String, String>> ruleCandidates({
    required String sourceId,
    required String targetUrl,
    String? sourceRoot,
    String recentError = '',
  }) {
    final base = MangaHeaderProbe.candidates(
      sourceId: sourceId,
      targetUrl: targetUrl,
      sourceRoot: sourceRoot,
    );
    final keep = keepFor(sourceId, targetUrl);
    final root = (sourceRoot ?? '').trim();
    final ref = root.startsWith('http') ? root : '';
    const safari =
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15';
    const firefox =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:126.0) '
        'Gecko/20100101 Firefox/126.0';
    Map<String, String> combo(Map<String, String> extra) => {
      ...keep,
      'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
      ...extra,
    };
    final extras = <Map<String, String>>[
      combo({
        'User-Agent': MangaSourceHeaders.desktopUa,
        if (ref.isNotEmpty) 'Referer': ref,
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'Sec-Fetch-Dest': 'image',
        'Sec-Fetch-Mode': 'no-cors',
        'Sec-Fetch-Site': 'cross-site',
      }),
      combo({
        'User-Agent': MangaSourceHeaders.mobileUa,
        if (ref.isNotEmpty) 'Referer': ref,
        'Accept-Language': 'ja,zh-CN;q=0.8,en;q=0.6',
      }),
      if (ref.isNotEmpty)
        combo({
          'User-Agent': MangaSourceHeaders.desktopUa,
          'Referer': ref,
          'Origin': Uri.parse(ref).origin,
        }),
      combo({
        'User-Agent': safari,
        if (ref.isNotEmpty) 'Referer': ref,
        'Accept-Language': 'zh-CN,zh-Hans;q=0.9',
      }),
      combo({
        'User-Agent': firefox,
        if (ref.isNotEmpty) 'Referer': ref,
        'Accept-Language': 'zh-CN,zh;q=0.8,en-US;q=0.5',
      }),
      combo({'User-Agent': MangaSourceHeaders.desktopUa, 'Accept': '*/*'}),
    ];
    final forbidden = RegExp(r'\b(401|403)\b').hasMatch(recentError);
    return dedupe(forbidden ? [...extras, ...base] : [...base, ...extras]);
  }

  static List<Map<String, String>> dedupe(List<Map<String, String>> all) {
    final seen = <String>{};
    return [
      for (final c in all)
        if (seen.add(
          (c.entries.map((e) => '${e.key.toLowerCase()}=${e.value}').toList()
                ..sort())
              .join('|'),
        ))
          c,
    ].take(24).toList();
  }

  /// Language-neutral winner description: UA kind,
  /// Referer host, extra header names. No secret values.
  static String winnerSummary(Map<String, String> headers) {
    String? pick(String name) => headers.entries
        .where((e) => e.key.toLowerCase() == name)
        .map((e) => e.value)
        .firstOrNull;
    final ua = pick('user-agent');
    final uaKind = ua == null
        ? 'UA=none'
        : ua == MangaSourceHeaders.desktopUa
        ? 'UA=desktop'
        : ua == MangaSourceHeaders.mobileUa
        ? 'UA=mobile'
        : 'UA=custom';
    final referer = pick('referer');
    final host = referer == null ? '' : (Uri.tryParse(referer)?.host ?? '');
    final extra = [
      for (final k in headers.keys)
        if (!{'user-agent', 'referer', 'accept'}.contains(k.toLowerCase())) k,
    ];
    return [
      uaKind,
      if (host.isNotEmpty) 'Referer=$host',
      if (extra.isNotEmpty) extra.join(', '),
    ].join(' · ');
  }
}
