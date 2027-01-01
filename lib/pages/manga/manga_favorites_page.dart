import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/tap_debouncer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/theme/violet_glass.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/bean/widget/motion_kit.dart';
import 'package:anikumo/pages/manga/manga_title_import_sheet.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/services/manga/manga_api.dart';
import 'package:anikumo/services/manga/js/manga_ui_gateway.dart';
import 'package:anikumo/services/manga/local_manga_source.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/bean/widget/offline_mode_banner.dart';
import 'package:anikumo/services/download/offline_mode.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_update_alerts.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// 收藏 tab — favorites grid with batch-15 upgrades: update
/// badges （追新）, sorting + pinning, and a multi-select manage
/// mode (long-press).
class MangaFavoritesTab extends StatefulWidget {
  const MangaFavoritesTab({super.key});

  @override
  State<MangaFavoritesTab> createState() => _MangaFavoritesTabState();
}

class _MangaFavoritesTabState extends State<MangaFavoritesTab> {
  MangaFavoriteSort _sort = MangaFavoriteSort.recentRead;
  Set<String>? _selection;
  Map<String, int> _updates = const {};
  bool _checking = false;
  bool _checkedOnce = false;
  Set<String> _downloadedKeys = const {};

  @override
  void initState() {
    super.initState();
    // Batch 37: rebuild when the library changes — this tab
    // stays mounted in the zone's cross-fade stack, and a
    // favorite added on a detail page never appeared here
    // until the app restarted.
    MangaLibraryStore.revision.addListener(_onLibraryChanged);
    PrivacySpace.revision.addListener(_onLibraryChanged);
    PrivacyGate.guestRevision.addListener(_onLibraryChanged);
    MangaDownloadStore.loadIndex()
        .then((entries) {
          if (mounted) {
            setState(
              () => _downloadedKeys = {
                for (final e in entries) '${e.source}:${e.mangaId}',
              },
            );
          }
        })
        .catchError((_) {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_checkedOnce) {
        _checkedOnce = true;
        _checkUpdates();
      }
    });
  }

  @override
  void dispose() {
    MangaLibraryStore.revision.removeListener(_onLibraryChanged);
    PrivacySpace.revision.removeListener(_onLibraryChanged);
    PrivacyGate.guestRevision.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _checkUpdates() async {
    if (_checking) return;
    final favorites = MangaLibraryStore.loadFavorites();
    if (favorites.isEmpty) return;
    setState(() => _checking = true);
    // B422: local books have no updates to check and a
    // disabled source stays quiet; this background check
    // also runs dialog-suppressed so a source captcha
    // prompt cannot pop over the favorites grid.
    final targets = [
      for (final f in favorites)
        if (f.source != LocalMangaSource.sourceId &&
            !MangaSources.isDisabled(f.source))
          f,
    ].take(24).toList();
    if (targets.isEmpty) {
      if (mounted) setState(() => _checking = false);
      return;
    }
    final current = <String, int>{};
    // Small concurrency: chunks of 3 chapter-list fetches.
    for (var i = 0; i < targets.length; i += 3) {
      final chunk = targets.skip(i).take(3);
      await Future.wait([
        for (final favorite in chunk)
          () async {
            try {
              final chapters = await MangaUiGateway.runSuppressed(
                () => MangaApi.fetchChapters(
                  MangaItem(
                    id: favorite.id,
                    title: favorite.title,
                    description: '',
                    coverUrl: favorite.coverUrl,
                    author: '',
                    status: '',
                    year: null,
                    tags: const [],
                    source: favorite.source,
                  ),
                  fresh: true,
                ),
              );
              if (chapters.isNotEmpty) {
                current[favorite.key] = chapters.length;
              }
            } catch (_) {
              // A failed fetch just skips this favorite.
            }
          }(),
      ]);
    }
    if (!mounted) return;
    final known = MangaExtrasStore.loadKnownChapterCounts();
    // First-seen favorites become baselines, not "updates".
    final merged = {...known};
    for (final entry in current.entries) {
      merged.putIfAbsent(entry.key, () => entry.value);
    }
    await MangaExtrasStore.saveKnownChapterCounts(merged);
    if (!mounted) return;
    final updates = mangaUpdatesFor(known, current);
    setState(() {
      _updates = updates;
      _checking = false;
    });
    // B361 (#51): threshold-aware update alerts.
    final titles = {for (final f in favorites) f.key: f.title};
    await MangaUpdateAlerts.onUpdates(
      updates,
      titleOf: (key) => titles[key] ?? key,
    );
  }

  Future<void> _deleteSelected() async {
    final selection = _selection;
    if (selection == null || selection.isEmpty) return;
    final remaining = [
      for (final f in MangaLibraryStore.loadFavorites())
        if (!selection.contains(f.key)) f,
    ];
    await GStorage.putSetting(
      SettingsKeys.mangaFavoritesJson,
      MangaLibraryCodec.encodeFavorites(remaining),
    );
    if (!mounted) return;
    setState(() => _selection = null);
    AnikumoDialog.showToast(message: S.f('已删除 {} 本', [selection.length]));
  }

  Future<void> _pinSelected() async {
    final selection = _selection;
    if (selection == null || selection.isEmpty) return;
    final pinned = {...MangaExtrasStore.loadPinned()};
    final allPinned = selection.every(pinned.contains);
    if (allPinned) {
      pinned.removeAll(selection);
    } else {
      pinned.addAll(selection);
    }
    await MangaExtrasStore.savePinned(pinned);
    if (!mounted) return;
    setState(() => _selection = null);
    AnikumoDialog.showToast(message: allPinned ? S.t('已取消置顶') : S.t('已置顶'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // B375: guest mode hides manga favorites.
    if (PrivacyGate.guestMode) {
      return SafeArea(child: Center(child: Text(S.t('访客模式下收藏已隐藏'))));
    }
    final favorites = [
      for (final f in MangaLibraryStore.loadFavorites())
        // B372 (#27): privacy-space works hidden until unlock.
        if (!PrivacySpace.isHiddenKey('manga:${f.key}') &&
            OfflineMode.visible(
              offline: OfflineMode.enabled,
              downloaded: f.source == 'local' || _downloadedKeys.contains(f.key),
            ))
          f,
    ];
    final pinned = MangaExtrasStore.loadPinned();
    final sorted = sortFavorites(
      favorites,
      pinned: pinned,
      progress: MangaLibraryStore.loadProgressMap(),
      ratings: MangaExtrasStore.loadRatings(),
      mode: _sort,
    );
    final columns = GStorage.getSetting(SettingsKeys.mangaGridColumns);
    final selecting = _selection != null;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          OfflineModeBanner(onChanged: () => setState(() {})),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
            child: selecting
                ? Row(
                    children: [
                      Text(
                        S.f('已选 {} 本', [_selection!.length]),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(() {
                          _selection = {for (final f in sorted) f.key};
                        }),
                        child: Text(S.t('全选')),
                      ),
                      IconButton(
                        icon: const Icon(AnikumoIcons.push_pin_outlined),
                        tooltip: S.t('置顶/取消置顶'),
                        onPressed: _pinSelected,
                      ),
                      IconButton(
                        icon: const Icon(AnikumoIcons.delete_outline),
                        tooltip: S.t('删除所选'),
                        onPressed: _deleteSelected,
                      ),
                      IconButton(
                        icon: const Icon(AnikumoIcons.close),
                        tooltip: S.t('取消'),
                        onPressed: () => setState(() => _selection = null),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Container(
                        width: 4,
                        height: 24,
                        decoration: BoxDecoration(
                          gradient: VioletGlass.gradient,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        S.t('收藏'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        S.f('{} 本', [favorites.length]),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                      if (_updates.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Chip(
                          label: Text(S.f('{} 部有更新', [_updates.length])),
                          visualDensity: VisualDensity.compact,
                          side: BorderSide.none,
                          backgroundColor: theme.colorScheme.primaryContainer,
                        ),
                      ],
                      const Spacer(),
                      if (_checking)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        IconButton(
                          icon: const Icon(AnikumoIcons.update_rounded),
                          tooltip: S.t('检查更新'),
                          onPressed: _checkUpdates,
                        ),
                      // Batch 279 (#11): title-list import.
                      IconButton(
                        icon: const Icon(AnikumoIcons.upload_outlined),
                        tooltip: S.t('导入清单'),
                        onPressed: () => runMangaTitleImport(context),
                      ),
                      PopupMenuButton<MangaFavoriteSort>(
                        icon: const Icon(AnikumoIcons.sort_rounded),
                        tooltip: S.t('排序'),
                        initialValue: _sort,
                        onSelected: (mode) => setState(() => _sort = mode),
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: MangaFavoriteSort.recentRead,
                            child: Text(S.t('最近在读')),
                          ),
                          PopupMenuItem(
                            value: MangaFavoriteSort.title,
                            child: Text(S.t('标题')),
                          ),
                          PopupMenuItem(
                            value: MangaFavoriteSort.rating,
                            child: Text(S.t('我的评分')),
                          ),
                          PopupMenuItem(
                            value: MangaFavoriteSort.addedOrder,
                            child: Text(S.t('收藏顺序')),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: favorites.isEmpty
                ? GeneralEmptyState(
                    icon: AnikumoIcons.collections_bookmark_outlined,
                    title: S.t('还没有收藏，在详情页点 ♥ 就会出现在这里'),
                    actions: [
                      FilledButton(
                        onPressed: () => context.pushNamed('/manga/'),
                        child: Text(S.t('去漫画专区')),
                      ),
                    ],
                  )
                : GridView.builder(
                    scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                    padding: const EdgeInsets.fromLTRB(
                      StyleString.pagePadding,
                      8,
                      StyleString.pagePadding,
                      StyleString.sectionSpace,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.52,
                    ),
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final favorite = sorted[index];
                      final item = MangaItem(
                        id: favorite.id,
                        title: favorite.title,
                        description: '',
                        coverUrl: favorite.coverUrl,
                        author: '',
                        status: '',
                        year: null,
                        tags: const [],
                        source: favorite.source,
                        headers: favorite.headers,
                        coverTransformOf: favorite.coverTransformOf,
                      );
                      final selected =
                          _selection?.contains(favorite.key) ?? false;
                      final newChapters = _updates[favorite.key];
                      return RepaintBoundary(
                        child: ScaleIn(
                          delay: Duration(milliseconds: (index % 8) * 30),
                          child: GestureDetector(
                            onLongPress: () => setState(() {
                              _selection = {...?_selection, favorite.key};
                            }),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: MangaRailCard(
                                    item: item,
                                    width: double.infinity,
                                    onTap: () {
                                      if (_selection != null) {
                                        setState(() {
                                          if (selected) {
                                            _selection!.remove(favorite.key);
                                          } else {
                                            _selection!.add(favorite.key);
                                          }
                                        });
                                        return;
                                      }
                                      if (TapDebouncer.accept(
                                        'manga:${item.source}:${item.id}',
                                      )) {
                                        context
                                            .pushNamed(
                                              '/manga/detail',
                                              arguments: item,
                                            )
                                            .then(
                                              (_) => mounted
                                                  ? setState(() {})
                                                  : null,
                                            );
                                      }
                                    },
                                  ),
                                ),
                                if (pinned.contains(favorite.key))
                                  const Positioned(
                                    top: 6,
                                    left: 6,
                                    child: ScaleIn(
                                      child: Icon(
                                        AnikumoIcons.push_pin_rounded,
                                        size: 16,
                                        color: Colors.white,
                                        shadows: [
                                          Shadow(
                                            color: Colors.black54,
                                            blurRadius: 4,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                if (newChapters != null)
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        S.f('+{} 话', [newChapters]),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color:
                                                  theme.colorScheme.onPrimary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ),
                                if (selecting)
                                  Positioned(
                                    bottom: 34,
                                    right: 4,
                                    child: Icon(
                                      selected
                                          ? AnikumoIcons.check_circle_rounded
                                          : AnikumoIcons.radio_button_unchecked,
                                      color: selected
                                          ? theme.colorScheme.primary
                                          : Colors.white70,
                                      size: 24,
                                    ),
                                  ),
                              ],
                            ),
                          ),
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
