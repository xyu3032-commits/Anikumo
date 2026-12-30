import 'package:flutter/material.dart';

import 'package:anikumo/services/danmaku/danmaku_quick_phrases.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B362 (#55): quick-phrase sheet — tap a phrase to send
/// it (local layer, same as typed danmaku), edit mode to
/// add/remove/reorder the list. Persisted via
/// DanmakuQuickPhraseStore.
class DanmakuQuickPhrasesSheet extends StatefulWidget {
  const DanmakuQuickPhrasesSheet({super.key, required this.onSend});

  final ValueChanged<String> onSend;

  static Future<void> show(
    BuildContext context, {
    required ValueChanged<String> onSend,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      // B378: inner container is already dark; wrap the
      // theme so chips/text field follow (colours only).
      builder: (sheetContext) => Theme(
        data: immersiveHomeTheme(Theme.of(sheetContext)),
        child: DanmakuQuickPhrasesSheet(onSend: onSend),
      ),
    );
  }

  @override
  State<DanmakuQuickPhrasesSheet> createState() =>
      _DanmakuQuickPhrasesSheetState();
}

class _DanmakuQuickPhrasesSheetState extends State<DanmakuQuickPhrasesSheet> {
  List<String> _phrases = DanmakuQuickPhraseStore.load();
  bool _editing = false;
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save(List<String> next) async {
    setState(() => _phrases = next);
    await DanmakuQuickPhraseStore.save(next);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: BoxDecoration(
            color: ImmersivePalette.background,
            borderRadius: BorderRadius.circular(20),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight:
                  MediaQuery.sizeOf(context).height * 0.85 -
                          MediaQuery.viewInsetsOf(context).bottom <
                      80
                  ? 80
                  : MediaQuery.sizeOf(context).height * 0.85 -
                        MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          S.t('弹幕快捷短语'),
                          style: const TextStyle(
                            color: ImmersivePalette.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _editing = !_editing),
                        child: Text(_editing ? S.t('完成') : S.t('编辑')),
                      ),
                    ],
                  ),
                  Text(
                    S.t('点一下直接发送（保存在本机，和手打弹幕一样）'),
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_phrases.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        S.t('还没有短语，点编辑添加'),
                        style: const TextStyle(color: ImmersivePalette.muted),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < _phrases.length; i++)
                          InputChip(
                            label: Text(
                              _phrases[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            labelStyle: const TextStyle(
                              color: ImmersivePalette.ink,
                            ),
                            backgroundColor: ImmersivePalette.soft,
                            deleteIcon: _editing
                                ? const Icon(Icons.close_rounded, size: 16)
                                : null,
                            onDeleted: _editing
                                ? () => _save(
                                    removeDanmakuQuickPhrase(
                                      _phrases,
                                      _phrases[i],
                                    ),
                                  )
                                : null,
                            onPressed: _editing
                                ? null
                                : () {
                                    Navigator.of(context).pop();
                                    widget.onSend(_phrases[i]);
                                  },
                          ),
                      ],
                    ),
                  if (_editing) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _input,
                            maxLength: kDanmakuQuickPhraseLength,
                            style: const TextStyle(color: ImmersivePalette.ink),
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: ImmersivePalette.soft,
                              hintText: S.t('输入新短语'),
                              hintStyle: const TextStyle(
                                color: ImmersivePalette.muted,
                              ),
                              counterText: '',
                            ),
                            onSubmitted: (_) => _add(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(onPressed: _add, child: Text(S.t('添加'))),
                      ],
                    ),
                    TextButton(
                      onPressed: () => _save(kDanmakuQuickPhraseDefaults),
                      child: Text(S.t('恢复默认短语')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _add() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _save(addDanmakuQuickPhrase(_phrases, text));
  }
}
