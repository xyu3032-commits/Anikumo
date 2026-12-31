import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/collect_button.dart';
import 'package:anikumo/bean/widget/zone_switcher.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/discover/cross_zone_continue_page.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/utils/title_text.dart';

/// Batch 290: scheme-1 「沉浸海报流」 home widgets —
/// full-bleed hero, then horizontal rails （继续观看
/// 16:9 cards, 本日榜单 rank cards, 热门番组 2:3
/// posters) on the scoped dark palette. Data comes
/// from the page's existing sources; nothing here
/// fetches.

String immersiveItemTitle(BangumiItem item) =>
    cleanTitleText(item.nameCn.isNotEmpty ? item.nameCn : item.name);

/// B416: decode scale for blurred backdrops. A sigma-28
/// blur destroys all detail, so decoding (and rasterizing
/// the blur) at full display size was pure waste — the
/// hero backdrop alone held a full-screen bitmap and
/// re-rasterized on scroll. Quarter size = 1/16 the
/// pixels, sigma scaled down to match, visually identical
/// under the dark scrim.
const double kBackdropDecodeScale = 0.25;

class BlurredBackdrop extends StatelessWidget {
  const BlurredBackdrop({
    super.key,
    required this.src,
    this.fallbackSrc,
    required this.width,
    required this.height,
    required this.sigma,
  });

  final String src;
  final String? fallbackSrc;
  final double width;
  final double height;
  final double sigma;

  @override
  Widget build(BuildContext context) {
    final smallW = (width * kBackdropDecodeScale).clamp(24.0, width);
    final smallH = (height * kBackdropDecodeScale).clamp(24.0, height);
    return RepaintBoundary(
      child: SizedBox(
        width: width,
        height: height,
        child: FittedBox(
          fit: BoxFit.fill,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: sigma * kBackdropDecodeScale,
              sigmaY: sigma * kBackdropDecodeScale,
            ),
            child: NetworkImgLayer(
              src: src,
              fallbackSrc: fallbackSrc,
              width: smallW,
              height: smallH,
            ),
          ),
        ),
      ),
    );
  }
}

String _zoneLabel(String zone) => switch (zone) {
  'manga' => '漫画区',
  'novel' => '小说区',
  'film' => '影视区',
  _ => '动漫区',
};

IconData _zoneIcon(String zone) => switch (zone) {
  'manga' => AnikumoIcons.auto_stories_rounded,
  'novel' => AnikumoIcons.menu_book_rounded,
  'film' => AnikumoIcons.movie_rounded,
  _ => AnikumoIcons.smart_display_rounded,
};

/// Section title row on the dark home.
class ImmersiveSectionHeader extends StatelessWidget {
  const ImmersiveSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: ImmersivePalette.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// The full-bleed hero: cover, bottom gradient into
/// the page background, zone row overlaid at the top,
/// title / meta / actions at the bottom. Tapping the
/// cover or the primary button follows the existing
/// detail route; the collect square (anime only)
/// reuses the app-wide collect-type menu.
class ImmersiveHero extends StatelessWidget {
  const ImmersiveHero({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.kicker,
    required this.meta,
    required this.actionLabel,
    required this.onPrimary,
    this.fallbackCoverUrl,
    this.collectItem,
    this.topTrailing,
    this.currentZone = AppZone.anime,
  });

  final String title;
  final String coverUrl;
  final String? fallbackCoverUrl;
  final String kicker;
  final String meta;
  final String actionLabel;
  final VoidCallback onPrimary;

  /// Non-null only for anime heroes; other zones have
  /// their own favorite flows on their detail pages.
  final BangumiItem? collectItem;

  /// Optional overlay at the hero's top-right (the
  /// home page parks its tag switcher here).
  final Widget? topTrailing;

  /// Batch 302: the zone this hero sits in (the zone
  /// row marks it current; other zones' homes reuse
  /// the same hero).
  final AppZone currentZone;

