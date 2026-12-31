import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/services/manga/manga_http.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';

/// The Dart half of the Venera bridge: everything the JS
/// `sendMessage` forwards here (see venera_scripts.dart).
/// Requests and responses are JSON strings; the JS side parses
/// the returned string back into values.
class VeneraBridge {
  VeneraBridge._();

  /// B398: snapshot of the per-source custom headers JSON
  /// (mangaCustomHeadersJson). This bridge runs inside the
  /// engine isolate, where GStorage is not initialized, so
  /// the UI isolate pushes the snapshot before register /
  /// execute (see QjsEngineHost); _http merges the calling
  /// source's custom headers from it.
  static String customHeadersJson = '';

  static final Dio _dio = Dio(
    BaseOptions(
      // Batch 26: tightened from 15s/30s — a dead or
      // throttling source held its home section on a
      // skeleton for the better part of a minute. Source
      // payloads are small JSON; 10s/20s is ample.
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );

  /// Handles one bridge message; always returns a JSON
  /// string (never throws across the bridge). Batch 34: the
  /// caller is the qjs isolate's injected Dart function; the
  /// source key rides inside the message itself when the
  /// library provides one.
  static Future<String> handle(String rawMessage) async {
    Map<String, dynamic> message;
    try {
      final decoded = jsonDecode(rawMessage);
      if (decoded is! Map) return jsonEncode({'error': 'bad message'});
      message = decoded.cast<String, dynamic>();
    } catch (_) {
      return jsonEncode({'error': 'bad message json'});
    }
    try {
      return switch (message['method']) {
        'http' => await _http(message),
        'delay' => await _delay(message),
        'log' => _log(message),
        'random' => _random(message),
        'getLocale' => jsonEncode('zh-CN'),
        'getPlatform' => jsonEncode('android'),
        'getClipboard' => await _getClipboard(),
        'setClipboard' => await _setClipboard(message),
        // Batch 74: 'UI' never arrives here — the JS shim
        // routes it to the isolate's 'anikumoUi' channel,
        // which relays to MangaUiGateway on the UI isolate.
        _ => jsonEncode({'error': 'unsupported method: ${message['method']}'}),
      };
    } catch (e) {
      return jsonEncode({'error': e.toString()});
    }
  }

  static Future<String> _http(Map<String, dynamic> message) async {
    final method = message['http_method']?.toString() ?? 'GET';
    final url = message['url']?.toString() ?? '';
    final headers = <String, dynamic>{};
    final rawHeaders = message['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value;
      }
    }
    // B398: per-source custom headers on engine-internal
    // requests. message['key'] is stamped by the JS shim
    // (__anikumoHttp: explicit key, else the single
    // in-flight source — never a guess among concurrent
    // sources, so one source's Cookie/Authorization cannot
    // leak onto another source's site). Custom wins over
    // a same-named explicit header; the rest survive.
    // Applied before the GET-cache key so cached variants
    // stay distinct per custom-header set.
    final withCustom = MangaSourceHeaders.mergeCustomHeaders(
      headers,
      MangaSourceHeaders.forEngineKeyInJson(
        customHeadersJson,
        message['key']?.toString(),
      ),
    );
    headers
      ..clear()
      ..addAll(withCustom);
    dynamic data = message['data'];
    // B398: binary request bodies (fetch with an
    // ArrayBuffer body) cross base64-encoded in data_b64.
    final dataB64 = message['data_b64'];
    if (dataB64 is String && dataB64.isNotEmpty) {
      data = base64Decode(dataB64);
    }
    // B398: browser-like UA default (see the MangaKit
    // host) — Dio's stock Dart UA draws 403s from
    // several source sites. An explicit source header
    // always wins. (Referer is added JS-side.)
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] =
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
    }
    // Batch 41: `bytes: true` (Network.fetchBytes) takes the
    // binary path — the body crosses back base64-encoded in
    // body_b64 because the message channel is a JSON string.
    // The old plain-string body corrupted binary payloads
    // (hitomi's index files: "ArrayBuffer object expected").
    final wantBytes = message['bytes'] == true;
    try {
      return jsonEncode(await MangaHttp.request(
        _dio,
        url,
        method: method,
        headers: headers,
        data: data,
        source: message['key']?.toString() ?? '',
        bytes: wantBytes,
        binaryKey: 'body_b64',
        cache: message['cache'] != false,
        retry: message['retry'] != false,
      ));
    } on DioException catch (e) {
      return jsonEncode({'error': '网络请求失败: ${e.message ?? e.type}'});
    }
  }

  static Future<String> _delay(Map<String, dynamic> message) async {
    final ms = (message['time'] as num?)?.toInt() ?? 0;
    if (ms > 0) {
      await Future<void>.delayed(Duration(milliseconds: ms));
    }
    return 'null';
  }

  static String _log(Map<String, dynamic> message) {
    debugPrint(
      '[venera:${message['key'] ?? '?'}] ${message['level'] ?? 'info'}: '
      '${message['content'] ?? message['message'] ?? ''}',
    );
    return 'null';
  }

  static String _random(Map<String, dynamic> message) {
    final random = Random();
    final min = (message['min'] as num?)?.toDouble() ?? 0;
    final max = (message['max'] as num?)?.toDouble() ?? 1;
    if (message['type'] == 'int') {
      final lo = min.toInt();
      final hi = max.toInt();
      final value = hi > lo ? lo + random.nextInt(hi - lo) : lo;
      return jsonEncode(value);
    }
    return jsonEncode(min + random.nextDouble() * (max - min));
  }

  static Future<String> _getClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return jsonEncode(data?.text ?? '');
  }

  static Future<String> _setClipboard(Map<String, dynamic> message) async {
    await Clipboard.setData(
      ClipboardData(text: message['text']?.toString() ?? ''),
    );
    return 'true';
  }
}
