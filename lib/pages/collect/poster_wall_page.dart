import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:saver_gallery/saver_gallery.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/share/poster_wall.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 312 (#18): poster-wall long image export.
/// Covers are fetched best-effort (missing covers paint
/// as warm initial tiles); large libraries paginate.
class PosterWallPage extends StatefulWidget {
  const PosterWallPage({super.key});

  @override
  State<PosterWallPage> createState() => _PosterWallPageState();
}

class _PosterWallPageState extends State<PosterWallPage> {
  List<Uint8List> _pages = const [];
  bool _busy = false;

  Future<void> _generate() async {
    setState(() => _busy = true);
    try {
      final collectibles = GStorage.collectibles.values.toList()
        ..sort((a, b) => b.time.compareTo(a.time));
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      final items = <PosterWallItem>[];
      for (final item in collectibles) {
        final work = item.bangumiItem;
        Uint8List? cover;
        final url = work.images['large'] ?? work.images['common'] ?? '';
        if (url.startsWith('http')) {
          try {
            final resp = await dio.get<List<int>>(
              url,
              options: Options(responseType: ResponseType.bytes),
            );
            if (resp.data != null) cover = Uint8List.fromList(resp.data!);
          } catch (_) {}
        }
        items.add(
          PosterWallItem(
            title: work.nameCn.isNotEmpty ? work.nameCn : work.name,
            rating: work.ratingScore,
            coverBytes: cover,
          ),
        );
      }
      final watching = collectibles.where((c) => c.type == 1).length;
      final watched = collectibles.where((c) => c.type == 4).length;
      final pages = <Uint8List>[];
      final chunks = PosterWallLayout.paginate(items);
      for (var i = 0; i < chunks.length; i++) {
        pages.add(
          await PosterWallRenderer.renderPage(
            heading: S.t('我的收藏海报墙'),
            subheading: S.f('共 {} 部 · 在看 {} · 看过 {}{}', [
              items.length,
              watching,
              watched,
              chunks.length > 1 ? ' · ${i + 1}/${chunks.length}' : '',
            ]),
            items: chunks[i],
          ),
        );
      }
      if (mounted) setState(() => _pages = pages);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    var saved = 0;
    for (var i = 0; i < _pages.length; i++) {
      final result = await SaverGallery.saveImage(
        _pages[i],
        fileName:
            'anikumo-poster-wall-${DateTime.now().millisecondsSinceEpoch}-$i.png',
        skipIfExists: false,
      );
      if (result.isSuccess) saved++;
    }
    AnikumoDialog.showToast(
      message: saved == _pages.length ? S.t('已保存到相册') : S.t('保存失败，请检查相册权限'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('收藏海报墙')),
          backgroundColor: ImmersivePalette.background,
          actions: [
            if (_pages.isNotEmpty)
              IconButton(
                tooltip: S.t('保存到相册'),
                icon: const Icon(Icons.download_rounded),
                onPressed: _busy ? null : _save,
              ),
          ],
        ),
        body: _pages.isEmpty
            ? _busy
                  ? const Center(child: CircularProgressIndicator())
                  : GeneralEmptyState(
                      icon: AnikumoIcons.grid_view_rounded,
                      title: S.t('把收藏拼成一张海报墙长图'),
                      actions: [
                        FilledButton(
                          onPressed: _generate,
                          child: Text(S.t('生成海报墙长图')),
                        ),
                      ],
                    )
            : ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _pages.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Image.memory(_pages[index]),
                ),
              ),
      ),
    );
  }
}
