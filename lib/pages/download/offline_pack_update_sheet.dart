import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:anikumo/services/download/offline_pack.dart';
import 'package:anikumo/services/download/offline_pack_update.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/skip_subscription.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B395 (#37): offline-pack update sheet. The index
/// address is user-supplied; checking is read-only and
/// a pack zip is downloaded only from its explicit
/// button, then imported through the normal path.
Map<String, Set<int>> localCompletedEpisodes(Iterable<DownloadRecord> records) {
  return {
    for (final record in records)
      record.key: {
        for (final ep in record.episodes.values)
          if (ep.status == DownloadStatus.completed) ep.episodeNumber,
      },
  };
}

Future<void> showOfflinePackUpdateSheet(
  BuildContext context, {
  required Iterable<DownloadRecord> records,
  required VoidCallback onImported,
}) {
  final theme = Theme.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: theme.colorScheme.surface,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _UpdateSheet(records: records, onImported: onImported),
  );
}

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet({required this.records, required this.onImported});

  final Iterable<DownloadRecord> records;
  final VoidCallback onImported;

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  late final TextEditingController _controller;
  bool _busy = false;
  List<OfflinePackUpdate>? _updates;
  String? _downloadingKey;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: OfflinePackUpdateCheck.url);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy) return;
    final raw = _controller.text.trim();
    if (raw.isNotEmpty && SkipSubscription.normalizeUrl(raw) == null) {
      AnikumoDialog.showToast(message: S.t('地址无效，需要 http 或 https 链接'));
      return;
    }
    setState(() => _busy = true);
    await OfflinePackUpdateCheck.saveUrl(raw);
    final updates = await OfflinePackUpdateCheck.check(
      localCompletedEpisodes(widget.records),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _updates = updates;
    });
    if (updates == null) {
      AnikumoDialog.showToast(message: S.t('检查失败，请确认地址与网络'));
    }
  }

  Future<void> _downloadAndImport(OfflinePackUpdate update) async {
    if (_downloadingKey != null) return;
    // B396 (#9): explicit confirmation before any
    // download/import — checking the index never
    // pulls a pack by itself.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('下载并导入')),
        content: Text(
          S.f('下载并更新《{}》？新增 {} 集，导入后会合并到本机下载记录。', [
            update.entry.name.isEmpty
                ? '#${update.entry.bangumiId}'
                : update.entry.name,
            update.newEpisodes.length,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('确认')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _downloadingKey = update.entry.key);
    File? temp;
    try {
      temp = File(
        '${Directory.systemTemp.path}/anikumo-pack-'
        '${DateTime.now().millisecondsSinceEpoch}.zip',
      );
      // B396 (#9): connect timeout, overall deadline
      // and a hard size cap — an index pointing at an
      // endless/huge body must not fill the disk.
      final cancel = CancelToken();
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
          followRedirects: true,
          maxRedirects: 3,
        ),
      );
      await dio
          .download(
            update.entry.packUrl,
            temp.path,
            cancelToken: cancel,
            onReceiveProgress: (received, total) {
              if (received > OfflinePackUpdateCheck.maxPackBytes ||
                  total > OfflinePackUpdateCheck.maxPackBytes) {
                cancel.cancel('pack too large');
              }
            },
          )
          .timeout(
            OfflinePackUpdateCheck.packDownloadTimeout,
            onTimeout: () {
              cancel.cancel('pack download timeout');
              throw StateError('pack download timeout');
            },
          );
      if (await temp.length() > OfflinePackUpdateCheck.maxPackBytes) {
        throw StateError('pack too large');
      }
      // B396 (#9): manifest identity must match the
      // confirmed index entry (work id + plugin
      // name) before anything is imported.
      final peeked = OfflinePack.peekManifest(temp);
      if (peeked == null) {
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('离线包无效'));
        }
        return;
      }
      if (!OfflinePackUpdateCheck.packMatchesEntry(
        update.entry,
        manifestBangumiId: peeked.bangumiId,
        manifestPluginName: peeked.pluginName,
      )) {
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('离线包与索引不一致，已拒绝导入'));
        }
        return;
      }
      final base = await DownloadDirectoryService().getDownloadDirectory();
      final manifest = await OfflinePack.import(temp, downloadBase: base);
      if (!mounted) return;
      if (manifest == null) {
        AnikumoDialog.showToast(message: S.t('离线包无效'));
        return;
      }
      widget.onImported();
      AnikumoDialog.showToast(
        message: S.f('已导入《{}》{} 集', [
          manifest.bangumiName,
          manifest.episodes.length,
        ]),
      );
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('下载或导入失败，请稍后重试'));
      }
    } finally {
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {}
      if (mounted) setState(() => _downloadingKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final updates = _updates;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          children: [
            Text(S.t('离线包更新检查'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                hintText: 'https://example.com/packs.json',
                helperText: S.t('索引地址由你自己填写，应用不内置任何离线包源'),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(S.t('打开下载页时自动检查')),
              subtitle: Text(S.t('每天最多自动检查一次，只读索引不下载')),
              value: OfflinePackUpdateCheck.autoCheck,
              onChanged: (value) async {
                await GStorage.putSetting(
                  SettingsKeys.offlinePackUpdateAutoCheck,
                  value,
                );
                if (mounted) setState(() {});
              },
            ),
            FilledButton(
              onPressed: _busy ? null : _check,
              child: Text(_busy ? S.t('检查中…') : S.t('立即检查')),
            ),
            const SizedBox(height: 12),
            if (updates != null && updates.isEmpty) Text(S.t('离线包都是最新，没有新集数')),
            for (final update in updates ?? const <OfflinePackUpdate>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  update.entry.name.isEmpty
                      ? '#${update.entry.bangumiId}'
                      : update.entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  update.isNewWork
                      ? S.f('新作品，共 {} 集', [update.newEpisodes.length])
                      : S.f('新增 {} 集：{}', [
                          update.newEpisodes.length,
                          update.newEpisodes.take(12).join(', '),
                        ]),
                ),
                trailing: update.entry.packUrl.isEmpty
                    ? Text(S.t('索引未给下载地址'), style: theme.textTheme.bodySmall)
                    : FilledButton.tonal(
                        onPressed: _downloadingKey == null
                            ? () => _downloadAndImport(update)
                            : null,
                        child: Text(
                          _downloadingKey == update.entry.key
                              ? S.t('下载中…')
                              : S.t('下载并导入'),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}
