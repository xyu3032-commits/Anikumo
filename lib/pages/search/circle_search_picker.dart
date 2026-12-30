import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/search/circle_selection.dart';

/// Batch 334 (#32): draw-a-circle region picker shown
/// over a picked screenshot in the image-search sheet.
///
/// The screenshot is shown letterboxed (BoxFit.contain);
/// finger strokes are converted to normalized image
/// coordinates through [containDisplayRect] so the crop
/// matches what the user circled regardless of margins.
class CircleSearchPicker extends StatefulWidget {
  const CircleSearchPicker({
    super.key,
    required this.bytes,
    required this.onSearchRegion,
    required this.onSearchFull,
    required this.busy,
  });

  final Uint8List bytes;

  /// Search only the circled region.
  final ValueChanged<NormalizedRect> onSearchRegion;

  /// Search the whole screenshot.
  final VoidCallback onSearchFull;

  final bool busy;

  @override
  State<CircleSearchPicker> createState() => _CircleSearchPickerState();
}

class _CircleSearchPickerState extends State<CircleSearchPicker> {
  final List<CirclePoint> _points = [];
  String? _hint;

  void _addPoint(Offset local, Size box, ({int width, int height}) size) {
    final display = containDisplayRect(
      boxWidth: box.width,
      boxHeight: box.height,
      imageWidth: size.width,
      imageHeight: size.height,
    );
    setState(() {
      _points.add(
        boxPointToNormalized(CirclePoint(local.dx, local.dy), display),
      );
      _hint = null;
    });
  }

  void _searchRegion() {
    final rect = circleBoundingRect(_points);
    if (rect == null) {
      setState(() => _hint = S.t('圈选区域太小，请画大一点。'));
      return;
    }
    widget.onSearchRegion(rect);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = imagePixelSize(widget.bytes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(S.t('在图片上画圈选中区域'), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        SizedBox(
          // B378: keep the picker + buttons reachable
          // on short (landscape) screens.
          height: MediaQuery.sizeOf(context).height < 500 ? 150 : 260,
          width: double.infinity,
          child: size == null
              ? Image.memory(widget.bytes, fit: BoxFit.contain)
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final box = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    final display = containDisplayRect(
                      boxWidth: box.width,
                      boxHeight: box.height,
                      imageWidth: size.width,
                      imageHeight: size.height,
                    );
                    return GestureDetector(
                      onPanStart: widget.busy
                          ? null
                          : (d) => _addPoint(d.localPosition, box, size),
                      onPanUpdate: widget.busy
                          ? null
                          : (d) => _addPoint(d.localPosition, box, size),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(widget.bytes, fit: BoxFit.contain),
                          CustomPaint(
                            painter: _CirclePainter(
                              points: _points,
                              display: display,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (_hint != null) ...[
          const SizedBox(height: 6),
          Text(
            _hint!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: widget.busy ? null : _searchRegion,
              child: Text(S.t('画圈区域搜索')),
            ),
            OutlinedButton(
              onPressed: widget.busy ? null : widget.onSearchFull,
              child: Text(S.t('全图搜索')),
            ),
            TextButton(
              onPressed: widget.busy
                  ? null
                  : () => setState(() {
                      _points.clear();
                      _hint = null;
                    }),
              child: Text(S.t('重画')),
            ),
          ],
        ),
      ],
    );
  }
}

class _CirclePainter extends CustomPainter {
  const _CirclePainter({
    required this.points,
    required this.display,
    required this.color,
  });

  final List<CirclePoint> points;
  final NormalizedRect display;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2 || display.isEmpty) return;
    final path = Path();
    Offset toOffset(CirclePoint p) => Offset(
      display.left + p.x * display.width,
      display.top + p.y * display.height,
    );
    path.moveTo(toOffset(points.first).dx, toOffset(points.first).dy);
    for (final p in points.skip(1)) {
      final o = toOffset(p);
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final rect = circleBoundingRect(points);
    if (rect != null) {
      canvas.drawRect(
        Rect.fromLTRB(
          display.left + rect.left * display.width,
          display.top + rect.top * display.height,
          display.left + rect.right * display.width,
          display.top + rect.bottom * display.height,
        ),
        Paint()
          ..color = color.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_CirclePainter old) =>
      old.points.length != points.length || old.display != display;
}
