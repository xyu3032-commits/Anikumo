import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B351 (#12): cross-zone continue timeline — one mixed
/// list of anime/film/manga/novel progress, newest first,
/// grouped today / yesterday / earlier, filterable by
/// zone. Tapping an entry opens that zone's own detail
/// page, whose continue button resumes playback/reading
/// (chapter lists are fetched there, so direct-to-reader
/// from here would need a second fetch path per zone).
class CrossZoneContinuePage extends StatefulWidget {
  const CrossZoneContinuePage({super.key});

  @override
  State<CrossZoneContinuePage> createState() => _CrossZoneContinuePageState();
}

class _CrossZoneContinuePageState extends State<CrossZoneContinuePage> {
  List<ContinueEntry> _entries = const [];
  bool _loaded = false;
  String _zone = 'all';

  static const _zones = <(String, String)>[
    ('all', '全部'),
    ('anime', '动漫区'),
    ('film', '影视区'),
    ('manga', '漫画区'),
    ('novel', '小说区'),
  ];

  @override
  void initState() {
    super.initState();
    PrivacySpace.revision.addListener(_reload);
    PrivacyGate.guestRevision.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    PrivacySpace.revision.removeListener(_reload);
    PrivacyGate.guestRevision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    CrossZoneLibrary.continueEntries(perZoneCap: 20, totalCap: 60).then((
      entries,
    ) {
      if (mounted) {
        setState(() {
          _entries = entries;
          _loaded = true;
        });
      }
    });
  }

  static IconData _zoneIcon(String zone) => switch (zone) {
    'manga' => AnikumoIcons.auto_stories_rounded,
    'novel' => AnikumoIcons.menu_book_rounded,
    'film' => AnikumoIcons.movie_rounded,
    _ => AnikumoIcons.smart_display_rounded,
  };

  static String _zoneLabel(String zone) => switch (zone) {
    'manga' => '漫画区',
    'novel' => '小说区',
    'film' => '影视区',
    _ => '动漫区',
  };

  String _relativeTime(int updatedAtMs) {
    final diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(updatedAtMs),
    );
    if (diff.inMinutes < 1) return S.t('刚刚');
    if (diff.inMinutes < 60) return S.f('{} 分钟前', [diff.inMinutes]);
    if (diff.inHours < 24) return S.f('{} 小时前', [diff.inHours]);
    return S.f('{} 天前', [diff.inDays]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = immersiveHomeTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Scaffold(
        appBar: AppBar(title: Text(S.t('继续观看 · 全部专区'))),
        body: _body(theme),
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (PrivacyGate.guestMode) {
      return Center(child: Text(S.t('访客模式下不显示继续观看')));
    }
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final visible = filterContinueByZone(_entries, _zone);
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              for (final (zone, label) in _zones) ...[
                ChoiceChip(
                  label: Text(S.t(label)),
                  selected: _zone == zone,
                  onSelected: (_) => setState(() => _zone = zone),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text(S.t('暂无继续观看记录')))
              : _timeline(theme, visible),
        ),
      ],
    );
  }

  Widget _timeline(ThemeData theme, List<ContinueEntry> visible) {
    final now = DateTime.now();
    final bucketLabels = [S.t('今天'), S.t('昨天'), S.t('更早')];
    final children = <Widget>[];
    var lastBucket = -1;
    for (final entry in visible) {
      final bucket = continueTimelineBucket(entry.updatedAtMs, now);
      if (bucket != lastBucket) {
        lastBucket = bucket;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
            child: Text(
              bucketLabels[bucket],
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.outline,
              ),
            ),
          ),
        );
      }
      children.add(_row(theme, entry));
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }

  Widget _row(ThemeData theme, ContinueEntry entry) {
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 48,
          height: 64,
          child: entry.coverUrl.isEmpty
              ? ColoredBox(
                  color: theme.colorScheme.surfaceContainerHigh,
                  child: Icon(_zoneIcon(entry.zone)),
                )
              : CachedNetworkImage(
                  imageUrl: entry.coverUrl,
                  memCacheWidth: (48 * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => ColoredBox(
                    color: theme.colorScheme.surfaceContainerHigh,
                    child: Icon(_zoneIcon(entry.zone)),
                  ),
                ),
        ),
      ),
      title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          S.t(_zoneLabel(entry.zone)),
          if (entry.subtitle.isNotEmpty) entry.subtitle,
          _relativeTime(entry.updatedAtMs),
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: entry.progress == null
          ? const Icon(AnikumoIcons.play_circle_rounded)
          : SizedBox(
              width: 44,
              child: LinearProgressIndicator(
                value: entry.progress!.clamp(0.0, 1.0),
              ),
            ),
      onTap: () => entry.open(context),
    );
  }
}
