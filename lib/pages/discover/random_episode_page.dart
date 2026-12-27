import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:liuguang_core/liuguang_core.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/bean/widget/fade_slide_in.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/player/history_playback_service.dart';
import 'package:anikumo/services/library/user_library.dart';
import 'package:anikumo/services/player/random_episode.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/constants.dart';

/// Batch 314 (#28): random episode — draw one episode
/// from the user's own shelves (anime 在看/想看 with a
/// playable history source, film favorites) and open
/// it. Anime draws start playback directly through the
/// history resolution path; film draws open the detail
/// page at the drawn work (its episode list lives
/// there, source-dependent).
class RandomEpisodePage extends StatefulWidget {
  const RandomEpisodePage({super.key});

  @override
  State<RandomEpisodePage> createState() => _RandomEpisodePageState();
}

class _PoolEntry {
  const _PoolEntry(
    this.candidate, {
    this.history,
    this.filmItem,
    this.animeItem,
  });

  final RandomCandidate candidate;
  final History? history;
  final MediaItem? filmItem;
  final BangumiItem? animeItem;
}

class _RandomEpisodePageState extends State<RandomEpisodePage> {
  final _random = Random();
  List<_PoolEntry> _pool = const [];
  bool _loading = true;
  RandomZone _zone = RandomZone.all;
  bool _excludeFinished = true;
  _PoolEntry? _current;
  int _episode = 1;
  int _drawCount = 0;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = <_PoolEntry>[];
    try {
      // Anime: collectibles joined with the newest
      // online history per work (the playable source).
      final histories = <int, History>{};
      for (final history in GStorage.histories.values) {
        if (HistoryEntryKind.normalize(history.entryKind) !=
            HistoryEntryKind.online) {
          continue;
        }
        final id = history.bangumiItem.id;
        final existing = histories[id];
        if (existing == null ||
            history.lastWatchTime.isAfter(existing.lastWatchTime)) {
          histories[id] = history;
        }
      }
      for (final collect in GStorage.collectibles.values) {
        final item = collect.bangumiItem;
        final history = histories[item.id];
        entries.add(
          _PoolEntry(
            RandomCandidate(
              zone: 'anime',
              title: bangumiDisplayTitle(item),
              coverUrl: item.images['large'] ?? '',
              episodeCount: item.totalEpisodes,
              collectType: collect.type,
              watchedEpisodes: history?.progresses.keys.toSet() ?? const {},
            ),
            history: history,
            animeItem: item,
          ),
        );
      }
    } catch (_) {}
    try {
      final engine = await VideoEngineService.instance.engine();
      final favorites = await engine.favorites.list();
      for (final favorite in favorites) {
        if (favorite.mediaSnapshot.isEmpty) continue;
        final item = TVSeries.mediaFromJson(favorite.mediaSnapshot);
        entries.add(
          _PoolEntry(
            RandomCandidate(
              zone: 'film',
              title: item.title,
              coverUrl: item.artwork.poster ?? '',
              episodeCount: item is TVSeries ? item.totalEpisodes : 1,
              collectType: 1,
            ),
            filmItem: item,
          ),
        );
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _pool = entries;
      _loading = false;
    });
    _draw();
  }

  void _draw() {
    final byCandidate = {for (final entry in _pool) entry.candidate: entry};
    final draw = RandomEpisodePicker.draw(
      _pool.map((e) => e.candidate).toList(),
      zone: _zone,
      excludeFinished: _excludeFinished,
      random: _random,
    );
    setState(() {
      _current = draw == null ? null : byCandidate[draw.candidate];
      _episode = draw?.episode ?? 1;
      _drawCount += 1;
    });
  }

  Future<void> _open() async {
    final entry = _current;
    if (entry == null || _opening) return;
    if (entry.filmItem != null) {
      context.pushNamed('/film/detail', arguments: entry.filmItem);
      return;
    }
    final history = entry.history;
    if (history == null) {
      // No playable source on record: the detail page
      // is where a source gets picked.
      context.pushNamed('/info/', arguments: entry.animeItem);
      return;
    }
    setState(() => _opening = true);
    try {
      final result = await inject<HistoryPlaybackService>().open(
        history,
        initialEpisode: _episode,
      );
      if (!mounted) return;
      switch (result) {
        case HistoryPlaybackReady(:final args):
          context.pushNamed('/video/', arguments: args);
        case HistoryPlaybackUnavailable(:final reason):
          AnikumoDialog.showToast(message: reason);
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('随机一集'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    final current = _current;
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(title: Text(S.t('随机一集'))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                  StyleString.pagePadding,
                  12,
                  StyleString.pagePadding,
                  StyleString.sectionSpace,
                ),
                children: [
                  SegmentedButton<RandomZone>(
                    segments: [
                      ButtonSegment(
                        value: RandomZone.all,
                        label: Text(S.t('全部')),
                      ),
                      ButtonSegment(
                        value: RandomZone.anime,
                        label: Text(S.t('动漫')),
                      ),
                      ButtonSegment(
                        value: RandomZone.film,
                        label: Text(S.t('影视')),
                      ),
                    ],
                    selected: {_zone},
                    onSelectionChanged: (selection) {
                      setState(() => _zone = selection.first);
                      _draw();
                    },
                  ),
                  SwitchListTile(
                    title: Text(S.t('排除已看完')),
                    value: _excludeFinished,
                    onChanged: (value) {
                      setState(() => _excludeFinished = value);
                      _draw();
                    },
                  ),
                  const SizedBox(height: 8),
                  if (current == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Text(
                        S.t('收藏里还没有可抽的作品，先收藏几部再来'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    )
                  else
                    FadeSlideIn(
                      key: ValueKey(
                        '${current.candidate.title}-$_episode-$_drawCount',
                      ),
                      child: GlassSurface(
                        strong: true,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: StyleString.lgRadius,
                              child: NetworkImgLayer(
                                src: current.candidate.coverUrl,
                                width: double.infinity,
                                height: 220,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              current.candidate.title,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              S.f('抽中第 {} 集', [_episode]),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: ImmersivePalette.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: current == null || _opening ? null : _open,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(S.t('就看这集')),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _draw,
                    icon: const Icon(Icons.casino_outlined),
                    label: Text(S.t('再抽一次')),
                  ),
                ],
              ),
      ),
    );
  }
}
