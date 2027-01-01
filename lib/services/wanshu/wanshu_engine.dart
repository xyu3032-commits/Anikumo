/// B426: WanShu （万枢） closed-source SDK integration.
///
/// The native library ships as a prebuilt binary only
/// (android/app/src/main/jniLibs/<abi>/libwanshu.so, public
/// C ABI in wanshu.h); no WanShu source enters this tree or
/// the public repository. Every data-layer call goes through
/// [WanShuEngine.tryCall]: when the switch is off, the
/// library is missing (desktop/web builds), or the SDK
/// errors, callers fall back to the original Dart
/// implementation — the app never crashes on the SDK.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:anikumo/services/storage/storage.dart';

typedef _EvalNNative = Pointer<Utf8> Function(Pointer<Utf8>, IntPtr);
typedef _EvalNDart = Pointer<Utf8> Function(Pointer<Utf8>, int);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _VersionNative = Pointer<Utf8> Function();

class WanShuEngine {
  WanShuEngine._();

  static DynamicLibrary? _lib;
  static bool _triedLoad = false;
  static bool? _available;

  /// Test hook: force the fallback path.
  static bool forceDisabledForTest = false;

  static bool get enabled {
    if (forceDisabledForTest) return false;
    try {
      return GStorage.getSetting(SettingsKeys.wanshuEnabled);
    } catch (_) {
      return true;
    }
  }

  static bool get available {
    if (_available != null) return _available!;
    _load();
    return _available ?? false;
  }

  static String get version {
    _load();
    final lib = _lib;
    if (lib == null) return '';
    try {
      return lib
          .lookupFunction<_VersionNative, _VersionNative>('wanshu_version')()
          .toDartString();
    } catch (_) {
      return '';
    }
  }

  static void _load() {
    if (_triedLoad) return;
    _triedLoad = true;
    try {
      final override = Platform.environment['WANSHU_LIB'];
      _lib = DynamicLibrary.open(
        override ??
            (Platform.isAndroid || Platform.isLinux
                ? 'libwanshu.so'
                : Platform.isMacOS
                    ? 'libwanshu.dylib'
                    : Platform.isWindows
                        ? 'wanshu.dll'
                        : 'libwanshu.so'),
      );
      _available = true;
    } catch (_) {
      _lib = null;
      _available = false;
    }
  }

  /// One SDK op. Returns null on any failure (switch off,
  /// library missing, SDK error, malformed reply) so every
  /// caller can fall back to its Dart implementation.
  static Map<String, dynamic>? tryCall(
    String op, [
    Map<String, dynamic> payload = const {},
  ]) {
    if (!enabled) return null;
    _load();
    final lib = _lib;
    if (lib == null) return null;
    try {
      final evalN =
          lib.lookupFunction<_EvalNNative, _EvalNDart>('wanshu_eval_json_n');
      final free =
          lib.lookupFunction<_FreeNative, void Function(Pointer<Utf8>)>(
              'wanshu_free');
      final bytes = utf8.encode(jsonEncode({'op': op, 'payload': payload}));
      if (bytes.length > 16 * 1024 * 1024) return null;
      final request = calloc<Uint8>(bytes.length);
      request.asTypedList(bytes.length).setAll(0, bytes);
      try {
        final resultPtr = evalN(request.cast<Utf8>(), bytes.length);
        if (resultPtr == nullptr) return null;
        try {
          final decoded = jsonDecode(resultPtr.toDartString());
          if (decoded is! Map || decoded['ok'] != true) return null;
          final data = decoded['data'];
          return data is Map
              ? data.map((k, v) => MapEntry('$k', v))
              : <String, dynamic>{'value': data};
        } finally {
          free(resultPtr);
        }
      } finally {
        calloc.free(request);
      }
    } catch (_) {
      return null;
    }
  }

  // ---- Four-zone data layer (all null-on-failure) ----

