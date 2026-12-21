import 'dart:typed_data';
import 'dart:ui' as ui;

/// Batch 315 (#34): 漫画分镜模式 — panel detection.
///
/// Pure XY-cut over a downscaled luminance grid: manga
/// panels are separated by light gutters, so a region is
/// split at the widest near-empty row band (then column
/// band) recursively until pieces are panel-sized or no
/// gutter remains. Dark-background / full-bleed pages
/// have no light gutters — detection then honestly
/// fails and the reader falls back to half / quadrant
/// splits, labelled as such. No ML model is bundled.

/// Normalized panel rectangle (0..1 page coordinates).
class PanelRect {
  const PanelRect(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;

  @override
  bool operator ==(Object other) =>
      other is PanelRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() =>
      'PanelRect($left, $top, $right, $bottom)';
}

class PanelDetection {
  const PanelDetection(this.panels, {required this.detected});

  final List<PanelRect> panels;

  /// True when real gutters were found; false = the
  /// half/quadrant fallback (UI must say so).
  final bool detected;
}

/// Ink test: luminance below this counts as drawn.
const double panelInkThreshold = 0.55;

/// A row/column is gutter when its ink ratio is below
/// this (speech-bubble tails crossing a gutter are ok).
const double panelGutterInkRatio = 0.02;

/// Minimum panel size as a page fraction per axis.
const double panelMinFraction = 0.12;

const int panelMaxCount = 12;

/// Detects panels in [luminance] (rows of 0..1 values,
/// row-major, at least 8x8). Reading order: top to
/// bottom; within a band, left-to-right, or
/// right-to-left when [rtl].
PanelDetection detectPanels(
  List<List<double>> luminance, {
  bool rtl = false,
}) {
  final height = luminance.length;
  final width = height == 0 ? 0 : luminance.first.length;
  if (width < 8 || height < 8) {
    return PanelDetection(fallbackPanels(rtl: rtl), detected: false);
  }
  final ink = [
    for (final row in luminance)
      [for (final v in row) v < panelInkThreshold],
  ];
  // Trim blank page margins first so the outer border
  // is not mistaken for a gutter split.
  final bounds = _inkBounds(ink, 0, 0, width, height);
  if (bounds == null) {
    return PanelDetection(fallbackPanels(rtl: rtl), detected: false);
  }
  final pieces = <({int l, int t, int r, int b})>[];
  _cut(ink, bounds.l, bounds.t, bounds.r, bounds.b, 0, pieces);
  if (pieces.length < 2) {
    return PanelDetection(fallbackPanels(rtl: rtl), detected: false);
  }
  final panels = [
    for (final p in pieces.take(panelMaxCount))
      PanelRect(p.l / width, p.t / height, p.r / width, p.b / height),
  ];
  return PanelDetection(
    sortPanelsReadingOrder(panels, rtl: rtl),
    detected: true,
  );
}

/// Half / quadrant fallback when no gutters are found:
/// top half then bottom half (tall pages), quadrants
/// for near-square pages. [aspect] = width / height.
List<PanelRect> fallbackPanels({bool rtl = false, double aspect = 0.7}) {
  if (aspect > 0.9) {
    final quads = [
      const PanelRect(0, 0, 0.5, 0.5),
      const PanelRect(0.5, 0, 1, 0.5),
      const PanelRect(0, 0.5, 0.5, 1),
      const PanelRect(0.5, 0.5, 1, 1),
    ];
    return sortPanelsReadingOrder(quads, rtl: rtl);
  }
  return const [PanelRect(0, 0, 1, 0.52), PanelRect(0, 0.48, 1, 1)];
}

/// Reading order: group into horizontal bands by
/// vertical overlap, bands top→bottom, inside a band
/// by center X (reversed for RTL manga).
List<PanelRect> sortPanelsReadingOrder(
  List<PanelRect> panels, {
  bool rtl = false,
}) {
  final sorted = [...panels]..sort((a, b) {
      final byTop = a.top.compareTo(b.top);
      if (byTop != 0) return byTop;
      return rtl
          ? b.centerX.compareTo(a.centerX)
          : a.centerX.compareTo(b.centerX);
    });
  // Stable band pass: a panel that starts above the
  // previous panel's vertical center belongs to the
  // same band and orders by X against it.
  for (var i = 1; i < sorted.length; i++) {
    var j = i;
    while (j > 0) {
      final prev = sorted[j - 1];
      final cur = sorted[j];
      final sameBand = cur.top < prev.centerY && prev.top < cur.centerY;
      if (!sameBand) break;
      final before = rtl
          ? cur.centerX > prev.centerX
          : cur.centerX < prev.centerX;
      if (!before) break;
      sorted[j - 1] = cur;
      sorted[j] = prev;
      j--;
    }
  }
  return sorted;
}

({int l, int t, int r, int b})? _inkBounds(
  List<List<bool>> ink,
  int l,
  int t,
  int r,
  int b,
) {
  var minX = r, minY = b, maxX = l - 1, maxY = t - 1;
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      if (!ink[y][x]) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < minX || maxY < minY) return null;
  return (l: minX, t: minY, r: maxX + 1, b: maxY + 1);
}

