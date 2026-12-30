import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/local_media/local_video_posters.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B391 (#11): user-supplied scrape source for the local
/// poster wall. The app ships no built-in source: the
/// user fills an http(s) address that answers JSON —
/// either a bare list or `{"items": [...]}` — whose
/// entries carry title/poster/year/summary/aliases.
/// `{query}` in the address is replaced with the encoded
/// title, otherwise `?q=` is appended. URLs carrying
/// credentials are refused so they never land in
/// settings or logs. Custom candidates join the normal
/// catalogue search and only win on the same
/// exact/clearly-best rules as every other source.
abstract final class CustomPosterSource {
  static const int maxBytes = 2 * 1024 * 1024;

  static String? normalizeUrl(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text.replaceAll('{query}', 'x'));
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return text;
  }

  static String get url =>
      readSettingOrDefault(SettingsKeys.localPosterCustomSourceUrl);

  static Future<bool> saveUrl(String raw) async {
    if (raw.trim().isEmpty) {
      await GStorage.putSetting(
        SettingsKeys.localPosterCustomSourceUrl,
        '',
      );
      return true;
    }
    final normalized = normalizeUrl(raw);
    if (normalized == null) return false;
    await GStorage.putSetting(
      SettingsKeys.localPosterCustomSourceUrl,
      normalized,
    );
    return true;
  }

  static String buildRequestUrl(String template, String query) {
    if (template.contains('{query}')) {
      return template.replaceAll('{query}', Uri.encodeQueryComponent(query));
    }
    final sep = template.contains('?') ? '&' : '?';
    return '$template${sep}q=${Uri.encodeQueryComponent(query)}';
  }

  /// Parses a scrape document into candidates. Damaged
  /// entries are skipped one by one; a non-JSON or
  /// wrong-shaped document yields an empty list.
  static List<LocalPosterMatch> parseCandidates(String body) {
    if (body.length > maxBytes) return const [];
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    final list = switch (decoded) {
      List l => l,
      Map m when m['items'] is List => m['items'] as List,
      Map m when m['results'] is List => m['results'] as List,
      _ => const [],
    };
    final out = <LocalPosterMatch>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final title = (entry['title'] ?? entry['name'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final aliases = <String>[
        if (entry['aliases'] is List)
          for (final a in entry['aliases'] as List)
            if (a.toString().trim().isNotEmpty) a.toString().trim(),
      ];
      out.add(
        LocalPosterMatch(
          source: LocalPosterSource.custom,
          id: out.length + 1,
          title: title,
          aliases: aliases,
          year: entry['year'] is num
              ? (entry['year'] as num).toInt()
              : int.tryParse('${entry['year'] ?? ''}'),
          poster: (entry['poster'] ?? entry['image'] ?? '').toString(),
          summary: (entry['summary'] ?? entry['overview'] ?? '').toString(),
          series: entry['series'] != false,
        ),
      );
      if (out.length >= 24) break;
    }
    return out;
  }

  /// Fetches candidates for [query]; empty when no source
  /// is configured or anything fails (the catalogue
  /// search still runs). [fetch] is injectable for tests.
  static Future<List<LocalPosterMatch>> search(
    String query, {
    Future<String> Function(String url)? fetch,
  }) async {
    final template = normalizeUrl(url);
    if (template == null) return const [];
    try {
      final body = await (fetch ?? _fetch)(
        buildRequestUrl(template, query),
      );
      return parseCandidates(body);
    } catch (_) {
      return const [];
    }
  }

  static Future<String> _fetch(String url) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.plain,
        followRedirects: true,
        maxRedirects: 3,
        validateStatus: (status) => status != null && status < 300,
      ),
    );
    final response = await dio.get<String>(url);
    return response.data ?? '';
  }
}
