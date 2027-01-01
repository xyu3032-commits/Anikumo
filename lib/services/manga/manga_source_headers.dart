import 'dart:convert';

import 'package:anikumo/services/manga/manga_complex_headers.dart';
import 'package:anikumo/services/manga/manga_header_library.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B398-C: per-source custom request headers + page-image
/// adaptation. Root cause of most black-reader reports:
/// the ordinary page path sent ONLY source-declared
/// headers (usually none) — no UA/Referer/cookie — so
/// anti-leech CDNs 403'd and the reader discarded the
/// error. Here user custom > source-declared > browser
/// defaults, with the shared cookie jar riding along.

/// B408: derive the source SITE url for web login /
/// verification / Referer. A Venera source's `url` field
/// is its UPDATE link (jsdelivr .../komiic.js), not the
/// site — opening it as the login page showed raw JS.
/// Never return a .js / code-host URL: prefer an explicit
/// Referer, then settings defaults (baseUrl/domain/...),
/// then the most frequent non-code host in the script
/// (api. stripped for the human site).
String? deriveMangaSiteUrl(String code, {String? referer}) {
  bool bad(Uri u) {
    final h = u.host.toLowerCase();
    return u.path.toLowerCase().endsWith('.js') ||
        h.contains('jsdelivr') ||
        h.contains('github') ||
        h.contains('unpkg') ||
        h.contains('gitlab') ||
        h.startsWith('cdn.') ||
        h.contains('cloudflare') ||
        h.isEmpty;
  }

  String? clean(String? raw) {
    if (raw == null) return null;
    final u = Uri.tryParse(raw.trim());
    if (u == null || !u.scheme.startsWith('http') || bad(u)) return null;
    var host = u.host;
    if (host.startsWith('api.')) host = host.substring(4);
    return '${u.scheme}://$host/';
  }

  final fromReferer = clean(referer);
  if (fromReferer != null) return fromReferer;
  // Settings defaults: baseUrl / apiUrl / domain / site...
  for (final m in RegExp(
    r"""(?:baseUrl|apiUrl|siteUrl|domain|host|website|homeUrl)\s*[:=]\s*['"](https?://[^'"]+)['"]""",
  ).allMatches(code)) {
    final v = clean(m.group(1));
    if (v != null) return v;
  }
  final counts = <String, int>{};
  final schemes = <String, String>{};
  for (final m in RegExp(r'''https?://[^\s'"`)\]]+''').allMatches(code)) {
    final u = Uri.tryParse(m.group(0)!);
    if (u == null || bad(u)) continue;
    var host = u.host.toLowerCase();
    if (host.startsWith('api.')) host = host.substring(4);
    counts[host] = (counts[host] ?? 0) + 1;
    schemes[host] = u.scheme;
  }
  if (counts.isEmpty) return null;
  final best = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
  return '${schemes[best.key]}://${best.key}/';
}

class MangaSourceHeaders {
  MangaSourceHeaders._();

  static const desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  static const mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  // B409 perf: cover cards merge headers in build(), and
  // every merge used to jsonDecode the whole custom-header
  // store + cookie jar again — per card, per rebuild,
  // while scrolling. Memoize by the raw stored string.
  static String? _decodeMemoRaw;
  static Map<String, Map<String, String>> _decodeMemo = const {};

