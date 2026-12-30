import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/clip_export.dart';
import 'package:anikumo/services/player/scene_moments.dart';

/// B369 (#10): clip export sheet. Picks a back-offset
/// start and a duration, seeks there, and records the
/// playing segment with mpv `stream-record` (direct
/// stream copy to .ts, no transcoder bundled). The
/// sheet says recording takes real time and some
/// sources may refuse; failure leaves no fake file.
Future<void> showClipExportSheet(
  BuildContext context, {
  required PlayerController playerController,
  required String title,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    // B378: player sheets wear the immersive dark theme
    // (colours/theme only; scroll structure unchanged).
    backgroundColor: ImmersivePalette.soft,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: _ClipExportSheet(playerController: playerController, title: title),
    ),
  );
}

class _ClipExportSheet extends StatefulWidget {
  const _ClipExportSheet({required this.playerController, required this.title});

  final PlayerController playerController;
  final String title;

  @override
  State<_ClipExportSheet> createState() => _ClipExportSheetState();
}

class _ClipExportSheetState extends State<_ClipExportSheet> {
  int _backSeconds = 0;
  int _durationSeconds = 10;
  bool _recording = false;
  bool _saving = false;
  int _elapsed = 0;
  File? _result;
  Timer? _timer;

  /// B375 (#6): the in-flight recording, kept so closing
  /// the sheet can stop it instead of leaving mpv
  /// recording into a file nobody owns.
  NativePlayer? _activePlatform;
  File? _activeFile;
  bool _cancelRequested = false;

  @override
  void dispose() {
    _timer?.cancel();
    _cancelRequested = true;
    final platform = _activePlatform;
    final file = _activeFile;
    if (platform != null) {
      unawaited(() async {
        try {
          await platform.setProperty('stream-record', '');
        } catch (_) {}
        // Cancelled mid-record: remove the partial file.
        try {
          if (file != null && await file.exists()) await file.delete();
        } catch (_) {}
      }());
    }
    super.dispose();
  }

