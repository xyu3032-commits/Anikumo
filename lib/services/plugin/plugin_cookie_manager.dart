import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// One stored cookie, as persisted locally. Values are
/// credentials: they are never shown in the UI, never
/// logged, and never leave the device.
class StoredCookie {
  const StoredCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.path = '/',
  });

  final String name;
  final String value;
  final String domain;
  final String path;

  Map<String, dynamic> toJson() => {
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
  };

  static StoredCookie? fromJson(dynamic json) {
    if (json is! Map) return null;
    final name = json['name']?.toString() ?? '';
    final domain = json['domain']?.toString() ?? '';
    if (name.isEmpty || domain.isEmpty) return null;
    return StoredCookie(
      name: name,
      value: json['value']?.toString() ?? '',
      domain: domain,
      path: json['path']?.toString() ?? '/',
    );
  }
}

/// What the management UI may see about one source:
/// domains and cookie names only, never values.
class CookieSourceInfo {
  const CookieSourceInfo({
    required this.pluginName,
    required this.domains,
    required this.cookieNames,
    required this.hasUserAgent,
  });

  final String pluginName;
  final List<String> domains;
  final List<String> cookieNames;
  final bool hasUserAgent;
}

/// B369 (#13): per-rule-source login state. Each source
/// keeps an isolated cookie jar (batch: captcha flow);
/// this batch persists jars locally so logins survive
/// restarts, and exposes list/clear for the settings
/// page. Requests keep carrying cookies automatically
/// via [loadForRequest]; nothing is uploaded anywhere.
class PluginCookieManager {
  PluginCookieManager._();
  static final PluginCookieManager instance = PluginCookieManager._();

  /// B375: raised from 50 — real login flows (SSO +
  /// captcha + analytics) routinely exceed 50 cookies,
  /// and the old cap silently dropped the newest ones.
  /// When the cap does bite, the oldest cookies are
  /// evicted first, never the just-saved login cookie.
  static const maxCookiesPerSource = 200;

  /// Reserved key under which a wholly unreadable store
  /// document is preserved verbatim on the next write
  /// instead of being overwritten (bad-row isolation).
  static const corruptBackupKey = '__corrupt_backup__';

  final Map<String, CookieJar> _jars = {};
  final Map<String, String> _userAgents = {};
  final Map<String, List<StoredCookie>> _stored = {};
  // B375: raw rows that failed to decode, kept verbatim
  // and written back on persist so one bad row never
  // deletes the rest of the store.
  final Map<String, dynamic> _badRows = {};
  final Map<String, List<dynamic>> _badCookies = {};
  bool _loaded = false;

  // B375: every load/mutate/persist runs through this
  // chain. Concurrent saveFromWebView / clear / list
  // calls used to interleave load-modify-write and
  // resurrect cleared cookies or drop fresh ones.
  Future<void> _queue = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  CookieJar _getJar(String pluginName) {
    return _jars.putIfAbsent(pluginName, () => CookieJar());
  }

  // ---- persistence codec (pure, unit-testable) ----

  static String encodeStore(
    Map<String, List<StoredCookie>> stored,
    Map<String, String> userAgents,
  ) => encodeStoreRich(stored, userAgents, const {}, const {});

  /// B375: encodes usable rows plus the preserved raw
  /// bad rows / bad cookie rows, so a rewrite is
  /// lossless for everything decode could not read.
  static String encodeStoreRich(
    Map<String, List<StoredCookie>> stored,
    Map<String, String> userAgents,
    Map<String, dynamic> badRows,
    Map<String, List<dynamic>> badCookies,
  ) {
    final plugins = {...stored.keys, ...badCookies.keys};
    return jsonEncode({
      for (final e in badRows.entries) e.key: e.value,
      for (final plugin in plugins)
        if ((stored[plugin]?.isNotEmpty ?? false) ||
            (badCookies[plugin]?.isNotEmpty ?? false))
          plugin: {
            'ua': userAgents[plugin] ?? '',
            'cookies': [
              for (final c in stored[plugin] ?? const <StoredCookie>[])
                c.toJson(),
              ...?badCookies[plugin],
            ],
          },
    });
  }

