import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import 'package:anikumo/request/core/dio_factory.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/online_subtitle_service.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// B353 (#17): user-filled subtitle source.
///
/// No source ships with the app. The user pastes their own
/// search address in player settings; it may contain
/// `{query}` / `{episode}` placeholders, otherwise the
/// query rides as `?query=…&episode=…`. The endpoint is
/// expected to answer either JSON (a list, or an object
/// with results/data/items rows carrying title/name +
/// url/download) or plain text lines (`title|url` or a
/// bare URL per line). Downloads reuse the online
/// subtitle unwrap/decode path and mount as external
/// subtitles exactly like the key-based service.
class CustomSubtitleHit {
  const CustomSubtitleHit({
    required this.title,
    required this.url,
    this.language = '',
    this.format = '',
  });

  final String title;
  final String url;
  final String language;
  final String format;

  String get effectiveFormat {
    if (format.isNotEmpty) return format.toLowerCase();
    final ext = p.extension(Uri.parse(url).path).replaceAll('.', '');
    return ext.isEmpty ? 'srt' : ext.toLowerCase();
  }
}

abstract final class CustomSubtitleSource {
  static String get sourceUrl =>
      GStorage.getSetting(SettingsKeys.customSubtitleSourceUrl).trim();

  static bool get hasSource => isValidSourceUrl(sourceUrl);

  /// Only http/https addresses count; anything else is
  /// treated as unset rather than fetched.
  static bool isValidSourceUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Builds the search URL for [query] (+ [episode]).
  /// Pure. Returns null for an invalid template.
  static String? buildSearchUrl(
    String template, {
    required String query,
    int? episode,
  }) {
    final raw = template.trim();
    if (!isValidSourceUrl(raw)) return null;
    if (raw.contains('{query}') || raw.contains('{episode}')) {
      return raw
          .replaceAll('{query}', Uri.encodeQueryComponent(query))
          .replaceAll('{episode}', '${episode ?? ''}');
    }
    final uri = Uri.parse(raw);
    final params = Map<String, String>.from(uri.queryParameters)
      ..['query'] = query;
    if (episode != null && episode > 0) params['episode'] = '$episode';
    return uri.replace(queryParameters: params).toString();
  }

  static String? _resolve(String url, String base) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    // A bare word ('junk') is not a relative path: without
    // a scheme, slash or dot it would resolve against the
    // base into a bogus hit instead of being dropped.
    if (!uri.hasScheme &&
        !trimmed.startsWith('/') &&
        !trimmed.contains('/') &&
        !trimmed.contains('.')) {
      return null;
    }
    final resolved = uri.hasScheme ? uri : Uri.parse(base).resolveUri(uri);
    if (resolved.scheme != 'http' && resolved.scheme != 'https') {
      return null;
    }
    return resolved.toString();
  }

  /// Parses a search response body into hits. Pure:
  /// accepts decoded JSON or raw text, skips malformed
  /// rows, resolves relative URLs against [baseUrl],
  /// dedupes by URL and caps the list.
  static List<CustomSubtitleHit> parseResults(
    dynamic body, {
    required String baseUrl,
  }) {
    final hits = <CustomSubtitleHit>[];
    final seen = <String>{};
    void add(
      String title,
      String url, [
      String language = '',
      String format = '',
    ]) {
      final resolved = _resolve(url, baseUrl);
      if (resolved == null || !seen.add(resolved)) return;
      hits.add(
        CustomSubtitleHit(
          title: title.trim().isEmpty
              ? p.basename(Uri.parse(resolved).path)
              : title.trim(),
          url: resolved,
          language: language.trim(),
          format: format.trim(),
        ),
      );
    }

    dynamic data = body;
    if (data is String) {
      final text = data.trim();
      try {
        data = jsonDecode(text);
      } catch (_) {
        for (final line in text.split(RegExp(r'\r?\n'))) {
          final row = line.trim();
          if (row.isEmpty || row.startsWith('#')) continue;
          final split = row.indexOf('|');
          if (split > 0) {
            add(row.substring(0, split), row.substring(split + 1));
          } else if (row.startsWith('http')) {
            add('', row);
          }
        }
        return hits.take(50).toList();
      }
    }
    final rows = switch (data) {
      List() => data,
      Map() => data['results'] ?? data['data'] ?? data['items'],
      _ => null,
    };
    if (rows is List) {
      for (final row in rows) {
        if (row is String) {
          add('', row);
        } else if (row is Map) {
          add(
            (row['title'] ?? row['name'] ?? '').toString(),
            (row['url'] ?? row['download'] ?? row['link'] ?? '').toString(),
            (row['language'] ?? row['lang'] ?? '').toString(),
            (row['format'] ?? '').toString(),
          );
        }
      }
    }
    return hits.take(50).toList();
  }

  /// Searches the user source. Throws on transport/HTTP
  /// failure so the sheet can say so plainly.
  static Future<List<CustomSubtitleHit>> search({
    required String query,
    int? episode,
  }) async {
    final url = buildSearchUrl(sourceUrl, query: query, episode: episode);
    if (url == null) {
      throw const FormatException('Subtitle source address invalid');
    }
    final response = await DioFactory.apiDio.get<dynamic>(url);
    return parseResults(response.data, baseUrl: url);
  }

  /// Downloads [hit], unwraps containers, re-encodes as
  /// UTF-8 and stages it in [dir]. Throws on failure.
  static Future<File> download(
    CustomSubtitleHit hit, {
    required Directory dir,
  }) async {
    final response = await DioFactory.downloadDio.get<List<int>>(
      hit.url,
      options: Options(responseType: ResponseType.bytes),
    );
    final raw = response.data;
    if (raw == null || raw.isEmpty) {
      throw const FormatException('Subtitle download was empty');
    }
    if (raw.length > 8 * 1024 * 1024) {
      throw const FormatException('Subtitle download too large');
    }
    final name = p.basename(Uri.parse(hit.url).path);
    final extracted = OnlineSubtitleService.extractSubtitleBytes(raw, name);
    final kind = OnlineSubtitleService.detectPayloadKind(raw, name);
    const known = {'srt', 'ass', 'ssa', 'vtt', 'sub'};
    final format = known.contains(kind) ? kind : hit.effectiveFormat;
    final text = decodeSubtitleBytes(extracted);
    if (text.trim().isEmpty) {
      throw const FormatException('Subtitle download was empty');
    }
    final stamp = hit.url.hashCode.abs();
    final target = File(p.join(dir.path, 'anikumo_custom_sub_$stamp.$format'));
    await target.writeAsString(text, encoding: utf8);
    return target;
  }
}
