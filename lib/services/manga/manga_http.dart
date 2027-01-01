import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:anikumo/services/gap29/gap29_wiring.dart';
import 'package:anikumo/services/manga/manga_engine_extras.dart';
import 'package:anikumo/services/manga/manga_load_governor.dart';
import 'package:anikumo/services/manga/manga_source_shape.dart';
import 'package:anikumo/services/storage/storage.dart';

import 'js/gbk_table.dart';
import 'package:anikumo/services/manga/manga_request_sanitize.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

class MangaImageGate {
  MangaImageGate({this.maxConcurrent = 8}) : assert(maxConcurrent > 0);
  int maxConcurrent;
  int _running = 0;
  final _waiters = Queue<Completer<void>>();
  int get running => _running;
  int get waiting => _waiters.length;

  Future<T> run<T>(Future<T> Function() task) async {
    if (_running >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    } else {
      _running++;
    }
    try {
      return await task();
    } finally {
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      } else {
        _running--;
      }
    }
  }
}

const mangaImageByteLimit = 24 * 1024 * 1024;
const _transient = {408, 429, 500, 502, 503, 504};

Future<T> mangaRetry<T>(
  Future<T> Function() send, {
  bool safe = true,
  int maxAttempts = 3,
  int? Function(T)? status,
  Future<void> Function(T)? discard,
}) async {
  for (var attempt = 0; ; attempt++) {
    if (!safe || attempt == maxAttempts - 1) return send();
    try {
      final result = await send();
      if (!_transient.contains(status?.call(result))) return result;
      await discard?.call(result);
    } on DioException catch (error) {
      if (!_transient.contains(error.response?.statusCode) &&
          !const {
            DioExceptionType.connectionError,
            DioExceptionType.connectionTimeout,
            DioExceptionType.receiveTimeout,
            DioExceptionType.sendTimeout,
          }.contains(error.type)) {
        rethrow;
      }
    } on SocketException {
      if (!safe) rethrow;
    } on TimeoutException {
      if (!safe) rethrow;
    }
    await Future<void>.delayed(Duration(milliseconds: 200 << attempt));
  }
}

Future<Uint8List> readMangaBytes(
  Stream<List<int>> chunks, {
  int limit = mangaImageByteLimit,
}) async {
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in chunks.timeout(const Duration(seconds: 30))) {
    if (buffer.length + chunk.length > limit) {
      throw const FormatException('Response exceeds manga byte limit');
    }
    buffer.add(chunk);
  }
  return buffer.takeBytes();
}

String decodeMangaText(Uint8List bytes, String contentType) {
  if (bytes.length >= 3 &&
      bytes[0] == 239 &&
      bytes[1] == 187 &&
      bytes[2] == 191) {
    return utf8.decode(bytes, allowMalformed: true);
  }
  final prefix = latin1.decode(bytes.take(1024).toList());
  final charset = RegExp(
    r'''(?:charset|encoding)\s*=\s*["']?([a-z0-9_-]+)''',
    caseSensitive: false,
  ).firstMatch('$contentType\n$prefix')?.group(1)?.toLowerCase();
  final bom = bytes.length < 2 ? 0 : (bytes.first << 8) + bytes[1];
  if (bom == 0xfffe || bom == 0xfeff || charset?.startsWith('utf-16') == true) {
    final order = bom == 0xfeff || (bom != 0xfffe && charset == 'utf-16be')
        ? Endian.big
        : Endian.little;
    final data = ByteData.sublistView(bytes);
    return String.fromCharCodes([
      for (
        var offset = bom == 0xfffe || bom == 0xfeff ? 2 : 0;
        offset + 1 < bytes.length;
        offset += 2
      )
        data.getUint16(offset, order),
      if (bytes.length.isOdd) 0xfffd,
    ]);
  }
  if (charset == 'iso-8859-1' || charset == 'latin1')
    return latin1.decode(bytes);
  if (!const {'gbk', 'gb2312', 'gb18030', 'cp936'}.contains(charset)) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      if (charset != null) return utf8.decode(bytes, allowMalformed: true);
    }
  }
  final text = StringBuffer();
  for (var index = 0; index < bytes.length; index++) {
    final lead = bytes[index];
    if (lead <= 128) {
      text.writeCharCode(lead == 128 ? 0x20ac : lead);
      continue;
    }
    final trail = index + 1 < bytes.length ? bytes[index + 1] : 0;
    if (lead == 255 || trail < 64 || trail == 127 || trail == 255) {
      text.writeCharCode(0xfffd);
      continue;
    }
    index++;
    text.write(
      kGbkDecodeTable[(lead - 129) * 190 + trail - (trail < 127 ? 64 : 65)],
    );
  }
  return text.toString();
}