  static (Map<String, List<StoredCookie>>, Map<String, String>) decodeStore(
    String raw,
  ) {
    final rich = decodeStoreRich(raw);
    return (rich.stored, rich.userAgents);
  }

  /// B375: per-row isolation. A source whose value is not
  /// a map, or whose cookie list is not a list, is kept
  /// raw in badRows; individual malformed cookies are
  /// kept raw in badCookies. A wholly unreadable
  /// document is preserved under [corruptBackupKey].
  /// Over-cap lists keep the newest cookies (the tail),
  /// not the oldest.
  static ({
    Map<String, List<StoredCookie>> stored,
    Map<String, String> userAgents,
    Map<String, dynamic> badRows,
    Map<String, List<dynamic>> badCookies,
  })
  decodeStoreRich(String raw) {
    final stored = <String, List<StoredCookie>>{};
    final uas = <String, String>{};
    final badRows = <String, dynamic>{};
    final badCookies = <String, List<dynamic>>{};
    if (raw.trim().isEmpty) {
      return (
        stored: stored,
        userAgents: uas,
        badRows: badRows,
        badCookies: badCookies,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      badRows[corruptBackupKey] = raw;
      return (
        stored: stored,
        userAgents: uas,
        badRows: badRows,
        badCookies: badCookies,
      );
    }
    if (decoded is! Map) {
      badRows[corruptBackupKey] = raw;
      return (
        stored: stored,
        userAgents: uas,
        badRows: badRows,
        badCookies: badCookies,
      );
    }
    for (final entry in decoded.entries) {
      final plugin = entry.key.toString();
      final value = entry.value;
      if (plugin == corruptBackupKey) {
        badRows[plugin] = value;
        continue;
      }
      if (plugin.isEmpty || value is! Map) {
        badRows[plugin] = value;
        continue;
      }
      final rawCookies = value['cookies'];
      if (rawCookies != null && rawCookies is! List) {
        badRows[plugin] = value;
        continue;
      }
      final cookies = <StoredCookie>[];
      final bad = <dynamic>[];
      for (final c in (rawCookies as List? ?? const [])) {
        final parsed = StoredCookie.fromJson(c);
        if (parsed == null) {
          bad.add(c);
        } else {
          cookies.add(parsed);
        }
      }
      if (bad.isNotEmpty) badCookies[plugin] = bad;
      if (cookies.isEmpty) continue;
      stored[plugin] = cookies.length > maxCookiesPerSource
          ? cookies.sublist(cookies.length - maxCookiesPerSource)
          : cookies;
      final ua = value['ua']?.toString() ?? '';
      if (ua.isNotEmpty) uas[plugin] = ua;
    }
    return (
      stored: stored,
      userAgents: uas,
      badRows: badRows,
      badCookies: badCookies,
    );
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final rich = decodeStoreRich(
      readSettingOrDefault(SettingsKeys.pluginCookiesJson),
    );
    final stored = rich.stored;
    _stored.addAll(stored);
    _userAgents.addAll(rich.userAgents);
    _badRows.addAll(rich.badRows);
    _badCookies.addAll(rich.badCookies);
    for (final entry in stored.entries) {
      final jar = _getJar(entry.key);
      for (final cookie in entry.value) {
        final uri = Uri.tryParse('https://${cookie.domain}/');
        if (uri == null) continue;
        try {
          await jar.saveFromResponse(uri, [
            Cookie(cookie.name, cookie.value)
              ..domain = cookie.domain
              ..path = cookie.path,
          ]);
        } catch (_) {}
      }
    }
  }

  Future<void> _persist() => GStorage.putSetting(
    SettingsKeys.pluginCookiesJson,
    encodeStoreRich(_stored, _userAgents, _badRows, _badCookies),
  );

  Future<void> saveFromWebView(
    String pluginName,
    String pageUrl,
    String cookieString, {
    String? userAgent,
  }) => _serialized(
    () => _saveFromWebViewNow(
      pluginName,
      pageUrl,
      cookieString,
      userAgent: userAgent,
    ),
  );

  Future<void> _saveFromWebViewNow(
    String pluginName,
    String pageUrl,
    String cookieString, {
    String? userAgent,
  }) async {
    await _ensureLoaded();
    if (userAgent != null && userAgent.trim().isNotEmpty) {
      _userAgents[pluginName] = userAgent.trim();
    }
    if (cookieString.trim().isEmpty) {
      await _persist();
      return;
    }
    final uri = Uri.tryParse(pageUrl);
    if (uri == null || uri.host.isEmpty) return;

    final jar = _getJar(pluginName);
    final cookies = _parseCookieString(cookieString, uri);
    if (cookies.isEmpty) return;

    await jar.saveFromResponse(uri, cookies);
    // Merge into the persisted record (same name+domain
    // replaces, newest wins), capped per source. B375:
    // refreshed cookies move to the newest end and the
    // cap evicts from the oldest end, so a fresh login
    // cookie is never the one truncated away.
    final merged = <String, StoredCookie>{
      for (final c in _stored[pluginName] ?? const <StoredCookie>[])
        '${c.domain}|${c.name}': c,
    };
    for (final c in cookies) {
      final key = '${uri.host}|${c.name}';
      merged.remove(key);
      merged[key] = StoredCookie(
        name: c.name,
        value: c.value,
        domain: uri.host,
      );
    }
    final values = merged.values.toList();
    _stored[pluginName] = values.length > maxCookiesPerSource
        ? values.sublist(values.length - maxCookiesPerSource)
        : values;
    await _persist();
    AnikumoLogger().i(
      '[PluginCookieManager] Saved ${cookies.length} cookies for $pluginName',
    );
  }

  List<Cookie> _parseCookieString(String raw, Uri uri) {
    final cookies = <Cookie>[];
    for (final part in raw.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eqIndex = trimmed.indexOf('=');
      if (eqIndex <= 0) continue;
      final name = trimmed.substring(0, eqIndex).trim();
      final value = trimmed.substring(eqIndex + 1).trim();
      try {
        final cookie = Cookie(name, value)
          ..domain = uri.host
          ..path = '/';
        cookies.add(cookie);
      } catch (_) {}
    }
    return cookies;
  }

  Future<List<Cookie>> loadForRequest(String pluginName, Uri uri) =>
      _serialized(() async {
        await _ensureLoaded();
        final jar = _jars[pluginName];
        if (jar == null) return <Cookie>[];
        return jar.loadForRequest(uri);
      });

  /// 验证时 WebView 使用的 User-Agent；未验证过的规则返回 null
  String? userAgentFor(String pluginName) => _userAgents[pluginName];

  // ---- management (settings page) ----

  Future<List<CookieSourceInfo>> listSources() => _serialized(_listSourcesNow);

  Future<List<CookieSourceInfo>> _listSourcesNow() async {
    await _ensureLoaded();
    final names = _stored.keys.toList()..sort();
    return [
      for (final name in names)
        CookieSourceInfo(
          pluginName: name,
          domains: {for (final c in _stored[name]!) c.domain}.toList()..sort(),
          cookieNames: [for (final c in _stored[name]!) c.name],
          hasUserAgent: (_userAgents[name] ?? '').isNotEmpty,
        ),
    ];
  }

  Future<void> clearSource(String pluginName) => _serialized(() async {
    await _ensureLoaded();
    _stored.remove(pluginName);
    _userAgents.remove(pluginName);
    _jars.remove(pluginName);
    _badCookies.remove(pluginName);
    await _persist();
  });

  Future<void> clearAll() => _serialized(() async {
    await _ensureLoaded();
    _stored.clear();
    _userAgents.clear();
    _jars.clear();
    _badCookies.clear();
    // B376: clear-all also drops the corrupt-store
    // backup — it holds the old raw document (login
    // cookies included), so keeping it would defeat
    // the clear. Other bad rows still survive verbatim.
    _badRows.remove(corruptBackupKey);
    await _persist();
  });
}
