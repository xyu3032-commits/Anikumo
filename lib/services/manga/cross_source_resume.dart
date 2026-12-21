import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/services/manga/manga_library.dart';

/// Cross-source manga resume (B330 #24): the same comic on a new
/// source continues where the old source left off, matched by
/// chapter number first, then chapter title; when neither matches
/// the nearest chapter number is offered and flagged inexact so
/// the UI can say so instead of silently landing elsewhere.
class CrossSourceMatch {
  const CrossSourceMatch({
    required this.chapterIndex,
    required this.exact,
    required this.matchedByTitle,
  });

  /// Index into the new source's chapter list (reading order).
  final int chapterIndex;

  /// True when the chapter number (or title) matched exactly.
  final bool exact;

  final bool matchedByTitle;
}

class CrossSourceResume {
  CrossSourceResume._();

  static final RegExp _numberPattern = RegExp(r'(\d+(?:\.\d+)?)');

  /// Extracts a chapter number from a label like '第 12.5 话',
  /// 'Chapter 12' or a bare '12'. Null when there is none
  /// (oneshots / extras).
  static double? parseChapterNumber(String? label) {
    if (label == null || label.isEmpty) return null;
    final match = _numberPattern.firstMatch(label);
    if (match == null) return null;
    return double.tryParse(match.group(1)!);
  }

  static String _normalizeTitle(String title) {
    return title.toLowerCase().replaceAll(
      RegExp(r'[\s　·・:：\-—_.,，。!！?？\[\]()（）]'),
      '',
    );
  }

  /// Finds where [progress] (recorded on another source) lands in
  /// [chapters] (new source, reading order). Null when the new
  /// source has no chapters or nothing is matchable at all.
  static CrossSourceMatch? matchChapter({
    required MangaProgress progress,
    required List<MangaChapter> chapters,
  }) {
    if (chapters.isEmpty) return null;
    final wanted = parseChapterNumber(progress.chapterLabel);

    if (wanted != null) {
      // 1) Exact chapter number.
      for (var i = 0; i < chapters.length; i++) {
        final number =
            parseChapterNumber(chapters[i].chapter) ??
            parseChapterNumber(chapters[i].title);
        if (number != null && (number - wanted).abs() < 0.001) {
          return CrossSourceMatch(
            chapterIndex: i,
            exact: true,
            matchedByTitle: false,
          );
        }
      }
      // 2) Nearest chapter number (prefer not overshooting the
      // reader past unread content on ties).
      var bestIndex = -1;
      var bestDiff = double.infinity;
      for (var i = 0; i < chapters.length; i++) {
        final number =
            parseChapterNumber(chapters[i].chapter) ??
            parseChapterNumber(chapters[i].title);
        if (number == null) continue;
        final diff = (number - wanted).abs();
        if (diff < bestDiff || (diff == bestDiff && number < wanted)) {
          bestDiff = diff;
          bestIndex = i;
        }
      }
      if (bestIndex >= 0) {
        return CrossSourceMatch(
          chapterIndex: bestIndex,
          exact: false,
          matchedByTitle: false,
        );
      }
    }

    // 3) Chapter-title match (label carries the title after the
    // number on most sources).
    final wantedTitle = _normalizeTitle(progress.chapterLabel);
    if (wantedTitle.isNotEmpty) {
      for (var i = 0; i < chapters.length; i++) {
        final title = _normalizeTitle(chapters[i].title);
        if (title.isNotEmpty &&
            (wantedTitle.contains(title) || title.contains(wantedTitle))) {
          return CrossSourceMatch(
            chapterIndex: i,
            exact: true,
            matchedByTitle: true,
          );
        }
      }
    }
    return null;
  }

  /// The newest progress for the same comic title recorded under a
  /// different storage key (i.e. another source), or null.
  static MangaProgress? foreignProgress({
    required String title,
    required String ownStorageKey,
    required Map<String, MangaProgress> progressMap,
  }) {
    final wanted = _normalizeTitle(title);
    if (wanted.isEmpty) return null;
    MangaProgress? best;
    for (final progress in progressMap.values) {
      if (progress.key == ownStorageKey) continue;
      if (_normalizeTitle(progress.mangaTitle) != wanted) continue;
      if (best == null || progress.updatedAtMs > best.updatedAtMs) {
        best = progress;
      }
    }
    return best;
  }
}
