import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import '../../services/novel/novel_vocabulary.dart';

/// B323 (#9): vocabulary book — search, delete, export as text.
class NovelVocabularyPage extends StatefulWidget {
  const NovelVocabularyPage({super.key});

  @override
  State<NovelVocabularyPage> createState() => _NovelVocabularyPageState();
}

class _NovelVocabularyPageState extends State<NovelVocabularyPage> {
  String _query = '';
  bool _busy = false;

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

  @override
  Widget build(BuildContext context) {
    final all = NovelVocabulary.all();
    final entries = NovelVocabulary.search(all, _query);
    final text = NovelVocabulary.exportText(entries);
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('生词本')),
        actions: [
          IconButton(
            tooltip: S.t('复制全部生词'),
            icon: const Icon(Icons.copy),
            onPressed: entries.isEmpty || _busy
                ? null
                : () =>
                      _run(() => Clipboard.setData(ClipboardData(text: text))),
          ),
          IconButton(
            tooltip: S.t('导出生词文本'),
            icon: const Icon(Icons.file_download_outlined),
            onPressed: entries.isEmpty || _busy
                ? null
                : () => _run(() async {
                    await FilePicker.platform.saveFile(
                      dialogTitle: S.t('导出生词文本'),
                      fileName: 'vocabulary.txt',
                      bytes: utf8.encode(text),
                    );
                  }),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              decoration: InputDecoration(
                hintText: S.t('搜索生词'),
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? Center(child: Text(S.t(all.isEmpty ? '还没有生词' : '没有匹配的生词')))
                : ListView.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final e = entries[index];
                      final source = [
                        e.bookTitle,
                        e.chapterTitle,
                      ].where((s) => s.isNotEmpty).join(' · ');
                      return ListTile(
                        title: Text(e.word),
                        subtitle: Text(
                          [
                            if (e.context.isNotEmpty) e.context,
                            if (source.isNotEmpty) source,
                          ].join('\n'),
                        ),
                        isThreeLine: e.context.isNotEmpty,
                        trailing: IconButton(
                          tooltip: S.t('删除'),
                          icon: const Icon(Icons.delete_outline),
                          onPressed: _busy
                              ? null
                              : () =>
                                    _run(() => NovelVocabulary.remove(e.word)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
