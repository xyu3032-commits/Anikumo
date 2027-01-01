import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/hotfix/hotfix_service.dart';
import 'package:anikumo/services/manga/js/manga_ui_gateway.dart';
import 'package:anikumo/services/manga/js/mangakit_image_registry.dart';
import 'package:anikumo/services/manga/js/venera_engine.dart';
import 'package:anikumo/services/manga/js/web_compat.dart';
import 'package:anikumo/services/manga/manga_http.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';
import 'package:anikumo/services/manga/manga_source_shape.dart';

/// Batch 198: an error surfaced from the MangaKit runtime,
/// carrying the framework's stable error code (e.g.
/// MK_VERIFICATION_REQUIRED) so the UI can react precisely
/// instead of string-matching messages.
class MangaKitException implements Exception {
  const MangaKitException(this.code, this.message);

  final String code;
  final String message;

  bool get isVerificationRequired => code == 'MK_VERIFICATION_REQUIRED';

  @override
  String toString() => message.isEmpty ? code : message;
}

/// Batch 198: the production MangaKit host. One QuickJS
/// runtime for the whole manga zone (the framework is built
/// for a shared runtime with per-source isolation), loaded
/// with the MangaKit bundle and driven through the bridge
/// protocol v1: a single injected native function
/// (`__mkNative`) shaped by a JS bootstrap into the
/// `__mangakitHost` object, plus a synchronous image-op
/// function (`__mkImageSync`) backing modifyImage snippets.
///
/// Bridge backing stores deliberately reuse the legacy
/// engine's persistence (per-source KV and the shared cookie
/// jar live in the same settings entries), so source data,
/// settings, logins and earned anti-bot cookies survive the
/// engine swap untouched.
class MangaKitRuntime {
  MangaKitRuntime._();

  static final MangaKitRuntime instance = MangaKitRuntime._();

  /// Set by the manga module: opens a WebView for [url] so
  /// the USER personally clears the verification wall; the
  /// implementation plants the harvested cookies into this
  /// runtime's jar (see [plantCookies]) and returns whether
  /// the user completed the flow. Null = no UI available
  /// (background/tests): solves report unsolved and callers
  /// surface MK_VERIFICATION_REQUIRED instead.
  static Future<bool> Function({required String url, required String kind})?
  onSolveVerification;

  // Batch 253: the QuickJS runtime now lives in a
  // dedicated isolate. It used to run on the UI isolate
  // (batch 198), so every framework call — the bundle
  // eval at start-up and each explore/search call's
  // HTML parsing — executed synchronously on the UI
  // thread; entering the zone fired a warm-up plus a
  // home rail plus up to ten source bands into it and
  // the zone stuttered for seconds. The legacy engine
  // moved behind an isolate host earlier (QjsEngineHost);
  // MangaKit follows the same shape. Everything stateful
  // stays on THIS side: the bridge services
  // (_handleNative: http / store / cookies / ui / log)
  // run here unchanged, the isolate only evaluates JS
  // and calls back for them, and the synchronous image
  // ops stay local to the isolate (pure Dart CPU work).
  Isolate? _isolate;
  SendPort? _port;
  ReceivePort? _receive;
  Completer<void>? _ready;
  Future<void>? _starting;
  int _seq = 0;
  final Map<int, Completer<String>> _tasks = {};

  final Map<String, Future<Map<String, dynamic>>> _registrations = {};
  final Map<String, void Function(Map<String, dynamic> section)> _sectionSinks =
      {};
  var _sectionSeq = 0;

  bool get started => _port != null;

