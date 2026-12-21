import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notes/watch_notes.dart';

/// Batch 313 (#21): in-player notes sheet — add a note
/// at the current position, tap an existing note of
/// this work to seek back to its timestamp.
class WatchNotesSheet extends StatefulWidget {
  const WatchNotesSheet({
    super.key,
    required this.workKey,
    required this.workTitle,
    required this.episodeLabel,
    required this.currentSeconds,
    required this.onSeek,
  });

  final String workKey;
  final String workTitle;
  final String episodeLabel;
  final int Function() currentSeconds;
  final ValueChanged<int> onSeek;

  static Future<void> show(
    BuildContext context, {
    required String workKey,
    required String workTitle,
    required String episodeLabel,
    required int Function() currentSeconds,
    required ValueChanged<int> onSeek,
  }) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => WatchNotesSheet(
          workKey: workKey,
          workTitle: workTitle,
          episodeLabel: episodeLabel,
          currentSeconds: currentSeconds,
          onSeek: onSeek,
        ),
      );

  @override
  State<WatchNotesSheet> createState() => _WatchNotesSheetState();
}

class _WatchNotesSheetState extends State<WatchNotesSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    await WatchNotes.add(
      zone: 'anime',
      workKey: widget.workKey,
      workTitle: widget.workTitle,
      episodeLabel: widget.episodeLabel,
      positionSeconds: widget.currentSeconds(),
      text: text,
    );
    _controller.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notes = WatchNotes.sorted(
      WatchNotes.forWork(WatchNotes.all(), widget.workKey),
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: 16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              S.t('观看笔记'),
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: InputDecoration(
                      hintText: S.t('记下这一刻…'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _add, child: Text(S.t('保存'))),
              ],
            ),
            const SizedBox(height: 8),
            if (notes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  S.t('还没有笔记，播放时点笔记按钮记一条'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: notes.length,
                  itemBuilder: (context, index) {
                    final note = notes[index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.bookmark_border_rounded,
                      ),
                      title: Text(note.text),
                      subtitle: Text(
                        '${note.episodeLabel} · ${note.positionLabel}',
                      ),
                      trailing: IconButton(
                        tooltip: S.t('删除'),
                        icon: const Icon(
                          AnikumoIcons.delete_outline_rounded,
                        ),
                        onPressed: () async {
                          await WatchNotes.remove(note.id);
                          if (mounted) setState(() {});
                        },
                      ),
                      onTap: () {
                        widget.onSeek(note.positionSeconds);
                        Navigator.of(context).pop();
                        AnikumoDialog.showToast(
                          message: S.f('已跳到 {}', [note.positionLabel]),
                        );
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
