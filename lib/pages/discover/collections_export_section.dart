import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/share/collections_export.dart';

/// Batch 324 (#11): export four-zone collections as
/// JSON / CSV from the backup page, reusing the same
/// save-file flow as the backup export.
class CollectionsExportSection extends StatefulWidget {
  const CollectionsExportSection({
    super.key,
    this.externalBusy = false,
    this.onBusyChanged,
  });

  /// B376: backup-page-wide busy mutual exclusion.
  final bool externalBusy;
  final void Function(bool busy)? onBusyChanged;

  @override
  State<CollectionsExportSection> createState() =>
      _CollectionsExportSectionState();
}

class _CollectionsExportSectionState
    extends State<CollectionsExportSection> {
  bool _busy = false;
  bool get _effectiveBusy => _busy || widget.externalBusy;

  void _setBusy(bool busy) {
    if (mounted) setState(() => _busy = busy);
    widget.onBusyChanged?.call(busy);
  }

  Future<void> _export({required bool csv}) async {
    if (_effectiveBusy) return;
    _setBusy(true);
    try {
      final rows = await CollectionsExport.gather();
      final content = csv
          ? CollectionsExport.buildCsv(rows)
          : CollectionsExport.buildJson(rows);
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 10)
          .replaceAll('-', '');
      final path = await FilePicker.platform.saveFile(
        dialogTitle: S.t('导出收藏'),
        fileName: 'anikumo-collections-$stamp.${csv ? 'csv' : 'json'}',
        type: FileType.custom,
        allowedExtensions: [csv ? 'csv' : 'json'],
        bytes: utf8.encode(content),
      );
      if (!mounted) return;
      AnikumoDialog.showToast(
        context: context,
        message: path == null
            ? S.t('已取消导出')
            : S.f('已导出 {} 条收藏', [rows.length]),
      );
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(
          context: context,
          message: S.t('导出失败，请稍后重试'),
        );
      }
    } finally {
      _setBusy(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _effectiveBusy ? null : () => _export(csv: false),
          icon: const Icon(AnikumoIcons.download_rounded),
          label: Text(S.t('导出收藏（JSON）')),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _effectiveBusy ? null : () => _export(csv: true),
          icon: const Icon(AnikumoIcons.list_alt_rounded),
          label: Text(S.t('导出收藏（CSV）')),
        ),
      ],
    );
  }
}
