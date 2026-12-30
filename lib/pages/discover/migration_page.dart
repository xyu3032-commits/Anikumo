import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/collect/migration_import.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/anilist_list_sync.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B373 (#33): migration assistant.
///
/// Paste or pick another tracker's export (JSON / CSV /
/// TXT), preview strict title matches against Bangumi,
/// then confirm. Unmatched titles are listed and
/// skipped — never shelved as a guess. Existing local
/// collectibles keep their local type.
class MigrationPage extends StatefulWidget {
  const MigrationPage({super.key});

  @override
  State<MigrationPage> createState() => _MigrationPageState();
}

class _Row {
  _Row(this.entry);
  final MigrationEntry entry;
  BangumiItem? match;
  bool alreadyCollected = false;
  bool checked = true;

  /// B375 (#10): the search itself failed (network),
  /// as opposed to searched-but-no-strict-match.
  bool searchFailed = false;
}

class _MigrationPageState extends State<MigrationPage> {
  final _textController = TextEditingController();
  List<_Row> _rows = [];
  String _summary = '';
  bool _busy = false;

  /// B376: counted progress + cooperative cancel for the
  /// preview match loop and the import loop. Cancel is
  /// checked between entries; the in-flight search/write
  /// finishes, then the loop stops and reports counts.
  int _done = 0;
  int _total = 0;
  bool _cancelRequested = false;

  /// B375 (#10): bumped when the text changes so a
  /// preview of stale text cannot land afterwards.
  int _previewGeneration = 0;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'csv', 'txt'],
        withData: true,
      );
      final file = result?.files.singleOrNull;
      if (file == null) return;
      final bytes =
          file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null || !mounted) return;
      _previewGeneration++;
      setState(() {
        _rows = [];
        _summary = '';
      });
      _textController.text = utf8.decode(bytes, allowMalformed: true);
      await _preview();
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('读取文件失败，请改用粘贴文本'));
      }
    }
  }

  Future<void> _preview() async {
    if (_busy) return;
    final generation = ++_previewGeneration;
    final parsed = parseMigrationText(_textController.text);
    if (parsed.entries.isEmpty) {
      setState(() {
        _rows = [];
        _summary = S.t('没有解析到条目：支持 JSON 数组、带标题列的 CSV、一行一部的 TXT');
      });
      return;
    }
    setState(() {
      _busy = true;
      _done = 0;
      _total = parsed.entries.length;
      _cancelRequested = false;
      _rows = [];
      _summary = S.f('解析到 {} 条，正在匹配…', [parsed.entries.length]);
    });
    try {
      final localIds = {
        for (final c in GStorage.collectibles.values) c.bangumiItem.id,
      };
      final rows = <_Row>[];
      var cancelled = false;
      for (final entry in parsed.entries) {
        if (generation != _previewGeneration) return;
        if (_cancelRequested) {
          cancelled = true;
          break;
        }
        final row = _Row(entry);
        try {
          final page = await BangumiApi.bangumiSearch(entry.title, limit: 10);
          if (page == null) {
            // bangumiSearch swallows errors into null;
            // that is a failed search, not "no match".
            row.searchFailed = true;
          } else {
            final wanted = normalizeAnilistTitle(entry.title);
            for (final item in page.items) {
              if (normalizeAnilistTitle(item.name) == wanted ||
                  normalizeAnilistTitle(item.nameCn) == wanted) {
                row.match = item;
                break;
              }
            }
          }
        } catch (_) {
          row.searchFailed = true;
        }
        row.alreadyCollected =
            row.match != null && localIds.contains(row.match!.id);
        row.checked = row.match != null && !row.alreadyCollected;
        rows.add(row);
        if (mounted && generation == _previewGeneration) {
          setState(() {
            _rows = List.of(rows);
            _done = rows.length;
          });
        }
      }
      if (!mounted || generation != _previewGeneration) return;
      final matched = rows.where((r) => r.match != null).length;
      final searchFailed = rows.where((r) => r.searchFailed).length;
      final unmatched = rows.length - matched - searchFailed;
      var summary = S.f('匹配 {} / {} 条，未匹配 {} 条，搜索失败 {} 条将跳过，丢弃无效行 {} 条', [
        matched,
        rows.length,
        unmatched,
        searchFailed,
        parsed.droppedRows,
      ]);
      if (parsed.truncatedRows > 0) {
        summary += S.f('；超过 {} 条上限，已截断 {} 条未导入', [
          migrationEntryCap,
          parsed.truncatedRows,
        ]);
      }
      if (parsed.duplicateRows > 0) {
        summary += S.f('；重复标题已合并 {} 条', [parsed.duplicateRows]);
      }
      if (cancelled) {
        summary = S.f('已取消匹配：已处理 {}/{} 条。', [rows.length, _total]) + summary;
      }
      setState(() => _summary = summary);
    } finally {
      // B375 (#10): busy always resets, even on error
      // or when the text changed mid-preview. B376:
      // progress/cancel state resets with it.
      if (mounted) {
        setState(() {
          _busy = false;
          _cancelRequested = false;
        });
      }
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    final selected = _rows.where((r) => r.checked && r.match != null).toList();
    if (selected.isEmpty) return;
    setState(() {
      _busy = true;
      _done = 0;
      _total = selected.length;
      _cancelRequested = false;
    });
    var imported = 0;
    var cancelled = false;
    var failed = 0;
    var skipped = 0;
    try {
      for (final row in selected) {
        if (_cancelRequested) {
          cancelled = true;
          break;
        }
        final item = row.match!;
        if (mounted) setState(() => _done++);
        if (GStorage.collectibles.values.any(
          (c) => c.bangumiItem.id == item.id,
        )) {
          skipped++;
          continue;
        }
        try {
          await GStorage.putCollectible(
            CollectedBangumi(item, DateTime.now(), row.entry.localType),
          );
        } catch (_) {
          failed++;
          continue;
        }
        try {
          await GStorage.appendCollectChange(
            bangumiId: item.id,
            action: 1,
            type: row.entry.localType,
          );
        } catch (_) {
          // The collectible landed; only the change log
          // missed it. Counted as imported below.
        }
        imported++;
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _cancelRequested = false;
        });
      }
    }
    if (!mounted) return;
    setState(() {
      // B375 (#10): partial imports say so, with counts.
      // B376: a cancelled import says so too.
      _summary =
          (cancelled ? S.f('已取消导入（已处理 {}/{} 条）。', [_done, _total]) : '') +
          S.f('导入完成：成功 {} 条，失败 {} 条，跳过（已收藏）{} 条', [imported, failed, skipped]);
      for (final row in _rows) {
        if (row.match != null &&
            GStorage.collectibles.values.any(
              (c) => c.bangumiItem.id == row.match!.id,
            )) {
          row.alreadyCollected = true;
          row.checked = false;
        }
      }
    });
  }

  String _typeLabel(int type) => switch (type) {
    1 => S.t('在看'),
    3 => S.t('搁置'),
    4 => S.t('看过'),
    5 => S.t('抛弃'),
    _ => S.t('想看'),
  };

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('迁移助手'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(title: Text(S.t('迁移助手'))),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              S.t(
                '导入其他追番应用导出的数据：JSON 数组、带标题列的 CSV 或一行一部的 TXT。按标题严格匹配，匹配不上跳过不猜。',
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _textController,
              enabled: !_busy,
              onChanged: (_) {
                // B375 (#10): editing the text invalidates
                // the old preview — importing from it
                // would shelve titles no longer on screen.
                _previewGeneration++;
                if (_rows.isNotEmpty || _summary.isNotEmpty) {
                  setState(() {
                    _rows = [];
                    _summary = '';
                  });
                }
              },
              minLines: 4,
              maxLines: 8,
              decoration: InputDecoration(
                hintText: S.t('粘贴导出文本，或点下方选择文件'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _preview,
                  icon: const Icon(Icons.search_rounded),
                  label: Text(S.t('解析并预览匹配')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickFile,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(S.t('选择文件')),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: _total == 0 ? null : _done / _total,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      S.f('处理中 {}/{}', [_done, _total]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _cancelRequested
                        ? null
                        : () => setState(() => _cancelRequested = true),
                    child: Text(_cancelRequested ? S.t('正在取消…') : S.t('取消')),
                  ),
                ],
              ),
            ],
            if (_summary.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(_summary, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 8),
            for (final row in _rows)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: row.checked,
                onChanged: row.match == null || row.alreadyCollected || _busy
                    ? null
                    : (value) => setState(() => row.checked = value ?? false),
                title: Text(row.entry.title),
                subtitle: Text(
                  row.searchFailed
                      ? S.t('搜索失败，将跳过，可稍后重新预览')
                      : row.match == null
                      ? S.t('未匹配到，将跳过')
                      : row.alreadyCollected
                      ? S.t('已在收藏中，保留本地状态')
                      : '${row.match!.nameCn.isEmpty ? row.match!.name : row.match!.nameCn}'
                            ' · ${_typeLabel(row.entry.localType)}'
                            '${row.entry.statusAssumed ? S.t('（状态未识别，按想看）') : ''}',
                ),
              ),
            if (_rows.any((r) => r.checked)) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _import,
                icon: const Icon(Icons.download_done_rounded),
                label: Text(
                  S.f('确认导入 {} 条', [_rows.where((r) => r.checked).length]),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
