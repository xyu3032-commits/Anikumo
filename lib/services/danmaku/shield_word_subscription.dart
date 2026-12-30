import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:anikumo/modules/danmaku/danmaku_shield_rule.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/user_url_guard.dart';

/// B325 #12: user-subscribed remote danmaku shield word lists.
///
/// Compliance: no preset sources and no marketplace — only URLs the
/// user pastes themselves. Words are cached locally and merged into
/// the existing shield filter (see MyController.isDanmakuBlocked)
/// without entering the synced manual rule list. A failed refresh
/// keeps the previously cached words and records the failure.
class ShieldWordSubscription {
  const ShieldWordSubscription({
    required this.url,
    this.enabled = true,
    this.words = const [],
    this.lastUpdatedMs = 0,
    this.lastError = '',
  });

  final String url;
  final bool enabled;
  final List<String> words;
  final int lastUpdatedMs;

  /// '' when the last refresh succeeded (or never ran).
  final String lastError;

  ShieldWordSubscription copyWith({
    bool? enabled,
    List<String>? words,
    int? lastUpdatedMs,
    String? lastError,
  }) => ShieldWordSubscription(
    url: url,
    enabled: enabled ?? this.enabled,
    words: words ?? this.words,
    lastUpdatedMs: lastUpdatedMs ?? this.lastUpdatedMs,
    lastError: lastError ?? this.lastError,
  );

  Map<String, Object?> toJson() => {
    'url': url,
    'enabled': enabled,
    'words': words,
    'lastUpdatedMs': lastUpdatedMs,
    'lastError': lastError,
  };

  static ShieldWordSubscription? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || url.trim().isEmpty) return null;
    final words = raw['words'];
    return ShieldWordSubscription(
      url: url.trim(),
      enabled: raw['enabled'] != false,
      words: words is List
          ? [
              for (final w in words)
                if (w is String) w,
            ]
          : const [],
      lastUpdatedMs: raw['lastUpdatedMs'] is int
          ? raw['lastUpdatedMs'] as int
          : 0,
      lastError: raw['lastError'] is String ? raw['lastError'] as String : '',
    );
  }
}

abstract final class ShieldWordListCodec {
  static String encode(List<ShieldWordSubscription> subs) =>
      jsonEncode([for (final s in subs) s.toJson()]);

  static List<ShieldWordSubscription> decode(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final parsed = jsonDecode(raw);
      if (parsed is! List) return const [];
      final seen = <String>{};
      return [
        for (final item in parsed)
          if (ShieldWordSubscription.fromJson(item) case final sub?)
            // B396 (#10): purge stored credential URLs.
            if (normalizeUserHttpUrl(sub.url) != null && seen.add(sub.url)) sub,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// B389: true when [rule] uses the /regex/ form but
  /// the pattern is empty (`//`, lone `/`) or does not
  /// compile. Plain keywords (no closing slash) are
  /// never invalid here. Shared by manual add (reject
  /// with a toast) and subscription parsing (skip).
  static bool isInvalidRegexRule(String rule) {
    if (!rule.startsWith('/') || !rule.endsWith('/')) return false;
    if (rule.length <= 2) return true;
    try {
      RegExp(rule.substring(1, rule.length - 1));
      return false;
    } catch (_) {
      return true;
    }
  }

  /// Parses a remote list: one word per line (`#` comments and blank
  /// lines ignored) or a JSON array of strings. Invalid/over-long
  /// entries are dropped, duplicates removed, order preserved.
  static List<String> parseWords(String body) {
    final trimmed = body.trim();
    Iterable<String> candidates;
    if (trimmed.startsWith('[')) {
      try {
        final parsed = jsonDecode(trimmed);
        candidates = parsed is List
            ? [
                for (final w in parsed)
                  if (w is String) w,
              ]
            : const [];
      } catch (_) {
        candidates = const [];
      }
    } else {
      candidates = trimmed.split(RegExp(r'\r?\n')).map((line) {
        final hash = line.indexOf('#');
        return (hash >= 0 ? line.substring(0, hash) : line).trim();
      });
    }
    final seen = <String>{};
    return [
      for (final word in candidates)
        if (word.isNotEmpty &&
            DanmakuShieldRule.validate(word) == null &&
            // B389: drop /regex/ entries that would never
            // compile instead of caching inert rules.
            !isInvalidRegexRule(word) &&
            seen.add(word))
          word,
    ];
  }

  /// Enabled subscriptions' words merged with [manual] rules, deduped.
  static List<String> mergeWords(
    List<String> manual,
    List<ShieldWordSubscription> subs,
  ) {
    final seen = <String>{};
    return [
      for (final word in [
        ...manual,
        for (final sub in subs)
          if (sub.enabled) ...sub.words,
      ])
        if (word.isNotEmpty && seen.add(word)) word,
    ];
  }
}

typedef ShieldListFetcher = Future<String> Function(Uri uri);

Future<String> _defaultFetcher(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'Anikumo');
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }
    return await response.transform(utf8.decoder).join();
  } finally {
    client.close(force: true);
  }
}