/// Widest gutter band along one axis inside the region,
/// as (start, end) in grid units, or null. Edge bands
/// (touching the region border) do not count.
({int start, int end})? _widestGutter(
  List<List<bool>> ink,
  int l,
  int t,
  int r,
  int b, {
  required bool horizontal,
}) {
  final from = horizontal ? t : l;
  final to = horizontal ? b : r;
  final cross = horizontal ? (r - l) : (b - t);
  if (cross <= 0) return null;
  bool isGutter(int i) {
    var count = 0;
    if (horizontal) {
      for (var x = l; x < r; x++) {
        if (ink[i][x]) count++;
      }
    } else {
      for (var y = t; y < b; y++) {
        if (ink[y][i]) count++;
      }
    }
    return count / cross < panelGutterInkRatio;
  }

  ({int start, int end})? best;
  var i = from;
  while (i < to) {
    if (!isGutter(i)) {
      i++;
      continue;
    }
    var j = i;
    while (j < to && isGutter(j)) {
      j++;
    }
    // Interior bands only, and both sides must stay
    // panel-sized.
    final minSide = ((to - from) * panelMinFraction).ceil();
    if (i > from &&
        j < to &&
        i - from >= minSide &&
        to - j >= minSide &&
        (best == null || j - i > best.end - best.start)) {
      best = (start: i, end: j);
    }
    i = j;
  }
  return best;
}

void _cut(
  List<List<bool>> ink,
  int l,
  int t,
  int r,
  int b,
  int depth,
  List<({int l, int t, int r, int b})> out,
) {
  if (out.length >= panelMaxCount || depth > 5) {
    out.add((l: l, t: t, r: r, b: b));
    return;
  }
  final h = _widestGutter(ink, l, t, r, b, horizontal: true);
  if (h != null) {
    _cut(ink, l, t, r, h.start, depth + 1, out);
    _cut(ink, l, h.end, r, b, depth + 1, out);
    return;
  }
  final v = _widestGutter(ink, l, t, r, b, horizontal: false);
  if (v != null) {
    _cut(ink, l, t, v.start, b, depth + 1, out);
    _cut(ink, v.end, t, r, b, depth + 1, out);
    return;
  }
  out.add((l: l, t: t, r: r, b: b));
}

/// Downscales [bytes] and returns its luminance grid
/// (max dimension [maxSide]), or null when undecodable.
Future<List<List<double>>?> luminanceGridFromBytes(
  Uint8List bytes, {
  int maxSide = 160,
}) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: maxSide,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = image.width;
    final h = image.height;
    image.dispose();
    codec.dispose();
    if (data == null || w == 0 || h == 0) return null;
    final px = data.buffer.asUint8List();
    return [
      for (var y = 0; y < h; y++)
        [
          for (var x = 0; x < w; x++)
            () {
              final i = (y * w + x) * 4;
              // Transparent pixels read as paper white.
              if (px[i + 3] < 16) return 1.0;
              return (0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2]) /
                  255.0;
            }(),
        ],
    ];
  } catch (_) {
    return null;
  }
}