  static Map<String, Map<String, String>> _decodeAll(String raw) {
    if (raw.isEmpty) return {};
    if (raw == _decodeMemoRaw) return _decodeMemo;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _decodeMemoRaw = raw;
        _decodeMemo = const {};
        return {};
      }
      final result = {
        for (final e in decoded.entries)
          if (e.value is Map)
            e.key.toString(): {
              for (final h in (e.value as Map).entries)
                if (h.key.toString().trim().isNotEmpty &&
                    h.value.toString().trim().isNotEmpty)
                  h.key.toString().trim(): h.value.toString().trim(),
            },
      };
      _decodeMemoRaw = raw;
      _decodeMemo = result;
      return result;
    } catch (_) {
      // B420: memoize corrupt payloads too — cover cards
      // call this per rebuild while scrolling.
      _decodeMemoRaw = raw;
      _decodeMemo = const {};
      return {};
    }
  }

  static Map<String, Map<String, String>> _all() {
    try {
      return _decodeAll(
        GStorage.getSetting(SettingsKeys.mangaCustomHeadersJson),
      );
    } catch (_) {
      // Storage not initialized (engine isolate / tests):
      // no custom headers rather than a crash mid-request.
      return {};
    }
  }

  /// Raw stored JSON, for handing to the legacy engine
  /// isolate (which cannot read GStorage itself).
  static String customHeadersJson() {
    try {
      return GStorage.getSetting(SettingsKeys.mangaCustomHeadersJson);
    } catch (_) {
      return '';
    }
  }

  /// The user's custom headers for [sourceId] ({} if none).
  static Map<String, String> forSource(String sourceId) =>
      Map.of(_all()[sourceId] ?? const {});

  /// B398: custom headers by ENGINE key. Custom headers are
  /// stored under the source id (`js:<jsKey>`), but engine
  /// transports only know their own key: MangaKit envelopes
  /// carry the manifest key (normally == jsKey), the legacy
  /// bridge carries the library instance key. Accept the
  /// bare key, the `js:`-prefixed id, or an already-prefixed
  /// key; the canonical `js:` entry wins on conflicts.
  static Map<String, String> _pickForEngineKey(
    Map<String, Map<String, String>> all,
    String? engineKey,
  ) {
    final key = (engineKey ?? '').trim();
    if (key.isEmpty) return {};
    final bare = key.startsWith('js:') ? key.substring(3) : key;
    final out = <String, String>{};
    (all[bare] ?? const <String, String>{}).forEach((k, v) => _put(out, k, v));
    (all['js:$bare'] ?? const <String, String>{}).forEach(
      (k, v) => _put(out, k, v),
    );
    return out;
  }

  static Map<String, String> forEngineKey(String? engineKey) =>
      _pickForEngineKey(_all(), engineKey);

  /// Same lookup from a raw JSON snapshot (legacy engine
  /// isolate path; see [customHeadersJson]).
  static Map<String, String> forEngineKeyInJson(
    String rawJson,
    String? engineKey,
  ) => _pickForEngineKey(_decodeAll(rawJson), engineKey);

  /// B398: merge [custom] over a source's explicit
  /// [declared] headers for an engine-internal request.
  /// Explicit source headers survive untouched unless the
  /// user set the same header (case-insensitive), in which
  /// case the custom value wins — that override is the
  /// whole point of per-source custom headers.
  /// B418: a source-declared Referer with a real path
  /// (Komiic's chapter page) is load-bearing — its image
  /// API answers 400 to the site-root Referer (curl:
  /// chapter 200 / root 400) — so a custom ROOT Referer
  /// must not clobber it. A custom Referer with its own
  /// path still wins (explicit user override).
  static bool refererClobbersSpecific(String declared, String custom) {
    final d = Uri.tryParse(declared.trim());
    final c = Uri.tryParse(custom.trim());
    if (d == null || c == null) return false;
    final dPath = d.path.isEmpty ? '/' : d.path;
    final cPath = c.path.isEmpty ? '/' : c.path;
    return dPath != '/' && cPath == '/';
  }

  static Map<String, dynamic> mergeCustomHeaders(
    Map<String, dynamic> declared,
    Map<String, String> custom,
  ) {
    final out = Map<String, dynamic>.of(declared);
    final declaredReferer = declared.entries
        .where((e) => e.key.toLowerCase() == 'referer')
        .firstOrNull
        ?.value
        .toString();
    custom.forEach((k, v) {
      if (k.trim().isEmpty || v.trim().isEmpty) return;
      // B420: hop-by-hop / Accept-Encoding custom values
      // must never reach a request (B405 red line), even
      // if saved before this guard existed.
      if (mangaForbiddenHeaders.contains(k.trim().toLowerCase())) return;
      if (k.trim().toLowerCase() == 'referer' &&
          declaredReferer != null &&
          refererClobbersSpecific(declaredReferer, v)) {
        return;
      }
      out.removeWhere(
        (existing, _) => existing.toLowerCase() == k.trim().toLowerCase(),
      );
      out[k.trim()] = v.trim();
    });
    return out;
  }

  static final _headerNameRe = RegExp(r"^[!#\$%&'*+\-.^_`|~0-9A-Za-z]+$");

  static Future<void> save(String sourceId, Map<String, String> headers) async {
    // B420: copy — _all() may return the decode memo, and
    // mutating it would pollute reads if the write fails.
    final all = {
      for (final e in _all().entries) e.key: Map<String, String>.of(e.value),
    };
    final cleaned = <String, String>{};
    for (final e in headers.entries) {
      final key = e.key.trim();
      final value = e.value.trim();
      if (key.isEmpty || value.isEmpty) continue;
      if (mangaForbiddenHeaders.contains(key.toLowerCase())) continue;
      if (!_headerNameRe.hasMatch(key)) continue;
      if (value.contains('\n') || value.contains('\r')) continue;
      cleaned.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
      cleaned[key] = value;
    }
    if (cleaned.isEmpty) {
      all.remove(sourceId);
    } else {
      all[sourceId] = cleaned;
    }
    await GStorage.putSetting(
      SettingsKeys.mangaCustomHeadersJson,
      jsonEncode(all),
    );
  }

  /// Cookie header from the shared jar (mangaJsCookiesJson,
  /// host -> name -> value; parent domains ride along).
  static String? _jarMemoRaw;
  static Map<dynamic, dynamic>? _jarMemo;

  static String cookieHeaderFor(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return '';
    try {
      final raw = GStorage.getSetting(SettingsKeys.mangaJsCookiesJson);
      // (getSetting inside the try: uninitialized storage
      // in an engine isolate must not crash a request.)
      if (raw.isEmpty) return '';
      final decoded =
          raw == _jarMemoRaw ? _jarMemo : jsonDecode(raw);
      if (raw != _jarMemoRaw) {
        _jarMemoRaw = raw;
        _jarMemo = decoded is Map ? decoded : null;
      }
      if (decoded is! Map) return '';
      final pairs = <String, String>{};
      decoded.forEach((domain, values) {
        final d = domain.toString();
        if ((host == d || host.endsWith('.$d')) && values is Map) {
          values.forEach((k, v) => pairs[k.toString()] = v.toString());
        }
      });
      return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
    } catch (_) {
      return '';
    }
  }

  static void _put(Map<String, String> into, String key, String value) {
    if (value.trim().isEmpty) return;
    into.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
    into[key] = value.trim();
  }

  static String? imageReferer(String url, {String? hint}) {
    final base = Uri.tryParse(hint?.trim() ?? '');
    if (base != null && base.host.isNotEmpty && base.userInfo.isEmpty &&
        (base.scheme == 'http' || base.scheme == 'https')) {
      return base.removeFragment().toString();
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return '${uri.origin}/';
  }

  /// Effective headers: defaults < declared < custom.
  /// Missing Referer defaults to [refererHint] else the
  /// image host root; Cookie falls back to the jar.
  static Map<String, String> merge({
    required String sourceId,
    required String url,
    Map<String, String> declared = const {},
    String? refererHint,
  }) {
    if (url.startsWith('file://')) return const {};
    // B402: full complex set (client hints, fetch
    // metadata, priority, canonical order); declared <
    // custom, {host}/{referer} vars substituted, cookie
    // pairs merge instead of clobbering.
    var custom = forSource(sourceId);
    // B418: page-image merge — same Referer rule as
    // mergeCustomHeaders, plus a custom Accept that does
    // not admit images (text/html from a header preset)
    // must not replace the image Accept on page loads.
    final declaredReferer = declared.entries
        .where((e) => e.key.toLowerCase() == 'referer')
        .firstOrNull
        ?.value;
    custom = {
      for (final e in custom.entries)
        if (!(e.key.toLowerCase() == 'referer' &&
                declaredReferer != null &&
                refererClobbersSpecific(declaredReferer, e.value)) &&
            !(e.key.toLowerCase() == 'accept' &&
                !e.value.toLowerCase().contains('image') &&
                !e.value.contains('*/*')))
          e.key: e.value,
    };
    final ua = custom.entries
            .where((e) => e.key.toLowerCase() == 'user-agent')
            .firstOrNull
            ?.value ??
        declared.entries
            .where((e) => e.key.toLowerCase() == 'user-agent')
            .firstOrNull
            ?.value ??
        desktopUa;
    final jarCookie = cookieHeaderFor(url);
    // B409 perf: identical merges (same source/url/declared
    // across grid rebuilds) return the memoized map.
    final memoKey = '$sourceId|$url|${refererHint ?? ''}|${declared.entries.map((e) => '${e.key}=${e.value}').join('&')}|$jarCookie|${custom.entries.map((e) => '${e.key}=${e.value}').join('&')}';
    final memoHit = _mergeMemo[memoKey];
    if (memoHit != null) return memoHit;
    final built = buildMangaComplexHeaders(
      url: url,
      userAgent: ua,
      kind: 'image',
      referer: imageReferer(url, hint: refererHint),
      userLayers: [
        declared,
        if (jarCookie.isNotEmpty) {'Cookie': jarCookie},
        custom,
      ],
    );
    if (_mergeMemo.length > 256) _mergeMemo.clear();
    // B420: memoized map is shared across cards; hand out
    // an unmodifiable view so a caller mutating its copy
    // cannot poison every later merge.
    final frozen = Map<String, String>.unmodifiable(built);
    _mergeMemo[memoKey] = frozen;
    return frozen;
  }

  static final _mergeMemo = <String, Map<String, String>>{};

  /// Normalizes one page URL spelling: trims, decodes
  /// `&amp;`, completes protocol-relative (`//cdn/…`) and
  /// relative (`/img/…`, `img/…`) URLs against [baseUrl]
  /// (source site / detail page). Unresolvable input is
  /// returned trimmed so the reader can show it as the
  /// failure reason instead of dropping the page.
  static String normalizeUrl(String raw, {String? baseUrl}) {
    var url = raw.trim().replaceAll('&amp;', '&');
    if (url.isEmpty) return '';
    if (url.toLowerCase().startsWith('data:')) return url;
    // B407: sources hand back Windows-style backslashes,
    // raw spaces and unescaped CJK in page URLs; the image
    // cache / HTTP layer then fails the request outright
    // (black page). Encode only what must be encoded and
    // preserve existing %XX escapes (signed URLs).
    url = url.replaceAll('\\', '/');
    final lower = url.toLowerCase();
    String finish(String u) => _encodeUrlUnsafe(u);
    if (url.startsWith('//')) return finish('https:$url');
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('file://')) {
      final schemeEnd = url.indexOf('://');
      return finish(
        '${lower.substring(0, schemeEnd)}${url.substring(schemeEnd)}',
      );
    }
    final base = Uri.tryParse((baseUrl ?? '').trim());
    if (base != null && base.host.isNotEmpty) {
      return finish(base.resolve(url).toString());
    }
    return finish(url);
  }

  /// Percent-encodes spaces, controls and non-ASCII in a
  /// URL without touching existing escapes or structure.
  static String _encodeUrlUnsafe(String url) {
    final out = StringBuffer();
    for (final rune in url.runes) {
      if (rune <= 0x20 || rune == 0x7F || rune > 0x7E) {
        for (final byte in utf8.encode(String.fromCharCode(rune))) {
          out.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
        }
      } else {
        out.writeCharCode(rune);
      }
    }
    return out.toString();
  }

  /// Field-name tolerance for page entries a source hands
  /// back as maps: url/src/image/img/pic/path/href/
  /// data-src/original/large/cover (nested one level under
  /// data/item), headers under headers/header. Returns
  /// null when no URL-ish field exists.
  static MangaPage? pageFromDynamic(dynamic entry, {String? baseUrl}) {
    if (entry is String) {
      final url = normalizeUrl(entry, baseUrl: baseUrl);
      return url.isEmpty ? null : MangaPage(url);
    }
    if (entry is! Map) return null;
    const urlKeys = [
      'url',
      'src',
      'image',
      'img',
      'pic',
      'path',
      'href',
      'data-src',
      'dataSrc',
      'original',
      'large',
      'cover',
      'imageUrl',
      'imgUrl',
      'file',
    ];
    String? found;
    for (final key in urlKeys) {
      final v = entry[key];
      if (v is String && v.trim().isNotEmpty) {
        found = v;
        break;
      }
    }
    if (found == null) {
      for (final nest in const ['data', 'item', 'image', 'page']) {
        final inner = entry[nest];
        if (inner is Map) {
          final page = pageFromDynamic(inner, baseUrl: baseUrl);
          if (page != null) return page;
        }
      }
      return null;
    }
    final headers = <String, String>{};
    final rawHeaders = entry['headers'] ?? entry['header'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) => headers[k.toString()] = v.toString());
    }
    return MangaPage(normalizeUrl(found, baseUrl: baseUrl), headers: headers);
  }

  /// Reader/download entry point: normalize every page URL
  /// and attach effective headers. Empty-URL pages are
  /// KEPT (the reader shows a per-page 空URL error with
  /// retry) instead of silently shrinking the chapter.
  static List<MangaPage> adaptPages(
    List<MangaPage> pages, {
    required String sourceId,
    String? baseUrl,
    String? refererHint,
  }) {
    return [
      for (final page in pages) _adaptOne(page, sourceId, baseUrl, refererHint),
    ];
  }

  static MangaPage _adaptOne(
    MangaPage page,
    String sourceId,
    String? baseUrl,
    String? refererHint,
  ) {
    var effective = page;
    // Some sources hand back the page entry stringified
    // ({"src": "…", "headers": {...}}) instead of a URL.
    final trimmed = page.url.trim();
    if (trimmed.startsWith('{')) {
      try {
        final parsed = pageFromDynamic(jsonDecode(trimmed), baseUrl: baseUrl);
        if (parsed != null) {
          effective = MangaPage(
            parsed.url,
            headers: {...parsed.headers, ...page.headers},
            transformOf: page.transformOf,
            modifyCode: page.modifyCode,
            fallbackOf: page.fallbackOf,
          );
        }
      } catch (_) {}
    }
    final url = normalizeUrl(effective.url, baseUrl: baseUrl);
    return MangaPage(
      url,
      headers: merge(
        sourceId: sourceId,
        url: url,
        declared: effective.headers,
        refererHint: refererHint ?? baseUrl,
      ),
      transformOf: effective.transformOf,
      modifyCode: effective.modifyCode,
      fallbackOf: effective.fallbackOf,
    );
  }
}