/// B412: content-decoding by magic bytes, not by header
/// trust. Proxies/CDNs rewrite or strip Content-Encoding,
/// and a gzip body reaching the JS json() shim dies as
/// "unexpected token: ***" with no status or fragment
/// (the MangaDex explore report). Rules:
///   * gzip magic (1f 8b) always decodes, header or not;
///   * zlib magic (78 01/5e/9c/da) and header-declared
///     deflate (zlib-wrapped or raw) attempt to decode;
///   * `br` has no decoder in dart:io — reported as
///     `br-unsupported` so the caller can retry once
///     without advertising br, never silently garbled;
///   * a declared encoding whose bytes are plainly not
///     compressed (proxy already decoded, stale header)
///     passes through annotated, not double-decoded;
///   * any decode failure returns the ORIGINAL bytes with
///     the failure in [note] — never swallowed, never
///     half-decoded garbage presented as the body.
/// [note] is '' only for an untouched identity body.
Future<({Uint8List bytes, String note, bool decoded})>
decodeMangaContentEncoding(Uint8List body, String? contentEncoding) async {
  final declared = (contentEncoding ?? '')
      .toLowerCase()
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty && e != 'identity')
      .toList();
  var current = body;
  final notes = <String>[];
  var decodedAny = false;
  // At most 3 layers (double-gzip happens behind chained
  // proxies); each layer re-sniffs the magic.
  for (var layer = 0; layer < 3; layer++) {
    final isGzip =
        current.length >= 2 && current[0] == 0x1f && current[1] == 0x8b;
    final isZlib =
        current.length >= 2 &&
        current[0] == 0x78 &&
        const {0x01, 0x5e, 0x9c, 0xda}.contains(current[1]);
    try {
      if (isGzip) {
        current = await readMangaBytes(
          gzip.decoder.bind(Stream.value(current)),
        );
        decodedAny = true;
        notes.add(declared.contains('gzip') ? 'gzip' : 'gzip-magic-no-header');
        continue;
      }
      if (isZlib) {
        current = await readMangaBytes(
          zlib.decoder.bind(Stream.value(current)),
        );
        decodedAny = true;
        notes.add(
          declared.contains('deflate')
              ? 'deflate-zlib'
              : 'zlib-magic-no-header',
        );
        continue;
      }
      if (layer == 0 && declared.contains('deflate')) {
        // Raw DEFLATE has no magic to sniff; the header is
        // the only signal. A plain body under a stale
        // header fails here and falls back annotated.
        current = await readMangaBytes(
          ZLibCodec(raw: true).decoder.bind(Stream.value(current)),
        );
        decodedAny = true;
        notes.add('deflate-raw');
        continue;
      }
    } catch (e) {
      notes.add('decode-failed:$e');
      return (bytes: body, note: notes.join('+'), decoded: false);
    }
    break;
  }
  if (!decodedAny && declared.isNotEmpty) {
    if (declared.contains('br')) {
      notes.add('br-unsupported');
    } else {
      // Declared compressed, bytes plain: the proxy
      // already decoded and left a stale header.
      notes.add('${declared.join(',')}-declared-but-plain');
    }
  } else if (decodedAny && declared.contains('br')) {
    // A magic-decoded outer layer can still wrap a br
    // layer (Content-Encoding: br, gzip) — flag it so the
    // caller retries without br instead of handing the
    // source half-decoded bytes.
    notes.add('br-unsupported-after-magic-decode');
  }
  return (bytes: current, note: notes.join('+'), decoded: decodedAny);
}

