import 'dart:convert';

import 'package:path/path.dart' as p;

import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/liuguang/tmdb_enrich.dart';
import 'package:anikumo/services/local_media/custom_poster_source.dart';
import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/async_serial_queue.dart';

String _halfWidth(String text) => String.fromCharCodes(
  text.runes.map(
    (r) => r == 0x3000 ? 0x20 : (r >= 0xff01 && r <= 0xff5e ? r - 0xfee0 : r),
  ),
);

String localPosterCacheKey(String title) =>
    _halfWidth(title).trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

class LocalVideoName {
  const LocalVideoName(this.title, {this.season, this.episode, this.year});
  final String title;
  final int? season;
  final int? episode;

  /// B360 (#48): release year parsed from the file name,
  /// used to disambiguate same-title catalogue matches.
  final int? year;
}

const _numbers = r'[0-9零〇一二两兩三四五六七八九十百]+';
final _seasonEpisode = RegExp(
  r'[\s._-]+S(\d+)\s*E(\d+)$',
  caseSensitive: false,
);
final _chineseEpisode = RegExp('(?:\\s*第($_numbers)季)?\\s*第($_numbers)[集话話]\$');
final _dashEpisode = RegExp(
  r'\s+-\s*(\d{1,3})(?:v\d+)?$',
  caseSensitive: false,
);
// Pure-digit brackets ("[03]") are episode markers, not
// release tags: keep them for _bracketEpisode below.
final _releaseSuffix = RegExp(
  r'\s*(?:\[(?!\d{1,4}\])[^\[\]]+\]|\((?:\d{3,4}[pi]|[xh]26[45]|HEVC|AV1|AAC|WEB[- ]?DL|BluRay)[^()]*\))$',
  caseSensitive: false,
);
final _releaseGroup = RegExp(r'^(?:\[[^\[\]]+\]|【[^【】]+】)\s*');
// B360 (#48): more episode spellings found in real libraries.
final _epEpisode = RegExp(
  r'[\s._-]+EP?(\d{1,4})(?:v\d+)?$',
  caseSensitive: false,
);
final _bracketEpisode = RegExp(r'\s*[\[【](\d{1,4})[\]】]\s*$');
final _waEpisode = RegExp('(?:\\s*第($_numbers)[季期])?\\s*第($_numbers)[話话]\$');
final _bareWaEpisode = RegExp('\\s($_numbers)[話话]\$');
final _yearSuffix = RegExp(r'[\s._(\[]((?:19|20)\d{2})[)\]]?\s*$');
final _dotQuality = RegExp(
  r'[._\s-]+(?:1080p|720p|480p|2160p|4K|HEVC|x26[45]|AVC|AAC|FLAC|WEB[- ]?DL|BluRay|BDRip|HDR|10bit)$',
  caseSensitive: false,
);
final _qualityTag = RegExp(
  r'\s*(?:\[[^\[\]]*(?:1080|720|480|2160|4K|HEVC|x26[45]|AVC|AAC|FLAC|WEB|BluRay|BDRip|字幕|简|繁|日)[^\[\]]*\]|【[^【】]*(?:1080|720|480|2160|4K|HEVC|x26[45]|字幕|简|繁|日)[^【】]*】)\s*$',
  caseSensitive: false,
);

int? _parseNumber(String? text) {
  if (text == null) return null;
  final decimal = int.tryParse(text);
  if (decimal != null) return decimal;
  var result = 0;
  var digit = 0;
  const digits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '兩': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  for (final char in text.split('')) {
    if (char == '十' || char == '百') {
      result += (digit == 0 ? 1 : digit) * (char == '十' ? 10 : 100);
      digit = 0;
    } else {
      digit = digit * 10 + (digits[char] ?? int.parse(char));
    }
  }
  return result + digit;
}

