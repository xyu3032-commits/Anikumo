import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/platform/desktop_global_hotkeys.dart';
import 'package:anikumo/utils/constants.dart';

/// B325 #13: desktop hotkey settings. Explicitly degraded: combos
/// work app-wide in the foreground window, not OS-globally.
class DesktopHotkeysSection extends StatefulWidget {
  const DesktopHotkeysSection({super.key});

  @override
  State<DesktopHotkeysSection> createState() => _DesktopHotkeysSectionState();
}

class _DesktopHotkeysSectionState extends State<DesktopHotkeysSection> {
  final _hotkeys = DesktopGlobalHotkeys.instance;
  final _focusNode = FocusNode();
  String? _listeningAction;

  @override
  void initState() {
    super.initState();
    _hotkeys.revision.addListener(_onChanged);
  }

  @override
  void dispose() {
    _hotkeys.revision.removeListener(_onChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _capture(KeyEvent event) async {
    final action = _listeningAction;
    if (action == null || event is! KeyDownEvent) return;
    final keyboard = HardwareKeyboard.instance;
    final mods = <String>{
      if (keyboard.isControlPressed) 'ctrl',
      if (keyboard.isAltPressed) 'alt',
      if (keyboard.isShiftPressed) 'shift',
      if (keyboard.isMetaPressed) 'meta',
    };
    final combo = DesktopHotkeyCombo.fromEvent(event, pressedMods: mods);
    if (combo.isEmpty) {
      AnikumoDialog.showToast(message: S.t('请使用带修饰键的组合键'));
      return;
    }
    setState(() => _listeningAction = null);
    final clash = await _hotkeys.rebind(action, combo);
    if (!mounted) return;
    if (clash != null) {
      final name = shortcutsChineseName[clash] ?? clash;
      AnikumoDialog.showToast(message: S.f('按键已被占用，请重新输入', [S.t(name)]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_hotkeys.supported) {
      return ContentSection(
        title: S.t('桌面全局热键'),
        child: Text(
          S.t('当前平台不支持桌面热键'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    final bindings = _hotkeys.bindings;
    return ContentSection(
      title: S.t('桌面全局热键'),
      child: Focus(
        focusNode: _focusNode,
        onKeyEvent: (node, event) {
          if (_listeningAction == null) return KeyEventResult.ignored;
          _capture(event);
          return KeyEventResult.handled;
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(S.t('启用桌面热键')),
              subtitle: Text(
                S.t(
                  _hotkeys.nativeGlobalActive
                      ? '系统级全局热键已生效，切换到其他应用也能控制播放'
                      : '在应用窗口内任意页面控制播放；系统级全局热键仅 Windows 支持且组合键未被占用时生效',
                ),
              ),
              value: _hotkeys.enabled,
              onChanged: _hotkeys.setEnabled,
            ),
            for (final action in DesktopHotkeyActions.all)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(S.t(shortcutsChineseName[action] ?? action)),
                trailing: TextButton(
                  onPressed: () {
                    setState(() => _listeningAction = action);
                    _focusNode.requestFocus();
                  },
                  child: Text(
                    _listeningAction == action
                        ? S.t('按下组合键…')
                        : bindings[action] ?? '',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
