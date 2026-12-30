import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/frame_step.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/format.dart';

/// B380 (#1): frame stepping + two-frame compare.
/// No true frame index is exposed, so stepping pauses
/// and seeks by 1/fps at a user-chosen fps — labelled
/// as such. Captured frames use the existing native
/// screenshot path; the compare image is composited
/// side by side and saved via the platform picker.
Future<void> showFrameStepSheet(
  BuildContext context, {
  required PlayerController playerController,
}) async {
  await playerController.pause();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _FrameStepSheet(playerController: playerController),
    ),
  );
}

class _FrameStepSheet extends StatefulWidget {
  const _FrameStepSheet({required this.playerController});
  final PlayerController playerController;
  @override
  State<_FrameStepSheet> createState() => _FrameStepSheetState();
}

class _FrameStepSheetState extends State<_FrameStepSheet> {
  late int _fps = _readFps();
  Uint8List? _frameA;
  Uint8List? _frameB;
  Duration? _posA;
  Duration? _posB;
  bool _busy = false;

  PlayerController get _c => widget.playerController;

  static int _readFps() {
    try {
      return normalizeFrameStepFps(
        GStorage.getSetting(SettingsKeys.frameStepFps),
      );
    } catch (_) {
      return 24;
    }
  }

  Future<void> _step(int frames) async {
    final playback = _c.playback;
    final target = frameStepTarget(
      position: playback.playerPosition,
      total: playback.duration,
      fps: _fps,
      frames: frames,
    );
    await _c.seek(target);
    if (mounted) setState(() {});
  }

  Future<void> _capture(bool isA) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _c.playback.screenshotPng();
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        AnikumoDialog.showToast(message: S.t('截取当前帧失败'));
        return;
      }
      setState(() {
        if (isA) {
          _frameA = bytes;
          _posA = _c.playback.playerPosition;
        } else {
          _frameB = bytes;
          _posB = _c.playback.playerPosition;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List?> _composite() async {
    final a = _frameA;
    final b = _frameB;
    if (a == null || b == null) return null;
    Future<ui.Image> decode(Uint8List bytes) async {
      final codec = await ui.instantiateImageCodec(bytes);
      return (await codec.getNextFrame()).image;
    }

    final imageA = await decode(a);
    final imageB = await decode(b);
    final height = imageA.height > imageB.height
        ? imageA.height
        : imageB.height;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(imageA, Offset.zero, Paint());
    canvas.drawImage(imageB, Offset(imageA.width.toDouble(), 0), Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(imageA.width + imageB.width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  Future<void> _saveCompare() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _composite();
      if (bytes == null) {
        AnikumoDialog.showToast(message: S.t('截取当前帧失败'));
        return;
      }
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存对比图'),
        fileName: 'anikumo-frame-compare.png',
        bytes: bytes,
      );
      if (path != null) {
        AnikumoDialog.showToast(message: S.t('对比图已保存'));
      }
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('截取当前帧失败'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _frameSlot(Uint8List? bytes, Duration? pos, String label) {
    return Expanded(
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: bytes == null
                ? ColoredBox(
                    color: ImmersivePalette.background,
                    child: Center(child: Text(S.t('未截取'))),
                  )
                : Image.memory(bytes, fit: BoxFit.contain),
          ),
          const SizedBox(height: 4),
          Text(
            pos == null ? label : '$label · ${durationToString(pos)}',
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pos = _c.playback.playerPosition;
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
                S.t('逐帧步进'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                S.t('播放器不提供真实帧号，按所选帧率逐帧跳转（已暂停）'),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final fps in frameStepFpsOptions)
                    ChoiceChip(
                      label: Text('$fps fps'),
                      selected: _fps == fps,
                      onSelected: (_) async {
                        setState(() => _fps = fps);
                        await GStorage.putSetting(
                          SettingsKeys.frameStepFps,
                          fps,
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: S.t('上一帧'),
                    onPressed: () => _step(-1),
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: S.t('下一帧'),
                    onPressed: () => _step(1),
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  const SizedBox(width: 12),
                  Text(durationToString(pos)),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : () => _capture(true),
                    child: Text(S.t('截取帧 A')),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _capture(false),
                    child: Text(S.t('截取帧 B')),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _frameSlot(_frameA, _posA, 'A'),
                  const SizedBox(width: 10),
                  _frameSlot(_frameB, _posB, 'B'),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: (_frameA != null && _frameB != null && !_busy)
                    ? _saveCompare
                    : null,
                child: Text(S.t('保存对比图')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
