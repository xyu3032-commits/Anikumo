import 'package:cached_network_image/cached_network_image.dart';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/pages/search/circle_search_picker.dart';
import 'package:anikumo/services/search/circle_selection.dart';
import 'package:anikumo/services/search/image_search.dart';
import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/format.dart';

/// Batch 309 (#2): 以图搜番 — pick a screenshot, upload
/// it to the public scene-search service (the privacy
/// note says so up front), and list the matched work /
/// episode / timestamp / similarity. Tapping a hit
/// resolves the work through Bangumi title search and
/// opens its detail page; when that fails the title is
/// handed back to the search page instead.
Future<void> showImageSearchSheet(
  BuildContext context, {
  required ValueChanged<String> onSearchTitle,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => _ImageSearchSheet(onSearchTitle: onSearchTitle),
  );
}

class _ImageSearchSheet extends StatefulWidget {
  const _ImageSearchSheet({required this.onSearchTitle});

  final ValueChanged<String> onSearchTitle;

  @override
  State<_ImageSearchSheet> createState() => _ImageSearchSheetState();
}

class _ImageSearchSheetState extends State<_ImageSearchSheet> {
  bool _busy = false;
  List<ImageSearchHit>? _hits;
  String? _error;
  Uint8List? _pickedBytes;
  String _pickedName = '';

  bool get _circleEnabled {
    try {
      return GStorage.getSetting(SettingsKeys.imageCircleSearchEnabled);
    } catch (_) {
      return true;
    }
  }

  Future<void> _pick() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final file = picked?.files.singleOrNull;
    final bytes = file?.bytes;
    if (file == null || bytes == null) return;
    if (!_circleEnabled) {
      await _search(bytes, file.name);
      return;
    }
    setState(() {
      _pickedBytes = bytes;
      _pickedName = file.name;
      _error = null;
      _hits = null;
    });
  }

  Future<void> _searchRegion(NormalizedRect rect) async {
    final bytes = _pickedBytes;
    if (bytes == null) return;
    final cropped = cropImageToRect(bytes, rect);
    await _search(cropped ?? bytes, 'circle.jpg');
  }

  Future<void> _search(Uint8List bytes, String filename) async {
    setState(() {
      _busy = true;
      _error = null;
      _hits = null;
    });
    try {
      final hits = await ImageSearchService.searchByImage(
        bytes,
        filename: filename,
      );
      if (mounted) setState(() => _hits = hits);
    } on ImageSearchException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = switch (e.failure) {
          ImageSearchFailure.empty => S.t('没有识别出作品，换一张更清晰的截图试试'),
          ImageSearchFailure.quota => S.t('识别服务额度已用完，请稍后再试'),
          ImageSearchFailure.badImage => S.t('这张图片无法识别，请换一张截图'),
          ImageSearchFailure.network => S.t('识别服务连不上，请检查网络后重试'),
        };
      });
    } catch (e) {
      AnikumoLogger().w('ImageSearch: failed', error: e);
      if (mounted) {
        setState(() => _error = S.t('识别服务连不上，请检查网络后重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openHit(ImageSearchHit hit) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final page = await BangumiApi.bangumiSearch(
        hit.searchTitle,
        limit: 5,
      ).timeout(const Duration(seconds: 12), onTimeout: () => null);
      final item = page?.items.firstOrNull;
      if (!mounted) return;
      Navigator.of(context).pop();
      if (item != null) {
        context.pushNamed('/info/', arguments: item);
      } else {
        widget.onSearchTitle(hit.searchTitle);
      }
    } catch (e) {
      AnikumoLogger().w('ImageSearch: resolve failed', error: e);
      if (!mounted) return;
      Navigator.of(context).pop();
      widget.onSearchTitle(hit.searchTitle);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hits = _hits;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(S.t('以图搜番'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              S.t('选择一张动漫截图，识别它出自哪部作品的哪一集。图片会上传到识别服务进行匹配，请勿上传隐私图片。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(AnikumoIcons.photo_library_outlined),
              label: Text(S.t('选择截图')),
            ),
            if (_pickedBytes != null && _circleEnabled) ...[
              const SizedBox(height: 12),
              Text(
                S.t('已选择截图，可直接全图搜索，或画圈只搜选中区域。'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              CircleSearchPicker(
                bytes: _pickedBytes!,
                busy: _busy,
                onSearchRegion: (rect) => _searchRegion(rect),
                onSearchFull: () => _search(_pickedBytes!, _pickedName),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 8),
              Center(child: Text(S.t('正在识别…'))),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (hits != null) ...[
              const SizedBox(height: 12),
              ListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final hit in hits)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 72,
                            height: 44,
                            child: hit.previewImageUrl.isEmpty
                                ? const ColoredBox(color: Color(0xFF26222E))
                                : CachedNetworkImage(
                                    imageUrl: hit.previewImageUrl,
                                    // B348b: 72dp preview, display decode.
                                    memCacheWidth:
                                        (72 *
                                                MediaQuery.devicePixelRatioOf(
                                                  context,
                                                ))
                                            .round(),
                                    fit: BoxFit.cover,
                                    errorWidget: (context, _, _) =>
                                        const ColoredBox(
                                          color: Color(0xFF26222E),
                                        ),
                                  ),
                          ),
                        ),
                        title: Text(
                          hit.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            if (hit.episode != null)
                              S.f('第 {} 集', [
                                hit.episode! % 1 == 0
                                    ? hit.episode!.toInt()
                                    : hit.episode,
                              ]),
                            durationToString(
                              Duration(seconds: hit.fromSeconds.round()),
                            ),
                            S.f('相似度 {}%', [
                              (hit.similarity * 100).toStringAsFixed(1),
                            ]),
                          ].join(' · '),
                        ),
                        onTap: _busy ? null : () => _openHit(hit),
                      ),
                ],
              ),
            ],
            ],
            ),
          ),
        ),
      ),
    );
  }
}