  @override
  Widget build(BuildContext context) {
    // Batch 308: no real poster — never blow the
    // placeholder paw up into the main visual (device
    // screenshot). Compact text card instead.
    if (!immersiveCoverUsable(coverUrl) &&
        !immersiveCoverUsable(fallbackCoverUrl)) {
      return _compactHero(context);
    }
    final width = MediaQuery.sizeOf(context).width;
    final height = immersiveHeroHeight(width);
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Batch 302: portrait covers stretched full-bleed
          // cropped into a giant face. Blurred backdrop +
          // centered 2:3 poster instead, for every zone.
          GestureDetector(
            onTap: onPrimary,
            child: Stack(
              fit: StackFit.expand,
              children: [
                BlurredBackdrop(
                  src: coverUrl,
                  fallbackSrc: fallbackCoverUrl,
                  width: width,
                  height: height,
                  sigma: 28,
                ),
                const ColoredBox(color: Color(0x590B0B10)),
                // B340: poster sits high and a touch smaller
                // so the kicker/title/meta block below never
                // overlaps the artwork (device screenshot:
                // title ran into the poster edge).
                Align(
                  alignment: const Alignment(0, -0.72),
                  child: Builder(
                    builder: (context) {
                      final poster = immersiveHeroPosterSize(width, height);
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: NetworkImgLayer(
                          src: coverUrl,
                          fallbackSrc: fallbackCoverUrl,
                          width: poster.width * 0.9,
                          height: poster.height * 0.9,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.38, 0.72, 1],
                  colors: [
                    Color(0x730B0B10),
                    Color(0x1A0B0B10),
                    Color(0xB30B0B10),
                    ImmersivePalette.background,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 6,
            left: 20,
            right: 20,
            child: Row(
              children: [
                for (final zone in orderedZones())
                  Padding(
                    padding: const EdgeInsets.only(right: 22),
                    child: _ZoneTab(zone: zone, current: currentZone),
                  ),
                const Spacer(),
                ?topTrailing,
              ],
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 18,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 16,
                      height: 1,
                      color: ImmersivePalette.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      kicker,
                      style: const TextStyle(
                        color: ImmersivePalette.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 3,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2,
                    height: 1.15,
                    shadows: kImmersiveTextShadows,
                  ),
                ),
                if (immersiveSafeMeta(meta).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    immersiveSafeMeta(meta),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFC9C4CE),
                      fontSize: 13,
                      shadows: kImmersiveTextShadows,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: onPrimary,
                        icon: const Icon(
                          AnikumoIcons.play_arrow_rounded,
                          size: 20,
                        ),
                        label: Text(
                          actionLabel,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: ImmersivePalette.accent,
                          foregroundColor: ImmersivePalette.onAccent,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                      ),
                    ),
                    if (collectItem != null) ...[
                      const SizedBox(width: 10),
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: const Color(0x14FFFFFF),
                          border: Border.all(color: const Color(0x3DFFFFFF)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: CollectButton(
                          bangumiItem: collectItem!,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Batch 308: poster-less hero — zone row, kicker,
  /// title, human meta and the primary action on a
  /// soft card. No placeholder artwork at any size.
  Widget _compactHero(BuildContext context) {
    final safeMeta = immersiveSafeMeta(meta);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (final zone in orderedZones())
                Padding(
                  padding: const EdgeInsets.only(right: 22),
                  child: _ZoneTab(zone: zone, current: currentZone),
                ),
              const Spacer(),
              ?topTrailing,
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
            decoration: BoxDecoration(
              color: ImmersivePalette.soft,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF2C2C36)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 16,
                      height: 1,
                      color: ImmersivePalette.accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      kicker,
                      style: const TextStyle(
                        color: ImmersivePalette.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 3,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ImmersivePalette.ink,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                    height: 1.2,
                  ),
                ),
                if (safeMeta.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    safeMeta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: onPrimary,
                        icon: const Icon(
                          AnikumoIcons.play_arrow_rounded,
                          size: 20,
                        ),
                        label: Text(
                          actionLabel,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: ImmersivePalette.accent,
                          foregroundColor: ImmersivePalette.onAccent,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                      ),
                    ),
                    if (collectItem != null) ...[
                      const SizedBox(width: 10),
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: const Color(0x14FFFFFF),
                          border: Border.all(color: const Color(0x3DFFFFFF)),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: CollectButton(
                          bangumiItem: collectItem!,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One zone name in the hero's top row. The anime
/// zone is current (accent underline); the others
/// jump through the established zone routes.
class _ZoneTab extends StatelessWidget {
  const _ZoneTab({required this.zone, required this.current});

  final AppZone zone;
  final AppZone current;

  @override
  Widget build(BuildContext context) {
    final selected = zone == current;
    return InkWell(
      onTap: selected ? null : () => switchAppZone(context, current, zone),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.t(zone.label),
              style: TextStyle(
                color: selected ? Colors.white : const Color(0xB3FFFFFF),
                fontSize: 14,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                shadows: const [
                  Shadow(color: Color(0x99000000), blurRadius: 8),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Container(
              width: 14,
              height: 2,
              color: selected ? ImmersivePalette.accent : Colors.transparent,
            ),
          ],
        ),
      ),
    );
  }
}

/// 继续观看 rail: 16:9 cards with zone badge and,
/// where the zone stores a total, a progress bar.
class ImmersiveContinueRail extends StatelessWidget {
  const ImmersiveContinueRail({super.key, required this.entries});

  final List<ContinueEntry> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: ImmersiveSectionHeader(title: S.t('继续观看')),
            ),
            // B351 (#12): full cross-zone timeline.
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CrossZoneContinuePage(),
                ),
              ),
              child: Text(S.t('查看全部')),
            ),
          ],
        ),
        SizedBox(
          height: 178,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) =>
                _ContinueCard(entry: entries[index]),
          ),
        ),
      ],
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry});

  final ContinueEntry entry;

  @override
  Widget build(BuildContext context) {
    final progress = clampImmersiveProgress(entry.progress);
    return SizedBox(
      width: 220,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => entry.open(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  entry.coverUrl.isEmpty
                      ? Container(
                          width: 220,
                          height: 124,
                          color: ImmersivePalette.soft,
                          child: Icon(
                            _zoneIcon(entry.zone),
                            color: ImmersivePalette.muted,
                            size: 36,
                          ),
                        )
                      // B340: bounded box — a StackFit.expand
                      // inside the card Column had unbounded
                      // height and collapsed to the black void
                      // in the device screenshot.
                      : SizedBox(
                          width: 220,
                          height: 124,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              BlurredBackdrop(
                                src: entry.coverUrl,
                                width: 220,
                                height: 124,
                                sigma: 18,
                              ),
                              const ColoredBox(color: Color(0x400B0B10)),
                              Center(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: NetworkImgLayer(
                                    src: entry.coverUrl,
                                    width: 76,
                                    height: 114,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x99000000),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        S.t(_zoneLabel(entry.zone)),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (progress != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: const Color(0x40FFFFFF),
                        valueColor: const AlwaysStoppedAnimation(
                          ImmersivePalette.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              cleanTitleText(entry.title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            // Batch 308: never leak an internal key as
            // the card subtitle.
            if (immersiveSafeMeta(entry.subtitle).isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                immersiveSafeMeta(entry.subtitle),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ImmersivePalette.muted,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 本日榜单 rail: rank cards with a large outlined
/// numeral overlapping the cover, demo-style.
class ImmersiveRankingRail extends StatelessWidget {
  const ImmersiveRankingRail({
    super.key,
    required this.items,
    required this.title,
    required this.subtitle,
  });

  final List<BangumiItem> items;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ImmersiveSectionHeader(title: title, subtitle: subtitle),
        SizedBox(
          height: 158,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) =>
                _RankCard(rank: index + 1, item: items[index]),
          ),
        ),
      ],
    );
  }
}

class _RankCard extends StatelessWidget {
  const _RankCard({required this.rank, required this.item});

  final int rank;
  final BangumiItem item;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 164,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => context.pushNamed('/info/', arguments: item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 96,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 36,
                    top: 0,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: NetworkImgLayer(
                        src: item.images['large'] ?? '',
                        fallbackSrc: item.images['common'],
                        width: 128,
                        height: 96,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    bottom: -6,
                    child: Text(
                      '$rank',
                      style: TextStyle(
                        fontSize: 64,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                        color: ImmersivePalette.background,
                        shadows: const [
                          Shadow(
                            color: ImmersivePalette.accent,
                            offset: Offset(1.2, 0),
                          ),
                          Shadow(
                            color: ImmersivePalette.accent,
                            offset: Offset(-1.2, 0),
                          ),
                          Shadow(
                            color: ImmersivePalette.accent,
                            offset: Offset(0, 1.2),
                          ),
                          Shadow(
                            color: ImmersivePalette.accent,
                            offset: Offset(0, -1.2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    immersiveItemTitle(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ImmersivePalette.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.ratingScore > 0
                        ? item.ratingScore.toStringAsFixed(1)
                        : '',
                    style: const TextStyle(
                      color: ImmersivePalette.accent,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 热门番组 rail: 2:3 poster cards. The full feed
/// grid continues below this rail on the page, so
/// browsing and load-more keep their existing home.
class ImmersivePosterRail extends StatelessWidget {
  const ImmersivePosterRail({super.key, required this.items});

  final List<BangumiItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 226,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) => _PosterCard(item: items[index]),
      ),
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({required this.item});

  final BangumiItem item;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 112,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => context.pushNamed('/info/', arguments: item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: NetworkImgLayer(
                src: item.images['large'] ?? '',
                fallbackSrc: item.images['common'],
                width: 112,
                height: 168,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              immersiveItemTitle(item),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: ImmersivePalette.ink,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              item.ratingScore > 0 ? item.ratingScore.toStringAsFixed(1) : '',
              style: const TextStyle(
                color: ImmersivePalette.muted,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