LocalVideoName parseLocalVideoName(String filename) {
  final stem = _halfWidth(
    isLocalVideoFile(filename)
        ? p.basenameWithoutExtension(filename)
        : p.basename(filename),
  ).trim();
  var core = stem;
  final prefix = _releaseGroup.firstMatch(core);
  if (prefix != null && prefix.end < core.length) {
    core = core.substring(prefix.end);
  }
  var suffix = _releaseSuffix.firstMatch(core);
  while (suffix != null && suffix.start > 0) {
    core = core.substring(0, suffix.start).trimRight();
    suffix = _releaseSuffix.firstMatch(core);
  }
  // B360 (#48): quality/subtitle bracket tags anywhere at
  // the tail, repeatedly ("[1080p][简繁字幕]").
  var quality = _qualityTag.firstMatch(core);
  while (quality != null && quality.start > 0) {
    core = core.substring(0, quality.start).trimRight();
    quality = _qualityTag.firstMatch(core);
  }
  var dotQuality = _dotQuality.firstMatch(core);
  while (dotQuality != null && dotQuality.start > 0) {
    core = core.substring(0, dotQuality.start).trimRight();
    dotQuality = _dotQuality.firstMatch(core);
  }
  int? year;
  var yearInTitle = '';
  final yearMatch = _yearSuffix.firstMatch(core);
  if (yearMatch != null && yearMatch.start > 0) {
    year = int.tryParse(yearMatch.group(1)!);
    // "Film (2024)" keeps its year in the title (catalogue
    // search handles it); dot-style names strip it.
    if (!RegExp(r'[._]').hasMatch(core.substring(0, yearMatch.start))) {
      yearInTitle = core.substring(yearMatch.start).trim();
    }
    core = core.substring(0, yearMatch.start).trimRight();
    // A year may sit before quality tags already stripped
    // or after an episode marker handled below; strip
    // quality tags once more after removing it.
    quality = _qualityTag.firstMatch(core);
    while (quality != null && quality.start > 0) {
      core = core.substring(0, quality.start).trimRight();
      quality = _qualityTag.firstMatch(core);
    }
  }
  final se = _seasonEpisode.firstMatch(core);
  final cn = _chineseEpisode.firstMatch(core);
  final wa = _waEpisode.firstMatch(core);
  final dash = _dashEpisode.firstMatch(core);
  final ep = _epEpisode.firstMatch(core);
  final bracket = _bracketEpisode.firstMatch(core);
  final bareWa = _bareWaEpisode.firstMatch(core);
  final match = se ?? cn ?? wa ?? dash ?? ep ?? bracket ?? bareWa;
  if (match != null && match.start > 0) {
    var title = core.substring(0, match.start).trim();
    title = title.replaceAll(RegExp(r'[._]+'), ' ').trim();
    // Trailing season word without episode ("Title 第二季")
    // stays in the title for catalogue search; only the
    // episode marker above is consumed.
    if (title.isNotEmpty) {
      return LocalVideoName(
        title,
        season: _parseNumber(se?.group(1) ?? cn?.group(1) ?? wa?.group(1)),
        episode: _parseNumber(
          se?.group(2) ??
              cn?.group(2) ??
              wa?.group(2) ??
              dash?.group(1) ??
              ep?.group(1) ??
              bracket?.group(1) ??
              bareWa?.group(1),
        ),
        year: year,
      );
    }
  }
  var filmTitle = core.replaceAll(RegExp(r'[._]+'), ' ').trim();
  if (filmTitle.isNotEmpty && yearInTitle.isNotEmpty) {
    filmTitle = '$filmTitle $yearInTitle';
  }
  return LocalVideoName(
    filmTitle.isEmpty ? (stem.isEmpty ? filename : stem) : filmTitle,
    year: year,
  );
}

class LocalPosterEpisode {
  const LocalPosterEpisode(this.entry, this.name);
  final LocalVideoEntry entry;
  final LocalVideoName name;
}

class LocalPosterGroup {
  LocalPosterGroup(this.key, this.title, Iterable<LocalPosterEpisode> episodes)
    : episodes = List.unmodifiable(episodes);
  final String key;
  final String title;
  final List<LocalPosterEpisode> episodes;
}

List<LocalPosterGroup> groupLocalPosters(Iterable<LocalVideoEntry> entries) {
  final groups = <String, List<LocalPosterEpisode>>{};
  for (final entry in entries) {
    final name = parseLocalVideoName(entry.name);
    groups
        .putIfAbsent(localPosterCacheKey(name.title), () => [])
        .add(LocalPosterEpisode(entry, name));
  }
  return [
    for (final group in groups.entries)
      LocalPosterGroup(
        group.key,
        group.value.first.name.title,
        group.value..sort((a, b) {
          final season = (a.name.season ?? 1).compareTo(b.name.season ?? 1);
          if (season != 0) return season;
          final episode = (a.name.episode ?? 0).compareTo(b.name.episode ?? 0);
          if (episode != 0) return episode;
          final name = compareNaturalNames(a.entry.name, b.entry.name);
          return name != 0 ? name : a.entry.path.compareTo(b.entry.path);
        }),
      ),
  ]..sort((a, b) => compareNaturalNames(a.title, b.title));
}

