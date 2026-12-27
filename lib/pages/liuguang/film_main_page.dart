import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/channel_glyphs.dart';
import 'package:anikumo/bean/widget/zone_switcher.dart';
import 'package:anikumo/pages/profile/user_center.dart';
import 'package:anikumo/pages/liuguang/film_discover_tab.dart';
import 'package:anikumo/pages/liuguang/film_favorites_tab.dart';
import 'package:anikumo/pages/liuguang/film_home_tab.dart';
import 'package:anikumo/pages/liuguang/film_settings_tab.dart';
import 'package:anikumo/pages/liuguang/film_sources_tab.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/liuguang/film_auto_update.dart';
import 'package:anikumo/services/liuguang/film_probes.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/ui/capsule_dock.dart';

/// Batch 203: the 影视专区 shell with five tabs:
/// 首页 / 发现 / 收藏 / 源 / 设置.
///
/// Batch 221 (user: 「重构影视区UI要跟动漫区一样但是又不是
/// 完全一样，功能都要留着」): the shell now speaks the
/// anime zone's editorial language — the same masthead
/// (logo, wordmark, zone chip, search) over a numbered
/// channel rail with an animated underline, and no stock
/// bottom bar. What keeps it the film zone's own: the
/// rail's numbers and underline wear the zone's amber
/// accent, the channels are the film zone's five
/// （精选 / 发现 / 收藏 / 片源 / 设置）, and every tab's
/// content and function is unchanged.
class FilmMainPage extends StatefulWidget {
  const FilmMainPage({super.key});

  @override
  State<FilmMainPage> createState() => _FilmMainPageState();
}

class _FilmMainPageState extends State<FilmMainPage> {
  int _index = 0;

  // B376: lazy tabs — a tab is only built after its first
  // visit (the IndexedStack used to construct all five,
  // paying every tab's initState/load on zone entry).
  // Once visited a tab stays in the stack, so its state
  // survives switching exactly as before.
  final Set<int> _visitedTabs = {0};

  void _selectTab(int index) {
    setState(() {
      _index = index;
      _visitedTabs.add(index);
    });
  }

  static const _tabs = <Widget>[
    FilmHomeTab(),
    FilmDiscoverTab(),
    FilmFavoritesTab(),
    FilmSourcesTab(),
    FilmSettingsTab(),
  ];

  /// Channel rail entries: label + the channel glyph pair
  /// (outline / filled), numbered like the anime shell's.
  static const _channels = <(String, String, String)>[
    ('精选', ChannelGlyphs.featuredOutline, ChannelGlyphs.featuredFilled),
    ('发现', ChannelGlyphs.discoverOutline, ChannelGlyphs.discoverFilled),
    ('收藏', ChannelGlyphs.followingOutline, ChannelGlyphs.followingFilled),
    ('片源', ChannelGlyphs.scheduleOutline, ChannelGlyphs.scheduleFilled),
    ('设置', ChannelGlyphs.mineOutline, ChannelGlyphs.mineFilled),
  ];

  @override
  void initState() {
    super.initState();
    VideoEngineService.instance.loadRegistry();
    // Warm the engine in the background so the first search
    // or detail open doesn't pay the boot cost.
    VideoEngineService.instance.engine().ignore();
    // Batch 232 （追剧自动更新 pack): entering the zone
    // runs the throttled favorites check in the
    // background; findings wait on the favorites tab.
    FilmAutoUpdate.maybeCheck().ignore();
    // Batch 249: refresh stale source-speed records in
    // the background so the 自动 order rides fresh
    // numbers; fresh records (24 h) are not re-probed
    // and nothing here blocks first paint.
    FilmSpeedAutoProbe.maybeProbe().ignore();
  }

  @override
  Widget build(BuildContext context) {
    // Batch 302: same immersive poster-flow treatment
    // as the anime zone.
    return PopScope(
      // B348b: back on a non-home tab returns to the zone
      // home first (like the anime shell); only home exits
      // the zone. Before, one back press left the zone.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            _index = 0;
          });
        }
      },
      child: Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        // Batch 308: Builder so the masthead reads the
        // immersive theme — calling _masthead with the
        // outer context painted it with the light theme
        // (white bar over the dark home, device shot).
        child: Builder(
          // Batch 309: the film channels ride the same
          // long-press draggable capsule as the other zones
          // (was a fixed numbered rail under the masthead).
          builder: (context) => CapsuleDockHost(
            items: [
              for (final (label, icon, selectedIcon) in _channels)
                CapsuleDockItem(
                  label: label,
                  icon: (selected) => ChannelGlyph(
                    svg: selected ? selectedIcon : icon,
                    size: 20,
                    color: selected
                        ? ImmersivePalette.accent
                        : Colors.white.withValues(alpha: 0.62),
                  ),
                ),
            ],
            selectedIndex: _index,
            onSelected: _selectTab,
            child: Scaffold(
              backgroundColor: ImmersivePalette.background,
              body: Column(
                children: [
                  _masthead(context),
                  Expanded(
                    child: IndexedStack(
                      index: _index,
                      children: [
                        for (var i = 0; i < _tabs.length; i++)
                          _visitedTabs.contains(i)
                              ? _tabs[i]
                              : const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _masthead(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 2),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset(
                      'assets/images/logo/logo_rounded.png',
                      width: 27,
                      height: 27,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    'Anikumo',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.5,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const ZoneWheelChip(current: AppZone.video, english: true),
                  const Spacer(),
                  IconButton(
                    tooltip: S.t('搜索'),
                    onPressed: () => context.pushNamed('/film/search'),
                    icon: const Icon(AnikumoIcons.search_rounded),
                  ),
                  // Batch 257: user-center entry.
                  const UserCenterAvatarButton(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
