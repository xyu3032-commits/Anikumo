import 'dart:convert';

import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/manga/manga_source.dart'
    show normalizeMangaStatus;

// ---- Broad source-shape adaptation (B401) ----

const _listKeys = [
  'data', 'items', 'list', 'results', 'comics', 'manga',
  'rows', 'records', 'content', 'books', 'entries',
];

/// Dig a list out of whatever envelope a source returned:
/// bare list, {data:[...]}, {data:{list:[...]}}, etc.
List<dynamic> extractMangaList(dynamic raw, {int depth = 0}) {
  if (raw is List) return raw;
  if (raw is Map && depth < 3) {
    for (final key in _listKeys) {
      final v = raw[key];
      if (v is List) return v;
      if (v is Map) {
        final inner = extractMangaList(v, depth: depth + 1);
        if (inner.isNotEmpty) return inner;
      }
    }
    // Single-object envelope {id:.., title:..}.
    if (raw.containsKey('title') || raw.containsKey('name')) return [raw];
  }
  return const [];
}

String _pick(Map<dynamic, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    if (v is num) return '$v';
    if (v is Map) {
      final inner = _pick(v, const ['name', 'title', 'url', 'src']);
      if (inner.isNotEmpty) return inner;
    }
  }
  return '';
}

/// Adapt one raw map (any field spelling) into a MangaItem;
/// null when it carries neither id nor title.
MangaItem? adaptMangaItem(dynamic raw, {required String source}) {
  if (raw is! Map) return null;
  final m = raw;
  final attrs = m['attributes'] is Map ? m['attributes'] as Map : const {};
  String pick(List<String> keys) {
    final top = _pick(m, keys);
    return top.isNotEmpty ? top : _pick(attrs, keys);
  }

  final id = pick(const ['id', 'mangaId', 'comicId', 'bookId', 'slug', 'url', 'href']);
  final title = pick(const ['title', 'name', 'bookName', 'comicName', 'label']);
  if (id.isEmpty && title.isEmpty) return null;
  final yearRaw = pick(const ['year', 'publishYear', 'releaseYear']);
  final tagsRaw = m['tags'] ?? attrs['tags'] ?? m['genres'];
  return MangaItem(
    id: id.isEmpty ? title : id,
    title: title.isEmpty ? id : title,
    description: pick(const ['description', 'desc', 'summary', 'intro']),
    coverUrl: adaptImageUrl(
      pick(const ['coverUrl', 'cover', 'thumbnail', 'thumb', 'image', 'img', 'pic', 'poster']),
    ),
    author: pick(const ['author', 'authors', 'artist', 'writer']),
    status: normalizeMangaStatus(
      pick(const ['status', 'state', 'serialStatus']),
    ),
    year: int.tryParse(yearRaw),
    tags: [
      if (tagsRaw is List)
        for (final t in tagsRaw)
          if (t is String && t.trim().isNotEmpty)
            t.trim()
          else if (t is Map)
            _pick(t, const ['name', 'title', 'label']),
    ].where((t) => t.isNotEmpty).toList(),
    source: source,
  );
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
  String valueFor(String key) =>
      (key == 'offset' || key == 'start')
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
