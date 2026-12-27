import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Batch 279 (#10): export one downloaded chapter as a
/// single long image (all pages stitched vertically) or
/// as a PDF with one image per page. The CBZ export
/// (batch 234) stays as it is; these are the two formats
/// that did not exist yet.
///
/// Long-image strategy: every page is scaled to the
/// widest page's width and stacked. The canvas height is
/// capped at [defaultLongImageMaxHeight]; when a chapter
/// would exceed it, the whole strip is scaled down by
/// one uniform factor (width shrinks with it) instead of
/// being cut into pieces, so the export is always one
/// file in reading order. Undecodable pages are skipped;
/// the stitch returns null only when no page decodes.

/// Default cap for the stitched canvas height, in pixels.
const int defaultLongImageMaxHeight = 30000;

/// B374 (#40): default cap for one segment of a segmented
/// long-image export, in pixels. Segments stay near full
/// resolution instead of shrinking the whole chapter.
const int defaultLongImageSegmentHeight = 12000;

/// B375: total-pixel caps. The height caps alone did
/// not bound memory: a 10000px-wide chapter at the
/// 30000px height cap is a 300M-pixel canvas (~1.2GB
/// RGBA) and OOMs the export. Plans now also scale
/// down uniformly to fit these budgets.
const int defaultLongImageMaxPixels = 48000000;
const int defaultLongImageSegmentMaxPixels = 32000000;

/// The geometry of a long-image export: canvas size plus
/// each page's scaled height in stacking order.
class LongImagePlan {
  const LongImagePlan({
    required this.canvasWidth,
    required this.canvasHeight,
    required this.pageHeights,
    this.pageIndexes = const [],
  });

  final int canvasWidth;
  final int canvasHeight;
  final List<int> pageHeights;

  /// B374 (#40): indexes (into the caller's page list) of
  /// the pages this plan covers, in stacking order. Empty
  /// for the legacy whole-chapter plan, which covers all.
  final List<int> pageIndexes;
}

/// Pure layout math behind [buildLongImageBytes].
/// [pageSizes] are (width, height) per page in reading
/// order; empty or degenerate entries are dropped.
LongImagePlan? planLongImage(
  List<({int width, int height})> pageSizes, {
  int maxHeight = defaultLongImageMaxHeight,
  int maxPixels = defaultLongImageMaxPixels,
}) {
  final usable = [
    for (final s in pageSizes)
      if (s.width > 0 && s.height > 0) s,
  ];
  if (usable.isEmpty) return null;
  var width = 0;
  for (final s in usable) {
    if (s.width > width) width = s.width;
  }
  // B376: an extremely flat page scaled down by the
  // height cap below could round to 0 (or below),
  // producing a zero/negative-height resize; clamp
  // every page height to at least 1px.
  var heights = [
    for (final s in usable)
      (s.height * width / s.width).round().clamp(1, 1 << 30),
  ];
  var total = heights.fold<int>(0, (a, b) => a + b);
  if (total > maxHeight && total > 0) {
    final factor = maxHeight / total;
    width = (width * factor).round().clamp(1, 1 << 30);
    heights = [
      for (final h in heights) (h * factor).round().clamp(1, 1 << 30),
    ];
    total = heights.fold<int>(0, (a, b) => a + b);
  }
  if (maxPixels > 0 && width * total > maxPixels && total > 0) {
    final factor = math.sqrt(maxPixels / (width * total));
    width = (width * factor).floor().clamp(1, 1 << 30);
    heights = [for (final h in heights) (h * factor).floor().clamp(1, 1 << 30)];
    total = heights.fold<int>(0, (a, b) => a + b);
  }
  if (width <= 0 || total <= 0) return null;
  return LongImagePlan(
    canvasWidth: width,
    canvasHeight: total,
    pageHeights: heights,
  );
}

/// Stitches [pages] (image bytes in reading order) into
/// one JPEG. Null when no page decodes.
Uint8List? buildLongImageBytes(
  List<Uint8List> pages, {
  int maxHeight = defaultLongImageMaxHeight,
  int maxPixels = defaultLongImageMaxPixels,
}) {
  final decoded = <img.Image>[];
  for (final bytes in pages) {
    // decodeImage throws (not null) on some garbage input.
    try {
      final image = img.decodeImage(bytes);
      if (image != null) decoded.add(image);
    } catch (_) {
      // An undecodable page is skipped, never fatal.
    }
  }
  if (decoded.isEmpty) return null;
  final plan = planLongImage(
    [for (final d in decoded) (width: d.width, height: d.height)],
    maxHeight: maxHeight,
    maxPixels: maxPixels,
  );
  if (plan == null) return null;
  final canvas = img.Image(width: plan.canvasWidth, height: plan.canvasHeight);
  // Pages sit on black where a narrower page leaves a
  // gap after scaling — fill first so JPEG does not
  // invent edge colors.
  img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
  var y = 0;
  for (var i = 0; i < decoded.length; i++) {
    final resized =
        decoded[i].width == plan.canvasWidth &&
            plan.pageHeights[i] == decoded[i].height
        ? decoded[i]
        : img.copyResize(
            decoded[i],
            width: plan.canvasWidth,
            height: plan.pageHeights[i],
          );
    img.compositeImage(canvas, resized, dstY: y);
    y += plan.pageHeights[i];
  }
  return img.encodeJpg(canvas, quality: 90);
}

/// B374 (#40): pure layout math behind
/// [buildLongImageSegments]. Pages are scaled to the
/// widest page's width (as in [planLongImage]) and packed
/// greedily into segments no taller than
/// [maxSegmentHeight], so a long chapter exports as
/// several near-full-resolution strips instead of one
/// shrunken image. A page that alone exceeds the cap is
/// never cut: it forms its own segment, scaled down
/// proportionally to the cap. Empty or degenerate input
/// (including a non-positive cap) yields an empty list.
/// Each plan's [LongImagePlan.pageIndexes] refers to
/// positions in [pageSizes].
List<LongImagePlan> planLongImageSegments(
  List<({int width, int height})> pageSizes, {
  int maxSegmentHeight = defaultLongImageSegmentHeight,
  int maxSegmentPixels = defaultLongImageSegmentMaxPixels,
}) {
  if (maxSegmentHeight <= 0) return const [];
  final usable = <({int index, int width, int height})>[
    for (var i = 0; i < pageSizes.length; i++)
      if (pageSizes[i].width > 0 && pageSizes[i].height > 0)
        (index: i, width: pageSizes[i].width, height: pageSizes[i].height),
  ];
  if (usable.isEmpty) return const [];
  var width = 0;
  for (final s in usable) {
    if (s.width > width) width = s.width;
  }
  // B375: a full-height segment must also fit the
  // pixel budget; shrink the strip width (page heights
  // scale with it) instead of allocating width x
  // maxSegmentHeight pixels regardless of width.
  if (maxSegmentPixels > 0 && width * maxSegmentHeight > maxSegmentPixels) {
    width = (maxSegmentPixels ~/ maxSegmentHeight).clamp(1, 1 << 30);
  }
  final plans = <LongImagePlan>[];
  var indexes = <int>[];
  var heights = <int>[];
  var total = 0;
  void flush() {
    if (indexes.isEmpty) return;
    plans.add(
      LongImagePlan(
        canvasWidth: width,
        canvasHeight: total,
        pageHeights: heights,
        pageIndexes: indexes,
      ),
    );
    indexes = <int>[];
    heights = <int>[];
    total = 0;
  }

  for (final s in usable) {
    final scaled = (s.height * width / s.width).round().clamp(1, 1 << 30);
    if (scaled > maxSegmentHeight) {
      // Oversized single page: own segment, shrunk
      // proportionally to the cap, never cut.
      flush();
      final factor = maxSegmentHeight / scaled;
      plans.add(
        LongImagePlan(
          canvasWidth: (width * factor).round().clamp(1, 1 << 30),
          canvasHeight: maxSegmentHeight,
          pageHeights: [maxSegmentHeight],
          pageIndexes: [s.index],
        ),
      );
      continue;
    }
    if (indexes.isNotEmpty && total + scaled > maxSegmentHeight) {
      flush();
    }
    indexes.add(s.index);
    heights.add(scaled);
    total += scaled;
  }
  flush();
  return plans;
}

/// B374 (#40): stitches [pages] (image bytes in reading
/// order) into one JPEG per segment (see
/// [planLongImageSegments]). Undecodable pages are
/// skipped; an empty list means no page decoded. Only
/// sendable types cross the signature, so this can run
/// via `compute` like [buildLongImageBytes].
List<Uint8List> buildLongImageSegments(
  List<Uint8List> pages, {
  int maxSegmentHeight = defaultLongImageSegmentHeight,
  int maxSegmentPixels = defaultLongImageSegmentMaxPixels,
}) => buildLongImageSegmentsReport(
  pages,
  maxSegmentHeight: maxSegmentHeight,
  maxSegmentPixels: maxSegmentPixels,
).segments;

/// B375: same stitch, but reports how many pages were
/// decoded vs skipped as undecodable, so the UI can
/// state the missing-page count instead of silently
/// exporting a chapter with holes. Record fields are
/// sendable, so this still runs via `compute`.
({List<Uint8List> segments, int decodedPages, int skippedPages})
buildLongImageSegmentsReport(
  List<Uint8List> pages, {
  int maxSegmentHeight = defaultLongImageSegmentHeight,
  int maxSegmentPixels = defaultLongImageSegmentMaxPixels,
}) {
  final decoded = <img.Image>[];
  var skipped = 0;
  for (final bytes in pages) {
    // decodeImage throws (not null) on some garbage input.
    try {
      final image = img.decodeImage(bytes);
      if (image != null) {
        decoded.add(image);
      } else {
        skipped++;
      }
    } catch (_) {
      skipped++;
    }
  }
  if (decoded.isEmpty) {
    return (segments: const [], decodedPages: 0, skippedPages: skipped);
  }
  final plans = planLongImageSegments(
    [for (final d in decoded) (width: d.width, height: d.height)],
    maxSegmentHeight: maxSegmentHeight,
    maxSegmentPixels: maxSegmentPixels,
  );
  final segments = <Uint8List>[];
  for (final plan in plans) {
    final canvas = img.Image(
      width: plan.canvasWidth,
      height: plan.canvasHeight,
    );
    // Same black backing as the whole-chapter stitch.
    img.fill(canvas, color: img.ColorRgb8(0, 0, 0));
    var y = 0;
    for (var i = 0; i < plan.pageIndexes.length; i++) {
      final page = decoded[plan.pageIndexes[i]];
      final resized =
          page.width == plan.canvasWidth && plan.pageHeights[i] == page.height
          ? page
          : img.copyResize(
              page,
              width: plan.canvasWidth,
              height: plan.pageHeights[i],
            );
      img.compositeImage(canvas, resized, dstY: y);
      y += plan.pageHeights[i];
    }
    segments.add(img.encodeJpg(canvas, quality: 90));
  }
  return (
    segments: segments,
    decodedPages: decoded.length,
    skippedPages: skipped,
  );
}

/// Builds a PDF with one chapter page per document page,
/// each page sized exactly to its image. Pages the pdf
/// package cannot parse as images are skipped; an empty
/// (or all-bad) input still yields a valid blank PDF, so
/// callers check the page count before offering the file.
Future<Uint8List> buildChapterPdfBytes(List<Uint8List> pages) async {
  final doc = pw.Document();
  for (final bytes in pages) {
    final pw.MemoryImage image;
    try {
      image = pw.MemoryImage(bytes);
    } catch (_) {
      continue;
    }
    final width = (image.width ?? 0).toDouble();
    final height = (image.height ?? 0).toDouble();
    if (width <= 0 || height <= 0) continue;
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(width, height, marginAll: 0),
        build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
      ),
    );
  }
  return doc.save();
}

/// A filesystem-safe export file name (the CBZ naming
/// rule, with another extension).
String chapterExportFileName(
  String mangaTitle,
  String chapterLabel,
  String extension,
) {
  final safe = ('$mangaTitle $chapterLabel')
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return '${safe.isEmpty ? 'manga' : safe}.$extension';
}