  Future<void> ensureStarted() {
    if (_port != null) return Future<void>.value();
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    // B406: signed hotfix may replace the engine script;
    // hash re-checked on read, bundled asset is fallback.
    final bundle =
        await HotfixService.overrideText('assets/mangakit/mangakit.js') ??
        await rootBundle.loadString('assets/mangakit/mangakit.js');
    final receive = ReceivePort();
    _receive = receive;
    final ready = Completer<void>();
    _ready = ready;
    receive.listen(_onMessage);
    final exitPort = ReceivePort();
    exitPort.listen((_) => _onIsolateGone());
    _isolate = await Isolate.spawn(
      _mangakitIsolateMain,
      _MkInit(receive.sendPort, _hostBootstrapJs, bundle),
      debugName: 'anikumo-mangakit-engine',
      onExit: exitPort.sendPort,
    );
    await ready.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        _killIsolate();
        throw TimeoutException('MangaKit 引擎启动超时');
      },
    );
  }

  void _killIsolate() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _port = null;
    _receive?.close();
    _receive = null;
  }

  /// The engine isolate died (killed / crashed): fail
  /// everything in flight and forget registrations, so
  /// the next call respawns a clean runtime and sources
  /// re-register from their stored code.
  void _onIsolateGone() {
    _isolate = null;
    _port = null;
    _receive?.close();
    _receive = null;
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(StateError('MangaKit 引擎进程退出'));
    }
    final pending = _tasks.values.toList();
    _tasks.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('MangaKit 引擎进程退出'));
      }
    }
    _registrations.clear();
  }

  void _onMessage(dynamic message) {
    if (message is! List || message.isEmpty) return;
    switch (message[0]) {
      case 'ready':
        _port = message[1] as SendPort;
        _ready?.complete();
      case 'startError':
        final ready = _ready;
        if (ready != null && !ready.isCompleted) {
          ready.completeError(StateError('MangaKit 引擎启动失败：${message[1]}'));
        }
      case 'result':
        final completer = _tasks.remove(message[1] as int);
        if (completer == null) return;
        if (message[2] == true) {
          completer.complete(message[3]?.toString() ?? '');
        } else {
          completer.completeError(StateError('MangaKit 调用失败：${message[3]}'));
        }
      case 'native':
        final seq = message[1] as int;
        final group = message[2]?.toString() ?? '';
        final method = message[3]?.toString() ?? '';
        final envelopeJson = message[4]?.toString() ?? '{}';
        unawaited(() async {
          final reply = await _handleNative(group, method, envelopeJson);
          _port?.send(['nativeResult', seq, reply]);
        }());
    }
  }

  /// One evaluation inside the engine isolate: sets the
  /// given string globals, evaluates [js], awaits a
  /// returned promise, and answers with the result as a
  /// string (every kit-level snippet stringifies its own
  /// envelope).
  Future<String> _evalRaw(
    String js, {
    Map<String, String> globals = const {},
  }) async {
    await ensureStarted();
    final port = _port;
    if (port == null) throw StateError('MangaKit 运行时尚未启动');
    final seq = ++_seq;
    final completer = Completer<String>();
    _tasks[seq] = completer;
    port.send(['eval', seq, globals, js]);
    return completer.future;
  }

  /// Evaluate JS in the engine isolate; a returned
  /// Promise is awaited there.
  Future<dynamic> evalJson(String js) => _evalRaw(js);

  /// Runs one kit-level JS expression expected to produce a
  /// `{ok, ...}` / `{ok:0, error:{code,message}}` JSON
  /// envelope string; unwraps it into a Map or throws a
  /// [MangaKitException].
  Future<Map<String, dynamic>> _evalEnvelope(
    String js, {
    Map<String, String> globals = const {},
  }) async {
    final raw = await _evalRaw(js, globals: globals);
    final text = raw;
    Map<String, dynamic> envelope;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) throw const FormatException('bad envelope');
      envelope = decoded.cast<String, dynamic>();
    } catch (_) {
      throw MangaKitException('MK_HOST_CALL_FAILED', '引擎返回了无法识别的结果：$text');
    }
    if (envelope['ok'] == 1 || envelope['ok'] == true) return envelope;
    final error = envelope['error'];
    if (error is Map) {
      throw MangaKitException(
        error['code']?.toString() ?? 'MK_HOST_CALL_FAILED',
        error['message']?.toString() ?? '引擎调用失败',
      );
    }
    throw const MangaKitException('MK_HOST_CALL_FAILED', '引擎调用失败');
  }

  /// Registers a Venera-format source file with the
  /// framework's compat layer. Idempotent per [jsKey]; the
  /// result is the registration envelope
  /// ({manifest, diagnostics}).
  Future<Map<String, dynamic>> registerVeneraSource(String jsKey, String code) {
    final existing = _registrations[jsKey];
    if (existing != null) return existing;
    final future = () async {
      await ensureStarted();
      return _evalEnvelope(
        '(async () => { try {'
        ' const r = await MangaKit.compat.registerSource(__mkPendingCode);'
        ' return JSON.stringify({ok: 1, manifest: r.manifest, diagnostics: r.diagnostics});'
        '} catch (e) {'
        ' return JSON.stringify({ok: 0, error: {code: (e && e.code) || "", message: __mangaError(e, "register")}});'
        '} })()',
        // B403: normalize foreign export styles at the
        // engine door too (covers code stored pre-B403).
        globals: {'__mkPendingCode': normalizeMangaScript(code)},
      );
    }();
    _registrations[jsKey] = future;
    // A failed registration must not poison the key forever:
    // evict it so the next use retries (network recovery,
    // fixed source file).
    future.then(
      (_) {},
      onError: (_) {
        if (identical(_registrations[jsKey], future)) {
          _registrations.remove(jsKey);
        }
      },
    );
    return future;
  }

  /// Forgets a registration (source removed or reinstalled):
  /// the next use re-registers from the stored code.
  Future<void> removeSource(String jsKey, String manifestKey) async {
    _registrations.remove(jsKey);
    if (!started) return;
    try {
      await _evalRaw(
        'MangaKit.engine.removeSource(__mkPendingKey)',
        globals: {'__mkPendingKey': manifestKey},
      );
    } catch (_) {
      // Removal is best-effort; a dead runtime forgets anyway.
    }
  }

  /// One framework call (search / explore / details /
  /// chapters / pages / categories / category / thumbnails /
  /// account / login / logout / imageOnResponse /
  /// imageModify / imageFallback). [onSection] streams
  /// explore sections as they land (progressive output).
  Future<Map<String, dynamic>> call(
    String manifestKey,
    String kind,
    Map<String, dynamic> args, {
    void Function(Map<String, dynamic> section)? onSection,
    bool refresh = false,
  }) async {
    await ensureStarted();
    String? token;
    if (onSection != null) {
      token = 's${++_sectionSeq}';
      _sectionSinks[token] = onSection;
    }
    try {
      final pendingArgs = jsonEncode({
        'key': manifestKey,
        'kind': kind,
        'args': args,
        'refresh': refresh,
        'token': token,
      });
      return await _evalEnvelope(
        '(async () => { try {'
        ' const p = JSON.parse(__mkPendingArgs);'
        ' const args = p.args || {};'
        ' if (p.refresh) args.refresh = true;'
        ' if (p.token) args.onSection = (section) => {'
        '   __mkNative("ui", "section", JSON.stringify({payload: {token: p.token, section}}));'
        ' };'
        ' const r = await MangaKit.call(p.key, p.kind, args);'
        ' return JSON.stringify({ok: 1, result: r});'
        '} catch (e) {'
        ' return JSON.stringify({ok: 0, error: {code: (e && e.code) || "", message: __mangaError(e, ${jsonEncode(kind)})}});'
        '} })()',
        globals: {'__mkPendingArgs': pendingArgs},
      ).then((envelope) {
        final result = envelope['result'];
        return result is Map
            ? result.cast<String, dynamic>()
            : <String, dynamic>{};
      });
    } finally {
      if (token != null) _sectionSinks.remove(token);
    }
  }

  /// The source's declared settings schema, in declaration
  /// order (framework management surface).
  Future<List<Map<String, dynamic>>> settingsSchema(String manifestKey) async {
    await ensureStarted();
    final envelope = await _evalEnvelope(
      '(async () => { try {'
      ' const r = MangaKit.engine.settingsSchema(__mkPendingKey);'
      ' return JSON.stringify({ok: 1, result: r});'
      '} catch (e) {'
      ' return JSON.stringify({ok: 0, error: {code: (e && e.code) || "", message: String((e && e.message) || e)}});'
      '} })()',
      globals: {'__mkPendingKey': manifestKey},
    );
    final result = envelope['result'];
    if (result is List) {
      return [
        for (final entry in result)
          if (entry is Map) entry.cast<String, dynamic>(),
      ];
    }
    return const [];
  }

  Future<void> writeSetting(
    String manifestKey,
    String name,
    Object? value,
  ) async {
    await ensureStarted();
    await _evalEnvelope(
      '(async () => { try {'
      ' const p = JSON.parse(__mkPendingArgs);'
      ' await MangaKit.engine.writeSetting(p.key, p.name, p.value);'
      ' return JSON.stringify({ok: 1});'
      '} catch (e) {'
      ' return JSON.stringify({ok: 0, error: {code: (e && e.code) || "", message: String((e && e.message) || e)}});'
      '} })()',
      globals: {
        '__mkPendingArgs': jsonEncode({
          'key': manifestKey,
          'name': name,
          'value': value,
        }),
      },
    );
  }

  Future<void> invokeSettingCallback(String manifestKey, String name) async {
    await ensureStarted();
    await _evalEnvelope(
      '(async () => { try {'
      ' const p = JSON.parse(__mkPendingArgs);'
      ' await MangaKit.engine.invokeSettingCallback(p.key, p.name);'
      ' return JSON.stringify({ok: 1});'
      '} catch (e) {'
      ' return JSON.stringify({ok: 0, error: {code: (e && e.code) || "", message: String((e && e.message) || e)}});'
      '} })()',
      globals: {
        '__mkPendingArgs': jsonEncode({'key': manifestKey, 'name': name}),
      },
    );
  }

  // ---- bridge native side --------------------------------

  Future<String> _handleNative(
    String group,
    String method,
    String envelopeJson,
  ) async {
    try {
      final envelope = (jsonDecode(envelopeJson) as Map)
          .cast<String, dynamic>();
      final payload = envelope['payload'];
      final payloadMap = payload is Map
          ? payload.cast<String, dynamic>()
          : <String, dynamic>{};
      switch ('$group.$method') {
        case 'delay.delay':
          final ms = (payloadMap['ms'] as num?)?.toInt() ?? 0;
          await Future<void>.delayed(Duration(milliseconds: ms));
          return '{}';
        case 'http.request':
          return jsonEncode(await _http(envelope));
        case 'store.get':
          return jsonEncode({'value': _storeGet(envelope)});
        case 'store.set':
          _storeSet(envelope);
          return 'true';
        case 'store.delete':
          _storeDelete(envelope);
          return 'true';
        case 'store.all':
          return jsonEncode(_storeAll(envelope));
        case 'cookies.get':
          return jsonEncode({
            'value': cookieHeaderFor(payloadMap['url']?.toString() ?? ''),
          });
        case 'cookies.set':
          final raw = payloadMap['cookies'];
          if (raw is List) {
            plantRawSetCookies(payloadMap['url']?.toString() ?? '', [
              for (final c in raw) c.toString(),
            ]);
          }
          return 'true';
        case 'cookies.delete':
          _deleteCookiesFor(payloadMap['url']?.toString() ?? '');
          return 'true';
        case 'ui.toast':
          AnikumoDialog.showToast(
            message: payloadMap['message']?.toString() ?? '',
          );
          return 'true';
        case 'ui.openUrl':
          await MangaUiGateway.handle(
            jsonEncode({
              'function': 'launchUrl',
              'url': payloadMap['url']?.toString() ?? '',
            }),
          );
          return 'true';
        case 'ui.dialog':
          final reply = await MangaUiGateway.handle(
            jsonEncode({
              'function': 'showDialog',
              'title': payloadMap['title']?.toString() ?? '',
              'content': payloadMap['content']?.toString() ?? '',
              'actions': [
                if (payloadMap['actions'] is List)
                  for (final a in payloadMap['actions'] as List)
                    {
                      'text': a is Map
                          ? a['text']?.toString() ?? ''
                          : a.toString(),
                      'style': 'text',
                    },
              ],
            }),
          );
          return reply;
        case 'ui.input':
          final reply = await MangaUiGateway.handle(
            jsonEncode({
              'function': 'showInputDialog',
              'title': payloadMap['title']?.toString() ?? '',
              'hint': payloadMap['hint']?.toString() ?? '',
            }),
          );
          try {
            final decoded = jsonDecode(reply);
            if (decoded is Map && decoded['value'] != null) {
              return jsonEncode(decoded['value']);
            }
          } catch (_) {}
          return 'null';
        case 'ui.solveVerification':
          // B422: background searches must not open the
          // verification WebView over the user's page.
          if (MangaUiGateway.dialogsSuppressed) {
            return jsonEncode({'solved': false});
          }
          final solver = onSolveVerification;
          if (solver == null) return jsonEncode({'solved': false});
          final solved = await solver(
            url: payloadMap['url']?.toString() ?? '',
            kind: payloadMap['kind']?.toString() ?? 'captcha',
          );
          return jsonEncode({'solved': solved});
        case 'ui.section':
          final token = payloadMap['token']?.toString() ?? '';
          final section = payloadMap['section'];
          final sink = _sectionSinks[token];
          if (sink != null && section is Map) {
            sink(section.cast<String, dynamic>());
          }
          return 'true';
        case 'log.write':
          debugPrint(
            '[mangakit] ${payloadMap['level'] ?? 'info'}: ${payloadMap['message'] ?? ''}',
          );
          return 'true';
        default:
          return jsonEncode({'error': 'unsupported: $group.$method'});
      }
    } catch (e) {
      return jsonEncode({'error': e.toString()});
    }
  }

  // ---- store: legacy per-source KV -----------------------
  // The framework speaks in strings (its own JSON encoding);
  // the legacy KV stores real JSON values (other readers —
  // account session marks, the settings panel — read them
  // directly). Transcode at this seam: values are parsed on
  // the way in and re-encoded on the way out, which
  // round-trips both worlds.

  ({String sourceKey, String kind, Map<String, dynamic> bucket}) _bucketOf(
    Map<String, dynamic> envelope,
  ) {
    final sourceKey = envelope['sourceKey']?.toString() ?? '';
    final payload = envelope['payload'];
    final kind = payload is Map && payload['kind']?.toString() == 'settings'
        ? 'settings'
        : 'data';
    final all = VeneraEngine.allKv();
    final mine = all[sourceKey];
    final bucket = <String, dynamic>{};
    if (mine is Map && mine[kind] is Map) {
      bucket.addAll((mine[kind] as Map).cast<String, dynamic>());
    }
    return (sourceKey: sourceKey, kind: kind, bucket: bucket);
  }

  void _persistBucket(
    String sourceKey,
    String kind,
    Map<String, dynamic> bucket,
  ) {
    final all = VeneraEngine.allKv();
    final mine = <String, dynamic>{
      'data': <String, dynamic>{},
      'settings': <String, dynamic>{},
    };
    final existing = all[sourceKey];
    if (existing is Map) {
      if (existing['data'] is Map) {
        mine['data'] = (existing['data'] as Map).cast<String, dynamic>();
      }
      if (existing['settings'] is Map) {
        mine['settings'] = (existing['settings'] as Map)
            .cast<String, dynamic>();
      }
    }
    mine[kind] = bucket;
    VeneraEngine.persistKv(sourceKey, jsonEncode(mine));
  }

  static String _encodeStoreValue(Object? value) {
    if (value == null) return '';
    if (value is String) return value;
    return jsonEncode(value);
  }

  static Object? _decodeStoreValue(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  String? _storeGet(Map<String, dynamic> envelope) {
    final payload = envelope['payload'];
    final key = payload is Map ? payload['key']?.toString() : null;
    if (key == null) return null;
    final value = _bucketOf(envelope).bucket[key];
    return value == null ? null : _encodeStoreValue(value);
  }

  void _storeSet(Map<String, dynamic> envelope) {
    final payload = envelope['payload'];
    if (payload is! Map) return;
    final key = payload['key']?.toString() ?? '';
    if (key.isEmpty) return;
    final parts = _bucketOf(envelope);
    parts.bucket[key] = _decodeStoreValue(payload['value']?.toString() ?? '');
    _persistBucket(parts.sourceKey, parts.kind, parts.bucket);
  }

  void _storeDelete(Map<String, dynamic> envelope) {
    final payload = envelope['payload'];
    if (payload is! Map) return;
    final parts = _bucketOf(envelope);
    parts.bucket.remove(payload['key']?.toString() ?? '');
    _persistBucket(parts.sourceKey, parts.kind, parts.bucket);
  }

  Map<String, String> _storeAll(Map<String, dynamic> envelope) {
    final bucket = _bucketOf(envelope).bucket;
    return {
      for (final entry in bucket.entries)
        entry.key: _encodeStoreValue(entry.value),
    };
  }

  // ---- cookies: legacy shared jar -------------------------
  // One jar, host -> name -> value, persisted in the same
  // settings entry the legacy engine used, so cookies earned
  // under either engine (and cookies planted by the WebView
  // login / verification flows) are shared.

  Map<String, Map<String, String>>? _jarCache;

  Map<String, Map<String, String>> get _jar {
    final cached = _jarCache;
    if (cached != null) return cached;
    final jar = <String, Map<String, String>>{};
    try {
      final decoded = jsonDecode(VeneraEngine.cookiesJson());
      if (decoded is Map) {
        decoded.forEach((host, pairs) {
          if (pairs is Map) {
            jar[host.toString()] = {
              for (final e in pairs.entries)
                e.key.toString(): e.value.toString(),
            };
          }
        });
      }
    } catch (_) {}
    return _jarCache = jar;
  }

  void _persistJar() {
    VeneraEngine.persistCookies(jsonEncode(_jar));
  }

  /// Cookie header for [url]: exact host plus parent-domain
  /// entries (a cookie stored for a parent domain rides on
  /// its subdomains).
  String cookieHeaderFor(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return '';
    final pairs = <String, String>{};
    _jar.forEach((domain, values) {
      if (host == domain || host.endsWith('.$domain')) {
        pairs.addAll(values);
      }
    });
    return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// Plants raw Set-Cookie header values (from the bridge or
  /// a WebView harvest) into the jar.
  void plantRawSetCookies(String url, List<String> rawCookies) {
    final fallbackHost = Uri.tryParse(url)?.host ?? '';
    var changed = false;
    for (final raw in rawCookies) {
      final parts = raw.split(';');
      final first = parts.first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      var domain = fallbackHost;
      for (final attr in parts.skip(1)) {
        final kv = attr.trim();
        if (kv.toLowerCase().startsWith('domain=')) {
          domain = kv.substring(7).trim();
          if (domain.startsWith('.')) domain = domain.substring(1);
        }
      }
      if (domain.isEmpty || name.isEmpty) continue;
      (_jar[domain] ??= {})[name] = value;
      changed = true;
    }
    if (changed) _persistJar();
  }

  /// Plants already-parsed name/value pairs for [url]'s host
  /// (the verification page's WebView harvest path).
  void plantCookies(String url, Map<String, String> pairs) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty || pairs.isEmpty) return;
    (_jar[host] ??= {}).addAll(pairs);
    _persistJar();
  }

  void _deleteCookiesFor(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.isEmpty) return;
    if (_jar.remove(host) != null) _persistJar();
  }

  // ---- http transport --------------------------------------
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );

  Future<Map<String, dynamic>> _http(Map<String, dynamic> envelope) async {
    final payload = (envelope['payload'] as Map).cast<String, dynamic>();
    final method = payload['method']?.toString() ?? 'GET';
    final url = payload['url']?.toString() ?? '';
    final wantBytes = payload['bytes'] == true;
    final headers = <String, dynamic>{};
    final rawHeaders = payload['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        headers[k.toString()] = v.toString();
      });
    }
    Object? data;
    final rawData = payload['data'];
    // B398: binary request bodies (fetch with an
    // ArrayBuffer / typed-array body) cross base64-encoded;
    // a JSON string channel cannot carry raw bytes.
    final rawDataB64 = payload['dataB64'];
    if (rawDataB64 is String && rawDataB64.isNotEmpty) {
      data = base64Decode(rawDataB64);
    } else if (rawData is String) {
      data = rawData;
    } else if (rawData != null) {
      data = rawData;
      headers.putIfAbsent('content-type', () => 'application/json');
    }
    // B398: per-source custom headers ride engine-internal
    // requests too (search/detail/chapter fetches, not
    // just page images). The envelope's sourceKey is the
    // manifest key; custom headers are stored under the
    // source id (js:<jsKey>) — forEngineKey bridges both.
    // Custom wins over a same-named explicit source header;
    // other explicit headers survive untouched.
    final withCustom = MangaSourceHeaders.mergeCustomHeaders(
      headers,
      MangaSourceHeaders.forEngineKey(envelope['sourceKey']?.toString()),
    );
    headers
      ..clear()
      ..addAll(withCustom);
    // B398: browser-like defaults when the source set
    // neither. Dio's stock 'Dart/3.x (dart:io)' user agent
    // and a missing Referer are exactly what several
    // source sites (hitomi's ltn index host among them)
    // answer with 403, which the source then reports as
    // its own opaque fetch failure. An explicit source
    // header always wins.
    bool hasHeader(String name) =>
        headers.keys.any((k) => k.toLowerCase() == name);
    if (!hasHeader('user-agent')) {
      headers['User-Agent'] =
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
    }
    if (!hasHeader('referer')) {
      final uri = Uri.tryParse(url);
      if (uri != null &&
          uri.host.isNotEmpty &&
          const {'https', 'http'}.contains(uri.scheme)) {
        headers['Referer'] = '${uri.origin}/';
      }
    }
    try {
      return await MangaHttp.request(
        _dio,
        url,
        method: method,
        headers: headers,
        data: data,
        source: envelope['sourceKey']?.toString() ?? '',
        bytes: wantBytes,
        binaryKey: 'bodyB64',
        cache: payload['cache'] != false && envelope['sourceKey'] != null,
        retry: payload['retry'] != false,
      );
    } on DioException catch (e) {
      // B398: a transport failure used to escape _http,
      // land in _handleNative's catch-all, and come back
      // to JS as a plain {error: ...} object — which the
      // bundle normalized into a status-0 empty response.
      // Sources then threw their own 'failed fetch:
      // undefined' (reading statusText off that shape)
      // and the real cause was lost. The bootstrap now
      // rethrows {error} replies as real Errors; keep the
      // message specific here.
      return {'error': '网络请求失败: ${e.message ?? e.type} ($url)'};
    }
  }
}

