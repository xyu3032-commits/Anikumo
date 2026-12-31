import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/download/rate_limiter.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:anikumo/services/manga/manga_source.dart';
import 'package:anikumo/services/manga/manga_source_headers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/utils/path_guard.dart';

/// One downloaded chapter, stored as page image files under the
/// app documents directory (batch 15, M1). The index is a JSON
/// file next to the page folders, so wiping the folder wipes
/// everything consistently.
class MangaDownloadEntry {
  const MangaDownloadEntry({
    required this.source,
    required this.mangaId,
    required this.mangaTitle,
    required this.coverUrl,
    required this.chapterId,
    required this.chapterLabel,
    required this.pageCount,
    required this.downloadedAtMs,
  });

  final String source;
  final String mangaId;
  final String mangaTitle;
  final String coverUrl;
  final String chapterId;
  final String chapterLabel;
  final int pageCount;
  final int downloadedAtMs;

  String get key => '$source:$mangaId:$chapterId';

  Map<String, dynamic> toJson() => {
    'source': source,
    'mangaId': mangaId,
    'mangaTitle': mangaTitle,
    'coverUrl': coverUrl,
    'chapterId': chapterId,
    'chapterLabel': chapterLabel,
    'pageCount': pageCount,
    'downloadedAtMs': downloadedAtMs,
  };

