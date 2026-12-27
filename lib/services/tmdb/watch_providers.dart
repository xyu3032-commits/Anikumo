import 'package:anikumo/request/core/dio_factory.dart';
import 'package:anikumo/services/i18n/app_language.dart';
import 'package:anikumo/services/tmdb/tmdb_episodes.dart';

/// B371 (#23): 正版观看跳转 — where a work can be watched
/// legally, from TMDB watch/providers (JustWatch data)
/// plus the official site parsed out of the Bangumi
/// infobox text when present. No data is stated as no
/// data; providers are never invented, and the TMDB
/// attribution link travels with the result.
class WatchProviderEntry {
  const WatchProviderEntry({
    required this.name,
    required this.logoUrl,
    required this.kind,
  });

  final String name;
  final String logoUrl;

  /// flatrate / free / ads / rent / buy (TMDB bucket key).
  final String kind;
}

class WatchProvidersResult {
  const WatchProvidersResult({
    required this.providers,
    required this.link,
    required this.region,
    this.failed = false,
  });

  final List<WatchProviderEntry> providers;

  /// TMDB/JustWatch page for this title+region ('' if none).
  final String link;
  final String region;

  /// B375: the query itself failed (network / upstream
  /// error), as opposed to succeeding with no data for
  /// this title+region. The UI words the two cases
  /// differently and offers retry only for failures.
  final bool failed;

  bool get isEmpty => providers.isEmpty;
}

/// B375: picks the TMDB search row that matches the
/// work's year (first_air_date for TV, release_date for
/// movies), allowing ±1 year for regional premiere
/// drift. Returns null when a year is known but no row
/// matches — showing another work's platforms is worse
/// than showing none. With no year, the first row with
/// a usable id wins, as before. Pure.
Map? pickTmdbMatch(List<dynamic> rows, int? year) {
  Map? firstUsable;
  for (final row in rows) {
    if (row is! Map || row['id'] is! num) continue;
    firstUsable ??= row;
    if (year == null) return row;
    final date = (row['first_air_date'] ?? row['release_date'] ?? '')
        .toString();
    final rowYear = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
    if (rowYear != null && (rowYear - year).abs() <= 1) return row;
  }
  return year == null ? firstUsable : null;
}

/// Bucket order: subscription first, purchase last.
const List<String> watchProviderKindOrder = [
  'flatrate',
  'free',
  'ads',
  'rent',
  'buy',
];

/// Parses one region out of a TMDB watch/providers
/// payload. Unknown buckets and malformed rows drop out;
/// a provider appearing in several buckets keeps its
/// best (earliest) bucket.
WatchProvidersResult parseWatchProviders(dynamic json, String region) {
  final empty = WatchProvidersResult(
    providers: const [],
    link: '',
    region: region,
  );
  if (json is! Map) return empty;
  final results = json['results'];
  if (results is! Map) return empty;
  final regionData = results[region];
  if (regionData is! Map) return empty;
  final seen = <String>{};
  final providers = <WatchProviderEntry>[];
  for (final kind in watchProviderKindOrder) {
    final bucket = regionData[kind];
    if (bucket is! List) continue;
    for (final row in bucket) {
      if (row is! Map) continue;
      final name = row['provider_name']?.toString().trim() ?? '';
      if (name.isEmpty || !seen.add(name)) continue;
      final logo = row['logo_path']?.toString() ?? '';
      providers.add(
        WatchProviderEntry(
          name: name,
          logoUrl: logo.isEmpty ? '' : 'https://image.tmdb.org/t/p/w92$logo',
          kind: kind,
        ),
      );
    }
  }
  return WatchProvidersResult(
    providers: providers,
    link: regionData['link']?.toString() ?? '',
    region: region,
  );
}

/// Official-site URL from Bangumi infobox text
/// （官方网站：https://…), '' when absent or not http(s).
String officialSiteFromInfo(String info) {
  if (info.isEmpty) return '';
  final match = RegExp(
    r'(?:官方网站|官方網站|官网|公式サイト|Official Site)\s*[:：]?\s*(https?://[^\s<>"）)]+)',
    caseSensitive: false,
  ).firstMatch(info);
  if (match == null) return '';
  // B375: strip sentence punctuation the infobox text
  // glued onto the URL, and only hand back a URL that
  // actually parses to a host — a dead button that
  // silently does nothing is worse than no button.
  final url = match.group(1)!.replaceAll(RegExp(r'[。．，、；：！？!?.,;:]+$'), '');
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
    return '';
  }
  return url;
}

abstract final class WatchProvidersService {
  static const String _apiBase = 'https://api.themoviedb.org/3';

  static bool get hasKey => TmdbEpisodeService.hasKey;

  static Future<dynamic> _get(
    String path, [
    Map<String, dynamic>? extra,
  ]) async {
    final response = await DioFactory.apiDio.get(
      '$_apiBase$path',
      queryParameters: {
        'api_key': TmdbEpisodeService.effectiveKey,
        'language': tmdbLanguageForCurrentMode(),
        ...?extra,
      },
    );
    return response.data;
  }

  /// Finds the title on TMDB (TV first, then movie) and
  /// returns its providers for [region]. B375: [year]
  /// (the work's air year, when known) must match the
  /// TMDB row within a year, so a same-named remake
  /// does not lend its platforms to this work; and a
  /// failed query is flagged [WatchProvidersResult.failed]
  /// instead of looking like "no data".
  static Future<WatchProvidersResult> fetch({
    required String query,
    required String region,
    int? year,
  }) async {
    final empty = WatchProvidersResult(
      providers: const [],
      link: '',
      region: region,
    );
    if (!hasKey || query.trim().isEmpty) return empty;
    try {
      for (final kind in const ['tv', 'movie']) {
        final search = await _get('/search/$kind', {'query': query});
        final rows = (search is Map ? search['results'] : null);
        if (rows is! List || rows.isEmpty) continue;
        final match = pickTmdbMatch(rows, year);
        if (match == null) continue;
        final id = (match['id'] as num).toInt();
        final data = await _get('/$kind/$id/watch/providers');
        final result = parseWatchProviders(data, region);
        if (!result.isEmpty || result.link.isNotEmpty) return result;
      }
    } catch (_) {
      return WatchProvidersResult(
        providers: const [],
        link: '',
        region: region,
        failed: true,
      );
    }
    return empty;
  }
}
