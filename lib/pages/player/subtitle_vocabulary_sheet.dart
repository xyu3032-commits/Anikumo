import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/novel/tts_service.dart';
import 'package:anikumo/services/subtitle/subtitle_vocabulary.dart';

/// B360 (#45): subtitle word tap-reading. Shows the lines
/// currently on screen (primary + secondary track) split
/// into tappable words; tapping one pronounces it via the
/// novel TTS engine and looks up a meaning (cache, then
/// AI). Saving goes to the shared vocabulary book.
class SubtitleVocabularySheet extends StatefulWidget {
  const SubtitleVocabularySheet({
    super.key,
    required this.playerController,
    required this.workTitle,
    required this.episodeLabel,
  });

  final PlayerController playerController;
  final String workTitle;
  final String episodeLabel;

  static Future<void> show(
    BuildContext context, {
    required PlayerController playerController,
    required String workTitle,
    required String episodeLabel,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SubtitleVocabularySheet(
        playerController: playerController,
        workTitle: workTitle,
        episodeLabel: episodeLabel,
      ),
    );
  }

  @override
  State<SubtitleVocabularySheet> createState() =>
      _SubtitleVocabularySheetState();
}

class _SubtitleVocabularySheetState extends State<SubtitleVocabularySheet> {
  StreamSubscription<List<String>>? _sub;
  List<String> _lines = const [];
  String _selected = '';
  String _selectedLine = '';
  String _definition = '';
  bool _loading = false;
  bool _failed = false;
  bool _saved = false;
  CancelToken? _cancel;
  // Shared singleton (same engine as novel/manga narration).
  TtsPlayer get _tts => TtsPlayer.instance;

  @override
  void initState() {
    super.initState();
    final player = widget.playerController.playback.mediaPlayer;
    _lines = player?.state.subtitle ?? const [];
    _sub = player?.stream.subtitle.listen((lines) {
      if (mounted) setState(() => _lines = lines);
    });
  }

  @override
  void dispose() {
    _cancel?.cancel();
    unawaited(_sub?.cancel() ?? Future<void>.value());
    unawaited(_tts.stop());
    super.dispose();
  }

  Future<void> _tapWord(SubtitleWord word, String line) async {
    setState(() {
      _selected = word.text;
      _selectedLine = line;
      _definition = '';
      _failed = false;
      _saved = false;
      _loading = true;
    });
    unawaited(_speak(word.text));
    _cancel?.cancel();
    final token = CancelToken();
    _cancel = token;
    try {
      final result = await SubtitleVocabularyService.define(
        word.text,
        line,
        cancelToken: token,
      );
      if (!mounted || _selected != word.text) return;
      setState(() {
        _loading = false;
        _failed = result.failed;
        _definition = result.text;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _speak(String word) async {
    try {
      if (!await TtsPlayer.isAvailable()) {
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('当前设备没有可用的语音引擎'));
        }
        return;
      }
      await _tts.speakParagraphs([word]);
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('当前设备没有可用的语音引擎'));
      }
    }
  }

  Future<void> _save() async {
    final added = await SubtitleVocabularyService.saveToVocabulary(
      word: _selected,
      contextLine: _selectedLine,
      workTitle: widget.workTitle,
      episodeLabel: widget.episodeLabel,
    );
    if (!mounted) return;
    setState(() => _saved = true);
    AnikumoDialog.showToast(message: S.t(added ? '已加入生词本' : '生词本里已经有这个词了'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = [
      for (final l in _lines)
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              S.t('字幕生词点读'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              S.t('点当前字幕里的词，听发音、看释义，可加入生词本（与小说生词本共用）。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 14),
            if (lines.isEmpty)
              Text(
                S.t('当前没有字幕行。开启字幕、等台词出现后再打开这里。'),
                style: theme.textTheme.bodyMedium,
              )
            else
              for (final line in lines) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final word in tokenizeSubtitleLine(line))
                      ChoiceChip(
                        label: Text(word.text),
                        selected: _selected == word.text,
                        onSelected: (_) => _tapWord(word, line),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
            if (_selected.isNotEmpty) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _selected,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: S.t('发音'),
                    icon: const Icon(Icons.volume_up_outlined),
                    onPressed: () => _speak(_selected),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _saved ? null : _save,
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                    label: Text(S.t(_saved ? '已加入生词本' : '加入生词本')),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (_loading)
                const LinearProgressIndicator()
              else if (_failed)
                Text(
                  S.t('释义查询失败：AI 通道不可用或无响应。发音与加入生词本仍可使用。'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                )
              else if (_definition.isNotEmpty)
                Text(_definition, style: theme.textTheme.bodyMedium),
            ],
          ],
        ),
      ),
    );
  }
}
