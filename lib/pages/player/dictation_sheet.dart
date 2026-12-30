import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/sentence_loop.dart';
import 'package:anikumo/services/subtitle/subtitle_dictation.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// B368 (#2): subtitle dictation — play one external-
/// subtitle cue, pause at its end, type what you heard,
/// get scored against the cue text. Embedded-only tracks
/// have no cue list to read; the sheet says so instead of
/// faking one (same degradation as AB 精听）.
Future<void> showDictationSheet(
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
      child: _DictationSheet(playerController: playerController),
    ),
  );
}

class _DictationSheet extends StatefulWidget {
  const _DictationSheet({required this.playerController});

  final PlayerController playerController;

  @override
  State<_DictationSheet> createState() => _DictationSheetState();
}

class _DictationSheetState extends State<_DictationSheet> {
  List<SubtitleCue> _cues = const [];
  bool _loading = true;
  int _index = -1;
  bool _playingCue = false;
  DictationScore? _score;
  bool _revealed = false;
  StreamSubscription<Duration>? _positionSub;
  final TextEditingController _input = TextEditingController();

  PlayerController get _controller => widget.playerController;
  SubtitleCue? get _cue =>
      (_index >= 0 && _index < _cues.length) ? _cues[_index] : null;

  @override
  void initState() {
    super.initState();
    _load();
    _positionSub = _controller.playback.mediaPlayer?.stream.position.listen(
      _onPosition,
    );
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final path = _controller.subtitleFilePath;
    if (path != null && path.isNotEmpty) {
      try {
        final bytes = await File(path).readAsBytes();
        final cues = parseSubtitleDocument(
          p.extension(path).replaceAll('.', ''),
          decodeSubtitleBytes(bytes),
        );
        if (mounted) {
          setState(() {
            _cues = cues;
            _index = cueIndexAt(cues, _controller.playback.currentPosition);
          });
        }
      } catch (e) {
        AnikumoLogger().w('Dictation: cue load failed', error: e);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  void _onPosition(Duration position) {
    final cue = _cue;
    if (!_playingCue || cue == null) return;
    if (position >= cue.end) {
      _playingCue = false;
      _controller.pause();
    }
  }

  Future<void> _playCue() async {
    final cue = _cue;
    if (cue == null) return;
    _playingCue = true;
    await _controller.seek(cue.start);
    await _controller.play();
  }

  void _step(int delta) {
    if (_cues.isEmpty) return;
    setState(() {
      _index = stepCueIndex(_index < 0 ? 0 : _index, delta, _cues.length);
      _score = null;
      _revealed = false;
      _input.clear();
    });
    _playCue();
  }

  void _check() {
    final cue = _cue;
    if (cue == null) return;
    setState(() {
      _score = scoreDictation(stripSubtitleMarkup(cue.text), _input.text);
      _revealed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          4,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('字幕听写'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_cues.isEmpty)
              Text(S.t('需要外挂字幕才能听写：内嵌字幕没有可读取的逐句文本，请先挂载外挂字幕'))
            else ...[
              Text(
                S.f('第 {} / {} 句', [_index + 1, _cues.length]),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    tooltip: S.t('上一句'),
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: () => _step(-1),
                  ),
                  FilledButton.icon(
                    onPressed: _playCue,
                    icon: const Icon(Icons.replay_rounded),
                    label: Text(S.t('重听本句')),
                  ),
                  IconButton(
                    tooltip: S.t('下一句'),
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: () => _step(1),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _input,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: S.t('输入你听到的内容'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _check(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilledButton(onPressed: _check, child: Text(S.t('对答案'))),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => setState(() => _revealed = true),
                    child: Text(S.t('显示答案')),
                  ),
                  if (_score != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      S.f('得分 {} 分（{}/{}）', [
                        _score!.percent,
                        _score!.matched,
                        _score!.total,
                      ]),
                      style: theme.textTheme.titleSmall,
                    ),
                  ],
                ],
              ),
              if (_revealed && _cue != null) ...[
                const SizedBox(height: 8),
                Text(
                  stripSubtitleMarkup(_cue!.text),
                  style: theme.textTheme.bodyLarge,
                ),
                if (_score != null && _score!.missedTokens.isNotEmpty)
                  Text(
                    S.f('漏听：{}', [_score!.missedTokens.join(' ')]),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
