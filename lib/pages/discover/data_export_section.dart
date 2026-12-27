import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/share/data_export.dart';

/// B363 (#57): full viewing-data export on the backup
/// page — history / favorites / progress from all four
/// zones as CSV or JSON, saved to a file or copied.
class DataExportSection extends StatefulWidget {
  const DataExportSection({
    super.key,
    this.externalBusy = false,
    this.onBusyChanged,
  });

  /// B376: backup-page-wide busy mutual exclusion.
  final bool externalBusy;
  final void Function(bool busy)? onBusyChanged;

  @override
  State<DataExportSection> createState() => _DataExportSectionState();
}

class _DataExportSectionState extends State<DataExportSection> {
  bool _busy = false;
  bool get _effectiveBusy => _busy || widget.externalBusy;

  void _setBusy(bool busy) {
    if (mounted) setState(() => _busy = busy);
    widget.onBusyChanged?.call(busy);
  }

  Future<void> _run(Future<void> Function(List<DataExportRow>) action) async {
    if (_effectiveBusy) return;
    _setBusy(true);
    try {
      final rows = await DataExport.gather();
      await action(rows);
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('导出失败，请稍后重试'));
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _save({required bool csv}) => _run((rows) async {
    final content = csv
        ? DataExport.buildCsv(rows)
        : DataExport.buildJson(rows);
    final stamp = DateTime.now()
        .toIso8601String()
        .substring(0, 10)
        .replaceAll('-', '');
    final path = await FilePicker.platform.saveFile(
      dialogTitle: S.t('导出观影数据'),
      fileName: 'anikumo-data-$stamp.${csv ? 'csv' : 'json'}',
      type: FileType.custom,
      allowedExtensions: [csv ? 'csv' : 'json'],
      bytes: utf8.encode(content),
    );
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: path == null ? S.t('已取消导出') : S.f('已导出 {} 条记录', [rows.length]),
    );
  });

  Future<void> _copy() => _run((rows) async {
    await Clipboard.setData(ClipboardData(text: DataExport.buildJson(rows)));
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: S.f('已复制 {} 条记录（JSON）', [rows.length]),
    );
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          S.t('观影数据全量导出'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          S.t('四区的历史、收藏与进度导出为一个文件，不含账号与密钥。'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _effectiveBusy ? null : () => _save(csv: false),
          icon: const Icon(AnikumoIcons.download_rounded),
          label: Text(S.t('导出全部数据（JSON）')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _effectiveBusy ? null : () => _save(csv: true),
          icon: const Icon(AnikumoIcons.list_alt_rounded),
          label: Text(S.t('导出全部数据（CSV）')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _effectiveBusy ? null : _copy,
          icon: const Icon(AnikumoIcons.content_copy_rounded),
          label: Text(S.t('复制全部数据（JSON）')),
        ),
      ],
    );
  }
}