/// JS bootstrap: shapes the single native function into the
/// `__mangakitHost` object the framework's bridge consumes
/// (bridge protocol v1). Values cross as JSON strings;
/// store.get / cookies.get unwrap their {value} envelope.
const String _hostBootstrapJs = r'''
globalThis.__mangakitHost = {
  delay: function (ms) {
    return __mkNative('delay', 'delay', JSON.stringify({ payload: { ms: ms } }))
      .then(function () { return true; });
  },
  http: {
    managed: true,
    request: function (env) {
      return __mkNative('http', 'request', JSON.stringify(env))
        .then(function (s) {
          var v = JSON.parse(s);
          // B398: {error} is a transport failure, not a
          // response. Throw it as a real Error so the
          // framework wraps it with its code instead of
          // normalizing it into a status-0 empty body
          // (the 'failed fetch: undefined' shape).
          if (v && typeof v === 'object' && v.error) {
            throw new Error(String(v.error));
          }
          return v;
        });
    }
  },
  store: {
    get: function (env) {
      return __mkNative('store', 'get', JSON.stringify(env))
        .then(function (s) { var v = JSON.parse(s); return v.value === undefined ? null : v.value; });
    },
    set: function (env) {
      return __mkNative('store', 'set', JSON.stringify(env)).then(function () { return true; });
    },
    delete: function (env) {
      return __mkNative('store', 'delete', JSON.stringify(env)).then(function () { return true; });
    },
    all: function (env) {
      return __mkNative('store', 'all', JSON.stringify(env))
        .then(function (s) { return JSON.parse(s); });
    }
  },
  cookies: {
    get: function (env) {
      return __mkNative('cookies', 'get', JSON.stringify(env))
        .then(function (s) { var v = JSON.parse(s); return v.value || ''; });
    },
    set: function (env) {
      return __mkNative('cookies', 'set', JSON.stringify(env)).then(function () { return true; });
    },
    delete: function (env) {
      return __mkNative('cookies', 'delete', JSON.stringify(env)).then(function () { return true; });
    }
  },
  ui: {
    toast: function (env) {
      return __mkNative('ui', 'toast', JSON.stringify(env)).then(function () { return true; });
    },
    openUrl: function (env) {
      return __mkNative('ui', 'openUrl', JSON.stringify(env)).then(function () { return true; });
    },
    dialog: function (env) {
      return __mkNative('ui', 'dialog', JSON.stringify(env))
        .then(function (s) { try { return JSON.parse(s); } catch (e) { return null; } });
    },
    input: function (env) {
      return __mkNative('ui', 'input', JSON.stringify(env))
        .then(function (s) { try { return JSON.parse(s); } catch (e) { return null; } });
    },
    solveVerification: function (env) {
      return __mkNative('ui', 'solveVerification', JSON.stringify(env))
        .then(function (s) { try { return JSON.parse(s); } catch (e) { return { solved: false }; } });
    }
  },
  log: {
    write: function (env) {
      return __mkNative('log', 'write', JSON.stringify(env)).then(function () { return true; });
    }
  }
};

// ---- B398 source compat layer --------------------------------
// The framework bundle installs its own fetch / Network /
// HtmlDocument globals at every registerSource (its
// _installGlobals), and those shapes are thinner than what
// Venera-format sources read on a real device:
//   * bundle fetch: no statusText (hitomi's popular load
//     throws 'failed fetch: ' + res.statusText, i.e.
//     'failed fetch: undefined'), headers with only .get,
//     no clone()/body/redirected, a Request-object input
//     stringifies to '[object Object]', and arrayBuffer()
//     re-requests the URL a second time.
//   * bundle Network.fetchBytes takes (url, headers) and
//     returns a bare ArrayBuffer; the Venera contract is
//     fetchBytes(method, url, headers, data) ->
//     {status, headers, body}. A Venera-style call fed
//     'GET' to the bundle as the URL.
//   * bundle HtmlDocument querySelector returns null on a
//     miss and its elements lack getAttribute/tagName/id/
//     parent; mxs reads .attributes straight off a missed
//     querySelector and dies 'cannot read property
//     attributes of null'.
// The bundle itself is a shipped asset this layer cannot
// edit, so the three globals are intercepted with
// defineProperty setters installed BEFORE the bundle
// evaluates: whatever the bundle assigns gets wrapped.
// fetch is implemented directly over the native http
// channel (bytes:true, one request, true bytes) instead
// of delegating to the bundle shim, whose closure hides
// the response headers/statusText this layer must expose.
// Trade-off, stated plainly: fetch() calls bypass the
// bundle's 5s GET cache / request gate / verification
// wall flow; cookies are attached and persisted here so
// sessions still work. Network.* keeps the bundle path.

function __mkUtf8Encode(str) {
  var out = [];
  str = String(str);
  for (var i = 0; i < str.length; i++) {
    var c = str.charCodeAt(i);
    if (c < 0x80) out.push(c);
    else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
    else if (c >= 0xd800 && c <= 0xdbff && i + 1 < str.length) {
      var c2 = str.charCodeAt(++i);
      var cp = 0x10000 + ((c & 0x3ff) << 10) + (c2 & 0x3ff);
      out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f),
          0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
    } else {
      out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f),
          0x80 | (c & 0x3f));
    }
  }
  return new Uint8Array(out);
}
function __mkUtf8Decode(bytes) {
  var out = '';
  var i = 0;
  while (i < bytes.length) {
    var b = bytes[i];
    var cp;
    if (b < 0x80) { cp = b; i += 1; }
    else if ((b & 0xe0) === 0xc0 && i + 1 < bytes.length) {
      cp = ((b & 0x1f) << 6) | (bytes[i + 1] & 0x3f); i += 2;
    } else if ((b & 0xf0) === 0xe0 && i + 2 < bytes.length) {
      cp = ((b & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) |
          (bytes[i + 2] & 0x3f); i += 3;
    } else if ((b & 0xf8) === 0xf0 && i + 3 < bytes.length) {
      cp = ((b & 0x07) << 18) | ((bytes[i + 1] & 0x3f) << 12) |
          ((bytes[i + 2] & 0x3f) << 6) | (bytes[i + 3] & 0x3f); i += 4;
    } else { cp = 0xfffd; i += 1; }
    if (cp > 0xffff) {
      cp -= 0x10000;
      out += String.fromCharCode(0xd800 + (cp >> 10),
          0xdc00 + (cp & 0x3ff));
    } else {
      out += String.fromCharCode(cp);
    }
  }
  return out;
}
var __mkB64 =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function __mkB64Encode(bytes) {
  var out = '';
  for (var i = 0; i < bytes.length; i += 3) {
    var a = bytes[i];
    var b = i + 1 < bytes.length ? bytes[i + 1] : 0;
    var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
    var n = (a << 16) | (b << 8) | c;
    out += __mkB64[(n >> 18) & 63] + __mkB64[(n >> 12) & 63] +
        (i + 1 < bytes.length ? __mkB64[(n >> 6) & 63] : '=') +
        (i + 2 < bytes.length ? __mkB64[n & 63] : '=');
  }
  return out;
}
function __mkB64Decode(str) {
  var clean = String(str || '').replace(/[^A-Za-z0-9+/=]/g, '');
  var out = [];
  for (var i = 0; i < clean.length; i += 4) {
    var a = __mkB64.indexOf(clean[i]);
    var b = __mkB64.indexOf(clean[i + 1]);
    var c = clean[i + 2] === '=' ? 0 : __mkB64.indexOf(clean[i + 2]);
    var d = clean[i + 3] === '=' ? 0 : __mkB64.indexOf(clean[i + 3]);
    var n = (a << 18) | (b << 12) | (c << 6) | d;
    out.push((n >> 16) & 0xff);
    if (clean[i + 2] !== '=') out.push((n >> 8) & 0xff);
    if (clean[i + 3] !== '=') out.push(n & 0xff);
  }
  return new Uint8Array(out);
}
function __mkBytesOf(v) {
  if (v === null || v === undefined) return new Uint8Array(0);
  if (typeof v === 'string') return __mkUtf8Encode(v);
  if (v instanceof Uint8Array) return v;
  if (v instanceof ArrayBuffer) return new Uint8Array(v);
  if (ArrayBuffer.isView && ArrayBuffer.isView(v)) {
    return new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
  }
  if (Array.isArray(v)) return new Uint8Array(v);
  return __mkUtf8Encode(String(v));
}

class __MkHeaders {
  constructor(init) {
    this._map = {};
    if (!init) return;
    if (Array.isArray(init)) {
      var self = this;
      init.forEach(function (p) {
        if (p && p.length >= 2) self.append(p[0], p[1]);
      });
    } else if (typeof init.forEach === 'function' &&
        typeof init.get === 'function') {
      var self2 = this;
      init.forEach(function (v, k) { self2.append(k, v); });
    } else if (typeof init === 'object') {
      var self3 = this;
      Object.keys(init).forEach(function (k) {
        self3.append(k, init[k]);
      });
    }
  }
  append(name, value) {
    var key = String(name).toLowerCase();
    var v = String(value);
    if (this._map[key]) this._map[key].value += ', ' + v;
    else this._map[key] = {name: String(name), value: v};
    // Plain-property access (res.headers['content-type'])
    // is not fetch-spec, but sources written against
    // Network-style plain header objects read it anyway.
    this[key] = this._map[key].value;
  }
  set(name, value) {
    var key = String(name).toLowerCase();
    this._map[key] = {name: String(name), value: String(value)};
    this[key] = String(value);
  }
  get(name) {
    var e = this._map[String(name).toLowerCase()];
    return e ? e.value : null;
  }
  has(name) {
    return String(name).toLowerCase() in this._map;
  }
  delete(name) {
    var key = String(name).toLowerCase();
    delete this._map[key];
    delete this[key];
  }
  forEach(fn) {
    var self = this;
    Object.keys(this._map).forEach(function (k) {
      fn(self._map[k].value, k, self);
    });
  }
  entries() {
    var self = this;
    return Object.keys(this._map).map(function (k) {
      return [k, self._map[k].value];
    })[Symbol.iterator]();
  }
  keys() { return Object.keys(this._map)[Symbol.iterator](); }
  values() {
    var self = this;
    return Object.keys(this._map).map(function (k) {
      return self._map[k].value;
    })[Symbol.iterator]();
  }
  [Symbol.iterator]() { return this.entries(); }
  // Plain-object view for Network-style consumers.
  __mkPlain() {
    var out = {};
    var self = this;
    Object.keys(this._map).forEach(function (k) {
      out[k] = self._map[k].value;
    });
    return out;
  }
}
if (typeof Headers === 'undefined') globalThis.Headers = __MkHeaders;

var __mkStatusText = {
  200: 'OK', 201: 'Created', 202: 'Accepted',
  204: 'No Content', 206: 'Partial Content',
  301: 'Moved Permanently', 302: 'Found',
  303: 'See Other', 304: 'Not Modified',
  307: 'Temporary Redirect', 308: 'Permanent Redirect',
  400: 'Bad Request', 401: 'Unauthorized',
  403: 'Forbidden', 404: 'Not Found',
  405: 'Method Not Allowed', 408: 'Request Timeout',
  409: 'Conflict', 410: 'Gone', 418: "I'm a teapot",
  429: 'Too Many Requests', 500: 'Internal Server Error',
  501: 'Not Implemented', 502: 'Bad Gateway',
  503: 'Service Unavailable', 504: 'Gateway Timeout',
};

// B412: tolerant response JSON. Sources call res.json()
// directly (MangaDex explore does), bypassing the bundle's
// __mkParseJson — a BOM, anti-hijack prefix, stray bytes
// or an HTML error page used to die as a bare
// "unexpected token: ***" with no status and no fragment,
// so diagnostics could not name the failure. Same
// balanced-bracket extraction as the bundle (O(n) per
// candidate, at most 8); HTML is never mined for embedded
// JSON, it surfaces as a readable status+fragment error.
function __mkFetchParseJson(text, status) {
  var t = String(text == null ? '' : text)
      .replace(/^[\uFEFF\s]+/, '').replace(/\s+$/, '');
  try { return JSON.parse(t); } catch (e) {}
  if (t && t.charAt(0) !== '<') {
    var from = 0;
    for (var attempt = 0; attempt < 8; attempt++) {
      var start = -1;
      for (var i = from; i < t.length; i++) {
        if (t[i] === '{' || t[i] === '[') { start = i; break; }
      }
      if (start < 0) break;
      var stack = [t[start] === '{' ? '}' : ']'];
      var inStr = false;
      var esc = false;
      var end = -1;
      for (var j = start + 1; j < t.length; j++) {
        var c = t[j];
        if (inStr) {
          if (esc) esc = false;
          else if (c === '\\') esc = true;
          else if (c === '"') inStr = false;
          continue;
        }
        if (c === '"') inStr = true;
        else if (c === '{') stack.push('}');
        else if (c === '[') stack.push(']');
        else if (c === '}' || c === ']') {
          if (stack.pop() !== c) break;
          if (stack.length === 0) { end = j; break; }
        }
      }
      if (end > start) {
        try { return JSON.parse(t.slice(start, end + 1)); }
        catch (e2) {}
      }
      from = start + 1;
    }
  }
  var frag = t.slice(0, 80)
      .replace(/[\u0000-\u001F\u007F-\u009F\uFFFD]/g, '·');
  throw new Error('response is not JSON (status ' +
      (status || '?') + '): ' + (frag || '(empty body)'));
}

function __mkMakeResponse(parts) {
  var bytes = parts.bytes || new Uint8Array(0);
  var status = parts.status || 0;
  var res = {
    ok: status >= 200 && status < 300,
    status: status,
    statusText: parts.statusText ||
        __mkStatusText[status] || (status ? 'HTTP ' + status : ''),
    url: parts.url || '',
    redirected: !!parts.redirected,
    type: 'default',
    headers: parts.headers instanceof __MkHeaders
        ? parts.headers : new __MkHeaders(parts.headers || {}),
    // No readable-stream body in this host; body stays
    // null (spec shape for "no stream") and the buffered
    // readers below are the real surface. Reads are
    // repeatable (no bodyUsed lock): sources routinely
    // call text() then json() on the same response.
    body: null,
    bodyUsed: false,
    text: async function () {
      res.bodyUsed = true;
      return __mangaDecode(bytes, res.headers.get('content-type'));
    },
    json: async function () {
      res.bodyUsed = true;
      return __mkFetchParseJson(await res.text(), status);
    },
    arrayBuffer: async function () {
      res.bodyUsed = true;
      // True response bytes (single bytes-channel
      // request), copied so callers cannot mutate the
      // clone-shared buffer.
      return bytes.slice().buffer;
    },
    blob: async function () {
      res.bodyUsed = true;
      var type = res.headers.get('content-type') || '';
      return {
        size: bytes.length,
        type: type,
        arrayBuffer: async function () { return bytes.slice().buffer; },
        text: async function () { return __mkUtf8Decode(bytes); },
      };
    },
    clone: function () {
      return __mkMakeResponse({
        status: status,
        statusText: res.statusText,
        url: res.url,
        redirected: res.redirected,
        headers: res.headers.__mkPlain(),
        bytes: bytes,
      });
    },
  };
  return res;
}

function __mkNormalizeFetchArgs(input, init) {
  init = init || {};
  var url = '';
  var method = 'GET';
  var headers = {};
  var body = null;
  if (typeof input === 'string') {
    url = input;
  } else if (input && typeof input === 'object') {
    // Request object (ours or a source-built lookalike)
    // or a URL instance.
    url = String(input.url || input.href || '');
    if (input.method) method = String(input.method);
    if (input.headers) headers = input.headers;
    if (input._body !== undefined) body = input._body;
    else if (input.body !== undefined &&
        typeof input.body === 'string') body = input.body;
  }
  if (init.method) method = String(init.method);
  if (init.headers !== undefined) headers = init.headers;
  if (init.body !== undefined) body = init.body;
  var plainHeaders = new __MkHeaders(headers).__mkPlain();
  var data = null;
  var dataB64 = null;
  if (body !== null && body !== undefined) {
    if (typeof body === 'string') {
      data = body;
    } else if (typeof URLSearchParams !== 'undefined' &&
        body instanceof URLSearchParams) {
      data = body.toString();
      if (!new __MkHeaders(plainHeaders).has('content-type')) {
        plainHeaders['Content-Type'] =
            'application/x-www-form-urlencoded;charset=UTF-8';
      }
    } else if (body instanceof ArrayBuffer ||
        (ArrayBuffer.isView && ArrayBuffer.isView(body)) ||
        Array.isArray(body)) {
      dataB64 = __mkB64Encode(__mkBytesOf(body));
    } else if (typeof body === 'object' &&
        typeof body.entries === 'function' &&
        typeof body.append === 'function') {
      // FormData-shaped: multipart encoding is not
      // available in this host; fail loudly instead of
      // sending a stringified object as the body.
      throw new Error('fetch: FormData body is not supported by this host');
    } else if (typeof body === 'object') {
      data = JSON.stringify(body);
      if (!new __MkHeaders(plainHeaders).has('content-type')) {
        plainHeaders['Content-Type'] = 'application/json';
      }
    } else {
      data = String(body);
    }
  }
  return {
    url: url,
    method: method.toUpperCase(),
    headers: plainHeaders,
    data: data,
    dataB64: dataB64,
    retry: init.retry ?? input?.retry,
  };
}

async function __mkCompatFetch(input, init) {
  var args = __mkNormalizeFetchArgs(input, init);
  if (!args.url) {
    throw new TypeError('fetch: no URL (input was ' +
        (input === null ? 'null' : typeof input) + ')');
  }
  var headers = args.headers;
  // Cookie attach/persist, mirroring the bundle's
  // HttpClient: the host jar owns cookies.
  try {
    var cookieReply = JSON.parse(await __mkNative(
        'cookies', 'get',
        JSON.stringify({payload: {url: args.url}})));
    var cookie = cookieReply && cookieReply.value;
    if (cookie && !new __MkHeaders(headers).has('cookie')) {
      headers['Cookie'] = cookie;
    }
  } catch (e) { /* cookieless is legal */ }
  var reply;
  try {
    reply = JSON.parse(await __mkNative(
        'http', 'request',
        JSON.stringify({payload: {
          method: args.method,
          url: args.url,
          headers: headers,
          data: args.data,
          dataB64: args.dataB64,
          bytes: true,
          retry: args.retry !== false,
        }})));
  } catch (e) {
    // A real Error with the cause, never a bare
    // undefined/string rejection.
    throw new Error('fetch failed for ' + args.url + ': ' +
        (e && e.message ? e.message : String(e)));
  }
  if (!reply || typeof reply !== 'object') {
    throw new Error('fetch failed for ' + args.url +
        ': host returned no response');
  }
  if (reply.error) {
    throw new Error('fetch failed for ' + args.url + ': ' +
        String(reply.error));
  }
  var replyHeaders = reply.headers || {};
  var setCookie = null;
  Object.keys(replyHeaders).forEach(function (k) {
    if (k.toLowerCase() === 'set-cookie') setCookie = replyHeaders[k];
  });
  if (setCookie) {
    try {
      await __mkNative('cookies', 'set', JSON.stringify({payload: {
        url: args.url,
        cookies: Array.isArray(setCookie) ? setCookie : [setCookie],
      }}));
    } catch (e) { /* jar write is best-effort */ }
  }
  var bytes = typeof reply.bodyB64 === 'string' && reply.bodyB64
      ? __mkB64Decode(reply.bodyB64)
      : __mkUtf8Encode(reply.body || '');
  var finalUrl = reply.url || args.url;
  return __mkMakeResponse({
    status: typeof reply.status === 'number' ? reply.status : 0,
    statusText: reply.statusText || '',
    url: finalUrl,
    redirected: finalUrl !== args.url,
    headers: replyHeaders,
    bytes: bytes,
  });
}

if (typeof Request === 'undefined') {
  globalThis.Request = class {
    constructor(input, init) {
      var args = __mkNormalizeFetchArgs(input, init);
      this.url = args.url;
      this.method = args.method;
      this.retry = args.retry;
      this.headers = new __MkHeaders(args.headers);
      this._body = init && init.body !== undefined ? init.body
          : (input && typeof input === 'object' ? input._body : null);
      this.body = typeof this._body === 'string' ? this._body : null;
    }
    async text() {
      return typeof this._body === 'string' ? this._body : '';
    }
    async json() { return __mkFetchParseJson(await this.text(), 0); }
    async arrayBuffer() { return __mkBytesOf(this._body).slice().buffer; }
    clone() {
      return new globalThis.Request(this.url, {
        method: this.method,
        headers: this.headers.__mkPlain(),
        retry: this.retry,
        body: this._body,
      });
    }
  };
}
if (typeof Response === 'undefined') {
  globalThis.Response = class {
    constructor(body, init) {
      init = init || {};
      var res = __mkMakeResponse({
        status: init.status === undefined ? 200 : init.status,
        statusText: init.statusText || '',
        url: init.url || '',
        headers: init.headers || {},
        bytes: body === null || body === undefined
            ? new Uint8Array(0) : __mkBytesOf(body),
      });
      Object.assign(this, res);
    }
    static json(data, init) {
      init = init || {};
      var headers = new __MkHeaders(init.headers || {});
      if (!headers.has('content-type')) {
        headers.set('content-type', 'application/json');
      }
      return new globalThis.Response(JSON.stringify(data), {
        status: init.status,
        statusText: init.statusText,
        headers: headers.__mkPlain(),
      });
    }
  };
}

// Empty-element sentinel: a missed querySelector /
// getElementById resolves to this instead of null, so a
// source reading .attributes / .text / .children off a
// miss degrades to empty values instead of dying with
// 'cannot read property attributes of null' (mxs). It is
// marked __anikumoEmptyElement so the miss stays
// distinguishable — this tolerates the read, it does not
// pretend the element existed.
var __mkEmptyElement = {
  __anikumoEmptyElement: true,
  tagName: '',
  localName: '',
  id: '',
  text: '',
  innerHTML: '',
  outerHTML: '',
  classNames: [],
  children: [],
  childNodes: [],
  nodes: [],
  parent: null,
  parentNode: null,
  nextElementSibling: null,
  previousElementSibling: null,
  // B418: any attribute read degrades to '' (bundle
  // EMPTY_ATTRS parity) — attributes.href.split('/')
  // must yield '' on a miss, not crash the list.
  get attributes() {
    return typeof Proxy === 'function'
      ? new Proxy({}, { get: function (t, p) {
          return typeof p === 'symbol' ? undefined : '';
        } })
      : {};
  },
  getAttribute: function () { return null; },
  hasAttribute: function () { return false; },
  querySelector: function () { return __mkEmptyElement; },
  querySelectorAll: function () { return []; },
  getElementById: function () { return __mkEmptyElement; },
  dispose: function () {},
};

function __mkWrapAny(el) {
  if (!el || typeof el !== 'object') return __mkEmptyElement;
  if (el.__anikumoEmptyElement || el.__anikumoWrapped) return el;
  return __mkWrapElement(el);
}
function __mkWrapElement(el) {
  var node = el._node || el._doc || null;
  return new Proxy(el, {
    get: function (target, prop) {
      if (prop === '__anikumoWrapped') return true;
      if (prop === '__anikumoEmptyElement') return false;
      var value = Reflect.get(target, prop, target);
      if (prop === 'querySelector' || prop === 'getElementById' || prop === 'querySelectorAll') {
        return function (sel) {
          const all = prop === 'querySelectorAll';
          const owner = typeof value === 'function' ? target : node;
          if (owner && typeof owner[prop] === 'function' && typeof sel === 'string' && sel.trim()) {
            try {
              const result = owner[prop](sel);
              return all ? Array.from(result || [], __mkWrapAny) : __mkWrapAny(result);
            } catch (_) {}
          }
          return all ? [] : __mkEmptyElement;
        };
      }
      if (value !== undefined) {
        if ((prop === 'children' || prop === 'nodes') &&
            Array.isArray(value)) {
          return value.map(__mkWrapAny);
        }
        return typeof value === 'function' ? value.bind(target) : value;
      }
      // Surface the bundle element class omits.
      var attrs = target.attributes ||
          (node && node.attributes) || {};
      switch (prop) {
        case 'attributes': return attrs;
        case 'text': return node ? node.text : '';
        case 'innerHTML': return node ? (node.innerHTML || '') : '';
        case 'outerHTML': return node ? (node.outerHTML || '') : '';
        case 'classNames':
          return attrs['class']
              ? String(attrs['class']).split(/\s+/).filter(Boolean) : [];
        case 'children': case 'nodes':
          return node && node.children
              ? node.children.map(__mkWrapAny) : [];
        case 'childNodes': return node ? (node.childNodes || []) : [];
        case 'tagName': case 'localName':
          return (node && (node.tag || node.tagName)) || '';
        case 'id': return attrs['id'] || '';
        case 'parent': case 'parentNode':
          return node && node.parent && node.parent.type === 'element'
              ? __mkWrapAny(node.parent) : null;
        case 'nextElementSibling': case 'previousElementSibling': {
          if (!node || !node.parent || !node.parent.children) return null;
          var sibs = node.parent.children;
          var idx = sibs.indexOf(node);
          var sib = prop === 'nextElementSibling'
              ? sibs[idx + 1] : sibs[idx - 1];
          return sib ? __mkWrapAny(sib) : null;
        }
        case 'getAttribute':
          return function (name) {
            var key = String(name).toLowerCase();
            var v = attrs[key];
            if ((v === undefined || v === '') && key === 'src') {
              var lazy = ['data-src', 'data-original',
                'data-lazy-src', 'data-url'];
              for (var i = 0; i < lazy.length; i++) {
                if (attrs[lazy[i]]) { v = attrs[lazy[i]]; break; }
              }
            }
            return v === undefined ? null : v;
          };
        case 'hasAttribute':
          return function (name) {
            return String(name).toLowerCase() in attrs;
          };
        case 'dispose': return function () {};
        default: return undefined;
      }
    },
    set: function (target, prop, value) {
      return Reflect.set(target, prop, value, target);
    },
  });
}
function __mkWrapHtmlDocument(Orig) {
  if (typeof Orig !== 'function' || Orig.__anikumoWrappedClass) {
    return Orig;
  }
  function WrappedHtmlDocument(html) {
    return __mkWrapAny(new Orig(html));
  }
  WrappedHtmlDocument.prototype = Orig.prototype;
  WrappedHtmlDocument.__anikumoWrappedClass = true;
  return WrappedHtmlDocument;
}

function __mkWrapNetwork(orig) {
  if (!orig || typeof orig !== 'object' || orig.__anikumoWrapped) {
    return orig;
  }
  var wrapped = {};
  Object.keys(orig).forEach(function (k) { wrapped[k] = orig[k]; });
  wrapped.__anikumoWrapped = true;
  var origFetchBytes = orig.fetchBytes;
  wrapped.fetchBytes = async function (a, b, c, d) {
    // Venera contract: fetchBytes(method, url, headers,
    // data) -> {status, headers, body: ArrayBuffer}.
    // The bundle's own shape is fetchBytes(url, headers)
    // -> ArrayBuffer; keep that working untouched.
    if (typeof a === 'string' &&
        /^(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)$/i.test(a) &&
        typeof b === 'string') {
      var res = await __mkCompatFetch(b, {
        method: a, headers: c || {}, body: d,
      });
      return {
        status: res.status,
        statusText: res.statusText,
        headers: res.headers.__mkPlain(),
        body: await res.arrayBuffer(),
      };
    }
    if (typeof origFetchBytes === 'function') {
      return origFetchBytes.call(orig, a, b);
    }
    throw new Error('Network.fetchBytes is not available');
  };
  // Non-Error rejections (bare strings / undefined) from
  // the bundle path become real Errors with a message.
  ['get', 'post', 'sendRequest', 'put', 'delete', 'patch']
      .forEach(function (name) {
        if (typeof orig[name] !== 'function') return;
        wrapped[name] = async function () {
          try {
            return await orig[name].apply(orig, arguments);
          } catch (e) {
            if (e instanceof Error) throw e;
            throw new Error('Network.' + name + ' failed: ' +
                (e === undefined ? 'undefined error' : String(e)));
          }
        };
      });
  return wrapped;
}

// Intercept the three globals. Installed before the
// bundle evaluates; its register-time assignments land
// in these setters and are wrapped. fetch starts as the
// compat implementation so it also works before the
// first registration.
var __mkFetchValue = __mkCompatFetch;
Object.defineProperty(globalThis, 'fetch', {
  configurable: true,
  enumerable: true,
  get: function () { return __mkFetchValue; },
  set: function (v) {
    // The bundle shim is replaced, not wrapped: its
    // closure hides headers/statusText (see header
    // comment). A non-function assignment is ignored.
    if (typeof v === 'function') __mkFetchValue = __mkCompatFetch;
  },
});
var __mkHtmlDocumentValue = undefined;
Object.defineProperty(globalThis, 'HtmlDocument', {
  configurable: true,
  enumerable: true,
  get: function () { return __mkHtmlDocumentValue; },
  set: function (v) { __mkHtmlDocumentValue = __mkWrapHtmlDocument(v); },
});
var __mkNetworkValue = undefined;
Object.defineProperty(globalThis, 'Network', {
  configurable: true,
  enumerable: true,
  get: function () { return __mkNetworkValue; },
  set: function (v) { __mkNetworkValue = __mkWrapNetwork(v); },
});
''';

