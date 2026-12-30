import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/sentence_loop.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';
import 'package:anikumo/utils/format.dart';

/// Batch 309 (#3): AB 精听 — tap a subtitle sentence to
/// loop it (long-press a second sentence to extend the
/// range), step sentence by sentence, set repeat count
/// and inter-repeat gap, or shadow: play one sentence,
/// pause for the gap, advance. Cues come from the
/// mounted external/online subtitle file, or a file
/// picked here; embedded-only tracks have no cue list
/// to read, and the sheet says so instead of faking one.
Future<void> showSentenceLoopSheet(
  BuildContext context, {
  required PlayerController playerController,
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
      child: _SentenceLoopSheet(playerController: playerController),
    ),
  );
}

class _SentenceLoopSheet extends StatefulWidget {
  const _SentenceLoopSheet({required this.playerController});

  final PlayerController playerController;

  @override
  State<_SentenceLoopSheet> createState() => _SentenceLoopSheetState();
}

class _SentenceLoopSheetState extends State<_SentenceLoopSheet> {
  List<SubtitleCue> _cues = const [];
  bool _loading = true;
  int _startIndex = -1;
  int _endIndex = -1;
  bool _looping = false;
  int _repeatsDone = 0;
  bool _handlingBoundary = false;
  StreamSubscription<Duration>? _positionSub;
  final ScrollController _scroll = ScrollController();

  late int _repeatTarget = _readInt(SettingsKeys.sentenceLoopRepeat, 3);
  late int _gapMs = _readInt(SettingsKeys.sentenceLoopGapMs, 800);
  late bool _shadow = _readBool(SettingsKeys.sentenceLoopShadow, false);

  PlayerController get _controller => widget.playerController;

  static int _readInt(SettingKey<int> key, int fallback) {
    try {
      return GStorage.getSetting(key);
    } catch (_) {
      return fallback;
    }
  }

  static bool _readBool(SettingKey<bool> key, bool fallback) {
    try {
      return GStorage.getSetting(key);
    } catch (_) {
      return fallback;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadInitial();
    final player = _controller.playback.mediaPlayer;
    _positionSub = player?.stream.position.listen(_onPosition);
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final path = _controller.subtitleFilePath;
    if (path != null && path.isNotEmpty) {
      await _loadCuesFrom(path);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCuesFrom(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final cues = parseSubtitleDocument(
        p.extension(path).replaceAll('.', ''),
        decodeSubtitleBytes(bytes),
      );
      if (!mounted) return;
      setState(() {
        _cues = cues;
        final index = cueIndexAt(cues, _controller.playback.currentPosition);
        _startIndex = index;
        _endIndex = index;
      });
      _scrollToCurrent();
    } catch (e) {
      AnikumoLogger().w('SentenceLoop: cue load failed', error: e);
    }
  }

  Future<void> _pickSubtitleFile() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
      withData: true,
    );
    final file = picked?.files.singleOrNull;
    final bytes = file?.bytes;
    if (file == null || bytes == null) return;
    final dir = await getTemporaryDirectory();
    final target = File(
      p.join(
        dir.path,
        'anikumo_loop_${DateTime.now().millisecondsSinceEpoch}_${file.name}',
      ),
    );
    await target.writeAsBytes(bytes);
    _controller.subtitleFilePath = target.path;
    await _loadCuesFrom(target.path);
  }

  ({Duration a, Duration b})? get _range =>
      sentenceLoopRange(_cues, _startIndex, _endIndex);

  void _selectCue(int index, {required bool extend}) {
    setState(() {
      if (extend && _startIndex >= 0) {
        _endIndex = index;
      } else {
        _startIndex = index;
        _endIndex = index;
      }
      _repeatsDone = 0;
    });
    final range = _range;
    if (range != null) {
      _controller.seek(range.a);
      _controller.play();
      setState(() => _looping = true);
    }
  }

  void _step(int delta) {
    if (_cues.isEmpty) return;
    final current = _startIndex < 0
        ? cueIndexAt(_cues, _controller.playback.currentPosition)
        : _startIndex;
    _selectCue(stepCueIndex(current, delta, _cues.length), extend: false);
  }