enum LocalPosterSource { bangumi, tmdb, custom }

class LocalPosterMatch {
  const LocalPosterMatch({
    required this.source,
    required this.id,
    required this.title,
    this.aliases = const [],
    this.year,
    this.poster = '',
    this.summary = '',
    this.series = true,
  });
  final LocalPosterSource source;
  final int id;
  final String title;
  final List<String> aliases;
  final int? year;
  final String poster;
  final String summary;
  final bool series;

  Map<String, Object?> toJson() => {
    'source': source.name,
    'id': id,
    'title': title,
    'year': year,
    'poster': poster,
    'summary': summary,
    'series': series,
  };

  static LocalPosterMatch fromJson(Map value) => LocalPosterMatch(
    source: LocalPosterSource.values.byName(value['source'] as String),
    id: value['id'] as int,
    title: value['title'] as String,
    year: value['year'] as int?,
    poster: value['poster'] as String,
    summary: value['summary'] as String,
    series: value['series'] as bool,
  );
}

/// B360 (#48): title similarity 0-1 (normalized edit
/// distance over cache keys). Pure.
double localTitleSimilarity(String a, String b) {
  final x = localPosterCacheKey(a).replaceAll(' ', '');
  final y = localPosterCacheKey(b).replaceAll(' ', '');
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  if (x.contains(y) || y.contains(x)) {
    final shorter = x.length < y.length ? x.length : y.length;
    final longer = x.length > y.length ? x.length : y.length;
    return 0.8 + 0.2 * (shorter / longer);
  }
  final rows = List.generate(
    x.length + 1,
    (i) => List<int>.generate(y.length + 1, (j) => i == 0 ? j : 0),
  );
  for (var i = 1; i <= x.length; i++) {
    rows[i][0] = i;
    for (var j = 1; j <= y.length; j++) {
      final cost = x[i - 1] == y[j - 1] ? 0 : 1;
      rows[i][j] = [
        rows[i - 1][j] + 1,
        rows[i][j - 1] + 1,
        rows[i - 1][j - 1] + cost,
      ].reduce((a, b) => a < b ? a : b);
    }
  }
  final dist = rows[x.length][y.length];
  final longer = x.length > y.length ? x.length : y.length;
  return 1 - dist / longer;
}

