import 'dart:convert';

import 'package:anikumo/services/manga/manga_complex_headers.dart';

/// B409: request sanitization + HTTP 400 retry variants.
///
/// Device reports: several sources answer 400 while the
/// same source works in a browser / the reference app.
/// The shared transport was forwarding source-script
/// headers and bodies verbatim, which produced requests
/// strict servers reject outright:
///
///  * duplicate headers differing only in case (the host
///    added lowercase `content-type` next to a source's
///    `Content-Type`; two Content-Type lines = 400 on
///    many stacks);
///  * forbidden hop-by-hop headers a script copied from
///    a browser capture (Host / Content-Length /
///    Connection / Accept-Encoding) — a stale
///    Content-Length after body re-encoding is a classic
///    400, and a manual Accept-Encoding also disabled
///    auto-decompression (B405);
///  * null / "null" / "undefined" header values (JS
///    values stringified on the way across);
///  * non-Latin-1 header values (CJK cookies / UAs),
///    which dart:io refuses or mangles;
///  * a body on GET/HEAD (fetch forbids it; strict
///    servers 400);
///  * JSON-string bodies sent as text/plain (Dio's
///    default for String data) to GraphQL/JSON APIs.
///
/// Sanitizing once in MangaHttp covers both engines.
/// When a server still answers 400, [manga400Variants]
/// yields semantically-equivalent spellings to retry:
/// minimal headers, swapped UA / dropped Referer, body
/// re-encoding, and query-encoding flips. Every attempt
/// is recorded on the reply so diagnostics can name it.

const _forbidden = {
  'host',
  'content-length',
  'connection',
  'keep-alive',
  'proxy-connection',
  'proxy-authorization',
  'transfer-encoding',
  'te',
  'trailer',
  'upgrade',
  'accept-encoding',
  'expect',
};

final _headerName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

/// Header values must be Latin-1 on the wire; send the
/// UTF-8 bytes raw (what browsers do) instead of letting
/// dart:io throw / mangle CJK values.
String _wireValue(String value) {
  final clean = value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (clean.codeUnits.every((c) => c <= 0xFF)) return clean;
  return latin1.decode(utf8.encode(clean));
}

bool _looksJson(String text) {
  final t = text.trimLeft();
  if (!t.startsWith('{') && !t.startsWith('[')) return false;
  try {
    jsonDecode(t);
    return true;
  } catch (_) {
    return false;
  }
}

/// One sanitized request: headers + body coherent.
({Map<String, dynamic> headers, Object? data}) sanitizeMangaRequest({
  required String method,
  required Map<String, dynamic> headers,
  required Object? data,
}) {
  final verb = method.toUpperCase();
  final out = <String, dynamic>{};
  void put(String key, Object? value) {
    final name = key.trim();
    if (!_headerName.hasMatch(name) || value == null) return;
    final lower = name.toLowerCase();
    if (_forbidden.contains(lower)) return;
    var text = value.toString().trim();
    if (text.isEmpty || text == 'null' || text == 'undefined') return;
    if (lower == 'cookie') {
      final existing =
          out.keys.where((k) => k.toLowerCase() == 'cookie').firstOrNull;
      if (existing != null) {
        out[existing] =
            mergeMangaCookieHeaders(out[existing].toString(), text);
        return;
      }
    }
    out.removeWhere((k, _) => k.toLowerCase() == lower);
    out[name] = _wireValue(text);
  }

  headers.forEach(put);

  String? contentType() => out.entries
      .where((e) => e.key.toLowerCase() == 'content-type')
      .firstOrNull
      ?.value
      .toString()
      .toLowerCase();
  void setContentType(String value) {
    out.removeWhere((k, _) => k.toLowerCase() == 'content-type');
    out['Content-Type'] = value;
  }

  var body = data;
  if (verb == 'GET' || verb == 'HEAD') {
    // fetch() forbids a body here; sources that pass one
    // (usually '' / '{}' placeholders) get 400s from
    // strict servers and proxies.
    body = null;
    out.removeWhere((k, _) => k.toLowerCase() == 'content-type');
    return (headers: out, data: body);
  }
  if (body is Map || body is List) {
    final ct = contentType();
    if (ct == null || ct.startsWith('text/plain')) {
      setContentType('application/json');
    }
    // form-urlencoded + Map: Dio encodes the fields.
  } else if (body is String) {
    if (body.isEmpty) {
      body = null;
      out.removeWhere((k, _) => k.toLowerCase() == 'content-type');
    } else {
      final ct = contentType();
      if ((ct == null || ct.startsWith('text/plain')) && _looksJson(body)) {
        setContentType('application/json');
      }
    }
  } else if (body is num || body is bool) {
    body = jsonEncode(body);
    if (contentType() == null) setContentType('application/json');
  }
  return (headers: out, data: body);
}

