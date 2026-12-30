import 'dart:convert';
import 'dart:io';

import '../storage/safe_settings.dart';
import '../../utils/user_url_guard.dart';
import '../storage/storage.dart';
import 'novel_purification.dart';

/// B331 (#25): user-subscribed purification rule lists.
///
/// The user pastes their own URL; the app ships no built-in
/// source and no market. A failed refresh keeps the previously
/// fetched rules untouched.
class NovelPurificationSub {
  const NovelPurificationSub({
    required this.id,
    required this.url,
    this.name = '',
    this.enabled = true,
    this.updatedAtMs = 0,
    this.rules = const [],
  });

  final String id;
  final String url;
  final String name;
  final bool enabled;
  final int updatedAtMs;
  final List<NovelPurificationRule> rules;

  String get displayName => name.trim().isNotEmpty ? name.trim() : url;

  NovelPurificationSub copyWith({
    String? name,
    bool? enabled,
    int? updatedAtMs,
    List<NovelPurificationRule>? rules,
  }) => NovelPurificationSub(
    id: id,
    url: url,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    rules: rules ?? this.rules,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'url': url,
    'name': name,
    'enabled': enabled,
    'updatedAtMs': updatedAtMs,
    'rules': [for (final r in rules) r.toJson()],
  };
}

typedef PurificationFetcher = Future<String> Function(String url);

abstract final class NovelPurificationSubs {
  static const maxRulesPerSub = 500;
  static const maxBodyBytes = 1024 * 1024;

  static List<NovelPurificationSub> decode(String raw) {
    final subs = <NovelPurificationSub>[];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return subs;
      for (final entry in data) {
        if (entry is! Map ||
            entry['id'] is! String ||
            entry['url'] is! String ||
            // B396 (#10): shared guard — stored
            // credential URLs are purged on load.
            normalizeUserHttpUrl(entry['url'] as String) == null) {
          continue;
        }
        final id = entry['id'] as String;
        if (subs.any((s) => s.id == id)) continue;
        subs.add(
          NovelPurificationSub(
            id: id,
            url: entry['url'] as String,
            name: entry['name'] is String ? entry['name'] as String : '',
            enabled: entry['enabled'] != false,
            updatedAtMs: entry['updatedAtMs'] is int
                ? entry['updatedAtMs'] as int
                : 0,
            rules: _decodeRules(entry['rules'], id),
          ),
        );
      }
    } catch (_) {
      /* Corrupt preferences mean no subscriptions. */
    }
    return subs;
  }

  static List<NovelPurificationRule> _decodeRules(Object? raw, String subId) {
    if (raw is! List) return const [];
    final rules = <NovelPurificationRule>[];
    for (final entry in raw) {
      if (entry is! Map || entry['pattern'] is! String) continue;
      final rule = NovelPurificationRule(
        id: entry['id'] is String ? entry['id'] as String : '$subId-r',
        pattern: entry['pattern'] as String,
        regex: entry['regex'] == true,
        enabled: entry['enabled'] != false,
      );
      if (rule.validationError == null) rules.add(rule);
      if (rules.length >= maxRulesPerSub) break;
    }
    return rules;
  }

  static String encode(List<NovelPurificationSub> subs) =>
      jsonEncode([for (final s in subs) s.toJson()]);

  static List<NovelPurificationSub> load() =>
      decode(readSettingOrDefault(SettingsKeys.novelPurificationSubsJson));

  static Future<void> save(List<NovelPurificationSub> subs) =>
      GStorage.putSetting(SettingsKeys.novelPurificationSubsJson, encode(subs));

  /// Parse a fetched rule list. Accepted shapes:
  /// - JSON list of {"pattern": "...", "regex": bool}
  /// - JSON object with a "rules" list of the same
  /// - plain text, one keyword per line; "re:" prefix = regex;
  ///   blank lines and "#" comments are skipped
  /// Invalid entries are dropped, duplicates removed.
  static List<NovelPurificationRule> parseRemoteRules(
    String body,
    String subId,
  ) {
    final raw = <({String pattern, bool regex})>[];
    final trimmed = body.trim();
    Object? json;
    try {
      json = jsonDecode(trimmed);
    } catch (_) {
      json = null;
    }
    final list = json is List
        ? json
        : json is Map && json['rules'] is List
        ? json['rules'] as List
        : null;
    if (list != null) {
      for (final entry in list) {
        if (entry is Map && entry['pattern'] is String) {
          raw.add((
            pattern: entry['pattern'] as String,
            regex: entry['regex'] == true,
          ));
        } else if (entry is String) {
          raw.add((pattern: entry, regex: false));
        }
      }
    } else {
      for (final line in trimmed.split('\n')) {
        final text = line.trim();
        if (text.isEmpty || text.startsWith('#')) continue;
        if (text.startsWith('re:')) {
          raw.add((pattern: text.substring(3).trim(), regex: true));
        } else {
          raw.add((pattern: text, regex: false));
        }
      }
    }
    final rules = <NovelPurificationRule>[];
    final seen = <String>{};
    for (final entry in raw) {
      final key = '${entry.regex ? 're' : 'kw'}:${entry.pattern}';
      if (!seen.add(key)) continue;
      final rule = NovelPurificationRule(
        id: '$subId-${rules.length}',
        pattern: entry.pattern,
        regex: entry.regex,
      );
      if (rule.validationError != null) continue;
      rules.add(rule);
      if (rules.length >= maxRulesPerSub) break;
    }
    return rules;
  }

  /// Local rules first, then enabled subscriptions in order.
  /// A subscription rule duplicating an earlier pattern is dropped.
  static List<NovelPurificationRule> mergeRules(
    List<NovelPurificationRule> local,
    List<NovelPurificationSub> subs,
  ) {
    final merged = [...local];
    final seen = {
      for (final r in local) '${r.regex ? 're' : 'kw'}:${r.pattern}',
    };
    for (final sub in subs) {
      if (!sub.enabled) continue;
      for (final rule in sub.rules) {
        final key = '${rule.regex ? 're' : 'kw'}:${rule.pattern}';
        if (!seen.add(key)) continue;
        merged.add(rule);
      }
    }
    return merged;
  }

  /// Refresh one subscription. Any failure (network, HTTP
  /// status, empty/invalid body) returns the sub unchanged so
  /// the previously fetched rules keep working.
  static Future<({NovelPurificationSub sub, bool ok})> refresh(
    NovelPurificationSub sub, {
    PurificationFetcher? fetcher,
    int? nowMs,
  }) async {
    try {
      final body = await (fetcher ?? fetchBody)(sub.url);
      final rules = parseRemoteRules(body, sub.id);
      if (rules.isEmpty) return (sub: sub, ok: false);
      return (
        sub: sub.copyWith(
          rules: rules,
          updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
        ),
        ok: true,
      );
    } catch (_) {
      return (sub: sub, ok: false);
    }
  }

  static Future<String> fetchBody(String url) async {
    // B396 (#10): shared guard, query credentials too.
    final normalized = normalizeUserHttpUrl(url);
    if (normalized == null) {
      throw const FormatException('Invalid subscription URL');
    }
    final uri = Uri.parse(normalized);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, 'Anikumo');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > maxBodyBytes) {
          throw const FormatException('Subscription body too large');
        }
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      client.close(force: true);
    }
  }
}

/// Effective rules for reading: built-in + local + subscriptions.
List<NovelPurificationRule> loadMergedPurificationRules() =>
    NovelPurificationSubs.mergeRules(
      NovelPurification.load(),
      NovelPurificationSubs.load(),
    );
