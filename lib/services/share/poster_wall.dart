import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Batch 312 (#18): collectibles poster-wall long image.
///
/// Layout is pure math (unit-tested); rendering paints
/// with dart:ui directly — header stats block, then a
/// cover grid. Covers are optional bytes: a missing
/// cover paints a warm tile with the title initial, so
/// export never blocks on the network. Very large
/// libraries paginate into multiple images instead of
/// one giant bitmap.
class PosterWallItem {
  const PosterWallItem({
    required this.title,
    this.rating = 0,
    this.coverBytes,
  });

  final String title;
  final double rating;
  final Uint8List? coverBytes;
}

class PosterWallLayout {
  const PosterWallLayout({
    required this.columns,
    required this.rows,
    required this.width,
    required this.height,
    required this.cellWidth,
    required this.cellHeight,
  });

  final int columns;
  final int rows;
  final double width;
  final double height;
  final double cellWidth;
  final double cellHeight;

  static const double padding = 48;
  static const double gap = 24;
  static const double headerHeight = 260;

  /// Items per page cap keeps each bitmap bounded.
  static const int maxPerPage = 60;

  static PosterWallLayout compute(int itemCount, {int columns = 4}) {
    final cols = math.max(1, columns);
    final rows = itemCount <= 0 ? 0 : (itemCount + cols - 1) ~/ cols;
    const width = 1200.0;
    final cellWidth = (width - padding * 2 - gap * (cols - 1)) / cols;
    // 2:3 cover + title/rating strip.
    final cellHeight = cellWidth * 1.5 + 84;
    final height = headerHeight +
        (rows == 0 ? 0 : rows * cellHeight + (rows - 1) * gap) +
        padding;
    return PosterWallLayout(
      columns: cols,
      rows: rows,
      width: width,
      height: height,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
    );
  }

  static List<List<T>> paginate<T>(List<T> items) => [
        for (var i = 0; i < items.length; i += maxPerPage)
          items.sublist(i, math.min(i + maxPerPage, items.length)),
      ];
}

abstract final class PosterWallRenderer {
  static const _bg = Color(0xFF0B0B10);
  static const _ink = Color(0xFFF5EFE6);
  static const _muted = Color(0xFFB8AC9C);
  static const _accent = Color(0xFFDCBFA0);

  /// Renders one page to PNG bytes.
  static Future<Uint8List> renderPage({
    required String heading,
    required String subheading,
    required List<PosterWallItem> items,
  }) async {
    final layout = PosterWallLayout.compute(items.length);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, layout.width, layout.height),
      Paint()..color = _bg,
    );
    _text(canvas, heading, PosterWallLayout.padding, 56,
        size: 64, weight: FontWeight.w800, color: _ink);
    _text(canvas, subheading, PosterWallLayout.padding, 148,
        size: 34, color: _muted);
    canvas.drawRect(
      const Rect.fromLTWH(PosterWallLayout.padding, 216, 120, 6),
      Paint()..color = _accent,
    );

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final col = i % layout.columns;
      final row = i ~/ layout.columns;
      final x = PosterWallLayout.padding +
          col * (layout.cellWidth + PosterWallLayout.gap);
      final y = PosterWallLayout.headerHeight +
          row * (layout.cellHeight + PosterWallLayout.gap);
      final coverHeight = layout.cellWidth * 1.5;
      final coverRect = Rect.fromLTWH(x, y, layout.cellWidth, coverHeight);
      final rrect = RRect.fromRectAndRadius(coverRect, const Radius.circular(18));
      canvas.save();
      canvas.clipRRect(rrect);
      final bytes = item.coverBytes;
      var painted = false;
      if (bytes != null && bytes.isNotEmpty) {
        try {
          final codec = await ui.instantiateImageCodec(bytes);
          final frame = await codec.getNextFrame();
          paintImage(
            canvas: canvas,
            rect: coverRect,
            image: frame.image,
            fit: BoxFit.cover,
          );
          frame.image.dispose();
          painted = true;
        } catch (_) {}
      }
      if (!painted) {
        canvas.drawRect(coverRect, Paint()..color = const Color(0xFF2A2433));
        final initial =
            item.title.isEmpty ? '?' : item.title.characters.first;
        _text(canvas, initial, x + layout.cellWidth / 2 - 30,
            y + coverHeight / 2 - 44,
            size: 88, weight: FontWeight.w800, color: _accent);
      }
      canvas.restore();
      _text(canvas, item.title, x, y + coverHeight + 14,
          size: 30, color: _ink, maxWidth: layout.cellWidth);
      if (item.rating > 0) {
        _text(canvas, '★ ${item.rating.toStringAsFixed(1)}', x,
            y + coverHeight + 52,
            size: 28, color: _accent);
      }
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(
      layout.width.round(),
      layout.height.round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data!.buffer.asUint8List();
  }

  static void _text(
    Canvas canvas,
    String text,
    double x,
    double y, {
    required double size,
    required Color color,
    FontWeight weight = FontWeight.w400,
    double? maxWidth,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: size, color: color, fontWeight: weight),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth ?? 1100);
    painter.paint(canvas, Offset(x, y));
    painter.dispose();
  }
}
