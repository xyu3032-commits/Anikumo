import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../bean/dialog/dialog.dart';
import '../../services/i18n/app_strings.dart';
import '../../services/novel/novel_fonts.dart';
import '../../services/ui/immersive_home.dart';

class NovelFontsPage extends StatefulWidget {
  const NovelFontsPage({super.key});
  @override
  State<NovelFontsPage> createState() => _NovelFontsPageState();
}

class _NovelFontsPageState extends State<NovelFontsPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('字体操作失败，请选择有效的 ttf/otf 文件'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _run(() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['ttf', 'otf'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes =
        file.bytes ??
        (file.path == null ? null : await File(file.path!).readAsBytes());
    if (bytes == null) throw const FormatException('Unreadable font');
    final font = await NovelFonts.importBytes(file.name, bytes);
    await NovelFonts.select(font.family);
  });

  @override
  Widget build(BuildContext context) {
    final selected = NovelFonts.selected;
    // B378: direct push from the novel zone (bypasses the
    // zone route wrapper) — immersive shell (B377 shape).
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: ImmersivePalette.background,
          foregroundColor: ImmersivePalette.ink,
          title: Text(S.t('小说正文字体')),
          actions: [
            IconButton(
              tooltip: S.t('导入字体'),
              icon: const Icon(Icons.add),
              onPressed: _busy ? null : _import,
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(S.t('默认字体')),
                trailing: selected.isEmpty ? const Icon(Icons.check) : null,
                onTap: _busy ? null : () => _run(() => NovelFonts.select('')),
              ),
              for (final font in NovelFonts.list())
                ListTile(
                  title: Text(font.name),
                  leading: selected == font.family
                      ? const Icon(Icons.check)
                      : null,
                  onTap: _busy
                      ? null
                      : () => _run(() => NovelFonts.select(font.family)),
                  trailing: IconButton(
                    tooltip: S.t('删除'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _busy
                        ? null
                        : () => _run(() => NovelFonts.remove(font.id)),
                  ),
                ),
              if (_busy) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}
