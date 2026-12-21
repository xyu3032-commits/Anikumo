import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/audio_visualizer.dart';

/// B328 (#18): level-driven audio visualization overlay.
/// No FFT exists in the player, so this animates from the
/// volume level and is labelled 电平可视化（非频谱）.
/// Repaints are throttled (~15fps) and the overlay never
/// intercepts touches.
class AudioVisualizerOverlay extends StatefulWidget {
  const AudioVisualizerOverlay({
    super.key,
    required this.volume,
    required this.playing,
    required this.style,
  });

  /// Player volume 0-100 (-1 unknown).
  final double Function() volume;
  final bool Function() playing;
  final AudioVisualizerStyle style;

  @override
  State<AudioVisualizerOverlay> createState() => _AudioVisualizerOverlayState();
}

class _AudioVisualizerOverlayState extends State<AudioVisualizerOverlay> {
  Timer? _timer;
  final _throttle = VisualizerThrottle();
  double _level = 0;
  double _phase = 0;
  int _lastMs = 0;

  @override
  void initState() {
    super.initState();
    _lastMs = DateTime.now().millisecondsSinceEpoch;
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (!_throttle.shouldEmit(now)) return;
      final dt = now - _lastMs;
      _lastMs = now;
      final target = audioLevelFromVolume(
        volume: widget.volume(),
        playing: widget.playing(),
      );
      setState(() {
        _level = smoothAudioLevel(_level, target, dt);
        _phase += dt / 1000.0;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 56),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 72,
                width: double.infinity,
                child: CustomPaint(
                  painter: _VisualizerPainter(
                    level: _level,
                    phase: _phase,
                    style: widget.style,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                S.t('电平可视化（非频谱）'),
                style: TextStyle(
                  // Batch 346: white55 with no shadow was
                  // unreadable over bright frames.
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 11,
                  shadows: const [
                    Shadow(
                      color: Color(0x99000000),
                      blurRadius: 6,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VisualizerPainter extends CustomPainter {
  const _VisualizerPainter({
    required this.level,
    required this.phase,
    required this.style,
    required this.color,
  });

  final double level;
  final double phase;
  final AudioVisualizerStyle style;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeCap = StrokeCap.round;
    if (style == AudioVisualizerStyle.bars) {
      final heights = visualizerBarHeights(level: level, phase: phase);
      final slot = size.width / heights.length;
      paint.strokeWidth = slot * 0.55;
      for (var i = 0; i < heights.length; i++) {
        final x = slot * (i + 0.5);
        final h = heights[i] * size.height;
        canvas.drawLine(
          Offset(x, size.height),
          Offset(x, size.height - h),
          paint,
        );
      }
    } else {
      final points = visualizerWavePoints(level: level, phase: phase);
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      final path = Path();
      for (var i = 0; i < points.length; i++) {
        final x = size.width * i / (points.length - 1);
        final y = size.height / 2 + points[i] * size.height / 2;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_VisualizerPainter old) =>
      old.level != level || old.phase != phase || old.style != style;
}
