import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/manga/manga_source.dart';

/// Batch 102: local manga — books imported from CBZ / ZIP
/// files. An import extracts the archive's image pages into
/// app storage once; from then on the book is an ordinary
/// manga served by [LocalMangaSource]: its pages are local
/// files, so the reader, favorites and progress all work
/// offline through the existing flows.

const _imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif', 'bmp'};

bool isLocalMangaImageName(String name) {
  if (name.endsWith('/')) return false;
  if (name.startsWith('__MACOSX/')) return false;
  final base = name.split('/').last;
  if (base.startsWith('.') || base.isEmpty) return false;
  final dot = base.lastIndexOf('.');
  if (dot < 0) return false;
  return _imageExtensions.contains(base.substring(dot + 1).toLowerCase());
}

/// Natural (human) ordering for page file names: digit runs
/// compare by value, so `page_2` sorts before `page_10`.
int naturalCompare(String a, String b) {
  final x = a.toLowerCase();
  final y = b.toLowerCase();
  var i = 0;
  var j = 0;
  bool digit(int c) => c >= 0x30 && c <= 0x39;
  while (i < x.length && j < y.length) {
    final ca = x.codeUnitAt(i);
    final cb = y.codeUnitAt(j);
    if (digit(ca) && digit(cb)) {
      var i2 = i;
      var j2 = j;
      while (i2 < x.length && digit(x.codeUnitAt(i2))) {
        i2++;
      }
      while (j2 < y.length && digit(y.codeUnitAt(j2))) {
        j2++;
      }
      // B424: hash-named pages can carry >int64 digit runs;
      // int.parse threw and killed the whole import.
      final sa = x.substring(i, i2).replaceFirst(RegExp(r'^0+'), '');
      final sb = y.substring(j, j2).replaceFirst(RegExp(r'^0+'), '');
      if (sa.length != sb.length) return sa.length.compareTo(sb.length);
      final cmp = sa.compareTo(sb);
      if (cmp != 0) return cmp;
      final la = i2 - i;
      final lb = j2 - j;
      if (la != lb) return la.compareTo(lb);
      i = i2;
      j = j2;
    } else {
      if (ca != cb) return ca.compareTo(cb);
      i++;
      j++;
    }
  }
  return (x.length - i).compareTo(y.length - j);
}

/// B423: group archive image paths into chapters by their
/// top-level folder (Mihon/Kotatsu local convention,
/// reimplemented). Root images form one unnamed chapter;
/// a root cover.jpg/png/webp is the cover, not a page.
/// Returns ordered (chapterTitle, paths) groups.
List<(String, List<String>)> groupLocalChapters(List<String> rawPaths) {
  // B425: common CBZ layout wraps everything in one root
  // folder (书名/Ch01/...); strip a shared top folder so
  // chapters/cover are detected at the real level.
  var paths = rawPaths;
  if (paths.isNotEmpty &&
      paths.every((e) => e.contains('/')) &&
      paths.map((e) => e.split('/').first).toSet().length == 1) {
    final prefix = '${paths.first.split('/').first}/';
    paths = [for (final e in paths) e.substring(prefix.length)];
  }
  final groups = <String, List<String>>{};
  for (final path in paths) {
    final parts = path.split('/');
    final base = parts.last.toLowerCase();
    if (parts.length == 1 &&
        (base == 'cover.jpg' ||
            base == 'cover.png' ||
            base == 'cover.webp' ||
            base == 'cover.jpeg')) {
      continue;
    }
    final chapter = parts.length > 1 ? parts.first : '';
    groups.putIfAbsent(chapter, () => []).add(path);
  }
  final keys = groups.keys.toList()..sort(naturalCompare);
  return [for (final key in keys) (key, groups[key]!..sort(naturalCompare))];
}

bool isLocalCoverName(String name) {
  final base = name.split('/').last.toLowerCase();
  return !name.contains('/') &&
      (base == 'cover.jpg' ||
          base == 'cover.png' ||
          base == 'cover.webp' ||
          base == 'cover.jpeg');
}