  static MangaDownloadEntry? fromJson(Map<dynamic, dynamic> json) {
    final chapterId = json['chapterId']?.toString() ?? '';
    final mangaId = json['mangaId']?.toString() ?? '';
    if (chapterId.isEmpty || mangaId.isEmpty) return null;
    return MangaDownloadEntry(
      source: json['source']?.toString() ?? 'mangadex',
      mangaId: mangaId,
      mangaTitle: json['mangaTitle']?.toString() ?? '',
      coverUrl: json['coverUrl']?.toString() ?? '',
      chapterId: chapterId,
      chapterLabel: json['chapterLabel']?.toString() ?? '',
      pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
      downloadedAtMs: (json['downloadedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// B367: parses index JSON text. Returns null when the
/// text is corrupt (not a list, or a non-empty list with
/// no readable entry) so callers can preserve it instead
/// of treating it as "no downloads" and overwriting it.
/// A legitimately empty index parses to `[]`.
List<MangaDownloadEntry>? tryParseMangaIndexJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    final entries = [
      for (final entry in decoded)
        if (entry is Map) ?MangaDownloadEntry.fromJson(entry),
    ];
    if (decoded.isNotEmpty && entries.isEmpty) return null;
    return entries;
  } catch (_) {
    return null;
  }
}

class MangaDownloadStore {
  MangaDownloadStore._();

  static Directory? _rootCache;

  static Future<Directory> root() async {
    if (_rootCache != null) return _rootCache!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/manga_downloads');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _rootCache = dir;
  }

  // B367: sanitizePathSegment also flattens `..`, which
  // the old character filter let straight through.
  static String _safe(String segment) => sanitizePathSegment(segment);

  static Future<Directory> chapterDir(MangaDownloadEntry entry) async {
    final base = await root();
    return Directory(
      '${base.path}/${_safe(entry.source)}/${_safe(entry.mangaId)}/${_safe(entry.chapterId)}',
    );
  }

  static Future<File> _indexFile() async {
    final base = await root();
    return File('${base.path}/index.json');
  }

  /// Batch 252: in-memory copy of the index. Every
  /// chapter open used to re-read and re-decode the
  /// whole index file from disk (plus a path_provider
  /// round trip) just to answer "is this chapter
  /// downloaded" — pure latency on the reader's enter
  /// path. Writes funnel through _saveIndexUnlocked, which
  /// keeps the memo in step; readers get copies, never
  /// the memo itself (batch 104's in-place-mutation
  /// lesson).
  static List<MangaDownloadEntry>? _indexMemo;

  /// B367: index read-modify-write used to race — two
  /// queue workers finishing together each loaded, then
  /// saved, and the second save dropped the first
  /// worker's record. Every index operation now runs
  /// through this Future chain, in arrival order; an
  /// operation that throws does not poison the chain.
  static Future<void> _indexTail = Future<void>.value();

  static Future<T> _serializedIndex<T>(Future<T> Function() op) {
    final run = _indexTail.then((_) => op());
    _indexTail = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Chapter-directory mutations (pack import, delete)
  /// serialize on their own chain so a slow import does
  /// not block index reads; the index update inside
  /// still takes [_serializedIndex] (lock order is
  /// always chapter -> index, never the reverse).
  static Future<void> _chapterTail = Future<void>.value();

  static Future<T> _serializedChapter<T>(Future<T> Function() op) {
    final run = _chapterTail.then((_) => op());
    _chapterTail = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Set when the index file exists but cannot be read
  /// at all: saves then refuse rather than overwrite a
  /// file whose contents are unknown.
  static bool _indexUnreadable = false;

  static Future<List<MangaDownloadEntry>> loadIndex() =>
      _serializedIndex(_loadIndexUnlocked);

  static Future<List<MangaDownloadEntry>> _loadIndexUnlocked() async {
    final memo = _indexMemo;
    if (memo != null) return [...memo];
    // Batch 104: never return a const list (see git
    // history): always hand back a writable copy.
    final file = await _indexFile();
    if (!await file.exists()) {
      _indexMemo = <MangaDownloadEntry>[];
      return <MangaDownloadEntry>[];
    }
    final String raw;
    try {
      raw = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    } on FileSystemException {
      _indexUnreadable = true;
      return <MangaDownloadEntry>[];
    }
    final parsed = tryParseMangaIndexJson(raw);
    if (parsed != null) {
      _indexUnreadable = false;
      _indexMemo = parsed;
      return [...parsed];
    }
    // B367: a corrupt index must not read as "empty" and
    // then be overwritten by the next save, orphaning
    // every downloaded chapter. Preserve the corrupt
    // bytes aside, restore the last-known-good backup
    // when one parses, and only then start empty.
    await _preserveCorruptIndex(file);
    final backup = File('${file.path}.bak');
    if (await backup.exists()) {
      final restored = tryParseMangaIndexJson(
        utf8.decode(await backup.readAsBytes(), allowMalformed: true),
      );
      if (restored != null) {
        await atomicWriteString(
          file,
          jsonEncode([for (final e in restored) e.toJson()]),
        );
        _indexUnreadable = false;
        _indexMemo = restored;
        return [...restored];
      }
    }
    _indexUnreadable = false;
    _indexMemo = <MangaDownloadEntry>[];
    return <MangaDownloadEntry>[];
  }

  static Future<void> _preserveCorruptIndex(File file) async {
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await file.copy('${file.path}.corrupt-$stamp');
    } catch (_) {
      // Best effort: the restore-from-backup path below
      // still keeps the downloads reachable.
    }
  }

  /// Batch 83: backup restore — merges records whose
  /// chapter files still exist on this device. The chapter
  /// images themselves never travel inside a JSON backup,
  /// so records pointing at missing files are skipped
  /// instead of becoming zombie entries. Returns
  /// (restored, skipped).
  static Future<(int, int)> mergeIndexEntries(
    List<MangaDownloadEntry> incoming,
  ) async {
    if (incoming.isEmpty) return (0, 0);
    return _serializedIndex(() => _mergeIndexEntriesUnlocked(incoming));
  }

  static Future<(int, int)> _mergeIndexEntriesUnlocked(
    List<MangaDownloadEntry> incoming,
  ) async {
    final existing = await _loadIndexUnlocked();
    final byKey = {for (final e in existing) e.key: e};
    var restored = 0;
    var skipped = 0;
    for (final entry in incoming) {
      final dir = await chapterDir(entry);
      if (await dir.exists()) {
        byKey[entry.key] = entry;
        restored++;
      } else {
        skipped++;
      }
    }
    if (restored > 0) {
      await _saveIndexUnlocked(byKey.values.toList());
    }
    return (restored, skipped);
  }

  /// B367: atomic write (temp file + rename) so a kill
  /// mid-save cannot truncate the index; the memo only
  /// moves after the write lands, and a last-known-good
  /// `.bak` copy is kept for corrupt-index recovery.
  /// Callers must already hold [_serializedIndex].
  static Future<void> _saveIndexUnlocked(
    List<MangaDownloadEntry> entries,
  ) async {
    if (_indexUnreadable) {
      throw StateError(
        'manga download index is unreadable; refusing to overwrite it',
      );
    }
    final file = await _indexFile();
    final encoded = jsonEncode([for (final e in entries) e.toJson()]);
    await atomicWriteString(file, encoded);
    _indexMemo = [...entries];
    try {
      await atomicWriteString(File('${file.path}.bak'), encoded);
    } catch (_) {
      // The backup is a recovery aid, never a blocker.
    }
  }

  /// Serialized read-modify-write of one entry: replaces
  /// any record with the same key, or removes it when
  /// [entry] is null.
  static Future<void> _upsertIndexEntry(String key, MangaDownloadEntry? entry) {
    return _serializedIndex(() async {
      final current = await _loadIndexUnlocked();
      await _saveIndexUnlocked([
        for (final e in current)
          if (e.key != key) e,
        ?entry,
      ]);
    });
  }

  static Future<bool> isDownloaded(
    String source,
    String mangaId,
    String chapterId,
  ) async {
    final entries = await loadIndex();
    return entries.any((e) => e.key == '$source:$mangaId:$chapterId');
  }

  /// Local page list for a downloaded chapter, in order, as
  /// 'file://' URLs the reader renders from disk.
  static Future<List<MangaPage>?> localPages(
    String source,
    String mangaId,
    String chapterId,
  ) async {
    final entries = await loadIndex();
    final entry = entries
        .where((e) => e.key == '$source:$mangaId:$chapterId')
        .firstOrNull;
    if (entry == null) return null;
    final dir = await chapterDir(entry);
    if (!await dir.exists()) return null;
    final files = await dir
        .list()
        .where((f) => f is File && f.path.endsWith('.img'))
        .cast<File>()
        .toList();
    // Batch 185: order by the page number in the file
    // name, not lexicographically — zero padding made the
    // two agree only up to page 9999.
    int pageNo(File f) {
      final base = f.path.split('/').last;
      return int.tryParse(base.split('.').first) ?? 1 << 30;
    }

    files.sort((a, b) {
      final byNo = pageNo(a).compareTo(pageNo(b));
      return byNo != 0 ? byNo : a.path.compareTo(b.path);
    });
    if (files.isEmpty) return null;
    return [for (final f in files) MangaPage('file://${f.path}')];
  }

  /// Downloads every page of [chapter]; [onProgress] receives
  /// (done, total). Returns the stored entry, or null on failure
  /// (partial files are cleaned up).
  static Future<MangaDownloadEntry?> downloadChapter({
    required MangaItem manga,
    required MangaChapter chapter,
    void Function(int done, int total)? onProgress,
  }) async {
    final pages = await MangaApi.fetchChapterPages(manga, chapter);
    if (pages.isEmpty) return null;
    final entry = MangaDownloadEntry(
      source: manga.source,
      mangaId: manga.id,
      mangaTitle: manga.title,
      coverUrl: manga.coverUrl,
      chapterId: chapter.id,
      chapterLabel: chapter.displayLabel,
      pageCount: pages.length,
      downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final dir = await chapterDir(entry);
    await dir.create(recursive: true);
    final dio = Dio();
    try {
      // Batch 16: three pages in parallel (was strictly
      // sequential), each via a .part file renamed on success,
      // and pages already on disk are skipped — an interrupted
      // download now resumes instead of starting over, and a
      // failed run keeps its partial pages for next time (the
      // index entry is only written on full success, so partial
      // chapters never surface as downloaded).
      var done = 0;
      // Batch 185: a stored page only counts as downloaded
      // when its head bytes are really an image. Downloads
      // used to skip any non-empty file and save any 200
      // response verbatim — an HTML error page served for
      // one page became a permanent broken page that
      // resume would never refetch.
      Future<bool> storedPageIsImage(File file) async {
        try {
          if (!await file.exists() || await file.length() < 12) {
            return false;
          }
          final head = await file
              .openRead(0, 16)
              .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
          return looksLikeImageBytes(head);
        } catch (_) {
          return false;
        }
      }

      Future<void> fetchPage(int i) async {
        final name = i.toString().padLeft(4, '0');
        final target = File('${dir.path}/$name.img');
        if (await storedPageIsImage(target)) {
          done++;
          onProgress?.call(done, pages.length);
          return;
        }
        if (await target.exists()) {
          // Present but not a valid image (an error page
          // from an earlier run): drop it and refetch.
          await target.delete();
        }
        final page = pages[i];
        final spec = mangaPageLoadSpec(
          manga: manga,
          chapter: chapter,
          page: page,
        );
        if (spec != null) {
          // Batch 104: pages that need processing
          // (an `onResponse` transform, a `modifyImage`
          // descramble, an `onLoadFailed` fallback) must be
          // stored as their DISPLAYABLE bytes. Downloading
          // the raw wire bytes saved the scrambled form —
          // the "download" succeeded but the chapter read as
          // garbage offline.
          final bytes = await loadProcessedImageBytes(
            cacheManager: null,
            spec: spec,
            priority: MangaImagePriority.download,
          );
          await target.writeAsBytes(bytes, flush: true);
        } else {
          final part = File('${dir.path}/$name.img.part');
          // Batch 282 (#26): fetched as a stream (was
          // dio.download) so the shared rate limiter
          // can pace the transfer.
          final response = await dio.get<ResponseBody>(
            MangaSourceHeaders.normalizeUrl(page.url),
            options: Options(
              // B398-C: custom/cookie/default headers, same
              // as the reader (was declared-only -> 403).
              headers: MangaSourceHeaders.merge(
                sourceId: manga.source,
                url: page.url,
                declared: page.headers,
              ),
              responseType: ResponseType.stream,
              // B348: bare Dio had no timeouts — one stalled
              // page hung the chapter (and its queue slot)
              // forever on a weak network.
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 60),
            ),
          );
          final sink = part.openWrite();
          try {
            await for (final chunk in DownloadRateLimiter.throttle(
              response.data!.stream,
            )) {
              sink.add(chunk);
            }
          } finally {
            await sink.close();
          }
          await part.rename(target.path);
          if (!await storedPageIsImage(target)) {
            await target.delete();
            throw const FormatException('downloaded page was not an image');
          }
        }
        done++;
        onProgress?.call(done, pages.length);
      }

      // B410: worker pool instead of barrier batches of
      // 3 — one slow page used to idle the other slots
      // until its whole batch finished. 4 workers keep
      // the pipe full without hammering the source.
      var nextPage = 0;
      Future<void> worker() async {
        while (nextPage < pages.length) {
          await fetchPage(nextPage++);
        }
      }

      await Future.wait([
        for (var i = 0; i < 4 && i < pages.length; i++) worker(),
      ]);
    } catch (_) {
      return null;
    }
    // Batch 104: build the next index instead of mutating
    // the loaded one in place (see loadIndex).
    await _upsertIndexEntry(entry.key, entry);
    return entry;
  }

  /// B356 (#30): writes already-validated page bytes as a
  /// downloaded chapter (offline-pack import). Replaces any
  /// existing copy of the chapter; the index entry is
  /// written only after every page is on disk.
  ///
  /// B367: pages land in a temp directory inside the
  /// downloads root first; the old chapter is swapped out
  /// only once every page (and then the index) succeeded,
  /// so a failed import never leaves a half chapter or
  /// destroys the previous copy. The target directory is
  /// verified inside the root before anything is deleted.
  static Future<void> importChapterPages(
    MangaDownloadEntry entry,
    List<List<int>> pages,
  ) {
    return _serializedChapter(() async {
      final base = await root();
      final dir = await chapterDir(entry);
      if (!await isPathWithinRootResolved(base.path, dir.path)) {
        throw ArgumentError.value(
          dir.path,
          'entry',
          'chapter directory escapes the downloads root',
        );
      }
      final stamp = '$pid-${DateTime.now().microsecondsSinceEpoch}';
      final staging = Directory('${base.path}/.import-tmp-$stamp');
      final trash = Directory('${base.path}/.import-old-$stamp');
      var swapped = false;
      try {
        await staging.create(recursive: true);
        for (var i = 0; i < pages.length; i++) {
          final name = i.toString().padLeft(4, '0');
          await File(
            '${staging.path}/$name.img',
          ).writeAsBytes(pages[i], flush: true);
        }
        await dir.parent.create(recursive: true);
        if (await dir.exists()) await dir.rename(trash.path);
        try {
          await staging.rename(dir.path);
          swapped = true;
        } catch (_) {
          // Put the previous chapter back before failing.
          if (await trash.exists() && !await dir.exists()) {
            await trash.rename(dir.path);
          }
          rethrow;
        }
        try {
          await _upsertIndexEntry(entry.key, entry);
        } catch (_) {
          // Index refused: roll the files back too, so
          // disk and index never disagree about which
          // copy of the chapter is current.
          await dir.delete(recursive: true);
          if (await trash.exists()) await trash.rename(dir.path);
          swapped = false;
          rethrow;
        }
      } finally {
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
        if (swapped && await trash.exists()) {
          await trash.delete(recursive: true);
        }
      }
    });
  }

  static Future<void> deleteEntry(MangaDownloadEntry entry) {
    return _serializedChapter(() async {
      final base = await root();
      final dir = await chapterDir(entry);
      // B367: never recursively delete outside the
      // downloads root; the record is still cleared.
      if (await isPathWithinRootResolved(base.path, dir.path) &&
          await dir.exists()) {
        await dir.delete(recursive: true);
      }
      await _upsertIndexEntry(entry.key, null);
    });
  }

  /// Batch 279: on-disk size of one downloaded chapter
  /// (0 when its folder is gone). The read-chapter
  /// cleanup quotes the space it can free before asking.
  static Future<int> entrySizeBytes(MangaDownloadEntry entry) async {
    final dir = await chapterDir(entry);
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  /// Total size of the downloads folder in bytes.
  static Future<int> totalSizeBytes() async {
    final base = await root();
    var total = 0;
    await for (final entity in base.list(recursive: true)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  static Future<void> clearAll() {
    return _serializedChapter(
      () => _serializedIndex(() async {
        final base = await root();
        await base.delete(recursive: true);
        _rootCache = null;
        // B367: the memo used to survive clearAll, so the
        // "cleared" downloads kept listing (and the next
        // save resurrected their records).
        _indexMemo = <MangaDownloadEntry>[];
        _indexUnreadable = false;
        await root();
      }),
    );
  }
}
