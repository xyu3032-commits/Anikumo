import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import '../../services/novel/novel_highlights.dart';

/// With no book key this page groups every saved excerpt by source-scoped book.
class NovelHighlightsPage extends StatefulWidget {
  const NovelHighlightsPage({super.key, this.bookKey, this.bookTitle});
  final String? bookKey;
  final String? bookTitle;

  @override
  State<NovelHighlightsPage> createState() => _NovelHighlightsPageState();
}

class _NovelHighlightsPageState extends State<NovelHighlightsPage> {
  bool _busy = false;

  String _title(String key, List<NovelHighlight> entries) =>
      widget.bookKey == key && widget.bookTitle != null
      ? widget.bookTitle!
      : entries.firstOrNull?.bookTitle.isNotEmpty == true
      ? entries.first.bookTitle
      : key;

  Map<String, List<NovelHighlight>> _groups() {
    final all = NovelHighlights.all();
    if (widget.bookKey == null) return all;
    return {widget.bookKey!: all[widget.bookKey] ?? []};
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) AnikumoDialog.showToast(message: S.t('操作失败'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// B353 (#19): edit the note on one excerpt; notes
  /// ride along in the compiled export.
  Future<void> _editNote(String key, NovelHighlight h) async {
    final controller = TextEditingController(text: h.note);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('编辑笔记')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 4,
          decoration: InputDecoration(hintText: S.t('写下你的想法…')),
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
    );
    if (saved != true || !mounted) return;
    await _run(() => NovelHighlights.setNote(key, h.id, controller.text));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    final text = [
      for (final e in groups.entries)
        NovelHighlights.exportText(_title(e.key, e.value), e.value),
    ].join('\n\n');
    final hasEntries = groups.values.any((list) => list.isNotEmpty);
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('划线摘抄')),
        actions: [
          IconButton(
            tooltip: S.t('复制全部摘抄'),
            icon: const Icon(Icons.copy),
            onPressed: !hasEntries || _busy
                ? null
                : () =>
                      _run(() => Clipboard.setData(ClipboardData(text: text))),
          ),
          IconButton(
            tooltip: S.t('导出摘抄文本'),
            icon: const Icon(Icons.file_download_outlined),
            onPressed: !hasEntries || _busy
                ? null
                : () => _run(() async {
                    await FilePicker.platform.saveFile(
                      dialogTitle: S.t('导出摘抄文本'),
                      fileName: 'notes.txt',
                      bytes: utf8.encode(text),
                    );
                  }),
          ),
        ],
      ),
      body: !hasEntries
          ? Center(child: Text(S.t('还没有划线摘抄')))
          : ListView(
              children: [
                for (final e in groups.entries) ...[
                  if (e.value.isNotEmpty)
                    ListTile(
                      title: Text(
                        _title(e.key, e.value),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  for (final h in e.value)
                    ListTile(
                      title: Text(h.excerpt),
                      subtitle: Text(
                        h.note.isEmpty
                            ? h.chapterTitle
                            : '${h.chapterTitle}\n${S.f('笔记：{}', [h.note])}',
                      ),
                      isThreeLine: h.note.isNotEmpty,
                      onTap: _busy ? null : () => _editNote(e.key, h),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: S.t('复制'),
                            icon: const Icon(Icons.copy),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                    () => Clipboard.setData(
                                      ClipboardData(text: h.excerpt),
                                    ),
                                  ),
                          ),
                          IconButton(
                            tooltip: S.t('删除'),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                    () => NovelHighlights.remove(e.key, h.id),
                                  ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
    );
  }
}
