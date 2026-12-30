import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/novel/tts_service.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_vocabulary.dart';

/// B389 (#3): bilingual learning mode (key registered
/// in SettingsKeys.subtitleLearningMode).

bool get subtitleLearningModeEnabled =>
    readSettingOrDefault(SettingsKeys.subtitleLearningMode);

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
      // B378: immersive dark sheet (colours/theme only).
      backgroundColor: ImmersivePalette.soft,
      isScrollControlled: true,
      builder: (sheetContext) => Theme(
        data: immersiveHomeTheme(Theme.of(sheetContext)),
        child: SubtitleVocabularySheet(
          playerController: playerController,
          workTitle: workTitle,
          episodeLabel: episodeLabel,
        ),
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
  String _selectedLineLabel = '';
  bool _learningMode = false;
  bool _wasPlayingOnOpen = false;
  bool _pausedForLearning = false;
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
    _learningMode = subtitleLearningModeEnabled;
    _wasPlayingOnOpen = widget.playerController.playback.playing;
    if (_learningMode && _wasPlayingOnOpen) {
      // Learning mode: freeze the lines by pausing; the
      // original state is restored when the sheet closes
      // (stated in the sheet, see _learningModeNote).
      unawaited(_pauseForLearning());
    }
    final player = widget.playerController.playback.mediaPlayer;
    _lines = player?.state.subtitle ?? const [];
    _sub = player?.stream.subtitle.listen((lines) {
      if (mounted) setState(() => _lines = lines);
    });
  }

  @override
  void dispose() {
    // Restore the pre-open playback state: resume only
    // if learning mode paused a playing video and the
    // user has not resumed it meanwhile.
    unawaited(_resumeIfPausedForLearning());
    _cancel?.cancel();
    unawaited(_sub?.cancel() ?? Future<void>.value());
    unawaited(_tts.stop());
    super.dispose();
  }

  Future<void> _pauseForLearning() async {
    if (_pausedForLearning || !widget.playerController.playback.playing) {
      return;
    }
    _pausedForLearning = true;
    try {
      // Local pause only: never pause a syncplay room.
      await widget.playerController.pause(enableSync: false);
    } catch (_) {
      _pausedForLearning = false;
    }
    if (mounted) setState(() {});
  }

  Future<void> _resumeIfPausedForLearning() async {
    if (!_pausedForLearning) return;
    _pausedForLearning = false;
    if (widget.playerController.playback.playing) return;
    try {
      await widget.playerController.play(enableSync: false);
    } catch (_) {}
  }

  Future<void> _setLearningMode(bool on) async {
    setState(() => _learningMode = on);
    try {
      await GStorage.putSetting(SettingsKeys.subtitleLearningMode, on);
    } catch (_) {}
    if (on) {
      await _pauseForLearning();
    } else {
      await _resumeIfPausedForLearning();
      if (mounted) setState(() {});
    }
  }

  String get _learningModeNote {
    if (!_learningMode) {
      return S.t('开启后打开点读会自动暂停播放，关闭本页后恢复原状态；主/副字幕双行标注对照。');
    }
    if (_pausedForLearning) {
      return S.t('已自动暂停，方便对照主/副字幕点读；关闭本页后自动恢复播放。');
    }
    if (!_wasPlayingOnOpen) {
      return S.t('打开前已暂停，关闭本页后保持暂停，不会自动播放。');
    }
    return S.t('学习模式已开启；关闭本页后恢复打开前的播放状态。');
  }

  Future<void> _tapWord(
    SubtitleWord word,
    String line,
    String lineLabel,
  ) async {
    setState(() {
      _selected = word.text;
      _selectedLine = line;
      _selectedLineLabel = lineLabel;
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
    if (PrivacyGate.guestMode) {
      AnikumoDialog.showToast(
        message: S.t('访客模式下生词收藏已隐藏，退出访客模式后可加入生词本'),
      );
      return;
    }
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
    final guestMode = PrivacyGate.guestMode;
    final lines = [
      for (final l in _lines)
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SingleChildScrollView(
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
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.t('双语对照学习模式'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            _learningModeNote,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _learningMode,
                      onChanged: (value) => unawaited(_setLearningMode(value)),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (lines.isEmpty)
                  Text(
                    S.t('当前没有字幕行。开启字幕、等台词出现后再打开这里。'),
                    style: theme.textTheme.bodyMedium,
                  )
                else ...[
                  for (var i = 0; i < lines.length; i++) ...[
                    // B389 (#3): dual-track lines are labelled
                    // primary/secondary for bilingual study.
                    // mpv reports the primary track first.
                    Text(
                      S.t(
                        i == 0
                            ? '主字幕'
                            : i == 1
                            ? '副字幕'
                            : '字幕行',
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final word in tokenizeSubtitleLine(lines[i]))
                          ChoiceChip(
                            label: Text(word.text),
                            selected: _selected == word.text,
                            onSelected: (_) => _tapWord(
                              word,
                              lines[i],
                              i == 0
                                  ? '主字幕'
                                  : i == 1
                                  ? '副字幕'
                                  : '字幕行',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (lines.length == 1)
                    Text(
                      S.t('当前只有主字幕一行。开启副字幕轨（双语字幕）后，这里会主/副双行对照。'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                ],
                if (_selected.isNotEmpty) ...[
                  const Divider(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _selected,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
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
                        onPressed: (_saved || guestMode) ? null : _save,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                        label: Text(
                          S.t(
                            guestMode
                                ? '访客模式不可收藏'
                                : _saved
                                ? '已加入生词本'
                                : '加入生词本',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_selectedLineLabel.isNotEmpty &&
                      _selectedLine.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      S.f('来自{}：{}', [S.t(_selectedLineLabel), _selectedLine]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
                  if (guestMode) ...[
                    const SizedBox(height: 4),
                    Text(
                      S.t('访客模式下生词收藏已隐藏，点读与释义仍可用；退出访客模式后可加入生词本。'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ],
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
        ),
      ),
    );
  }
}