  Future<void> _record() async {
    if (_recording || _saving) return;
    final player = widget.playerController.playback.mediaPlayer;
    final platform = player?.platform;
    if (platform is! NativePlayer) {
      AnikumoDialog.showToast(message: S.t('当前平台不支持片段剪辑'));
      return;
    }
    final playback = widget.playerController.playback;
    final plan = ClipPlan.fromSelection(
      now: playback.currentPosition,
      backSeconds: _backSeconds,
      durationSeconds: _durationSeconds,
      totalDuration: playback.duration,
    );
    if (plan.duration <= Duration.zero) {
      AnikumoDialog.showToast(message: S.t('已接近片尾，无法录制片段'));
      return;
    }
    // B375 (#6): claim the recording synchronously,
    // before any await — a double tap used to start two
    // recordings racing over stream-record.
    setState(() {
      _recording = true;
      _cancelRequested = false;
      _elapsed = 0;
      _result = null;
    });
    File? file;
    var ok = false;
    try {
      file = await ClipStore.targetFile(plan, widget.title);
      if (_cancelRequested) return;
      _activePlatform = platform;
      _activeFile = file;
      if (_backSeconds > 0) {
        await widget.playerController.seek(plan.start);
      }
      if (_cancelRequested) return;
      await platform.setProperty('stream-record', file.path);
      await widget.playerController.play();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        // Elapsed counts recorded content, not wall time:
        // pausing freezes it (and the sheet says so).
        final pos = widget.playerController.playback.currentPosition;
        final done = (pos - plan.start).inSeconds;
        setState(() => _elapsed = done.clamp(0, plan.duration.inSeconds));
      });
      // Wait for the playhead to reach the plan end
      // (playback speed and pauses shift wall time), with
      // a generous wall cap so a forgotten pause cannot
      // record forever.
      final deadline = DateTime.now().add(
        plan.duration * 3 + const Duration(seconds: 60),
      );
      while (!_cancelRequested && mounted) {
        final pos = widget.playerController.playback.currentPosition;
        if (pos >= plan.end - const Duration(milliseconds: 250)) break;
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } catch (e) {
      AnikumoLogger().w('ClipExport: record failed', error: e);
    } finally {
      _timer?.cancel();
      _timer = null;
      try {
        await platform.setProperty('stream-record', '');
      } catch (_) {}
      _activePlatform = null;
      _activeFile = null;
      // B375 (#6): the file check lives inside the try —
      // a vanished file is a failed export, not a crash.
      try {
        ok =
            !_cancelRequested &&
            file != null &&
            await file.exists() &&
            await file.length() > 0;
        if (!ok && file != null && await file.exists()) {
          await file.delete();
        }
      } catch (_) {
        ok = false;
      }
    }
    if (!mounted || _cancelRequested) return;
    setState(() {
      _recording = false;
      _result = ok ? file : null;
    });
    AnikumoDialog.showToast(
      message: ok ? S.t('片段已导出') : S.t('片段导出失败，该源可能不支持录制'),
    );
  }

  Future<void> _saveAs() async {
    final file = _result;
    if (file == null || _saving || _recording) return;
    setState(() => _saving = true);
    try {
      // B375 (#6): bytes go to the picker (mobile SAF
      // writes them; a bare path is not writable there),
      // and exactly one toast reports the outcome.
      final bytes = await file.readAsBytes();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('保存片段'),
        fileName: file.uri.pathSegments.last,
        type: FileType.custom,
        allowedExtensions: ['ts'],
        bytes: bytes,
      );
      if (path == null) return; // User cancelled: no toast.
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsBytes(bytes);
      }
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('片段已保存'));
      }
    } catch (e) {
      AnikumoLogger().w('ClipExport: save-as failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('片段保存失败，请重试'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = widget.playerController.playback.currentPosition;
    final plan = ClipPlan.fromSelection(
      now: now,
      backSeconds: _backSeconds,
      durationSeconds: _durationSeconds,
      totalDuration: widget.playerController.playback.duration,
    );
    final clampedToEnd = plan.duration.inSeconds < _durationSeconds;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(S.t('片段剪辑'), style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  S.t(
                    '实时录制所选片段（直切不转码，导出 .ts），录制时长与片段相同；部分源可能不支持。开始后将自动播放，录制中暂停会延长等待，关闭此面板将取消录制。',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
                const SizedBox(height: 12),
                Text(S.t('起点'), style: theme.textTheme.labelLarge),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final back in [0, 5, 10, 30])
                      ChoiceChip(
                        label: Text(
                          back == 0 ? S.t('从现在开始') : S.f('回退 {} 秒', [back]),
                        ),
                        selected: _backSeconds == back,
                        onSelected: _recording
                            ? null
                            : (_) => setState(() => _backSeconds = back),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(S.t('时长'), style: theme.textTheme.labelLarge),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final seconds in ClipPlan.durationChoices)
                      ChoiceChip(
                        label: Text(S.f('{} 秒', [seconds])),
                        selected: _durationSeconds == seconds,
                        onSelected: _recording
                            ? null
                            : (_) => setState(() => _durationSeconds = seconds),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  S.f('将录制 {} - {}', [
                    SceneMomentCodec.formatPosition(plan.start.inSeconds),
                    SceneMomentCodec.formatPosition(plan.end.inSeconds),
                  ]),
                  style: theme.textTheme.bodySmall,
                ),
                if (clampedToEnd)
                  Text(
                    S.t('已按片尾缩短录制时长，不会录到下一集'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                if (_recording && !widget.playerController.playback.playing)
                  Text(
                    S.t('已暂停，恢复播放后继续录制'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _recording ? null : _record,
                      icon: const Icon(Icons.content_cut_rounded, size: 18),
                      label: Text(
                        _recording ? S.f('录制中… {} 秒', [_elapsed]) : S.t('开始录制'),
                      ),
                    ),
                    if (_result != null)
                      FilledButton.tonalIcon(
                        onPressed: _saving ? null : _saveAs,
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: Text(S.t('另存为')),
                      ),
                  ],
                ),
                if (_result != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    _result!.path,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