  static Map<String, dynamic>? normalizeRule(Map<String, dynamic> rule) =>
      tryCall('rule.normalize', rule);
  static Map<String, dynamic>? normalizeMangaSource(
          Map<String, dynamic> source) =>
      tryCall('manga.normalize', source);
  static Map<String, dynamic>? normalizeNovelSource(
          Map<String, dynamic> source) =>
      tryCall('novel.normalize', source);
  static Map<String, dynamic>? normalizeFilmSource(
          Map<String, dynamic> source) =>
      tryCall('film.normalize', source);
  static Map<String, dynamic>? normalizeMeta(Map<String, dynamic> meta) =>
      tryCall('meta.normalize', meta);
  static Map<String, dynamic>? normalizeDanmaku(List<dynamic> items) =>
      tryCall('danmaku.normalize', {'items': items});
  static Map<String, dynamic>? normalizeSearch(List<dynamic> items,
          {String baseUrl = '', String kind = 'manga'}) =>
      tryCall('search.normalize',
          {'items': items, 'baseUrl': baseUrl, 'kind': kind});
  static Map<String, dynamic>? normalizeChapters(List<dynamic> items,
          {String baseUrl = '', bool descending = false}) =>
      tryCall('chapters.normalize',
          {'items': items, 'baseUrl': baseUrl, 'descending': descending});
  static Map<String, dynamic>? normalizePages(List<dynamic> items,
          {String baseUrl = '',
          String referer = '',
          Map<String, dynamic> headers = const {}}) =>
      tryCall('pages.normalize', {
        'items': items,
        'baseUrl': baseUrl,
        'referer': referer,
        'headers': headers,
      });
  static Map<String, dynamic>? normalizeRoutes(List<dynamic> items,
          {String baseUrl = '', Map<String, dynamic> headers = const {}}) =>
      tryCall('routes.normalize',
          {'items': items, 'baseUrl': baseUrl, 'headers': headers});
  static Map<String, dynamic>? normalizeSubtitles(List<dynamic> items,
          {String baseUrl = '', String prefer = 'zh'}) =>
      tryCall('subtitles.normalize',
          {'items': items, 'baseUrl': baseUrl, 'prefer': prefer});
  static Map<String, dynamic>? discoverHeaders(String url,
          {String baseUrl = '', List<dynamic> attempts = const []}) =>
      tryCall('headers.discover',
          {'url': url, 'baseUrl': baseUrl, 'attempts': attempts});
  static Map<String, dynamic>? diagnoseReader(
          Map<String, dynamic> observed) =>
      tryCall('reader.diagnose', observed);
  static Map<String, dynamic>? mergeHistory(
          List<dynamic> local, List<dynamic> remote) =>
      tryCall('history.merge', {'local': local, 'remote': remote});
  static Map<String, dynamic>? mergeFavorites(
          List<dynamic> local, List<dynamic> remote) =>
      tryCall('favorites.merge', {'local': local, 'remote': remote});
  static Map<String, dynamic>? planCache(List<dynamic> items,
          {required int budgetBytes, int nowMs = 0}) =>
      tryCall('cache.plan',
          {'items': items, 'budgetBytes': budgetBytes, 'nowMs': nowMs});
  /// B426: dedupe a mapped manga list through
  /// search.normalize (SDK drops duplicate/empty ids).
  /// Returns the kept indices, or null to keep Dart order.
  static List<int>? dedupeIndices(List<String> ids) {
    final data = normalizeSearch([
      for (final id in ids) {'id': id, 'title': id},
    ]);
    final items = data?['items'];
    if (items is! List) return null;
    final kept = <int>[];
    final seen = <String>{};
    for (final item in items) {
      if (item is! Map) return null;
      final id = '${item['id'] ?? ''}';
      if (!seen.add(id)) continue;
      final idx = ids.indexOf(id);
      if (idx < 0) return null;
      kept.add(idx);
    }
    return kept;
  }

  static Map<String, dynamic>? validateHotfix(String script) =>
      tryCall('hotfix.validate', {'script': script});
}
