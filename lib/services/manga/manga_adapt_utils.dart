import 'dart:convert';

import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/manga/manga_source.dart'
    show normalizeMangaStatus;

// ---- Broad source-shape adaptation (B401) ----

const _listKeys = [
  'data',
  'items',
  'list',
  'results',
  'comics',
  'manga',
  'rows',
  'records',
  'content',
  'books',
  'entries',
];

/// Dig a list out of whatever envelope a source returned:
/// bare list, {data:[...]}, {data:{list:[...]}}, etc.
/// B412: a non-empty list under a later key beats an empty
/// one under an earlier key ({data:[], items:[...]} read
/// as empty before); a genuinely empty envelope stays [].
List<dynamic> extractMangaList(dynamic raw, {int depth = 0}) {
  if (raw is List) return raw;
  if (raw is Map && depth < 4) {
    List<dynamic>? empty;
    for (final key in _listKeys) {
      final v = raw[key];
      if (v is List) {
        if (v.isNotEmpty) return v;
        empty ??= v;
      } else if (v is Map) {
        final inner = extractMangaList(v, depth: depth + 1);
        if (inner.isNotEmpty) return inner;
        if (inner.isEmpty && depth < 3) empty ??= inner;
      }
    }
    if (empty != null) return empty;
    // Single-object envelope {id:.., title:..}.
    if (raw.containsKey('title') ||
        raw.containsKey('name') ||
        raw.containsKey('id')) {
      return [raw];
    }
  }
  return const [];
}

String _pick(Map<dynamic, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    if (v is num) return '$v';
    // B419: isFinished/finished booleans.
    if (v is bool) return v ? 'finished' : 'ongoing';
    if (v is List) {
      // Author/tag lists: [{name:..}, 'x'] joins readable.
      final parts = [
        for (final e in v)
          if (e is Map)
            _pick(e, const ['name', 'title', 'label'])
          else if (e != null)
            '$e'.trim(),
      ].where((s) => s.isNotEmpty);
      if (parts.isNotEmpty) return parts.join(', ');
    }
    if (v is Map) {
      // Localized map {en:.., 'zh-hans':..} (MangaDex
      // title/description) or {name|title|url} object.
      final inner = _pick(v, const [
        'en',
        'zh-hans',
        'zh',
        'ja',
        'name',
        'title',
        'label',
        'url',
        'src',
      ]);
      if (inner.isNotEmpty) return inner;
      for (final e in v.values) {
        if (e is String && e.trim().isNotEmpty) return e.trim();
      }
    }
  }
  return '';
}

/// Adapt one raw map (any field spelling) into a MangaItem;
/// null when it carries neither id nor title.
MangaItem? adaptMangaItem(dynamic raw, {required String source}) {
  // B412: bare string/number entry is an id-only comic,
  // matching chapters/pages tolerance.
  if (raw is String || raw is num) {
    final id = '$raw'.trim();
    if (id.isEmpty) return null;
    return MangaItem(
      id: id,
      title: id,
      description: '',
      coverUrl: '',
      author: '',
      status: '',
      year: null,
      tags: const [],
      source: source,
    );
  }
  if (raw is! Map) return null;
  final m = raw;
  final attrs = m['attributes'] is Map ? m['attributes'] as Map : const {};
  String pick(List<String> keys) {
    final top = _pick(m, keys);
    return top.isNotEmpty ? top : _pick(attrs, keys);
  }

  final id = pick(const [
    'id',
    'mangaId',
    'comicId',
    'bookId',
    'slug',
    'url',
    'href',
    'uuid',
    'gid',
    'aid',
    'path_word',
  ]);
  final title = pick(const [
    'title', 'name', 'bookName', 'comicName', 'label',
    'comicTitle', 'bookTitle',
  ]);
  if (id.isEmpty && title.isEmpty) return null;
  final yearRaw = pick(const ['year', 'publishYear', 'releaseYear']);
  final tagsRaw = m['tags'] ?? attrs['tags'] ?? m['genres'] ?? attrs['genres'];
  return MangaItem(
    id: id.isEmpty ? title : id,
    title: title.isEmpty ? id : title,
    description: pick(const ['description', 'desc', 'summary', 'intro']),
    coverUrl: adaptImageUrl(
      pick(const [
        'coverUrl',
        'cover',
        'thumbnail',
        'thumb',
        'image',
        'img',
        'pic',
        'poster',
        'cover_url',
        'thumbnailUrl',
        'imageUrl',
        'picUrl',
      ]),
    ),
    author: pick(const [
      'author', 'authors', 'artist', 'writer', 'subTitle', 'subtitle',
    ]),
    status: normalizeMangaStatus(
      pick(const ['status', 'state', 'serialStatus', 'updateStatus', 'comicStatus', 'mangaStatus', 'serial_status', 'isFinished', 'finished']),
    ),
    year: int.tryParse(yearRaw),
    tags: [
      if (tagsRaw is List)
        for (final t in tagsRaw)
          if (t is String && t.trim().isNotEmpty)
            t.trim()
          else if (t is Map)
            // {name} or MangaDex {attributes:{name:{en}}}.
            _pick(t, const ['name', 'title', 'label']).isNotEmpty
                ? _pick(t, const ['name', 'title', 'label'])
                : (t['attributes'] is Map
                      ? _pick(t['attributes'] as Map, const ['name'])
                      : ''),
      if (tagsRaw is String)
        ...tagsRaw.split(RegExp(r'[,，、]')).map((s) => s.trim()),
      // B419: namespace Map {group: [names]} / {group: name}.
      if (tagsRaw is Map)
        for (final value in tagsRaw.values)
          if (value is List)
            for (final t in value)
              if (t is Map)
                _pick(t, const ['name', 'title', 'label'])
              else
                '$t'.trim()
          else if (value != null)
            '$value'.trim(),
    ].where((t) => t.isNotEmpty).toList(),
    source: source,
  );
}