class MangaHttp {
  static final _gate = MangaImageGate(maxConcurrent: 8);
  // B402 load governance: coalesce identical cacheable
  // GETs, AIMD-tune gate width, fail fast per dead source.
  static final _coalescer = MangaRequestCoalescer();
  static final _adaptive = MangaAdaptiveConcurrency(initial: 8, max: 12);
  static final _breaker = MangaCircuitBreaker();
  static final _clock = Stopwatch()..start();
  static final _cache = <String, ({int expires, Map<String, dynamic> value})>{};
  static final _uncacheable = RegExp(
    r'no-store|no-cache|private|max-age\s*=\s*0\b',
    caseSensitive: false,
  );
  static const _privateHeaders = {
    'range',
    'cookie',
    'authorization',
    'proxy-authorization',
    'x-api-key',
    'x-auth-token',
    'if-none-match',
    'if-modified-since',
  };

  static Map<String, dynamic> _copy(Map<String, dynamic> reply) => {
    ...reply,
    'headers': Map<String, dynamic>.of(
      reply['headers'] as Map<String, dynamic>,
    ),
  };

  static Future<Map<String, dynamic>> request(
    Dio client,
    String url, {
    required String method,
    required Map<String, dynamic> headers,
    required Object? data,
    required String source,
    required bool bytes,
    required String binaryKey,
    bool cache = true,
    bool retry = true,
  }) async {
    final verb = method.toUpperCase();
    url = MangaSourceHeaders.normalizeUrl(url);
    // B414: source sandbox interception + request recorder.
    final blocked = gapSandboxCheck(source, url);
    if (blocked != null) {
      return {
        'status': 403,
        'statusText': blocked,
        'url': url,
        'headers': <String, dynamic>{},
        'body': '',
      };
    }
    gapRecordRequest(verb, url, headers);
    // B409: one sanitization point for both engines —
    // duplicate-case headers, forbidden hop-by-hop
    // headers, null values, GET bodies and JSON bodies
    // mislabelled text/plain were drawing HTTP 400s.
    final clean = sanitizeMangaRequest(
      method: verb,
      headers: headers,
      data: data,
    );
    headers = clean.headers;
    data = clean.data;
    final normalized = SplayTreeMap<String, dynamic>.from({
      for (final entry in {...client.options.headers, ...headers}.entries)
        entry.key.toLowerCase(): entry.value,
    });
    final cacheable =
        cache &&
        source.isNotEmpty &&
        verb == 'GET' &&
        data == null &&
        !normalized.keys.any(_privateHeaders.contains) &&
        Uri.tryParse(url)?.userInfo == '' &&
        !_uncacheable.hasMatch(
          '${normalized['cache-control']} ${normalized['pragma']}',
        );
    final key = cacheable
        ? jsonEncode([source, url, normalized, bytes, binaryKey])
        : '';
    if (_cache.length > 32) {
      _cache.removeWhere(
        (_, entry) => entry.expires <= _clock.elapsedMilliseconds,
      );
    }
    final cached = _cache[key];
    if (cached != null) return _copy(cached.value);
    if (source.isNotEmpty && _breaker.isOpen(source)) {
      return {
        'status': 503,
        'statusText': 'source circuit open',
        'url': url,
        'headers': <String, dynamic>{},
        'body': '',
      };
    }
    if (cacheable && key.isNotEmpty) {
      final shared = await _coalescer.run(
        key,
        () => _requestOnce(
          client,
          url,
          verb: verb,
          headers: headers,
          data: data,
          source: source,
          bytes: bytes,
          binaryKey: binaryKey,
          cache: cache,
          retry: retry,
          normalized: normalized,
          cacheable: cacheable,
          key: key,
        ),
        shouldMemo: (r) {
          // Never memoize private/no-store/set-cookie replies
          // (the response cache below applies the same rule).
          final h = r['headers'] as Map<String, dynamic>;
          return r['status'] == 200 &&
              !h.containsKey('set-cookie') &&
              h['vary'] != '*' &&
              !_uncacheable.hasMatch('${h['cache-control']} ${h['pragma']}');
        },
      );
      return _copy(shared);
    }
    return _requestOnce(
      client,
      url,
      verb: verb,
      headers: headers,
      data: data,
      source: source,
      bytes: bytes,
      binaryKey: binaryKey,
      cache: cache,
      retry: retry,
      normalized: normalized,
      cacheable: cacheable,
      key: key,
    );
  }

