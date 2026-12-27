import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/utils/path_guard.dart';

/// B356 (#30): whole-manga offline pack — every downloaded
/// chapter of one manga plus its reading progress in a
/// single `.anikumo-manga` zip, so another device can
/// import it and keep reading offline. Import validates
/// the manifest, entry paths, page sizes, image magic and
/// per-page SHA-256 before anything touches disk; a bad
/// pack is rejected whole, never half-imported.
const String mangaPackKind = 'anikumo-manga-pack';
const int mangaPackVersion = 1;
const int mangaPackMaxChapters = 2000;
const int mangaPackMaxPages = 100000;
const int mangaPackMaxPageBytes = 64 * 1024 * 1024;

class MangaPackChapter {
  const MangaPackChapter({required this.entry, required this.pages});

  final MangaDownloadEntry entry;
  final List<Uint8List> pages;
}

class MangaPack {
  const MangaPack({
    required this.source,
    required this.mangaId,
    required this.title,
    required this.coverUrl,
    required this.chapters,
    this.progress,
  });

  final String source;
  final String mangaId;
  final String title;
  final String coverUrl;
  final List<MangaPackChapter> chapters;
  final MangaProgress? progress;

  int get pageCount =>
      chapters.fold(0, (sum, chapter) => sum + chapter.pages.length);
}

String _pagePath(int chapterIndex, int pageIndex) =>
    'chapters/${chapterIndex.toString().padLeft(4, '0')}/'
    '${pageIndex.toString().padLeft(4, '0')}.img';