/// One 400-retry spelling of a request.
class Manga400Variant {
  const Manga400Variant(this.name, this.url, this.headers, this.data);
  final String name;
  final String url;
  final Map<String, dynamic> headers;
  final Object? data;
}

const _desktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
const _mobileUa =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

/// Semantically-equivalent retry spellings for a request
/// the server answered 400. Ordered cheapest-first; the
/// caller stops at the first non-400. Variants that would
/// be identical to the original are omitted.
List<Manga400Variant> manga400Variants({
  required String method,
  required String url,
  required Map<String, dynamic> headers,
  required Object? data,
}) {
  final variants = <Manga400Variant>[];
  String? header(String name) => headers.entries
      .where((e) => e.key.toLowerCase() == name)
      .firstOrNull
      ?.value
      .toString();

  // 1. Minimal headers: keep only what carries meaning
  //    (auth/cookie/content negotiation). Complex sec-*
  //    sets and custom extras are what strict WAFs and
  //    some APIs 400 on.
  const keep = {
    'user-agent', 'referer', 'cookie', 'authorization',
    'content-type', 'accept',
  };
  final minimal = <String, dynamic>{
    for (final e in headers.entries)
      if (keep.contains(e.key.toLowerCase())) e.key: e.value,
  };
  if (minimal.length != headers.length) {
    variants.add(Manga400Variant('minimal-headers', url, minimal, data));
  }

  // 2. Swapped UA family + no Referer (some APIs reject
  //    mobile UA / cross-site Referer with 400).
  final ua = header('user-agent') ?? '';
  final swapped = <String, dynamic>{
    for (final e in minimal.entries)
      if (e.key.toLowerCase() != 'referer' &&
          e.key.toLowerCase() != 'user-agent')
        e.key: e.value,
    'User-Agent': ua.contains('Mobile') || ua.contains('Android')
        ? _desktopUa
        : _mobileUa,
  };
  variants.add(Manga400Variant('swap-ua-no-referer', url, swapped, data));

  // 3. Body re-encoding: Map <-> JSON string, and
  //    form <-> JSON when the declared type disagrees
  //    with the payload shape.
  final ct = (header('content-type') ?? '').toLowerCase();
  if (data is Map || data is List) {
    if (ct.contains('form-urlencoded')) {
      final h = Map<String, dynamic>.of(minimal)
        ..removeWhere((k, _) => k.toLowerCase() == 'content-type')
        ..['Content-Type'] = 'application/json';
      variants.add(
        Manga400Variant('body-json-instead-of-form', url, h, jsonEncode(data)),
      );
    } else {
      variants.add(
        Manga400Variant('body-json-string', url, minimal, jsonEncode(data)),
      );
    }
  } else if (data is String && _looksJson(data)) {
    if (ct.contains('form-urlencoded')) {
      final h = Map<String, dynamic>.of(minimal)
        ..removeWhere((k, _) => k.toLowerCase() == 'content-type')
        ..['Content-Type'] = 'application/json';
      variants.add(Manga400Variant('body-json-content-type', url, h, data));
    } else {
      variants.add(
        Manga400Variant('body-parsed-json', url, minimal, jsonDecode(data)),
      );
    }
  }

  // 4. Query-encoding flips: '+' vs %20, and one level
  //    of double-encoding (%2520 -> %20) from sources
  //    that encode an already-encoded keyword.
  final qIndex = url.indexOf('?');
  if (qIndex >= 0) {
    final head = url.substring(0, qIndex + 1);
    final query = url.substring(qIndex + 1);
    if (query.contains('+')) {
      variants.add(Manga400Variant(
        'query-plus-to-space',
        '$head${query.replaceAll('+', '%20')}',
        minimal,
        data,
      ));
    } else if (query.contains('%20')) {
      variants.add(Manga400Variant(
        'query-space-to-plus',
        '$head${query.replaceAll('%20', '+')}',
        minimal,
        data,
      ));
    }
    if (RegExp(r'%25[0-9A-Fa-f]{2}').hasMatch(query)) {
      variants.add(Manga400Variant(
        'query-undouble-encode',
        '$head${query.replaceAll('%25', '%')}',
        minimal,
        data,
      ));
    }
  }
  return variants;
}