/// Prefer a unique exact catalogue match; B360 (#48) adds
/// year disambiguation among exact matches and a fuzzy
/// fallback only when one candidate is clearly best
/// (similarity >= 0.85 and ahead of the runner-up), so a
/// guess never silently picks between near-equal titles.
/// Ambiguous cases return null and the UI offers manual
/// matching.
LocalPosterMatch? chooseLocalPoster(
  String title,
  List<LocalPosterMatch> candidates, {
  required bool episodic,
  int? year,
}) {
  final key = localPosterCacheKey(title);
  bool eligible(LocalPosterMatch m) =>
      !(episodic && m.source == LocalPosterSource.tmdb && !m.series);
  for (final source in LocalPosterSource.values) {
    final exact = candidates
        .where(
          (m) =>
              m.source == source &&
              eligible(m) &&
              [
                m.title,
                ...m.aliases,
              ].any((name) => localPosterCacheKey(name) == key),
        )
        .toList();
    if (exact.length == 1) return exact.single;
    if (exact.length > 1) {
      if (year != null) {
        final byYear = exact.where((m) => m.year == year).toList();
        if (byYear.length == 1) return byYear.single;
      }
      return null;
    }
  }
  final scored = <(LocalPosterMatch, double)>[
    for (final m in candidates)
      if (eligible(m))
        (
          m,
          [m.title, ...m.aliases]
              .map((name) => localTitleSimilarity(title, name))
              .reduce((a, b) => a > b ? a : b),
        ),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  if (scored.isEmpty || scored.first.$2 < 0.85) return null;
  if (scored.length > 1 && scored.first.$2 - scored[1].$2 < 0.08) {
    return null;
  }
  return scored.first.$1;
}

Future<List<LocalPosterMatch>> searchLocalPosters(String query) async {
  final (bangumi, tmdb, custom) = await (
    BangumiApi.bangumiSearch(
      query,
      limit: 12,
    ).timeout(const Duration(seconds: 10), onTimeout: () => null),
    TmdbEnrichService.instance
        .searchWorks(query)
        .timeout(const Duration(seconds: 10), onTimeout: () => const []),
    // B391 (#11): user-filled scrape source, empty when unset.
    CustomPosterSource.search(query)
        .timeout(const Duration(seconds: 10), onTimeout: () => const []),
  ).wait;
  return [
    ...custom,
    for (final work in bangumi?.items ?? [])
      LocalPosterMatch(
        source: LocalPosterSource.bangumi,
        id: work.id,
        title: work.nameCn.isEmpty ? work.name : work.nameCn,
        aliases: [work.name, ...work.alias],
        year: int.tryParse(work.airDate.split('-').first),
        poster: work.images['large'] ?? work.images['common'] ?? '',
        summary: work.summary,
      ),
    for (final work in tmdb)
      LocalPosterMatch(
        source: LocalPosterSource.tmdb,
        id: work.tmdbId,
        title: work.title,
        year: work.year,
        series: work.isSeries,
        poster: work.posterUrl ?? '',
        summary: work.overview,
      ),
  ];
}

class LocalPosterCache {
  LocalPosterCache({
    String Function()? read,
    Future<void> Function(String)? write,
  }) : _write =
           write ??
           ((value) =>
               GStorage.putSetting(SettingsKeys.localPosterCacheJson, value)) {
    try {
      final raw =
          read?.call() ??
          GStorage.getSetting(SettingsKeys.localPosterCacheJson);
      final decoded = jsonDecode(raw ?? '');
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          try {
            _matches[localPosterCacheKey(entry.key as String)] =
                LocalPosterMatch.fromJson(entry.value as Map);
          } catch (_) {
            /* Ignore a damaged record. */
          }
        }
      }
    } catch (_) {
      /* Defaults to an empty cache. */
    }
  }
  final _matches = <String, LocalPosterMatch>{};
  final Future<void> Function(String) _write;
  final _writes = AsyncSerialQueue();

  LocalPosterMatch? get(String title) => _matches[localPosterCacheKey(title)];

  Future<void> set(String title, LocalPosterMatch match) =>
      _mutate((next) => next[localPosterCacheKey(title)] = match);
  Future<void> remove(String title) =>
      _mutate((next) => next.remove(localPosterCacheKey(title)));
  Future<void> clear() => _mutate((next) => next.clear());

  Future<void> _mutate(void Function(Map<String, LocalPosterMatch>) mutate) =>
      _writes.run(() async {
        final next = Map.of(_matches);
        mutate(next);
        await _write(
          jsonEncode(next.map((key, value) => MapEntry(key, value.toJson()))),
        );
        _matches
          ..clear()
          ..addAll(next);
      });
}

/// Queue automatic lookups for lazily built grid cards. A clear or manual
/// override invalidates any older automatic response before it can persist.
class LocalPosterScraper {
  LocalPosterScraper(this.cache, {this.search = searchLocalPosters});
  final LocalPosterCache cache;
  final Future<List<LocalPosterMatch>> Function(String) search;
  final _pending = <String, Future<LocalPosterMatch?>>{};
  final _blocked = <String>{};
  final _automatic = AsyncSerialQueue();
  int _epoch = 0;

  Future<LocalPosterMatch?> lookup(LocalPosterGroup group) =>
      _pending.putIfAbsent(group.key, () {
        final epoch = _epoch;
        bool valid() => epoch == _epoch && !_blocked.contains(group.key);
        return _automatic.run(() async {
          final cached = cache.get(group.key);
          if (cached != null || !valid()) return cached;
          try {
            final candidates = await search(group.title);
            if (!valid()) return cache.get(group.key);
            final match = chooseLocalPoster(
              group.title,
              candidates,
              episodic: group.episodes.any((e) => e.name.episode != null),
              year: () {
                for (final e in group.episodes) {
                  if (e.name.year != null) return e.name.year;
                }
                return null;
              }(),
            );
            if (match != null) await cache.set(group.key, match);
            return match;
          } catch (_) {
            return cache.get(group.key);
          }
        });
      });

  Future<void> setManually(
    LocalPosterGroup group,
    LocalPosterMatch? match,
  ) async {
    _blocked.add(group.key);
    _pending.remove(group.key);
    if (match == null) {
      await cache.remove(group.key);
    } else {
      await cache.set(group.key, match);
    }
  }

  Future<void> clear(Iterable<LocalPosterGroup> groups) async {
    _epoch++;
    _pending.clear();
    _blocked.addAll(groups.map((group) => group.key));
    await cache.clear();
  }
}