/// Builds pack bytes. Chapters keep the given order.
Uint8List buildMangaPackBytes({
  required String source,
  required String mangaId,
  required String title,
  required String coverUrl,
  required List<MangaPackChapter> chapters,
  MangaProgress? progress,
  int? exportedAtMs,
}) {
  final archive = Archive();
  final chapterMeta = <Map<String, dynamic>>[];
  for (var c = 0; c < chapters.length; c++) {
    final chapter = chapters[c];
    final pageMeta = <Map<String, dynamic>>[];
    for (var p = 0; p < chapter.pages.length; p++) {
      final bytes = chapter.pages[p];
      final path = _pagePath(c, p);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
      pageMeta.add({
        'path': path,
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      });
    }
    chapterMeta.add({
      'chapterId': chapter.entry.chapterId,
      'chapterLabel': chapter.entry.chapterLabel,
      'downloadedAtMs': chapter.entry.downloadedAtMs,
      'pages': pageMeta,
    });
  }
  final manifest = {
    'app': 'Anikumo',
    'kind': mangaPackKind,
    'version': mangaPackVersion,
    'source': source,
    'mangaId': mangaId,
    'title': title,
    'coverUrl': coverUrl,
    'exportedAtMs': exportedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    'progress': progress?.toJson(),
    'chapters': chapterMeta,
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  archive.addFile(
    ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

bool _looksLikeImage(Uint8List bytes) {
  if (bytes.length < 12) return false;
  final jpg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
  final png = bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E;
  final webp = bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[8] == 0x57;
  final gif = bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46;
  final avif = bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79;
  return jpg || png || webp || gif || avif;
}

/// Parses and fully validates pack bytes. Returns null
/// for anything that is not a well-formed pack: wrong
/// kind/version, missing or extra-traversing paths,
/// oversized entries, non-image pages, checksum mismatch.
MangaPack? parseMangaPackBytes(Uint8List bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final byName = <String, ArchiveFile>{};
    for (final file in archive.files) {
      final name = file.name;
      if (name.contains('..') || name.startsWith('/') || name.contains(r'\')) {
        return null;
      }
      // B367: a duplicated entry name would silently
      // shadow the earlier file in byName.
      if (file.isFile) {
        if (byName.containsKey(name)) return null;
        byName[name] = file;
      }
    }
    final manifestFile = byName['manifest.json'];
    if (manifestFile == null) return null;
    final decoded = jsonDecode(utf8.decode(manifestFile.content));
    if (decoded is! Map) return null;
    if (decoded['kind'] != mangaPackKind) return null;
    if (decoded['version'] != mangaPackVersion) return null;
    final source = decoded['source']?.toString() ?? '';
    final mangaId = decoded['mangaId']?.toString() ?? '';
    // B367: ids become directory segments on import, so
    // anything carrying `..`, a separator or an absolute
    // path is refused whole — never sanitized into a
    // different manga's folder.
    if (!isSafePathSegment(source) || !isSafePathSegment(mangaId)) {
      return null;
    }
    final title = decoded['title']?.toString() ?? '';
    final coverUrl = decoded['coverUrl']?.toString() ?? '';
    final rawChapters = decoded['chapters'];
    if (rawChapters is! List ||
        rawChapters.isEmpty ||
        rawChapters.length > mangaPackMaxChapters) {
      return null;
    }
    final chapters = <MangaPackChapter>[];
    // B367: the same chapter twice (raw, or colliding
    // after segment sanitizing, e.g. `a:b` vs `a_b`)
    // would overwrite itself on import; refuse the pack.
    final seenChapterIds = <String>{};
    final seenChapterDirs = <String>{};
    var totalPages = 0;
    for (final rawChapter in rawChapters) {
      if (rawChapter is! Map) return null;
      final chapterId = rawChapter['chapterId']?.toString() ?? '';
      final rawPages = rawChapter['pages'];
      if (!isSafePathSegment(chapterId) ||
          rawPages is! List ||
          rawPages.isEmpty) {
        return null;
      }
      if (!seenChapterIds.add(chapterId) ||
          !seenChapterDirs.add(sanitizePathSegment(chapterId))) {
        return null;
      }
      totalPages += rawPages.length;
      if (totalPages > mangaPackMaxPages) return null;
      final pages = <Uint8List>[];
      for (final rawPage in rawPages) {
        if (rawPage is! Map) return null;
        final path = rawPage['path']?.toString() ?? '';
        if (!path.startsWith('chapters/')) return null;
        final file = byName[path];
        if (file == null) return null;
        final content = file.content;
        if (content.length > mangaPackMaxPageBytes) return null;
        if ((rawPage['size'] as num?)?.toInt() != content.length) {
          return null;
        }
        if (rawPage['sha256']?.toString() !=
            sha256.convert(content).toString()) {
          return null;
        }
        if (!_looksLikeImage(content)) return null;
        pages.add(content);
      }
      chapters.add(
        MangaPackChapter(
          entry: MangaDownloadEntry(
            source: source,
            mangaId: mangaId,
            mangaTitle: title,
            coverUrl: coverUrl,
            chapterId: chapterId,
            chapterLabel: rawChapter['chapterLabel']?.toString() ?? '',
            pageCount: pages.length,
            downloadedAtMs:
                (rawChapter['downloadedAtMs'] as num?)?.toInt() ?? 0,
          ),
          pages: pages,
        ),
      );
    }
    MangaProgress? progress;
    final rawProgress = decoded['progress'];
    if (rawProgress is Map) {
      final parsed = MangaProgress.fromJson(rawProgress);
      // Progress must belong to this manga; a foreign
      // progress record is dropped, not applied.
      if (parsed != null &&
          parsed.mangaId == mangaId &&
          parsed.mangaSource == source) {
        progress = parsed;
      }
    }
    return MangaPack(
      source: source,
      mangaId: mangaId,
      title: title,
      coverUrl: coverUrl,
      chapters: chapters,
      progress: progress,
    );
  } catch (_) {
    return null;
  }
}

/// A filesystem-safe pack file name.
String mangaPackFileName(String title) {
  final safe = title
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return '${safe.isEmpty ? 'manga' : safe}.anikumo-manga';
}
