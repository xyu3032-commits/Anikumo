import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/guest_temp_favorites.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B383 (#19): guest temporary favorites — what the guest
/// collected during guest mode, kept apart from the
/// owner's collectibles. Export writes
/// `title<TAB>zone<TAB>type` per line (B387); the
/// migration assistant reads that shape back, importing
/// the anime rows with their collect type intact.
class GuestTempFavoritesPage extends StatefulWidget {
  const GuestTempFavoritesPage({super.key});

  @override
  State<GuestTempFavoritesPage> createState() => _GuestTempFavoritesPageState();
}

class _GuestTempFavoritesPageState extends State<GuestTempFavoritesPage> {
  List<GuestTempFavorite> _items = GuestTempFavorites.items();

  Future<void> _export() async {
    if (_items.isEmpty) return;
    final path = await FilePicker.platform.saveFile(
      dialogTitle: S.t('导出访客临时收藏'),
      fileName: 'anikumo-guest-favorites.txt',
      type: FileType.custom,
      allowedExtensions: const ['txt'],
      bytes: utf8.encode(GuestTempFavorites.exportTxt(_items)),
    );
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: path == null ? S.t('已取消导出') : S.t('已导出，可在迁移助手中导入'),
    );
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: Text(S.t('清空访客临时收藏？')),
          content: Text(S.t('只清这份临时清单，不影响机主的收藏。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(S.t('清空')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await GuestTempFavorites.clear();
    if (mounted) setState(() => _items = const []);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: ImmersivePalette.background,
          appBar: AppBar(
            backgroundColor: ImmersivePalette.background,
            foregroundColor: ImmersivePalette.ink,
            title: Text(S.t('访客临时收藏')),
            actions: [
              IconButton(
                icon: const Icon(Icons.ios_share_rounded),
                tooltip: S.t('导出访客临时收藏'),
                onPressed: _items.isEmpty ? null : _export,
              ),
              IconButton(
                icon: const Icon(Icons.delete_sweep_outlined),
                tooltip: S.t('清空'),
                onPressed: _items.isEmpty ? null : _clear,
              ),
            ],
          ),
          body: _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      S.t('访客模式下收藏的作品会记在这里，不会进入机主的收藏，可导出带走。'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: ImmersivePalette.muted),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (context, i) {
                    final item = _items[i];
                    return ListTile(
                      title: Text(
                        item.title,
                        style: const TextStyle(color: ImmersivePalette.ink),
                      ),
                      subtitle: Text(
                        // B387 (#12): zone + collect type.
                        '${S.t(switch (item.zone) {
                          'manga' => '漫画区',
                          'novel' => '小说区',
                          'film' => '影视区',
                          _ => '动漫区',
                        })} · ${item.type}',
                        style: const TextStyle(
                          color: ImmersivePalette.muted,
                          fontSize: 12,
                        ),
                      ),
                      trailing: IconButton(
                        tooltip: S.t('移除'),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: ImmersivePalette.muted,
                        ),
                        onPressed: () async {
                          await GuestTempFavorites.deleteKey(item.uniqueKey);
                          if (mounted) {
                            setState(() => _items = GuestTempFavorites.items());
                          }
                        },
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