/// Singleton store; [revision] bumps whenever effective words change.
class ShieldWordSubscriptions {
  ShieldWordSubscriptions._();
  static final ShieldWordSubscriptions instance = ShieldWordSubscriptions._();

  final ValueNotifier<int> revision = ValueNotifier(0);
  List<ShieldWordSubscription>? _cache;

  List<ShieldWordSubscription> get subscriptions {
    if (_cache != null) return _cache!;
    try {
      _cache = ShieldWordListCodec.decode(
        GStorage.getSetting(SettingsKeys.shieldWordSubscriptions),
      );
    } catch (_) {
      _cache = const [];
    }
    return _cache!;
  }

  /// Effective subscribed words (enabled sources only), deduped.
  List<String> get effectiveWords =>
      ShieldWordListCodec.mergeWords(const [], subscriptions);

  Future<void> _save(List<ShieldWordSubscription> subs) async {
    _cache = subs;
    try {
      await GStorage.putSetting(
        SettingsKeys.shieldWordSubscriptions,
        ShieldWordListCodec.encode(subs),
      );
    } catch (e) {
      AnikumoLogger().w('ShieldSub: save failed', error: e);
    }
    revision.value++;
  }

  /// Returns false for an invalid or duplicate URL.
  /// B389: URLs carrying credentials (user:pass@host)
  /// are refused — they would persist in settings and
  /// leak into the subscription list UI / backups.
  Future<bool> add(String rawUrl) async {
    // B396 (#10): shared guard — userInfo AND query
    // credentials (?token= / ?key= / …) are refused.
    final url = normalizeUserHttpUrl(rawUrl);
    if (url == null || subscriptions.any((s) => s.url == url)) {
      return false;
    }
    await _save([...subscriptions, ShieldWordSubscription(url: url)]);
    return true;
  }

  Future<void> remove(String url) => _save([
    for (final s in subscriptions)
      if (s.url != url) s,
  ]);

  Future<void> setEnabled(String url, bool enabled) => _save([
    for (final s in subscriptions)
      s.url == url ? s.copyWith(enabled: enabled) : s,
  ]);

  /// Refreshes one source. On failure the cached words are kept and
  /// [ShieldWordSubscription.lastError] records why; returns success.
  Future<bool> refresh(
    String url, {
    ShieldListFetcher fetcher = _defaultFetcher,
    int Function()? nowMs,
  }) async {
    final index = subscriptions.indexWhere((s) => s.url == url);
    if (index < 0) return false;
    // B396 (#10): a stored pre-guard address carrying
    // credentials is never fetched again.
    if (normalizeUserHttpUrl(url) == null) return false;
    final sub = subscriptions[index];
    try {
      final body = await fetcher(Uri.parse(url));
      final words = ShieldWordListCodec.parseWords(body);
      if (words.isEmpty) {
        throw const FormatException('empty word list');
      }
      final next = [...subscriptions];
      next[index] = sub.copyWith(
        words: words,
        lastUpdatedMs: nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch,
        lastError: '',
      );
      await _save(next);
      return true;
    } catch (e) {
      final next = [...subscriptions];
      next[index] = sub.copyWith(lastError: '$e');
      await _save(next);
      return false;
    }
  }

  /// Refreshes enabled sources whose cache is older than [maxAge].
  Future<void> refreshStale({
    Duration maxAge = const Duration(days: 1),
    ShieldListFetcher fetcher = _defaultFetcher,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final sub in subscriptions) {
      if (sub.enabled && now - sub.lastUpdatedMs > maxAge.inMilliseconds) {
        await refresh(sub.url, fetcher: fetcher);
      }
    }
  }
}
