import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/services/ai/character_chat.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B362 (#56): character chat sheet — talk with the
/// character in their voice, grounded in the evidence
/// the character page already loaded. Invention beyond
/// the evidence is flagged （演绎） by the prompt rules;
/// the header repeats that disclosure to the user.
class CharacterChatSheet extends StatefulWidget {
  const CharacterChatSheet({
    super.key,
    required this.name,
    this.relation = '',
    this.summary = '',
    this.infoFields = const [],
    this.actors = const [],
  });

  final String name;
  final String relation;
  final String summary;
  final List<String> infoFields;
  final List<String> actors;

  static Future<void> show(
    BuildContext context, {
    required String name,
    String relation = '',
    String summary = '',
    List<String> infoFields = const [],
    List<String> actors = const [],
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => CharacterChatSheet(
        name: name,
        relation: relation,
        summary: summary,
        infoFields: infoFields,
        actors: actors,
      ),
    );
  }

  @override
  State<CharacterChatSheet> createState() => _CharacterChatSheetState();
}

class _ChatTurn {
  const _ChatTurn(this.fromUser, this.text);
  final bool fromUser;
  final String text;
}

class _CharacterChatSheetState extends State<CharacterChatSheet> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_ChatTurn> _turns = [];
  bool _busy = false;
  String _preview = '';
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _input.text.trim();
    if (message.isEmpty || _busy) return;
    _input.clear();
    final history = [
      for (final turn in _turns) '${turn.fromUser ? '用户' : '角色'}：${turn.text}',
    ];
    setState(() {
      _turns.add(_ChatTurn(true, message));
      _busy = true;
      _preview = '';
    });
    _cancelToken = CancelToken();
    try {
      final result = await CharacterChatService.ask(
        CharacterChatInput(
          name: widget.name,
          relation: widget.relation,
          summary: widget.summary,
          infoFields: widget.infoFields,
          actors: widget.actors,
          history: history,
          message: message,
        ),
        onPreview: (preview) {
          if (mounted) setState(() => _preview = preview);
        },
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      setState(() => _turns.add(_ChatTurn(false, result.text)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _turns.add(_ChatTurn(false, S.t('这次没聊成，稍后再试。'))));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _preview = '';
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: EdgeInsets.fromLTRB(16, 14, 16, 12 + bottom),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        decoration: BoxDecoration(
          color: ImmersivePalette.background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              S.f('和{}聊天', [widget.name]),
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              S.t('AI 依据角色资料扮演，超出资料的内容会标明（演绎），不是原作设定。'),
              style: const TextStyle(
                color: ImmersivePalette.muted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: _turns.isEmpty && !_busy
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        S.t('打个招呼开始聊天吧'),
                        style: const TextStyle(color: ImmersivePalette.muted),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      itemCount: _turns.length + (_busy ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index >= _turns.length) {
                          return _bubble(
                            false,
                            _preview.isEmpty ? S.t('思考中…') : _preview,
                          );
                        }
                        final turn = _turns[index];
                        return _bubble(turn.fromUser, turn.text);
                      },
                    ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    style: const TextStyle(color: ImmersivePalette.ink),
                    // B367: the app theme's light input fill
                    // sat under the white ink text; pin the
                    // immersive dark fill + muted hint.
                    decoration: InputDecoration(
                      hintText: S.t('说点什么…'),
                      hintStyle: const TextStyle(color: ImmersivePalette.muted),
                      filled: true,
                      fillColor: ImmersivePalette.soft,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _send,
                  child: Text(S.t('发送')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _bubble(bool fromUser, String text) {
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(
          color: fromUser ? ImmersivePalette.accent : ImmersivePalette.soft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: fromUser ? ImmersivePalette.onAccent : ImmersivePalette.ink,
          ),
        ),
      ),
    );
  }
}