  static Future<Map<String, dynamic>> _requestOnce(
    Dio client,
    String url, {
    required String verb,
    required Map<String, dynamic> headers,
    required Object? data,
    required String source,
    required bool bytes,
    required String binaryKey,
    required bool cache,
    required bool retry,
    required Map<String, dynamic> normalized,
    required bool cacheable,
    required String key,
  }) async {
    final logWatch = Stopwatch()..start();
    Future<
      ({Map<String, dynamic> reply, Map<String, dynamic> headers, int size})
    >
    send(
      String reqUrl,
      Map<String, dynamic> reqHeaders,
      Object? reqData,
    ) => mangaRetry(
      () => _gate.run(() async {
        final hasContentType = reqHeaders.keys.any(
          (k) => k.toLowerCase() == 'content-type',
        );
        final response = await client.request<ResponseBody>(
          reqUrl,
          data: reqData,
          options: Options(
            method: verb,
            headers: reqHeaders,
            responseType: ResponseType.stream,
            validateStatus: (_) => true,
            maxRedirects: 5,
            contentType: reqData is Map && !hasContentType
                ? Headers.jsonContentType
                : null,
          ),
        );
        final fields = <String, dynamic>{};
        response.headers.forEach((name, values) {
          fields[name.toLowerCase()] = name.toLowerCase() == 'set-cookie'
              ? values
              : values.join(', ');
        });
        var rawBody = await readMangaBytes(response.data!.stream);
        // B412: decode by magic, not header trust (see
        // decodeMangaContentEncoding). A decoded or
        // stale-declared body drops the now-false
        // Content-Encoding so sources/classification do not
        // double-decode or mislabel it compressed.
        final contentDecoding = await decodeMangaContentEncoding(
          rawBody,
          fields['content-encoding']?.toString(),
        );
        var body = contentDecoding.bytes;
        if ((contentDecoding.decoded &&
                !contentDecoding.note.contains('br-unsupported')) ||
            contentDecoding.note.contains('declared-but-plain')) {
          fields.remove('content-encoding');
        }
        // B409 perf: decoding a multi-MB HTML/JSON body on
        // the UI isolate janks browsing; large bodies decode
        // off-thread (small ones stay inline — isolate spawn
        // would cost more than the decode).
        var text = bytes
            ? ''
            : body.length > 384 * 1024
            ? await Isolate.run(
                () => decodeMangaText(body, '${fields['content-type']}'),
              )
            : decodeMangaText(body, '${fields['content-type']}');
        // B403: response-shape wiring. JSONP unwraps to plain
        // JSON (sources parse JSON, not callback wrappers);
        // HTML/mixed bodies pass through untouched (sources
        // parse markup) but are classified, and an access
        // block (login/region/cloudflare/rate-limit) is
        // annotated on the reply + statusText marker so the
        // source error, diagnostics and reader can name it
        // instead of collapsing to an empty list.
        final responseKind = bytes
            ? 'bytes'
            : classifyMangaResponse(
                body: text,
                headers: {for (final e in fields.entries) e.key: '${e.value}'},
              );
        if (!bytes && responseKind == 'jsonp') {
          final extracted = extractMangaJson(text);
          if (extracted != null) text = jsonEncode(extracted);
        }
        final accessBlock = bytes
            ? 'none'
            : detectMangaAccessBlock(
                status: response.statusCode ?? 0,
                body: text.length > 8192 ? text.substring(0, 8192) : text,
                headers: {for (final e in fields.entries) e.key: '${e.value}'},
              );
        final reply = <String, dynamic>{
          'status': response.statusCode ?? 0,
          'statusText': accessBlock == 'none'
              ? (response.statusMessage ?? '')
              : 'access-block:$accessBlock ${response.statusMessage ?? ''}',
          'url': response.realUri.toString(),
          'headers': fields,
          'body': text,
          'responseKind': responseKind,
          'accessBlock': accessBlock,
          if (contentDecoding.note.isNotEmpty)
            'contentDecoding': contentDecoding.note,
          if (bytes)
            binaryKey: body.length > 512 * 1024
                ? await Isolate.run(() => base64Encode(body))
                : base64Encode(body),
        };
        return (reply: reply, headers: fields, size: body.length);
      }),
      safe: retry && reqData == null && (verb == 'GET' || verb == 'HEAD'),
      // B418: connection-reset hosts (copy API) need a
      // third attempt; backoff in mangaRetry spaces them.
      maxAttempts: 3,
      status: (value) => value.reply['status'] as int,
    );
    late ({Map<String, dynamic> reply, Map<String, dynamic> headers, int size})
    result;
    try {
      result = await send(url, headers, data);
    } on DioException catch (e) {
      // B418: known API mirror hosts — the copy API host
      // resets connections for stretches (device + curl
      // empty-reply) while its mirror serves the same
      // paths. One mirror attempt on transport failure,
      // idempotent reads only; original error rethrows if
      // the mirror also fails.
      final mirror = (retry && data == null && (verb == 'GET' || verb == 'HEAD'))
          ? mangaMirrorUrl(url)
          : null;
      if (mirror == null ||
          !const {
            DioExceptionType.connectionError,
            DioExceptionType.connectionTimeout,
            DioExceptionType.receiveTimeout,
            DioExceptionType.sendTimeout,
          }.contains(e.type)) {
        rethrow;
      }
      result = await send(mirror, headers, data);
      result.reply['mirrorRetry'] = mirror;
    }
    // B412: a `br` body cannot be decoded here (no brotli
    // in dart:io) and must not reach the source as garbage
    // bytes. Retry once advertising only gzip/deflate —
    // idempotent reads only — and record the attempt; if
    // the retry still answers br, its reply keeps the
    // explicit br-unsupported annotation for diagnostics.
    if (retry &&
        data == null &&
        (verb == 'GET' || verb == 'HEAD') &&
        '${result.reply['contentDecoding']}'.contains('br-unsupported')) {
      final noBrHeaders = <String, dynamic>{
        for (final e in headers.entries)
          if (e.key.toLowerCase() != 'accept-encoding') e.key: e.value,
        'Accept-Encoding': 'gzip, deflate',
      };
      try {
        final next = await send(url, noBrHeaders, data);
        final note = '${next.reply['contentDecoding'] ?? ''}';
        next.reply['contentDecoding'] = note.isEmpty
            ? 'br-retry-ok'
            : '$note+br-retry';
        result = next;
      } catch (_) {
        result.reply['contentDecoding'] =
            '${result.reply['contentDecoding']}+br-retry-failed';
      }
    }
    // B418: bot-challenge retry. MangaDex's API answers a
    // browser UA with a 302 to /edge/challenge (HTML 200
    // after redirects — the explore "response is not JSON"
    // report); curl proof: browser UA -> challenge HTML,
    // app UA -> JSON 200. Our host injects a browser UA
    // when the source set none, so retry once with a
    // non-browser UA and no client-hint/fetch-metadata
    // headers. Idempotent reads only.
    if (retry &&
        data == null &&
        (verb == 'GET' || verb == 'HEAD') &&
        isMangaBotChallenge(
          finalUrl: '${result.reply['url'] ?? ''}',
          body: '${result.reply['body'] ?? ''}',
          responseKind: '${result.reply['responseKind'] ?? ''}',
        )) {
      final appHeaders = <String, dynamic>{
        for (final e in headers.entries)
          if (!e.key.toLowerCase().startsWith('sec-') &&
              e.key.toLowerCase() != 'user-agent')
            e.key: e.value,
        'User-Agent': 'Anikumo/1.6.5',
        'Accept': 'application/json, */*;q=0.8',
      };
      try {
        final next = await send(url, appHeaders, data);
        if (!isMangaBotChallenge(
          finalUrl: '${next.reply['url'] ?? ''}',
          body: '${next.reply['body'] ?? ''}',
          responseKind: '${next.reply['responseKind'] ?? ''}',
        )) {
          next.reply['challengeRetry'] = 'app-ua-ok';
          result = next;
        } else {
          result.reply['challengeRetry'] = 'app-ua-still-challenged';
        }
      } catch (_) {
        result.reply['challengeRetry'] = 'app-ua-failed';
      }
    }
    // B409: HTTP 400 retry variants. A 400 is the server
    // rejecting the request's SPELLING (headers / body
    // encoding / query encoding), not the content — retry
    // semantically-equivalent spellings and record every
    // attempt on the reply for diagnostics. Bounded:
    // at most 3 extra sends, only when retry is allowed.
    if (retry && result.reply['status'] == 400) {
      final attempts = <String>['original:400'];
      for (final variant in manga400Variants(
        method: verb,
        url: url,
        headers: headers,
        data: data,
      ).take(3)) {
        try {
          final next = await send(variant.url, variant.headers, variant.data);
          attempts.add('${variant.name}:${next.reply['status']}');
          result = next;
          if (next.reply['status'] != 400) break;
        } catch (e) {
          attempts.add('${variant.name}:error');
          break;
        }
      }
      result.reply['http400Retries'] = attempts;
    }
    final fields = result.headers;
    if (cacheable &&
        key.length < 8192 &&
        result.reply['status'] == 200 &&
        !fields.containsKey('set-cookie') &&
        fields['vary'] != '*' &&
        !_uncacheable.hasMatch(
          '${fields['cache-control']} ${fields['pragma']}',
        ) &&
        result.size < 256 * 1024 &&
        jsonEncode(fields).length < 16384) {
      final maxAge = RegExp(
        r'max-age\s*=\s*(\d+)',
        caseSensitive: false,
      ).firstMatch('${fields['cache-control']}')?.group(1);
      final ttl = (int.tryParse(maxAge ?? '') ?? 5).clamp(0, 5);
      _cache[key] = (
        expires: _clock.elapsedMilliseconds + ttl * 1000,
        value: _copy(result.reply),
      );
      while (_cache.length > 32) {
        _cache.remove(_cache.keys.first);
      }
    }
    // B401: in-memory request log (diagnostics page),
    // URL secrets masked, toggleable in settings.
    try {
      if (GStorage.getSetting(SettingsKeys.mangaRequestLogEnabled)) {
        MangaRequestLog.record(
          MangaRequestLogEntry(
            method: verb,
            url: url,
            status: result.reply['status'] as int?,
            elapsedMs: logWatch.elapsedMilliseconds,
            sourceId: source,
            error: [
              if (result.reply['http400Retries'] is List)
                '400 retries: ${(result.reply['http400Retries'] as List).join(' -> ')}',
              if ('${result.reply['contentDecoding'] ?? ''}'.contains(
                RegExp(r'br-unsupported|decode-failed'),
              ))
                'content-decoding: ${result.reply['contentDecoding']}',
            ].join('; '),
          ),
        );
      }
    } catch (_) {}
    final status = result.reply['status'] as int? ?? 0;
    if (status >= 200 && status < 400) {
      _adaptive.onSuccess(elapsedMs: logWatch.elapsedMilliseconds);
      if (source.isNotEmpty) _breaker.onSuccess(source);
    } else if (status >= 500 || status == 0) {
      _adaptive.onFailure();
      if (source.isNotEmpty) _breaker.onFailure(source);
    }
    _gate.maxConcurrent = _adaptive.limit;
    return result.reply;
  }
}


