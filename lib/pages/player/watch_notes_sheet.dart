import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/notes/watch_notes.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';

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
  }) => showModalBottomSheet<void>(
    context: context,
    // B378: immersive dark sheet (colours/theme only).
    backgroundColor: ImmersivePalette.soft,
    isScrollControlled: true,
    builder: (sheetContext) => Theme(
      data: immersiveHomeTheme(Theme.of(sheetContext)),
      child: WatchNotesSheet(
        workKey: workKey,
        workTitle: workTitle,
        episodeLabel: episodeLabel,
        currentSeconds: currentSeconds,
        onSeek: onSeek,
      ),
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
    // B389: guest mode / hidden work — never write.
    if (PrivacyGate.guestMode ||
        PrivacySpace.isHiddenKey(widget.workKey)) {
      return;
    }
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

  /// B389: export this work's notes as a TXT file via
  /// the system save dialog (same FilePicker.saveFile
  /// route as the logs page; the app has no share-sheet
  /// plugin). If saving is unavailable/fails, fall back
  /// to copying and say so.
  Future<void> _exportTxt(List<WatchNote> notes) async {
    final text = WatchNotes.exportText(notes);
    try {
      final now = DateTime.now();
      String pad(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${pad(now.month)}${pad(now.day)}-'
          '${pad(now.hour)}${pad(now.minute)}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('导出笔记 TXT'),
        fileName: 'anikumo-notes-$stamp.txt',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        bytes: utf8.encode(text),
      );
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: path == null ? S.t('已取消导出') : S.t('笔记 TXT 已保存'),
      );
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: S.t('保存文件不可用，笔记已复制，可粘贴到任意地方'),
      );
    }
  }

  Future<void> _copyAll(List<WatchNote> notes) async {
    await Clipboard.setData(
      ClipboardData(text: WatchNotes.exportText(notes)),
    );
    if (!mounted) return;
    AnikumoDialog.showToast(message: S.t('笔记已复制，可粘贴到任意地方'));
  }

  @override
  Widget build(BuildContext context) =>
      // B389: re-evaluate at once if guest mode flips
      // while the sheet is open.
      ValueListenableBuilder<int>(
        valueListenable: PrivacyGate.guestRevision,
        builder: (context, _, child) => _buildSheet(context),
      );

  Widget _buildSheet(BuildContext context) {
    final theme = Theme.of(context);
    // B389: guest mode hides the owner's notes and
    // blocks writing; a privacy-space-hidden work
    // (while locked) likewise shows no notes here.
    final blocked = PrivacyGate.guestMode
        ? S.t('访客模式下不显示机主笔记，也不会保存新笔记')
        : PrivacySpace.isHiddenKey(widget.workKey)
        ? S.t('该作品的笔记已隐藏，解锁隐私空间后可见')
        : null;
    final notes = blocked != null
        ? const <WatchNote>[]
        : WatchNotes.sorted(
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    S.t('观看笔记'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (blocked == null && notes.isNotEmpty) ...[
                  TextButton.icon(
                    onPressed: () => _exportTxt(notes),
                    icon: const Icon(
                      AnikumoIcons.file_download_outlined,
                      size: 18,
                    ),
                    label: Text(S.t('导出 TXT')),
                  ),
                  TextButton.icon(
                    onPressed: () => _copyAll(notes),
                    icon: const Icon(
                      AnikumoIcons.content_copy_rounded,
                      size: 18,
                    ),
                    label: Text(S.t('复制')),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (blocked != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  blocked,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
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
                      leading: const Icon(Icons.bookmark_border_rounded),
                      title: Text(note.text),
                      subtitle: Text(
                        '${note.episodeLabel} · ${note.positionLabel}',
                      ),
                      trailing: IconButton(
                        tooltip: S.t('删除'),
                        icon: const Icon(AnikumoIcons.delete_outline_rounded),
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
          ],
        ),
      ),
    );
  }
}