/// Extraction runs in a worker isolate (compute): ZIP
/// inflate of a few hundred pages is real CPU work and must
/// not stall the UI. Returns JSON {pages, coverFile,
/// chapters:[{title, files}]}; pages 0 = no images.
String _extractArchiveToDir(List<String> args) {
  final sourcePath = args[0];
  final destDir = args[1];
  final archive = ZipDecoder().decodeBytes(File(sourcePath).readAsBytesSync());
  final byName = <String, ArchiveFile>{};
  for (final file in archive.files) {
    // B425: Windows-made archives use backslash separators
    // and ./ prefixes; without normalizing, chapter
    // grouping and cover detection silently miss.
    final name = file.name
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^(\./)+'), '');
    if (file.isFile && isLocalMangaImageName(name)) {
      byName[name] = file;
    }
  }
  for (final file in archive.files) {
    if (file.isFile &&
        file.name.split('/').last.toLowerCase() == 'comicinfo.xml') {
      File('$destDir/comicinfo.xml').writeAsBytesSync(file.content);
      break;
    }
  }
  // Strip a shared root folder from keys (see
  // groupLocalChapters) so cover/chapter detection align.
  if (byName.isNotEmpty &&
      byName.keys.every((e) => e.contains('/')) &&
      byName.keys.map((e) => e.split('/').first).toSet().length == 1) {
    final prefix = '${byName.keys.first.split('/').first}/';
    final stripped = <String, ArchiveFile>{
      for (final e in byName.entries) e.key.substring(prefix.length): e.value,
    };
    byName
      ..clear()
      ..addAll(stripped);
  }
  var coverFile = '';
  for (final name in byName.keys) {
    if (isLocalCoverName(name)) {
      final ext = name.split('.').last.toLowerCase();
      coverFile = 'cover.$ext';
      File('$destDir/$coverFile').writeAsBytesSync(byName[name]!.content);
      break;
    }
  }
  final groups = groupLocalChapters(byName.keys.toList());
  final chapters = <Map<String, dynamic>>[];
  var total = 0;
  for (var ci = 0; ci < groups.length; ci++) {
    final files = <String>[];
    for (var pi = 0; pi < groups[ci].$2.length; pi++) {
      final name = groups[ci].$2[pi];
      final ext = name.split('.').last.toLowerCase();
      final outName =
          'c${(ci + 1).toString().padLeft(3, '0')}_'
          '${(pi + 1).toString().padLeft(4, '0')}.$ext';
      File('$destDir/$outName').writeAsBytesSync(byName[name]!.content);
      files.add(outName);
      total++;
    }
    chapters.add({'title': groups[ci].$1, 'files': files});
  }
  if (coverFile.isEmpty && chapters.isNotEmpty) {
    final first = (chapters.first['files'] as List).firstOrNull;
    if (first is String) coverFile = first;
  }
  return jsonEncode({
    'pages': total,
    'coverFile': coverFile,
    'chapters': chapters.length > 1 ? chapters : const [],
  });
}

