import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/voice_command.dart';
import 'package:anikumo/services/player/voice_phrases.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B393 (#22): custom voice phrase management —
/// phrase → player action, matched before the
/// built-in parser in the voice sheet.
class VoicePhrasesSection extends StatefulWidget {
  const VoicePhrasesSection({super.key});

  @override
  State<VoicePhrasesSection> createState() => _VoicePhrasesSectionState();
}

class _VoicePhrasesSectionState extends State<VoicePhrasesSection> {
  Map<String, String> get _phrases => VoicePhrases.decode(
    GStorage.getSetting(SettingsKeys.voiceCustomPhrasesJson),
  );

  static String actionLabel(VoiceCommandType action) => S.t(switch (action) {
    VoiceCommandType.play => '播放',
    VoiceCommandType.pause => '暂停',
    VoiceCommandType.togglePlay => '播放 / 暂停',
    VoiceCommandType.seekForward => '快进',
    VoiceCommandType.seekBackward => '快退',
    VoiceCommandType.nextEpisode => '下一集',
    VoiceCommandType.previousEpisode => '上一集',
    VoiceCommandType.setSpeed => '倍速',
    VoiceCommandType.toggleDanmaku => '切换弹幕',
    VoiceCommandType.toggleFullscreen => '全屏',
    VoiceCommandType.volumeUp => '音量增大',
    VoiceCommandType.volumeDown => '音量减小',
    VoiceCommandType.mute => '静音',
    VoiceCommandType.unknown => '播放',
  });

  Future<void> _save(Map<String, String> phrases) async {
    await GStorage.putSetting(
      SettingsKeys.voiceCustomPhrasesJson,
      VoicePhrases.encode(phrases),
    );
    if (mounted) setState(() {});
  }

  Future<void> _addOrEdit([String? existing]) async {
    final controller = TextEditingController(text: existing ?? '');
    var action =
        VoicePhrases.actionNamed(_phrases[existing]) ??
        VoiceCommandType.togglePlay;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: StatefulBuilder(
          builder: (context, setLocal) => AlertDialog(
            backgroundColor: ImmersivePalette.background,
            title: Text(S.t('自定义语音短语')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  maxLength: VoicePhrases.maxPhraseLength,
                  decoration: InputDecoration(labelText: S.t('短语')),
                ),
                DropdownButton<VoiceCommandType>(
                  value: action,
                  isExpanded: true,
                  items: [
                    for (final a in VoicePhrases.actions)
                      DropdownMenuItem(value: a, child: Text(actionLabel(a))),
                  ],
                  onChanged: (value) {
                    if (value != null) setLocal(() => action = value);
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(S.t('取消')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(S.t('保存')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    if (!VoicePhrases.isValidPhrase(controller.text)) {
      AnikumoDialog.showToast(message: S.t('短语不能为空'));
      return;
    }
    var next = _phrases;
    if (existing != null &&
        VoicePhrases.normalizePhrase(controller.text) != existing) {
      next = VoicePhrases.remove(next, existing);
    }
    await _save(VoicePhrases.upsert(next, controller.text, action));
  }

  @override
  Widget build(BuildContext context) {
    final phrases = _phrases;
    final entries = phrases.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return SettingsSection(
      title: Text(S.t('自定义语音短语')),
      tiles: [
        SettingsTile(
          leading: Icons.record_voice_over_rounded,
          title: Text(S.t('添加短语')),
          description: Text(S.t('说出你的短语执行对应动作，优先于内置指令')),
          onPressed: (_) => _addOrEdit(),
        ),
        if (entries.isEmpty)
          SettingsTile(
            leading: Icons.mic_off_rounded,
            title: Text(S.t('还没有自定义短语')),
          ),
        for (final entry in entries)
          SettingsTile(
            leading: Icons.mic_rounded,
            title: Text(entry.key),
            description: Text(
              actionLabel(
                VoicePhrases.actionNamed(entry.value) ??
                    VoiceCommandType.unknown,
              ),
            ),
            trailing: IconButton(
              tooltip: S.t('删除'),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () =>
                  _save(VoicePhrases.remove(phrases, entry.key)),
            ),
            onPressed: (_) => _addOrEdit(entry.key),
          ),
      ],
    );
  }
}
