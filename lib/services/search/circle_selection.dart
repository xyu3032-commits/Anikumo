import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Batch 334 (#32): circle-to-search geometry.
///
/// The user draws a freehand loop over a screenshot;
/// the loop's bounding box (clamped, minimum size
/// enforced) becomes the crop region handed to the
/// existing image search. All geometry here is pure
/// so it is unit-testable without widgets.

class CirclePoint {
  const CirclePoint(this.x, this.y);

  final double x;
  final double y;
}

/// Axis-aligned rectangle in normalized image
/// coordinates (0..1 on both axes).
class NormalizedRect {
  const NormalizedRect(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  bool get isEmpty => width <= 0 || height <= 0;

  @override
  bool operator ==(Object other) =>
      other is NormalizedRect &&
      left == other.left &&
      top == other.top &&
      right == other.right &&
      bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'NormalizedRect($left, $top, $right, $bottom)';
}

/// Minimum loop extent (normalized) for a usable
/// selection; smaller scribbles are rejected so the
/// user redraws instead of searching a sliver.
const double kCircleMinExtent = 0.04;

/// Bounding box of [points] (normalized coordinates),
/// clamped to the image. Returns null when there are
/// too few points or the box is below [kCircleMinExtent]
/// on either axis.
NormalizedRect? circleBoundingRect(List<CirclePoint> points) {
  if (points.length < 3) return null;
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  for (final p in points) {
    minX = math.min(minX, p.x);
    minY = math.min(minY, p.y);
    maxX = math.max(maxX, p.x);
    maxY = math.max(maxY, p.y);
  }
  final rect = NormalizedRect(
    minX.clamp(0.0, 1.0),
    minY.clamp(0.0, 1.0),
    maxX.clamp(0.0, 1.0),
    maxY.clamp(0.0, 1.0),
  );
  if (rect.width < kCircleMinExtent || rect.height < kCircleMinExtent) {
    return null;
  }
  return rect;
}

/// The rectangle an image of [imageWidth]x[imageHeight]
/// occupies inside a [boxWidth]x[boxHeight] area under
/// BoxFit.contain (letterboxed, centered). Returned in
/// box coordinates.
NormalizedRect containDisplayRect({
  required double boxWidth,
  required double boxHeight,
  required int imageWidth,
  required int imageHeight,
}) {
  if (boxWidth <= 0 || boxHeight <= 0 || imageWidth <= 0 || imageHeight <= 0) {
    return const NormalizedRect(0, 0, 0, 0);
  }
  final scale = math.min(boxWidth / imageWidth, boxHeight / imageHeight);
  final w = imageWidth * scale;
  final h = imageHeight * scale;
  final left = (boxWidth - w) / 2;
  final top = (boxHeight - h) / 2;
  return NormalizedRect(left, top, left + w, top + h);
}

/// Converts a point in box coordinates to normalized
/// image coordinates given the [display] rect from
/// [containDisplayRect]. Points in the letterbox margin
/// clamp to the nearest image edge.
CirclePoint boxPointToNormalized(CirclePoint point, NormalizedRect display) {
  if (display.isEmpty) return const CirclePoint(0, 0);
  return CirclePoint(
    ((point.x - display.left) / display.width).clamp(0.0, 1.0),
    ((point.y - display.top) / display.height).clamp(0.0, 1.0),
  );
}

/// Pixel crop rectangle for [rect] on an image of
/// [imageWidth]x[imageHeight]: rounded outward, kept
/// inside the image, at least 1x1.
({int x, int y, int width, int height}) pixelCropRect(
  NormalizedRect rect, {
  required int imageWidth,
  required int imageHeight,
}) {
  final x = (rect.left * imageWidth).floor().clamp(0, imageWidth - 1);
  final y = (rect.top * imageHeight).floor().clamp(0, imageHeight - 1);
  final right = (rect.right * imageWidth).ceil().clamp(x + 1, imageWidth);
  final bottom = (rect.bottom * imageHeight).ceil().clamp(y + 1, imageHeight);
  return (x: x, y: y, width: right - x, height: bottom - y);
}

/// Crops [bytes] to the normalized [rect] and re-encodes
/// as JPEG. Returns null when the image cannot be
/// decoded (caller falls back to the full image).
Uint8List? cropImageToRect(Uint8List bytes, NormalizedRect rect) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final crop = pixelCropRect(
      rect,
      imageWidth: decoded.width,
      imageHeight: decoded.height,
    );
    final cropped = img.copyCrop(
      decoded,
      x: crop.x,
      y: crop.y,
      width: crop.width,
      height: crop.height,
    );
    return img.encodeJpg(cropped, quality: 90);
  } catch (_) {
    // Corrupt/truncated data can make the decoder throw
    // (e.g. RangeError) instead of returning null.
    return null;
  }
}

/// Pixel size of an encoded image, or null when it
/// cannot be decoded.
({int width, int height})? imagePixelSize(Uint8List bytes) {
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    return (width: decoded.width, height: decoded.height);
  } catch (_) {
    return null;
  }
}