/// B418: bot-challenge page detection (MangaDex edge
/// challenge and kin): final URL on a challenge path, or
/// an HTML body naming the challenge. Plain HTML source
/// pages (responseKind html, no challenge wording) do
/// not match.
bool isMangaBotChallenge({
  required String finalUrl,
  required String body,
  required String responseKind,
}) {
  final lowerUrl = finalUrl.toLowerCase();
  if (lowerUrl.contains('/edge/challenge') ||
      lowerUrl.contains('bot-challenge') ||
      lowerUrl.contains('/challenge?')) {
    return true;
  }
  final head = body.length > 4096 ? body.substring(0, 4096) : body;
  final lower = head.toLowerCase();
  return lower.contains('bot challenge') ||
      lower.contains('redirecting to bot challenge') ||
      (responseKind == 'html' &&
          lower.contains('challenge') &&
          lower.contains('verify you are human'));
}

/// B418: same-path mirror for API hosts known to reset
/// connections in stretches. Null when no mirror known.
String? mangaMirrorUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  const mirrors = {
    'api.copy2000.online': 'api.copy-manga.com',
    'api.copy-manga.com': 'api.copy2000.online',
  };
  final host = mirrors[uri.host.toLowerCase()];
  if (host == null) return null;
  return uri.replace(host: host).toString();
}
