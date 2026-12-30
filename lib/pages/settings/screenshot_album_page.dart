import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/screenshot_album.dart';

/// B354 (#24): screenshot / quote-card album —
/// grouped by work, tap for a full view, long-press
/// (or the select button) for batch export/delete.
/// Deletes only remove the album copy, never the
/// file the user exported themselves.
class ScreenshotAlbumPage extends StatefulWidget {
  const ScreenshotAlbumPage({super.key});

  @override
  State<ScreenshotAlbumPage> createState() => _ScreenshotAlbumPageState();
}

class _ScreenshotAlbumPageState extends State<ScreenshotAlbumPage> {
  List<ScreenshotAlbumEntry> _entries = const [];
  final Set<String> _selected = {};
  bool _busy = false;

  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _entries = ScreenshotAlbum.loadIndex();
  }

  Future<File?> _file(ScreenshotAlbumEntry entry) =>
      ScreenshotAlbum.fileFor(entry);

  Future<void> _exportSelected() async {
    final destination = await FilePicker.platform.getDirectoryPath(
      dialogTitle: S.t('选择截图保存文件夹'),
      lockParentWindow: true,
    );
    if (destination == null || !mounted) return;
    setState(() => _busy = true);
    var done = 0;
    for (final entry in _entries.where((e) => _selected.contains(e.id))) {
      final file = await _file(entry);
      if (file == null) continue;
      try {
        await file.copy('$destination/${entry.fileName}');
        done++;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selected.clear();
    });
    AnikumoDialog.showToast(context: context, message: S.f('已导出 {} 张', [done]));
  }

  Future<void> _deleteSelected() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('删除所选截图？')),
        content: Text(S.f('将删除相册里的 {} 张（你自己导出的文件不受影响）。', [_selected.length])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    await ScreenshotAlbum.deleteEntries(Set.of(_selected));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selected.clear();
      _entries = ScreenshotAlbum.loadIndex();
    });
  }

  void _open(ScreenshotAlbumEntry entry) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                child: FutureBuilder<File?>(
                  future: _file(entry),
                  builder: (context, snapshot) {
                    // B379: loading used to render as
                    // "file missing" until the future landed.
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.all(48),
                        child: CircularProgressIndicator(),
                      );
                    }
                    final file = snapshot.data;
                    if (file == null || snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(S.t('图片文件已不在本机')),
                      );
                    }
                    return Image.file(
                      file,
                      fit: BoxFit.contain,
                      loadingBuilder: (context, child, progress) =>
                          progress == null
                          ? child
                          : const Padding(
                              padding: EdgeInsets.all(48),
                              child: CircularProgressIndicator(),
                            ),
                      errorBuilder: (context, error, stack) => Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(S.t('图片文件已不在本机')),
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '${entry.title} ${entry.episode} · '
                '${entry.kind == 'quote' ? S.t('台词卡') : S.t('截图')}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(ScreenshotAlbumEntry entry) {
    final selected = _selected.contains(entry.id);
    return GestureDetector(
      onTap: () {
        if (_selecting) {
          setState(() {
            selected ? _selected.remove(entry.id) : _selected.add(entry.id);
          });
        } else {
          _open(entry);
        }
      },
      onLongPress: () => setState(() => _selected.add(entry.id)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          FutureBuilder<File?>(
            future: _file(entry),
            builder: (context, snapshot) {
              // B379: loading is not broken — spinner
              // placeholder until the file resolves, and
              // again while the image itself decodes.
              if (snapshot.connectionState != ConnectionState.done) {
                return const ColoredBox(
                  color: Color(0xFF22242C),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }
              final file = snapshot.data;
              if (file == null || snapshot.hasError) {
                return const ColoredBox(
                  color: Color(0xFF22242C),
                  child: Icon(AnikumoIcons.broken_image_outlined),
                );
              }
              return Image.file(
                file,
                fit: BoxFit.cover,
                cacheWidth: 360,
                loadingBuilder: (context, child, progress) => progress == null
                    ? child
                    : const ColoredBox(
                        color: Color(0xFF22242C),
                        child: Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
                errorBuilder: (context, error, stack) => const ColoredBox(
                  color: Color(0xFF22242C),
                  child: Icon(AnikumoIcons.broken_image_outlined),
                ),
              );
            },
          ),
          if (entry.kind == 'quote')
            Positioned(
              left: 6,
              bottom: 6,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    S.t('台词卡'),
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ),
          if (selected)
            const Positioned(
              right: 6,
              top: 6,
              child: Icon(
                AnikumoIcons.check_circle_rounded,
                color: Colors.amber,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = ScreenshotAlbumCodec.groupByWork(
      _entries,
      untitledLabel: S.t('未命名作品'),
    );
    return SettingsDetailScaffold(
      title: Text(
        _selecting ? S.f('已选 {} 张', [_selected.length]) : S.t('截图相册'),
      ),
      body: _entries.isEmpty
          ? GeneralEmptyState(
              icon: AnikumoIcons.photo_library_outlined,
              title: S.t('还没有截图，播放时保存的截图和台词卡会出现在这里'),
            )
          : Column(
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _busy ? null : _exportSelected,
                          icon: const Icon(AnikumoIcons.download_outlined),
                          label: Text(S.t('批量导出')),
                        ),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _deleteSelected,
                          icon: const Icon(AnikumoIcons.delete_outline),
                          label: Text(S.t('批量删除')),
                        ),
                        TextButton(
                          onPressed: () => setState(_selected.clear),
                          child: Text(S.t('取消选择')),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final group in groups.entries) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '${group.key} · ${group.value.length}',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                childAspectRatio: 16 / 10,
                              ),
                          itemCount: group.value.length,
                          itemBuilder: (context, i) => _thumb(group.value[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
