import 'package:flutter/material.dart';
import 'package:liuguang_models/liuguang_models.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/discover/collect_insights_loader.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/collect/collect_insights.dart';
import 'package:anikumo/services/cross_zone/favorite_tags.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B381 (#6-#10): 收藏整理 — duplicate merge preview,
/// tag/status/rating filter, calendar conflicts,
/// unified timeline and cross-zone grouping over the
/// four zones' local favorites. Hidden works stay out
/// while the privacy space is locked.
class CollectInsightsPage extends StatefulWidget {
  const CollectInsightsPage({super.key});

  @override
  State<CollectInsightsPage> createState() => _CollectInsightsPageState();
}

class _CollectInsightsPageState extends State<CollectInsightsPage> {
  List<WorkRef> _refs = const [];
  List<TimelineEvent> _events = const [];
  List<({String title, int weekday})> _slots = const [];
  final _filterTags = <String>{};
  final _filterStatuses = <int>{};
  double _minRating = 0;
  int _threshold = 3;

  @override
  void initState() {
    super.initState();
    _threshold = GStorage.getSetting(SettingsKeys.calendarConflictThreshold);
    _load();
  }

  Future<void> _load() async {
    final data = await loadCollectInsights();
    if (mounted) {
      setState(() {
        _refs = data.refs;
        _events = data.events;
        _slots = data.slots;
      });
    }
  }

  String _refLine(DuplicateGroup group, WorkRef ref) {
    // B387 (#8): year + source distinguish same-title
    // copies (remakes, different sources) before merging.
    return [
      S.t(ref.key == group.keeper.key ? '保留' : '移除'),
      ref.title,
      if (ref.year != null) S.f('{} 年', [ref.year]) else S.t('年份未知'),
      if (ref.source.isNotEmpty) S.f('来源：{}', [ref.source]) else S.t('来源未知'),
      if (ref.episode > 0) S.f('第 {} 集', [ref.episode]),
    ].join(' · ');
  }