  Future<void> _onPosition(Duration position) async {
    if (!_looping || _handlingBoundary) return;
    final range = _range;
    if (range == null) return;
    final action = sentenceLoopDecision(
      position: position,
      a: range.a,
      b: range.b,
      repeatsDone: _repeatsDone,
      repeatTarget: _repeatTarget,
      shadowMode: _shadow,
    );
    if (action == SentenceLoopAction.none) return;
    _handlingBoundary = true;
    try {
      switch (action) {
        case SentenceLoopAction.repeat:
          _repeatsDone++;
          await _controller.pause();
          if (_gapMs > 0) {
            await Future<void>.delayed(Duration(milliseconds: _gapMs));
          }
          if (!mounted || !_looping) return;
          await _controller.seek(range.a);
          await _controller.play();
        case SentenceLoopAction.finish:
          if (mounted) {
            setState(() {
              _looping = false;
              _repeatsDone = 0;
            });
            AnikumoDialog.showToast(message: S.t('本句循环结束'));
          }
        case SentenceLoopAction.shadowAdvance:
          await _controller.pause();
          if (_gapMs > 0) {
            await Future<void>.delayed(Duration(milliseconds: _gapMs));
          }
          if (!mounted || !_looping) return;
          final next = stepCueIndex(_endIndex, 1, _cues.length);
          if (next == _endIndex) {
            setState(() => _looping = false);
            return;
          }
          _selectCue(next, extend: false);
          _scrollToCurrent();
        case SentenceLoopAction.none:
          break;
      }
    } finally {
      _handlingBoundary = false;
    }
  }

  void _scrollToCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || _startIndex < 0) return;
      final target = (_startIndex * 56.0 - 120).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      _scroll.jumpTo(target.toDouble());
    });
  }

  Future<void> _saveSettings() async {
    try {
      await GStorage.putSetting(SettingsKeys.sentenceLoopRepeat, _repeatTarget);
      await GStorage.putSetting(SettingsKeys.sentenceLoopGapMs, _gapMs);
      await GStorage.putSetting(SettingsKeys.sentenceLoopShadow, _shadow);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(S.t('AB 精听'), style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                S.t('点一句循环复读，长按另一句扩展范围；跟读模式播一句停一句自动下一句'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
              const SizedBox(height: 8),
              _controls(context),
              const Divider(),
              Expanded(child: _cueList(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controls(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton.filledTonal(
          tooltip: S.t('上一句'),
          onPressed: _cues.isEmpty ? null : () => _step(-1),
          icon: const Icon(AnikumoIcons.skip_previous_rounded),
        ),
        IconButton.filledTonal(
          tooltip: _looping ? S.t('停止循环') : S.t('开始循环'),
          onPressed: _cues.isEmpty
              ? null
              : () {
                  setState(() {
                    _looping = !_looping;
                    _repeatsDone = 0;
                  });
                  if (_looping && _range != null) {
                    _controller.seek(_range!.a);
                    _controller.play();
                  }
                },
          icon: Icon(
            _looping ? AnikumoIcons.stop_rounded : Icons.repeat_rounded,
          ),
        ),
        IconButton.filledTonal(
          tooltip: S.t('下一句'),
          onPressed: _cues.isEmpty ? null : () => _step(1),
          icon: const Icon(AnikumoIcons.skip_next_rounded),
        ),
        DropdownButton<int>(
          value: _repeatTarget,
          items: [
            for (final count in [1, 2, 3, 5, 10, 0])
              DropdownMenuItem(
                value: count,
                child: Text(count == 0 ? S.t('无限循环') : S.f('循环 {} 次', [count])),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => _repeatTarget = value);
            _saveSettings();
          },
        ),
        DropdownButton<int>(
          value: _gapMs,
          items: [
            for (final gap in [0, 500, 800, 1500, 3000])
              DropdownMenuItem(
                value: gap,
                child: Text(S.f('停顿 {} 秒', [(gap / 1000).toString()])),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() => _gapMs = value);
            _saveSettings();
          },
        ),
        FilterChip(
          label: Text(S.t('跟读模式')),
          selected: _shadow,
          onSelected: (value) {
            setState(() => _shadow = value);
            _saveSettings();
          },
        ),
      ],
    );
  }

  Widget _cueList(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_cues.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.t('还没有可精听的字幕句。先在字幕面板加载外挂或在线字幕，或在这里选择字幕文件。'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _pickSubtitleFile,
              child: Text(S.t('选择字幕文件…')),
            ),
          ],
        ),
      );
    }
    final lo = _startIndex < _endIndex ? _startIndex : _endIndex;
    final hi = _startIndex < _endIndex ? _endIndex : _startIndex;
    return ListView.builder(
      controller: _scroll,
      itemCount: _cues.length,
      // Batch 346: two cue lines at 1.3x font scale
      // need more than the fixed 56dp row.
      itemExtent:
          56 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5),
      itemBuilder: (context, index) {
        final cue = _cues[index];
        final selected = index >= lo && index <= hi && lo >= 0;
        return ListTile(
          dense: true,
          selected: selected,
          selectedTileColor: theme.colorScheme.primaryContainer.withValues(
            alpha: 0.45,
          ),
          leading: Text(
            durationToString(cue.start),
            style: theme.textTheme.bodySmall,
          ),
          title: Text(
            stripSubtitleMarkup(cue.text).replaceAll('\n', ' '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _selectCue(index, extend: false),
          onLongPress: () => _selectCue(index, extend: true),
        );
      },
    );
  }
}