/// B422: minimal ComicInfo.xml reader (the metadata file
/// CBZ producers embed; Mihon's local source honours it).
/// Regex-based on purpose — no XML dependency for a few
/// flat text fields. Unknown/missing fields stay empty.
Map<String, String> parseComicInfo(String xml) {
  String field(String name) {
    final match = RegExp(
      '<$name>([\\s\\S]*?)</$name>',
      caseSensitive: false,
    ).firstMatch(xml);
    if (match == null) return '';
    return match
        .group(1)!
        .replaceAll('<![CDATA[', '')
        .replaceAll(']]>', '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .trim();
  }

  return {
    'series': field('Series'),
    'title': field('Title'),
    'writer': field('Writer'),
    'summary': field('Summary'),
    'genre': field('Genre'),
    'tags': field('Tags'),
    'year': field('Year'),
    'manga': field('Manga'),
  };
}

/// One imported book's stored metadata (book.json in its
/// directory under the local library root).
class LocalBook {
  const LocalBook({
    required this.id,
    required this.title,
    required this.dirPath,
    required this.pages,
    required this.coverFile,
    required this.importedAt,
    this.author = '',
    this.summary = '',
    this.tags = const [],
    this.year,
    this.chapters = const [],
  });

  final String id;
  final String title;
  final String dirPath;
  final int pages;

  /// File name of the first page inside [dirPath] (the cover).
  final String coverFile;
  final DateTime importedAt;

  /// B422: ComicInfo.xml metadata when the archive had it.
  final String author;
  final String summary;
  final List<String> tags;
  final int? year;

  /// B423: multi-chapter import (folder per chapter).
  /// Empty for single-chapter books (incl. pre-B423).
  final List<({String title, List<String> files})> chapters;

  String get coverPath => '$dirPath/$coverFile';

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'pages': pages,
    'coverFile': coverFile,
    'importedAt': importedAt.toIso8601String(),
    'author': author,
    'summary': summary,
    'tags': tags,
    'year': year,
    'chapters': [
      for (final c in chapters) {'title': c.title, 'files': c.files},
    ],
  };

  factory LocalBook.fromJson(Map<String, dynamic> json, String dirPath) {
    return LocalBook(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      dirPath: dirPath,
      pages: (json['pages'] as num?)?.toInt() ?? 0,
      coverFile: json['coverFile'] as String? ?? '',
      importedAt:
          DateTime.tryParse(json['importedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      author: json['author'] as String? ?? '',
      summary: json['summary'] as String? ?? '',
      tags: [for (final e in (json['tags'] as List? ?? const [])) e.toString()],
      year: (json['year'] as num?)?.toInt(),
      chapters: [
        for (final e in (json['chapters'] as List? ?? const []))
          if (e is Map)
            (
              title: e['title']?.toString() ?? '',
              files: [
                for (final f in (e['files'] as List? ?? const [])) f.toString(),
              ],
            ),
      ],
    );
  }

  MangaItem toItem() {
    return MangaItem(
      id: id,
      title: title,
      description: summary.isNotEmpty ? summary : '本地导入 · $pages 页',
      coverUrl: Uri.file(coverPath).toString(),
      author: author,
      status: '',
      year: year,
      tags: ['本地', ...tags],
      source: LocalMangaSource.sourceId,
    );
  }
}

/// The on-disk library of imported books: one directory per
/// book under `<documents>/manga_local/`, each holding the
/// extracted pages and a book.json. The book list is cached
/// in memory; [ensureLoaded] fills it once per process.
class LocalMangaLibrary {
  LocalMangaLibrary._();

  static List<LocalBook> _cache = const [];
  static bool _loaded = false;
  static Future<bool>? _loading;

  /// The last loaded book list (empty until [ensureLoaded]
  /// has run). The source registry reads this synchronously.
  static List<LocalBook> get cachedBooks => _cache;

  static Future<Directory> _root() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/manga_local');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Loads the book list from disk once. Returns true when
  /// the visible set changed (first load that found books,
  /// or a reload after import/delete) so callers can bump
  /// the registry revision.
  static Future<bool> ensureLoaded() {
    if (_loaded) return Future.value(false);
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<bool> reload() {
    // B425: serialize with ensureLoaded; concurrent loads
    // could resurrect deleted / drop imported books.
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  static Future<bool> _load() async {
    final before = _cache.length;
    try {
      final root = await _root();
      final books = <LocalBook>[];
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final meta = File('${entity.path}/book.json');
        if (!await meta.exists()) continue;
        try {
          final decoded = jsonDecode(await meta.readAsString());
          if (decoded is Map) {
            final book = LocalBook.fromJson(
              decoded.cast<String, dynamic>(),
              entity.path,
            );
            if (book.id.isNotEmpty && book.pages > 0) books.add(book);
          }
        } catch (_) {
          // A corrupt book.json drops that one book from the
          // shelf, never the whole library.
        }
      }
      books.sort((a, b) => b.importedAt.compareTo(a.importedAt));
      _cache = books;
    } catch (_) {
      _cache = const [];
    }
    _loaded = true;
    return _cache.length != before;
  }

  static LocalBook? byId(String id) {
    for (final book in _cache) {
      if (book.id == id) return book;
    }
    return null;
  }

  static String _bookId(String title, String fileName) {
    var slug = title
        .replaceAll(RegExp(r'[^\w一-龥-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    if (slug.isEmpty) slug = 'book';
    if (slug.length > 32) slug = slug.substring(0, 32);
    var hash = 0x811c9dc5;
    for (final c in '$title|$fileName'.codeUnits) {
      hash ^= c;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return '${slug}_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// Imports one CBZ / ZIP file: extracts its image pages
  /// into a new book directory and registers the book.
  /// Throws a [FormatException] when the archive holds no
  /// image pages.
  static Future<LocalBook> importArchive(String sourcePath) async {
    final root = await _root();
    final fileName = sourcePath.split(Platform.pathSeparator).last;
    var title = fileName
        .replaceAll(RegExp(r'\.(cbz|zip)$', caseSensitive: false), '')
        .trim();
    if (title.isEmpty) title = '未命名漫画';
    var id = _bookId(title, fileName);
    var dir = Directory('${root.path}/$id');
    // B425: only _2 was tried — a third same-title import
    // reused the directory and stale pages from the old
    // book leaked into the new one's page list.
    var suffix = 2;
    while (await dir.exists()) {
      id = '${_bookId(title, fileName)}_${suffix++}';
      dir = Directory('${root.path}/$id');
    }
    await dir.create(recursive: true);
    try {
      final extracted =
          jsonDecode(
                await compute(_extractArchiveToDir, [sourcePath, dir.path]),
              )
              as Map<String, dynamic>;
      final count = (extracted['pages'] as num?)?.toInt() ?? 0;
      if (count == 0) {
        throw const FormatException('压缩包里没有图片页');
      }
      var meta = const <String, String>{};
      final infoFile = File('${dir.path}/comicinfo.xml');
      if (await infoFile.exists()) {
        try {
          meta = parseComicInfo(await infoFile.readAsString());
        } catch (_) {}
      }
      final seriesTitle = (meta['series'] ?? '').isNotEmpty
          ? meta['series']!
          : title;
      final book = LocalBook(
        id: id,
        title: seriesTitle,
        author: meta['writer'] ?? '',
        summary: meta['summary'] ?? '',
        tags: [
          for (final raw in [meta['genre'] ?? '', meta['tags'] ?? ''])
            for (final part in raw.split(RegExp(r'[,;，；]')))
              if (part.trim().isNotEmpty) part.trim(),
        ],
        year: int.tryParse(meta['year'] ?? ''),
        dirPath: dir.path,
        pages: count,
        chapters: [
          for (final e in (extracted['chapters'] as List? ?? const []))
            if (e is Map)
              (
                title: e['title']?.toString() ?? '',
                files: [
                  for (final f in (e['files'] as List? ?? const []))
                    f.toString(),
                ],
              ),
        ],
        coverFile: extracted['coverFile']?.toString() ?? '',
        importedAt: DateTime.now(),
      );
      await File(
        '${dir.path}/book.json',
      ).writeAsString(jsonEncode(book.toJson()));
      await reload();
      return book;
    } catch (_) {
      if (await dir.exists()) await dir.delete(recursive: true);
      rethrow;
    }
  }

  /// Deletes one book's files. Favorites and progress that
  /// reference it stay stored (the same contract as removing
  /// an online source) but can no longer open it.
  static Future<void> deleteBook(String id) async {
    final book = byId(id);
    if (book == null) return;
    // B420: only ever delete inside the local library
    // root — a corrupted/foreign dirPath must not turn
    // book deletion into arbitrary directory deletion.
    final root = await _root();
    final dir = Directory(book.dirPath);
    final rootPath = root.absolute.path;
    final dirPath = dir.absolute.path;
    if (dirPath == rootPath ||
        !dirPath.startsWith('$rootPath${Platform.pathSeparator}')) {
      return;
    }
    if (await dir.exists()) await dir.delete(recursive: true);
    await reload();
  }

  /// The book's page files in reading order.
  static Future<List<File>> pageFiles(LocalBook book) async {
    final dir = Directory(book.dirPath);
    final files = <File>[];
    await for (final entity in dir.list()) {
      final base = entity.path.split(Platform.pathSeparator).last;
      if (entity is File &&
          !isLocalCoverName(base) &&
          isLocalMangaImageName(base)) {
        files.add(entity);
      }
    }
    files.sort((a, b) => naturalCompare(a.path, b.path));
    return files;
  }
}

/// The built-in source serving imported local books. It
/// joins the registry only while at least one book exists.
class LocalMangaSource extends MangaSource {
  LocalMangaSource._();

  static final LocalMangaSource instance = LocalMangaSource._();
  static const String sourceId = 'local';

  @override
  String get id => sourceId;

  @override
  String get name => '本地导入';

  @override
  String get description => 'CBZ / ZIP 导入的本地漫画';

  List<MangaItem> _slice(List<LocalBook> books, int page, int limit) {
    final start = (page - 1) * limit;
    if (start >= books.length) return const [];
    final end = start + limit > books.length ? books.length : start + limit;
    return [for (final book in books.sublist(start, end)) book.toItem()];
  }

  @override
  Future<List<MangaItem>> search(
    String keyword, {
    int limit = 30,
    int page = 1,
  }) async {
    await LocalMangaLibrary.ensureLoaded();
    final needle = keyword.trim().toLowerCase();
    final hits = [
      for (final book in LocalMangaLibrary.cachedBooks)
        if (needle.isEmpty || book.title.toLowerCase().contains(needle)) book,
    ];
    return _slice(hits, page, limit);
  }

  @override
  Future<List<MangaItem>> popular({int limit = 20, int page = 1}) async {
    await LocalMangaLibrary.ensureLoaded();
    return _slice(LocalMangaLibrary.cachedBooks, page, limit);
  }

  @override
  Future<List<MangaItem>> updated({int limit = 20, int page = 1}) =>
      popular(limit: limit, page: page);

  @override
  Future<List<MangaChapter>> chapters(MangaItem manga) async {
    await LocalMangaLibrary.ensureLoaded();
    final book = LocalMangaLibrary.byId(manga.id);
    if (book == null) return const [];
    if (book.chapters.isEmpty) {
      return [
        MangaChapter(
          id: 'all',
          volume: null,
          chapter: null,
          title: '全一册',
          language: '',
          pages: book.pages,
          publishedAt: null,
        ),
      ];
    }
    return [
      for (var i = 0; i < book.chapters.length; i++)
        MangaChapter(
          id: 'ch$i',
          volume: null,
          chapter: '${i + 1}',
          title: book.chapters[i].title,
          language: '',
          pages: book.chapters[i].files.length,
          publishedAt: null,
        ),
    ];
  }

  @override
  Future<List<MangaPage>> pages(MangaItem manga, MangaChapter chapter) async {
    await LocalMangaLibrary.ensureLoaded();
    final book = LocalMangaLibrary.byId(manga.id);
    if (book == null) return const [];
    // B425: strict chapter id; a stale/foreign id must
    // fail visibly, not silently return the whole book.
    final match = RegExp(r'^ch(\d+)$').firstMatch(chapter.id);
    final index = match == null ? null : int.parse(match.group(1)!);
    if (book.chapters.isNotEmpty) {
      if (index == null || index >= book.chapters.length) {
        return const [];
      }
      return [
        for (final name in book.chapters[index].files)
          MangaPage(Uri.file('${book.dirPath}/$name').toString()),
      ];
    }
    final files = await LocalMangaLibrary.pageFiles(book);
    return [
      for (final file in files) MangaPage(Uri.file(file.path).toString()),
    ];
  }
}