/// Batch 253: spawn payload for the MangaKit engine
/// isolate — the two JS texts it boots with (the host
/// bootstrap and the framework bundle).
class _MkInit {
  const _MkInit(this.uiPort, this.bootstrapJs, this.bundle);

  final SendPort uiPort;
  final String bootstrapJs;
  final String bundle;
}

/// Batch 253: the MangaKit engine isolate. Owns the
/// QuickJS runtime, so every evaluation — the bundle
/// boot and each source call's parsing — runs off the
/// UI thread. Bridge calls (__mkNative) forward to the
/// UI isolate, which owns all state (http / store /
/// cookies / UI) and answers by sequence number; the
/// synchronous image ops stay local (pure Dart CPU work
/// in the `image` package, synchronous by contract).
void _mangakitIsolateMain(_MkInit init) async {
  final receive = ReceivePort();

  final qjs = FlutterQjs(
    stackSize: 1024 * 1024,
    memoryLimit: 256 * 1024 * 1024,
    timeout: 0,
  );
  unawaited(qjs.dispatch());

  var nativeSeq = 0;
  final nativePending = <int, Completer<String>>{};

  JSInvokable setter;
  try {
    setter = qjs.evaluate('(function (k, v) { this[k] = v; })') as JSInvokable;
    setter.invoke([
      '__mkNative',
      (dynamic group, dynamic method, dynamic envelopeJson) {
        final seq = ++nativeSeq;
        final completer = Completer<String>();
        nativePending[seq] = completer;
        init.uiPort.send([
          'native',
          seq,
          group?.toString() ?? '',
          method?.toString() ?? '',
          envelopeJson?.toString() ?? '{}',
        ]);
        return completer.future;
      },
    ]);
    setter.invoke([
      '__mkImageSync',
      (dynamic payload) => mangakitImageOpSync(payload?.toString() ?? ''),
    ]);
    bindMangaWeb(setter);
    qjs.evaluate(mangaWebScript);
    qjs.evaluate(init.bootstrapJs);
    qjs.evaluate(init.bundle);
  } catch (e) {
    init.uiPort.send(['startError', e.toString()]);
    return;
  }

  receive.listen((dynamic message) async {
    if (message is! List || message.isEmpty) return;
    switch (message[0]) {
      case 'eval':
        final seq = message[1] as int;
        final globals = (message[2] as Map).cast<String, String>();
        final js = message[3]?.toString() ?? '';
        try {
          globals.forEach((name, value) => setter.invoke([name, value]));
          final dynamic pending = qjs.evaluate(js);
          final dynamic result = pending is Future ? await pending : pending;
          init.uiPort.send([
            'result',
            seq,
            true,
            result is String ? result : (result?.toString() ?? ''),
          ]);
        } catch (e) {
          init.uiPort.send(['result', seq, false, e.toString()]);
        }
      case 'nativeResult':
        final completer = nativePending.remove(message[1] as int);
        if (completer != null && !completer.isCompleted) {
          completer.complete(message[2]?.toString() ?? '');
        }
    }
  });
  init.uiPort.send(['ready', receive.sendPort]);
}