/// B398-C: why one page image failed, in user terms.
/// [httpCode] is set for HTTP-status failures.
class MangaPageFailure {
  const MangaPageFailure(this.kind, {this.httpCode, this.detail = ''});

  /// 'empty' | 'http' | 'decode' | 'network' | 'timeout' |
  /// 'login' | 'region' | 'rate-limit' | 'verification' | 'unknown'
  final String kind;
  final int? httpCode;
  final String detail;
}

/// Classifies an image-load error (CachedNetworkImage /
/// Dio / codec) without depending on their types: status
/// codes are read off the error's own fields/text.
MangaPageFailure classifyMangaPageError(String url, Object? error) {
  if (url.trim().isEmpty) return const MangaPageFailure('empty');
  final text = '$error';
  final codeMatch = RegExp(
    r'(?:status ?code(?: of)?[:= ]+|HTTP[/ ]\d(?:\.\d)?\s+)(\d{3})',
    caseSensitive: false,
  ).firstMatch(text);
  final code = codeMatch == null ? null : int.tryParse(codeMatch.group(1)!);
  final lower = text.toLowerCase();
  // B403: access blocks named by MangaHttp markers / site
  // wording get their own reader reason instead of a bare
  // HTTP code (换头 cannot fix login/region/rate-limit).
  if (lower.contains('access-block:login') ||
      lower.contains('login required') ||
      lower.contains('请先登录')) {
    return MangaPageFailure('login', httpCode: code, detail: text);
  }
  if (lower.contains('access-block:region') ||
      lower.contains('not available in your') ||
      lower.contains('地区限制')) {
    return MangaPageFailure('region', httpCode: code, detail: text);
  }
  if (lower.contains('access-block:rate-limit') ||
      lower.contains('too many requests') ||
      code == 429) {
    return MangaPageFailure('rate-limit', httpCode: code, detail: text);
  }
  if (lower.contains('access-block:cloudflare') ||
      lower.contains('cloudflare') ||
      lower.contains('just a moment')) {
    return MangaPageFailure('verification', httpCode: code, detail: text);
  }
  if (code != null && code >= 400) {
    return MangaPageFailure('http', httpCode: code, detail: text);
  }
  if (lower.contains('invalid image') ||
      lower.contains('codec') ||
      lower.contains('decode') ||
      lower.contains('not image data') ||
      lower.contains('image bytes invalid') ||
      lower.contains('format')) {
    return MangaPageFailure('decode', detail: text);
  }
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return MangaPageFailure('timeout', detail: text);
  }
  if (lower.contains('socket') ||
      lower.contains('connection') ||
      lower.contains('host lookup') ||
      lower.contains('network')) {
    return MangaPageFailure('network', detail: text);
  }
  return MangaPageFailure('unknown', detail: text);
}
