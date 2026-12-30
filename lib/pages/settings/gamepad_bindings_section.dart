import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/gamepad_map.dart';

/// B395 (#40): gamepad / TV-remote remapping inside
/// the keyboard settings page. Tap an action, press a
/// button; conflicts with keyboard shortcuts are
/// refused, rebinding another gamepad action moves it.
/// Keyboard bindings above stay as they were.
class GamepadBindingsSection extends StatefulWidget {
  const GamepadBindingsSection({super.key, required this.shortcuts});

  /// Current keyboard shortcuts, for conflict checks.
  final Map<String, List<String>> shortcuts;

  @override
  State<GamepadBindingsSection> createState() => _GamepadBindingsSectionState();
}

class _GamepadBindingsSectionState extends State<GamepadBindingsSection> {
  late Map<String, String> _bindings;
  GamepadAction? _listening;
  final FocusNode _focusNode = FocusNode();

  static const Map<GamepadAction, String> _actionNames = {
    GamepadAction.confirm: '确认',
    GamepadAction.back: '返回 / 退出全屏',
    GamepadAction.playPause: '播放 / 暂停',
    GamepadAction.seekForward: '快进',
    GamepadAction.seekBack: '快退',
    GamepadAction.nextEpisode: '下一集',
    GamepadAction.prevEpisode: '上一集',
    GamepadAction.fullscreen: '切换全屏',
    GamepadAction.danmakuToggle: '弹幕开关',
  };

  @override
  void initState() {
    super.initState();
    _bindings = GamepadBindings.load();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _handleKey(GamepadAction action, String label) async {
    if (label.isEmpty) return;
    final conflict = shortcutConflict(widget.shortcuts, '', label);
    if (conflict != null) {
      AnikumoDialog.showToast(message: S.t('该按键已被键盘快捷键占用，请换一个'));
      setState(() => _listening = null);
      return;
    }
    final next = GamepadBindings.rebind(_bindings, action, label);
    await GamepadBindings.save(next);
    if (!mounted) return;
    setState(() {
      _bindings = next;
      _listening = null;
    });
  }

  Future<void> _reset() async {
    await GamepadBindings.save(const {});
    if (!mounted) return;
    setState(() {
      _bindings = const {};
      _listening = null;
    });
    AnikumoDialog.showToast(message: S.t('已恢复默认手柄键位'));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _focusNode,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        final action = _listening;
        if (action == null || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        final label = event.logicalKey.keyLabel.isNotEmpty
            ? event.logicalKey.keyLabel
            : event.logicalKey.debugName ?? '';
        _handleKey(action, label);
        return KeyEventResult.handled;
      },
      child: ContentSection(
        title: S.t('手柄键位'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              S.t('点按动作后按下手柄或遥控器按键完成改键；没有手柄时不影响键盘快捷键'),
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            for (final action in GamepadAction.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        S.t(_actionNames[action]!),
                        style: textTheme.bodyMedium,
                      ),
                    ),
                    Semantics(
                      button: true,
                      label: S.f('改键：{}', [S.t(_actionNames[action]!)]),
                      child: OutlinedButton(
                        onPressed: () {
                          setState(() => _listening = action);
                          _focusNode.requestFocus();
                        },
                        child: Text(
                          _listening == action
                              ? S.t('按任意键')
                              // B396 (#14): show the label
                              // that actually triggers the
                              // action; a displaced default
                              // is unbound, not the default.
                              : (GamepadBindings.effectiveLabel(
                                      _bindings,
                                      action,
                                    ) ??
                                    S.t('未绑定')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _bindings.isEmpty ? null : _reset,
                child: Text(S.t('恢复默认手柄键位')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
