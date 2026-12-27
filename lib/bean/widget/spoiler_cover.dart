import 'package:flutter/material.dart';

import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/spoiler_text_guard.dart';

/// Batch 358 (#39): tap-to-reveal cover for text the
/// spoiler text guard flags. Wraps [child] (the real
/// text widget); when the guard is off or the text
/// looks safe the child renders untouched. With the
/// AI lane on, a masked cover offers an AI verdict:
/// SAFE reveals, SPOILER keeps the cover (the user
/// can still tap through manually).
class SpoilerCover extends StatefulWidget {
  const SpoilerCover({super.key, required this.text, required this.child});

  final String text;
  final Widget child;

  @override
  State<SpoilerCover> createState() => _SpoilerCoverState();
}

class _SpoilerCoverState extends State<SpoilerCover> {
  bool _revealed = false;
  bool _aiBusy = false;
  String _aiNote = '';

  Future<void> _askAi() async {
    if (_aiBusy) return;
    setState(() {
      _aiBusy = true;
      _aiNote = '';
    });
    try {
      final reply = await AiAssistantService.generateText(
        spoilerAiPrompt(widget.text),
        instructions: 'You classify spoiler text. Answer one word only.',
      );
      if (!mounted) return;
      final verdict = parseSpoilerAiVerdict(reply);
      setState(() {
        _aiBusy = false;
        if (verdict == false) {
          _revealed = true;
        } else if (verdict == true) {
          _aiNote = S.t('AI 判定为剧透');
        } else {
          _aiNote = S.t('AI 没给出明确判定');
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiNote = S.t('AI 判定失败，仍按规则打码');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_revealed || !SpoilerTextGuard.shouldMask(widget.text)) {
      return widget.child;
    }
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _revealed = true),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.visibility_off_outlined,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    S.t('疑似剧透，点击查看'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (SpoilerTextGuard.useAi)
                  TextButton(
                    onPressed: _aiBusy ? null : _askAi,
                    child: Text(_aiBusy ? S.t('判定中…') : S.t('AI 判定')),
                  ),
              ],
            ),
            if (_aiNote.isNotEmpty)
              Text(_aiNote, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