  Future<void> _merge(DuplicateGroup group) async {
    final ok = await AnikumoDialog.show<bool>(
      immersive: true,
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('合并重复收藏')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.f('保留「{}」，移除其余 {} 条；标签、状态与进度取合并后的最优值并写回保留项，进度记录本身不删除。', [
                  group.keeper.title,
                  group.extras.length,
                ]),
              ),
              const SizedBox(height: 8),
              for (final ref in group.refs) Text(_refLine(group, ref)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                AnikumoDialog.dismiss(context: dialogContext, popWith: false),
            child: Text(S.t('取消')),
          ),
          TextButton(
            onPressed: () =>
                AnikumoDialog.dismiss(context: dialogContext, popWith: true),
            child: Text(S.t('确认合并')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // B387 (#8): write the merged progress/episode count
    // back onto the keeper FIRST; if that fails nothing
    // is removed and no success is reported.
    try {
      await _writeBackProgress(group);
      var tags = FavoriteTags.load();
      for (final tag in group.mergedTags) {
        tags = FavoriteTags.withTag(tags, group.keeper.key, tag, true);
      }
      await FavoriteTags.save(tags);
    } catch (_) {
      await _load();
      if (mounted) {
        AnikumoDialog.showToast(context: context, message: S.t('操作失败'));
      }
      return;
    }
    var removed = 0;
    var failed = 0;
    for (final extra in group.extras) {
      try {
        if (await _removeExtra(extra)) {
          removed++;
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
    }
    await _load();
    if (!mounted) return;
    // B387 (#8): success only when every extra is really
    // gone (film extras used to fall through the switch
    // and still report success).
    AnikumoDialog.showToast(
      context: context,
      message: failed == 0
          ? S.t('已合并重复收藏')
          : removed > 0
          ? S.f('已合并 {} 条，{} 条合并失败，请重试', [removed, failed])
          : S.t('操作失败'),
    );
  }

  /// Removes one extra and verifies it is really gone.
  Future<bool> _removeExtra(WorkRef extra) async {
    switch (extra.zone) {
      case 'anime':
        final id = int.parse(extra.key.split(':').last);
        await GStorage.deleteCollectible(id);
        return GStorage.collectibles.get(id) == null &&
            GStorage.collectibles.get(id.toString()) == null;
      case 'manga':
        final fav = MangaLibraryStore.loadFavorites()
            .where((f) => FavoriteTags.mangaKey(f.key) == extra.key)
            .firstOrNull;
        if (fav != null) await MangaLibraryStore.toggleFavorite(fav);
        return MangaLibraryStore.loadFavorites().every(
          (f) => FavoriteTags.mangaKey(f.key) != extra.key,
        );
      case 'novel':
        final rest = NovelLibraryStore.loadFavorites()
            .where((i) => FavoriteTags.novelKey(i.storageKey) != extra.key)
            .toList();
        await NovelLibraryStore.saveFavorites(rest);
        return NovelLibraryStore.loadFavorites().every(
          (i) => FavoriteTags.novelKey(i.storageKey) != extra.key,
        );
      case 'film':
        final mediaId = extra.key.substring('film:'.length);
        final engine = await VideoEngineService.instance.engine();
        await engine.favorites.remove(mediaId);
        return await engine.favorites.get(mediaId) == null;
      default:
        return false;
    }
  }

  static int _labelNumber(String? label) {
    if (label == null) return 0;
    final match = RegExp(r'\d+').firstMatch(label);
    return match == null ? 0 : int.tryParse(match.group(0)!) ?? 0;
  }

  /// B387 (#8): the group's furthest progress and episode
  /// count are written onto the keeper's own records, so
  /// removing the extras cannot lose where the user got to.
  Future<void> _writeBackProgress(DuplicateGroup group) async {
    switch (group.keeper.zone) {
      case 'anime':
        final keeperId = int.parse(group.keeper.key.split(':').last);
        final current =
            GStorage.collectibles.get(keeperId) ??
            GStorage.collectibles.get(keeperId.toString());
        if (current is! CollectedBangumi) throw StateError('keeper');
        if (group.mergedStatus > 0) current.type = group.mergedStatus;
        if (group.mergedTotalEpisodes > current.bangumiItem.totalEpisodes) {
          current.bangumiItem.totalEpisodes = group.mergedTotalEpisodes;
        }
        await GStorage.collectibles.delete(keeperId.toString());
        await GStorage.putCollectible(current);
        // Transplant each extra's history rows onto the
        // keeper (same source adapter), unioning per-
        // episode progress; extra rows themselves stay.
        final extraIds = {
          for (final e in group.extras) int.parse(e.key.split(':').last),
        };
        final writes = <String, History>{};
        for (final row in GStorage.histories.values) {
          if (!extraIds.contains(row.bangumiItem.id)) continue;
          final key = History.scopedKey(
            row.adapterName,
            current.bangumiItem,
            row.entryKind,
          );
          final existing = writes[key] ?? GStorage.histories.get(key);
          final progresses = <int, Progress>{...?existing?.progresses};
          for (final entry in row.progresses.entries) {
            final old = progresses[entry.key];
            if (old == null ||
                entry.value.updatedAtMs > old.updatedAtMs ||
                (entry.value.updatedAtMs == old.updatedAtMs &&
                    entry.value.progress > old.progress)) {
              progresses[entry.key] = entry.value;
            }
          }
          final furthest =
              existing == null ||
              row.lastWatchEpisode > existing.lastWatchEpisode ||
              (row.lastWatchEpisode == existing.lastWatchEpisode &&
                  row.lastWatchTime.isAfter(existing.lastWatchTime));
          final merged = History(
            current.bangumiItem,
            furthest ? row.lastWatchEpisode : existing.lastWatchEpisode,
            row.adapterName,
            existing == null ||
                    row.lastWatchTime.isAfter(existing.lastWatchTime)
                ? row.lastWatchTime
                : existing.lastWatchTime,
            furthest ? row.lastSrc : existing.lastSrc,
            furthest ? row.lastWatchEpisodeName : existing.lastWatchEpisodeName,
            entryKind: row.entryKind,
            episodePageUrl: furthest
                ? row.episodePageUrl
                : existing.episodePageUrl,
          )..progresses = progresses;
          writes[key] = merged;
        }
        if (writes.isNotEmpty) {
          await GStorage.histories.putAll(writes);
          await GStorage.histories.flush();
        }
      case 'manga':
        final keeper = MangaLibraryStore.loadFavorites()
            .where((f) => FavoriteTags.mangaKey(f.key) == group.keeper.key)
            .firstOrNull;
        if (keeper == null) throw StateError('keeper');
        final progress = MangaLibraryStore.loadProgressMap();
        MangaProgress? best;
        for (final ref in group.refs) {
          final p = progress[ref.key.substring('manga:'.length)];
          if (p == null) continue;
          if (best == null ||
              _labelNumber(p.chapterLabel) > _labelNumber(best.chapterLabel) ||
              (_labelNumber(p.chapterLabel) ==
                      _labelNumber(best.chapterLabel) &&
                  p.page > best.page)) {
            best = p;
          }
        }
        final own = progress[keeper.key];
        if (best != null &&
            best.key != keeper.key &&
            (own == null ||
                _labelNumber(best.chapterLabel) >
                    _labelNumber(own.chapterLabel) ||
                (_labelNumber(best.chapterLabel) ==
                        _labelNumber(own.chapterLabel) &&
                    best.page > own.page))) {
          await MangaLibraryStore.recordProgress(
            MangaProgress(
              mangaId: keeper.id,
              mangaTitle: keeper.title,
              coverUrl: keeper.coverUrl,
              chapterId: best.chapterId,
              chapterLabel: best.chapterLabel,
              page: best.page,
              totalPages: best.totalPages,
              updatedAtMs: best.updatedAtMs > (own?.updatedAtMs ?? 0)
                  ? best.updatedAtMs
                  : own!.updatedAtMs,
              mangaSource: keeper.source,
            ),
          );
        }
      case 'novel':
        final keeper = NovelLibraryStore.loadFavorites()
            .where(
              (i) => FavoriteTags.novelKey(i.storageKey) == group.keeper.key,
            )
            .firstOrNull;
        if (keeper == null) throw StateError('keeper');
        final progress = NovelLibraryStore.loadProgressMap();
        NovelProgress? best;
        for (final ref in group.refs) {
          final p = progress[ref.key.substring('novel:'.length)];
          if (p != null &&
              (best == null || p.chapterIndex > best.chapterIndex)) {
            best = p;
          }
        }
        final own = progress[keeper.storageKey];
        if (best != null &&
            best.item.storageKey != keeper.storageKey &&
            (own == null || best.chapterIndex > own.chapterIndex)) {
          await NovelLibraryStore.recordProgress(
            NovelProgress(
              item: keeper,
              chapterIndex: best.chapterIndex,
              chapterTitle: best.chapterTitle,
              updatedAt: best.updatedAt > (own?.updatedAt ?? 0)
                  ? best.updatedAt
                  : own!.updatedAt,
            ),
          );
        }
      case 'film':
        final keeperId = group.keeper.key.substring('film:'.length);
        final engine = await VideoEngineService.instance.engine();
        final ids = {
          for (final ref in group.refs) ref.key.substring('film:'.length),
        };
        PlaybackHistory? best;
        PlaybackHistory? ownSameEpisode;
        for (final h in await engine.history.list(limit: 1000)) {
          if (!ids.contains(h.mediaId)) continue;
          if (best == null ||
              _labelNumber(h.episodeId) > _labelNumber(best.episodeId) ||
              (_labelNumber(h.episodeId) == _labelNumber(best.episodeId) &&
                  h.progress > best.progress)) {
            best = h;
          }
        }
        if (best == null || best.mediaId == keeperId) return;
        ownSameEpisode = await engine.history.get(
          keeperId,
          episodeId: best.episodeId,
        );
        if (ownSameEpisode != null &&
            ownSameEpisode.progress >= best.progress) {
          return;
        }
        await engine.history.record(
          PlaybackHistory(
            mediaId: keeperId,
            episodeId: best.episodeId,
            title: group.keeper.title,
            position: best.position,
            duration: best.duration,
            lastPlayedAt: best.lastPlayedAt,
            playerKernelId: best.playerKernelId,
            completed: best.completed,
          ),
        );
      default:
        throw StateError('zone');
    }
  }

  @override
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('收藏整理'), builder: _buildGuarded);

  Widget _section(ThemeData theme, String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          if (children.isEmpty)
            Text(S.t('暂无'), style: theme.textTheme.bodyMedium)
          else
            ...children,
        ],
      ),
    );
  }

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final duplicates = findDuplicates(_refs);
          final allTags = FavoriteTags.allTags(FavoriteTags.load());
          final filtered = filterWorks(
            _refs,
            WorkFilter(
              tags: _filterTags,
              statuses: _filterStatuses,
              minRating: _minRating,
            ),
          );
          final conflicts = findCalendarConflicts(
            slots: _slots,
            from: DateTime.now(),
            threshold: _threshold,
          );
          final timeline = buildUnifiedTimeline(_events, limit: 30);
          final cross = groupCrossZone(_refs);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('收藏整理')),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  _section(theme, S.t('重复收藏'), [
                    for (final group in duplicates)
                      ListTile(
                        title: Text(group.title),
                        subtitle: Text(
                          S.f('{} 条 · 保留进度最远一条', [group.refs.length]),
                        ),
                        trailing: TextButton(
                          onPressed: () => _merge(group),
                          child: Text(S.t('合并')),
                        ),
                      ),
                  ]),
                  _section(theme, S.t('标签筛选'), [
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final tag in allTags)
                          FilterChip(
                            label: Text(tag),
                            selected: _filterTags.contains(tag),
                            onSelected: (on) => setState(
                              () => on
                                  ? _filterTags.add(tag)
                                  : _filterTags.remove(tag),
                            ),
                          ),
                        for (final (value, label) in [
                          (1, '在看'),
                          (2, '想看'),
                          (4, '看过'),
                        ])
                          FilterChip(
                            label: Text(S.t(label)),
                            selected: _filterStatuses.contains(value),
                            onSelected: (on) => setState(
                              () => on
                                  ? _filterStatuses.add(value)
                                  : _filterStatuses.remove(value),
                            ),
                          ),
                        for (final rating in [7.0, 8.0, 9.0])
                          FilterChip(
                            label: Text('≥$rating'),
                            selected: _minRating == rating,
                            onSelected: (on) =>
                                setState(() => _minRating = on ? rating : 0),
                          ),
                      ],
                    ),
                    for (final ref in filtered.take(30))
                      ListTile(
                        title: Text(ref.title),
                        subtitle: Text(
                          '${ref.zone}${ref.tags.isEmpty ? '' : ' · ${ref.tags.join(' ')}'}',
                        ),
                      ),
                  ]),
                  _section(theme, S.t('同日更新冲突'), [
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final n in [2, 3, 4, 5])
                          ChoiceChip(
                            label: Text(S.f('{} 部起提醒', [n])),
                            selected: _threshold == n,
                            onSelected: (_) async {
                              setState(() => _threshold = n);
                              await GStorage.putSetting(
                                SettingsKeys.calendarConflictThreshold,
                                n,
                              );
                            },
                          ),
                      ],
                    ),
                    Text(
                      S.t('按在看作品的放送星期估算未来两周；实际更新时间以源站为准。'),
                      style: theme.textTheme.bodySmall,
                    ),
                    for (final conflict in conflicts)
                      ListTile(
                        title: Text(
                          '${conflict.day.month}/${conflict.day.day} · ${conflict.titles.length}',
                        ),
                        subtitle: Text(conflict.titles.join('、')),
                      ),
                  ]),
                  _section(theme, S.t('作品时间线'), [
                    for (final event in timeline)
                      ListTile(
                        title: Text(event.title),
                        subtitle: Text(
                          '${event.at.month}/${event.at.day} · ${event.zone} · ${event.detail}',
                        ),
                      ),
                  ]),
                  _section(theme, S.t('跨区同名作品'), [
                    for (final group in cross)
                      ListTile(
                        title: Text(group.title),
                        subtitle: Text(group.zones.join(' / ')),
                      ),
                  ]),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
