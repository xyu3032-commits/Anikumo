import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/frame_step.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/format.dart';

/// B380 (#2): segment loop picked on an activity strip.
/// The player exposes no audio waveform/FFT, so the
/// strip is danmaku-density activity (labelled as an
/// approximation, never a real waveform); with no
/// danmaku it is a plain timeline. Drag to select,
/// then the existing A-B loop runs the segment.
Future<void> showWaveformLoopSheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _WaveformLoopSheet(playerController: playerController),
    ),
  );
}

class _WaveformLoopSheet extends StatefulWidget {
  const _WaveformLoopSheet({required this.playerController});
  final PlayerController playerController;
  @override
  State<_WaveformLoopSheet> createState() => _WaveformLoopSheetState();
}

class _WaveformLoopSheetState extends State<_WaveformLoopSheet> {
  double? _dragA;
  double? _dragB;

  PlayerController get _c => widget.playerController;

  List<double> get _buckets {
    final counts = <int, int>{
      for (final e in _c.danmaku.danDanmakus.entries) e.key: e.value.length,
    };
    return activityBuckets(
      counts,
      totalSeconds: _c.playback.duration.inSeconds,
    );
  }

  ({Duration start, Duration end})? get _selection {
    final a = _dragA;
    final b = _dragB;
    if (a == null || b == null) return null;
    return stripSelection(
      fractionA: a,
      fractionB: b,
      total: _c.playback.duration,
    );
  }

  Future<void> _apply() async {
    final selection = _selection;
    if (selection == null) return;
    final playback = _c.playback;
    playback.abLoopA = selection.start;
    playback.abLoopB = selection.end;
    playback.abLoopRepeatsDone = 0;
    await _c.seek(selection.start);
    await _c.play();
    if (!mounted) return;
    AnikumoDialog.showToast(
      message: S.f('已开始选段循环 {} - {}', [
        durationToString(selection.start),
        durationToString(selection.end),
      ]),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final buckets = _buckets;
    final selection = _selection;
    final total = _c.playback.duration;
    // B387 (#17): cap height and scroll, so landscape /
    // keyboard insets cannot overflow the sheet.
    final media = MediaQuery.of(context);
    final maxHeight = (media.size.height - media.viewInsets.bottom) * 0.9;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + media.viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.t('波形选段循环'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                buckets.isEmpty
                    ? S.t('无弹幕数据，下方为纯时间轴，拖动选择片段')
                    : S.t('播放器不提供音频波形，下方为弹幕密度近似活动条，拖动选择片段'),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  double fractionAt(double dx) =>
                      width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (d) => setState(() {
                      _dragA = fractionAt(d.localPosition.dx);
                      _dragB = _dragA;
                    }),
                    onHorizontalDragUpdate: (d) =>
                        setState(() => _dragB = fractionAt(d.localPosition.dx)),
                    onTapDown: (d) => setState(() {
                      _dragA = fractionAt(d.localPosition.dx);
                      _dragB = _dragA;
                    }),
                    child: CustomPaint(
                      size: Size(width, 72),
                      painter: _StripPainter(
                        buckets: buckets,
                        selectionA: _dragA,
                        selectionB: _dragB,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    selection == null
                        ? S.t('拖动选择至少 1 秒的片段')
                        : '${durationToString(selection.start)} - '
                              '${durationToString(selection.end)} / '
                              '${durationToString(total)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      _c.playback.clearAbLoop();
                      setState(() {
                        _dragA = null;
                        _dragB = null;
                      });
                    },
                    child: Text(S.t('清除 AB 点')),
                  ),
                  FilledButton(
                    onPressed: selection == null ? null : _apply,
                    child: Text(S.t('开始循环')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StripPainter extends CustomPainter {
  const _StripPainter({
    required this.buckets,
    required this.selectionA,
    required this.selectionB,
    required this.color,
  });

  final List<double> buckets;
  final double? selectionA;
  final double? selectionB;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    if (buckets.isEmpty) {
      canvas.drawLine(
        Offset(0, midY),
        Offset(size.width, midY),
        Paint()
          ..color = color.withValues(alpha: 0.4)
          ..strokeWidth = 2,
      );
    } else {
      final slot = size.width / buckets.length;
      final paint = Paint()..color = color.withValues(alpha: 0.75);
      for (var i = 0; i < buckets.length; i++) {
        final h = math.max(2.0, buckets[i] * (size.height - 8));
        canvas.drawRect(
          Rect.fromLTWH(
            slot * i + 0.5,
            midY - h / 2,
            math.max(1.0, slot - 1),
            h,
          ),
          paint,
        );
      }
    }
    final a = selectionA;
    final b = selectionB;
    if (a != null && b != null) {
      final left = math.min(a, b) * size.width;
      final right = math.max(a, b) * size.width;
      canvas.drawRect(
        Rect.fromLTRB(left, 0, right, size.height),
        Paint()..color = const Color(0xFFDCBFA0).withValues(alpha: 0.28),
      );
      final edge = Paint()
        ..color = const Color(0xFFDCBFA0)
        ..strokeWidth = 2;
      canvas.drawLine(Offset(left, 0), Offset(left, size.height), edge);
      canvas.drawLine(Offset(right, 0), Offset(right, size.height), edge);
    }
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.buckets != buckets ||
      old.selectionA != selectionA ||
      old.selectionB != selectionB ||
      old.color != color;
}