/// B419: index-keyed object {1: url, 2: url} as an
/// ordered list; null when no numeric keys.
List<dynamic>? mangaIndexKeyedList(dynamic raw) {
  if (raw is! Map) return null;
  final keys = [
    for (final k in raw.keys)
      if (int.tryParse('$k') != null) '$k',
  ]..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
  if (keys.isEmpty) return null;
  return [for (final k in keys) raw[k] ?? raw[int.parse(k)]];
}

List<MangaItem> adaptMangaItems(dynamic raw, {required String source}) => [
  for (final entry in extractMangaList(raw))
    if (adaptMangaItem(entry, source: source) case final item?) item,
];

/// Image URL forms: protocol-relative, escaped slashes,
/// whitespace, HTML-escaped ampersands, relative paths.
String adaptImageUrl(String raw, {String? baseUrl}) {
  var url = raw.trim().replaceAll(r'\/', '/').replaceAll('&amp;', '&');
  if (url.isEmpty || url.startsWith('data:')) return url;
  if (url.startsWith('//')) return 'https:$url';
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  final base = Uri.tryParse(baseUrl ?? '');
  if (base != null && base.host.isNotEmpty) {
    return base.resolve(url).toString();
  }
  return url;
}

/// Pagination parameter adaptation: reuse whichever style
/// the URL already carries (page/p/offset/start), else
/// append ?page=. Offset style multiplies by page size.
String mangaPageUrl(String base, int page, {int pageSize = 24}) {
  final uri = Uri.tryParse(base);
  if (uri == null) return base;
  final params = Map<String, String>.of(uri.queryParameters);
  String valueFor(String key) => (key == 'offset' || key == 'start')
      ? '${(page - 1) * pageSize}'
      : '$page';
  for (final key in const ['page', 'p', 'offset', 'start', 'pageNo', 'pn']) {
    if (params.containsKey(key)) {
      params[key] = valueFor(key);
      return uri.replace(queryParameters: params).toString();
    }
  }
  params['page'] = '$page';
  return uri.replace(queryParameters: params).toString();
}

/// Decode response bytes: strict UTF-8, then malformed-
/// tolerant UTF-8, then Latin-1. (GBK has no decoder in
/// the bundle; GBK pages degrade to tolerant UTF-8 —
/// partial, disclosed in the batch report.)
String decodeMangaBytes(List<int> bytes, {String? charsetHint}) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    final tolerant = utf8.decode(bytes, allowMalformed: true);
    final replacements = '�'.allMatches(tolerant).length;
    if (bytes.isNotEmpty && replacements / bytes.length > 0.05) {
      return latin1.decode(bytes);
    }
    return tolerant;
  }
}
