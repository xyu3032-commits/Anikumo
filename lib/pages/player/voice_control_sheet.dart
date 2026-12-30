import 'dart:async';

import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/voice_command.dart';
import 'package:anikumo/services/player/voice_phrases.dart';
import 'package:anikumo/services/search/voice_search.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 306 (#24): voice control sheet for the player.
///
/// Recognition reuses the B284 speech_to_text service;
/// parsing is the local rule set in voice_command.dart
/// （中/英/日）. The recognized text and the executed
/// action are both shown; unrecognized speech says so
/// and does nothing. Where recognition is unavailable
/// (desktop, no permission) the same parser backs a
/// text input, so the feature never dead-ends.
class VoiceControlSheet extends StatefulWidget {
  const VoiceControlSheet({super.key, required this.onCommand});

  /// Executes a parsed command; returns a human label
  /// of what happened for the feedback line.
  final Future<String> Function(VoiceCommand command) onCommand;

  static Future<void> show(
    BuildContext context, {
    required Future<String> Function(VoiceCommand command) onCommand,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => VoiceControlSheet(onCommand: onCommand),
    );
  }

  @override
  State<VoiceControlSheet> createState() => _VoiceControlSheetState();
}

class _VoiceControlSheetState extends State<VoiceControlSheet> {
  final _textController = TextEditingController();
  VoiceRecognitionMode? _mode;
  bool _offlineFirst = true;
  bool _listening = false;
  String _heard = '';
  String _feedback = '';

  // B373 (#29): misrecognition guard — episode switches
  // and long seeks heard by voice wait for a tap to
  // confirm; typed commands execute directly.
  VoiceCommand? _pendingConfirm;

  @override
  void initState() {
    super.initState();
    unawaited(_probe());
  }

  @override
  void dispose() {
    unawaited(VoiceSearchService.instance.cancelListening());
    _textController.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    try {
      _offlineFirst = GStorage.getSetting(
        SettingsKeys.voiceControlOfflineFirst,
      );
    } catch (_) {
      _offlineFirst = true;
    }
    final mode = await VoiceSearchService.instance.probeMode(
      offlineFirst: _offlineFirst,
    );
    if (mounted) setState(() => _mode = mode);
  }

  bool _needsConfirm(VoiceCommand command) =>
      command.type == VoiceCommandType.nextEpisode ||
      command.type == VoiceCommandType.previousEpisode ||
      ((command.type == VoiceCommandType.seekForward ||
              command.type == VoiceCommandType.seekBackward) &&
          (command.seconds ?? 0) > 120);

  Future<void> _run(String text, {bool fromVoice = false}) async {
    // B393 (#22): custom phrases win over built-ins.
    final command = parseVoiceCommandWithPhrases(
      text,
      VoicePhrases.decode(
        GStorage.getSetting(SettingsKeys.voiceCustomPhrasesJson),
      ),
    );
    if (fromVoice && command.isKnown && _needsConfirm(command)) {
      setState(() {
        _heard = text;
        _pendingConfirm = command;
        _feedback = S.t('听到的是切集或长距离跳转，确认后才执行，防误识别');
      });
      return;
    }
    if (!command.isKnown) {
      setState(() {
        _heard = text;
        _feedback = S.t('没听懂，试试：暂停、快进30秒、下一集、1.5倍速、关弹幕');
      });
      return;
    }
    final label = await widget.onCommand(command);
    if (!mounted) return;
    setState(() {
      _heard = text;
      _feedback = label;
    });
    AnikumoDialog.showToast(message: label);
  }

  Future<void> _toggleListening() async {
    final service = VoiceSearchService.instance;
    if (_listening) {
      await service.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() {
      _listening = true;
      _heard = '';
      _feedback = S.t('正在听…');
    });
    service.onListeningDone = () {
      if (mounted) setState(() => _listening = false);
    };
    await service.startListening(
      preferOffline: _offlineFirst,
      onMode: (mode) {
        if (mounted) setState(() => _mode = mode);
      },
      onResult: (words, isFinal) {
        if (!mounted) return;
        setState(() => _heard = words);
        if (isFinal && words.trim().isNotEmpty) {
          setState(() => _listening = false);
          unawaited(_run(words, fromVoice: true));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF17171F),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // Padding below already adds the keyboard
            // inset, so subtract it from the cap.
            maxHeight:
                MediaQuery.sizeOf(context).height * 0.92 -
                        MediaQuery.viewInsetsOf(context).bottom <
                    80
                ? 80
                : MediaQuery.sizeOf(context).height * 0.92 -
                      MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(S.t('语音控制'), style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              S.t('可以说：播放、暂停、快进30秒、快退一分钟、下一集、上一集、1.5倍速、关弹幕、全屏、音量大一点'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (_mode == VoiceRecognitionMode.permissionDenied)
              Text(
                S.t('麦克风权限被拒绝，请在系统设置中允许麦克风权限，或直接打字输入指令。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              )
            else if (_mode == VoiceRecognitionMode.unavailable)
              Text(
                S.t('这台设备用不了语音识别，可以直接打字输入指令。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else ...[
              FilledButton.icon(
                onPressed: () => unawaited(_toggleListening()),
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? S.t('停止') : S.t('开始说话')),
              ),
              const SizedBox(height: 6),
              Text(
                _mode == VoiceRecognitionMode.online && _offlineFirst
                    ? S.t('离线识别不可用，已改用联网识别。')
                    : _offlineFirst
                    ? S.t('当前为离线识别，语音不离开设备。')
                    : S.t('优先用设备离线识别，离线不可用时改用联网识别并会明示。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(S.t('离线优先识别')),
                value: _offlineFirst,
                onChanged: (value) {
                  setState(() => _offlineFirst = value);
                  unawaited(
                    GStorage.putSetting(
                      SettingsKeys.voiceControlOfflineFirst,
                      value,
                    ),
                  );
                  unawaited(_probe());
                },
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: InputDecoration(hintText: S.t('输入指令，如：快进30秒')),
                    onSubmitted: (value) {
                      if (value.trim().isNotEmpty) {
                        unawaited(_run(value.trim()));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final value = _textController.text.trim();
                    if (value.isNotEmpty) unawaited(_run(value));
                  },
                  child: Text(S.t('执行')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final word in [
                  S.t('播放'),
                  S.t('暂停'),
                  S.t('快进30秒'),
                  S.t('快退一分钟'),
                  S.t('下一集'),
                  S.t('上一集'),
                  S.t('1.5倍速'),
                  S.t('关弹幕'),
                  S.t('全屏'),
                  S.t('音量大一点'),
                  S.t('音量小一点'),
                  S.t('静音'),
                ])
                  Chip(label: Text(word), visualDensity: VisualDensity.compact),
              ],
            ),
            if (_pendingConfirm != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        final command = _pendingConfirm!;
                        setState(() => _pendingConfirm = null);
                        unawaited(_run(command.raw));
                      },
                      child: Text(S.t('确认执行')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => setState(() {
                      _pendingConfirm = null;
                      _feedback = S.t('已取消');
                    }),
                    child: Text(S.t('取消')),
                  ),
                ],
              ),
            ],
            if (_heard.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(S.f('听到：{}', [_heard]), style: theme.textTheme.bodyMedium),
            ],
                if (_feedback.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    _feedback,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: ImmersivePalette.accent,
                    ),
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
