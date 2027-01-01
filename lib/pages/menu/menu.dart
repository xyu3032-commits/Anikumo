import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/channel_glyphs.dart';
import 'package:anikumo/bean/widget/zone_switcher.dart';
import 'package:anikumo/pages/profile/user_center.dart';
import 'package:anikumo/services/ui/glass_style.dart';
import 'package:anikumo/bean/widget/embedded_native_control_area.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/pages/menu/route_visibility.dart';
import 'package:anikumo/pages/router.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/services/platform/desktop_window_config.dart';
import 'package:window_manager/window_manager.dart';
import 'package:anikumo/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/ui/wide_layout.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/ui/capsule_dock.dart';
import 'package:anikumo/services/ui/feature_customization.dart';

class ScaffoldMenu extends StatefulWidget {
  const ScaffoldMenu({super.key, required this.location});

  final String location;

  @override
  State<ScaffoldMenu> createState() => _ScaffoldMenu();
}

/// Batch 44: the shell's channels, editorial style —
/// Batch 55: 工具箱 moved into Settings — seven channels.
/// Batch 62 (appendix): the glyphs are Anikumo's own
/// cat-ear set (bean/widget/channel_glyphs.dart), drawn
/// for this app — outline / filled pairs like the stock
/// Material icons they replace.
// B425: (id, label, outline, filled) — id keys the
// feature-customization layout; list position is the
// real route index and never changes.
const _channels = <(String, String, String, String)>[
  ('recommend', '推荐', ChannelGlyphs.homeOutline, ChannelGlyphs.homeFilled),
  (
    'featured',
    '精选',
    ChannelGlyphs.featuredOutline,
    ChannelGlyphs.featuredFilled,
  ),
  (
    'discover',
    '发现',
    ChannelGlyphs.discoverOutline,
    ChannelGlyphs.discoverFilled,
  ),
  ('moments', '时光', ChannelGlyphs.momentsOutline, ChannelGlyphs.momentsFilled),
  (
    'schedule',
    '时间表',
    ChannelGlyphs.scheduleOutline,
    ChannelGlyphs.scheduleFilled,
  ),
  (
    'following',
    '追番',
    ChannelGlyphs.followingOutline,
    ChannelGlyphs.followingFilled,
  ),
  ('my', '我的', ChannelGlyphs.mineOutline, ChannelGlyphs.mineFilled),
];

/// Real channel indices in the user's display order,
/// hidden channels removed.
List<int> _displayChannels() {
  final def = featureSurfaceDef(FeatureSurface.nav);
  final layout = FeatureLayouts.of(FeatureSurface.nav);
  final visible = visibleIds(def, layout).toSet();
  return [
    for (final id in effectiveOrder(def, layout))
      if (visible.contains(id)) _channels.indexWhere((c) => c.$1 == id),
  ];
}

class _ScaffoldMenu extends State<ScaffoldMenu> with RouteAware {
  final _outletKey = GlobalKey<RouterOutletState>();
  late int _selectedIndex = menu.indexForPath(widget.location);

  @override
  void initState() {
    super.initState();
    // Batch 15 (G3): default start tab — applied once, only when
    // the shell opens on its home location.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Batch 37: one-time remap of the stored start tab.
      // The shell inserted 工具箱（3) / 时光（4) after 发现， so
      // pre-37 values shift: 时间表 3->5, 追番 4->6, 我的 5->7,
      // 漫画 6->8. Values 0-2 are unchanged.
      if (!GStorage.getSetting(SettingsKeys.navTabsV2Migrated)) {
        final old = GStorage.getSetting(SettingsKeys.startTabIndex);
        const remap = {3: 5, 4: 6, 5: 7, 6: 8};
        if (remap.containsKey(old)) {
          await GStorage.putSetting(SettingsKeys.startTabIndex, remap[old]);
        }
        await GStorage.putSetting(SettingsKeys.navTabsV2Migrated, true);
      }
      // Batch 55: one-time remap after 工具箱 left the shell
      // for Settings. Old indices: 工具箱 3 -> 发现 2,
      // 时光 4->3, 时间表 5->4, 追番 6->5, 我的 7->6,
      // 漫画 8->7.
      if (!GStorage.getSetting(SettingsKeys.navTabsV3Migrated)) {
        final old = GStorage.getSetting(SettingsKeys.startTabIndex);
        const remap = {3: 2, 4: 3, 5: 4, 6: 5, 7: 6, 8: 7};
        if (remap.containsKey(old)) {
          await GStorage.putSetting(SettingsKeys.startTabIndex, remap[old]);
        }
        await GStorage.putSetting(SettingsKeys.navTabsV3Migrated, true);
      }
      // B379 （高5): the start tab is no longer applied
      // here — StartupPage.resolve() is the single
      // source and init already navigated to it. The
      // remaps above stay so a legacy stored index is
      // normalized for that resolver.
    });
  }

  DateTime? _lastExitPromptAt;

  /// Batch 284 (#31): the channel entry currently holding
  /// keyboard/remote focus, so the rails can draw a
  /// visible focus border (a TV remote gives no hover).
  int? _focusedChannel;

  /// The shell sits at the bottom of the root stack and stays mounted while
  /// other pages cover it, so it publishes that state for its subtree.
  bool _isCovered = false;

  @override
  void didUpdateWidget(covariant ScaffoldMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      _selectedIndex = menu.indexForPath(widget.location);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) {
      rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    rootRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPushNext() => _setCovered(true);

  @override
  void didPopNext() => _setCovered(false);

  void _setCovered(bool value) {
    if (!mounted || _isCovered == value) {
      return;
    }
    setState(() => _isCovered = value);
  }

  void _selectDestination(int index) {
    _lastExitPromptAt = null;
    if (index == _selectedIndex) {
      return;
    }
    final outlet = _outletKey.currentState;
    if (outlet == null) return;
    // Batch 21: tactile confirmation on tab switches.
    HapticFeedback.selectionClick();
    outlet.navigate('/tab${menu.getPath(index)}/');
    setState(() => _selectedIndex = index);
  }

  void _handleSystemBack(BuildContext context) {
    if (_outletKey.currentState?.maybePop() ?? false) {
      _lastExitPromptAt = null;
      return;
    }

    final firstVisible = _displayChannels().first;
    if (_selectedIndex != firstVisible) {
      _selectDestination(firstVisible);
      return;
    }

    final now = DateTime.now();
    final lastPromptAt = _lastExitPromptAt;
    if (lastPromptAt == null ||
        now.difference(lastPromptAt) > const Duration(seconds: 2)) {
      _lastExitPromptAt = now;
      AnikumoDialog.showToast(message: S.t('再按一次退出应用'), context: context);
      return;
    }

    _lastExitPromptAt = null;
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return RouteVisibility(
      isCovered: _isCovered,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _handleSystemBack(context);
          }
        },
        child: FocusTraversalGroup(
          policy: WidgetOrderTraversalPolicy(),
          child: ValueListenableBuilder<int>(
            valueListenable: FeatureLayouts.revision,
            builder: (context, _, _) => OrientationBuilder(
              builder: (context, orientation) {
                // Batch 284 (#30/#31): a wide window (tablet,
                // desktop, TV) always takes the left rail —
                // orientation alone would leave a portrait
                // tablet on the phone masthead. The traversal
                // group gives remote/keyboard focus a defined
                // order through the shell's key entries.
                final media = MediaQuery.of(context);
                // Batch 306 (#26): an unfolded foldable
                // (~690dp, below the wide breakpoint) takes
                // the side rail too, so the capsule nav
                // never stretches across the hinge.
                if (shellUsesSideRail(
                  width: media.size.width,
                  portrait: orientation == Orientation.portrait,
                  hinge: verticalHingeBounds(media.displayFeatures, media.size),
                )) {
                  return _sideMenu(
                    context,
                    _selectedIndex,
                    wide: isWideLayout(media.size.width),
                  );
                }
                return _portraitMenu(context, _selectedIndex);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _outlet(BuildContext context, {BorderRadius? borderRadius}) {
    // Batch 308: every anime subpage （推荐/精选/发现/
    // 时光/时间表/追番/我的） wears the immersive dark
    // theme — 精选 stayed a white page next to the
    // dark home (device screenshot). Pages that scope
    // their own immersive theme re-wrap harmlessly.
    Widget child = Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: NotificationListener<NavigationNotification>(
        // A non-poppable outlet must not override the shell's PopScope state.
        onNotification: (notification) => !notification.canHandlePop,
        child: RouterOutlet(key: _outletKey),
      ),
    );
    if (borderRadius != null) {
      child = ClipRRect(borderRadius: borderRadius, child: child);
    }
    return Container(
      decoration: BoxDecoration(
        color: ImmersivePalette.background,
        borderRadius: borderRadius,
      ),
      child: child,
    );
  }

  // Batch 290 (scheme-1 「沉浸海报流」): portrait keeps
  // the masthead （刊头： logo / zone entry / search /
  // history / avatar) and moves channel switching to a
  // floating frosted capsule over the content's bottom
  // edge. All seven existing channels ride in the
  // capsule — no entry added or removed. The outlet's
  // MediaQuery bottom padding is inflated by the
  // capsule inset so scrollable pages can clear it.
  Widget _portraitMenu(BuildContext context, int selectedIndex) {
    // Batch 309: the capsule is long-press draggable to
    // any edge (vertical on the sides); the host reserves
    // content space on the docked side, replacing the
    // B308 bottom-only reserve. The wide side-rail shell
    // above does not use the host, so no drag there.
    final display = _displayChannels();
    return CapsuleDockHost(
      items: [
        for (final real in display)
          for (final (_, label, icon, selectedIcon) in [_channels[real]])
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
      // B425: capsule indices are display positions;
      // selection/taps map back to real channel indices.
      // A hidden current channel yields -1 (none lit).
      selectedIndex: display.indexOf(selectedIndex),
      onSelected: (index) => _selectDestination(display[index]),
      itemBuilder: (context, index, selected, vertical) =>
          _capsuleItem(context, display[index], selectedIndex),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: Column(
          children: [
            _masthead(context, selectedIndex),
            Expanded(child: _outlet(context)),
          ],
        ),
      ),
    );
  }

  Widget _capsuleItem(BuildContext context, int index, int selectedIndex) {
    final (_, label, icon, selectedIcon) = _channels[index];
    final selected = index == selectedIndex;
    final focused = _focusedChannel == index;
    final color = selected
        ? ImmersivePalette.accent
        : Colors.white.withValues(alpha: 0.62);
    // Batch 306 (#13): the capsule entries are icon +
    // tiny label; give screen readers a proper button
    // with its selected state.
    return Semantics(
      button: true,
      selected: selected,
      label: S.t(label),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => _selectDestination(index),
        onFocusChange: (hasFocus) {
          if (hasFocus && _focusedChannel != index) {
            setState(() => _focusedChannel = index);
          }
        },
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 7, horizontal: 1),
          decoration: BoxDecoration(
            color: selected
                ? ImmersivePalette.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            border: Border.all(
              color: focused ? ImmersivePalette.accent : Colors.transparent,
              width: 1.5,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ChannelGlyph(
                svg: selected ? selectedIcon : icon,
                size: 20,
                color: color,
              ),
              const SizedBox(height: 2),
              Text(
                S.t(label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _masthead(BuildContext context, int selectedIndex) {
    return ValueListenableBuilder<int>(
      valueListenable: GlassStyle.levelNotifier,
      builder: (context, level, _) {
        // Batch 302: the masthead joins the immersive
        // dark home instead of sitting on it as a white
        // bar (device screenshot).
        final theme = immersiveHomeTheme(Theme.of(context));
        final scheme = theme.colorScheme;
        Widget header = Theme(
          data: theme,
          child: Container(
            decoration: BoxDecoration(
              // Batch 308: opaque immersive fill — the
              // translucent glass fill over the light
              // scaffold read as a grey bar (device shot).
              color: ImmersivePalette.background,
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
                    child: dtb.DragToMoveArea(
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
                          // B346: the wordmark yields first on
                          // narrow widths / large text instead
                          // of overflowing the masthead row.
                          Flexible(
                            child: Text(
                              'Anikumo',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Batch 131 (user correction): the zone
                          // switcher entry is the ANIME mark itself,
                          // not the Anikumo wordmark — tapping it
                          // spins the zone wheel.
                          const ZoneWheelChip(
                            current: AppZone.anime,
                            english: true,
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: S.t('搜索'),
                            onPressed: () => context.pushNamed('/search/'),
                            icon: const Icon(AnikumoIcons.search),
                          ),
                          IconButton(
                            tooltip: S.t('历史记录'),
                            onPressed: () =>
                                context.pushNamed('/settings/history/'),
                            icon: const Icon(AnikumoIcons.history),
                          ),
                          // Batch 257: the user-center entry
                          // lives in every zone's top-right.
                          const UserCenterAvatarButton(),
                          if (isDesktop() &&
                              !DesktopWindowConfig.showWindowButton)
                            IconButton(
                              tooltip: S.t('退出'),
                              onPressed: () => windowManager.close(),
                              icon: const Icon(AnikumoIcons.close),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        // Batch 47: the masthead no longer wraps a live
        // BackdropFilter (style + smoothness: the frosted
        // look is the translucent fill alone now).
        return header;
      },
    );
  }

  // Batch 44: landscape keeps a left rail, but it speaks
  // the same editorial language as the portrait channel
  // rail — numbered channels down a hairline, not the
  // stock Material rail.
  Widget _sideMenu(
    BuildContext context,
    int selectedIndex, {
    bool wide = false,
  }) {
    const borderRadius = BorderRadius.only(
      topLeft: Radius.circular(16),
      bottomLeft: Radius.circular(16),
    );
    // Batch 308: the side rail joins the immersive
    // dark shell like the portrait masthead.
    final theme = immersiveHomeTheme(Theme.of(context));
    final scheme = theme.colorScheme;
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: Row(
          children: [
            EmbeddedNativeControlArea(
              child: Container(
                width: 92,
                color: ImmersivePalette.background,
                child: SafeArea(
                  right: false,
                  child: Column(
                    children: [
                      const SizedBox(height: 14),
                      // Batch 131: zone wheel entry on the rail too.
                      const ZoneWheelChip(
                        current: AppZone.anime,
                        english: true,
                      ),
                      const SizedBox(height: 12),
                      FloatingActionButton.small(
                        tooltip: S.t('搜索'),
                        elevation: 0,
                        heroTag: null,
                        onPressed: () => context.pushNamed('/search/'),
                        child: const Icon(AnikumoIcons.search),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _displayChannels().length,
                          itemBuilder: (context, displayIndex) {
                            final index = _displayChannels()[displayIndex];
                            final (_, label, icon, selectedIcon) =
                                _channels[index];
                            final selected = index == selectedIndex;
                            final focused = _focusedChannel == index;
                            return InkWell(
                              onTap: () => _selectDestination(index),
                              onFocusChange: (hasFocus) {
                                if (hasFocus && _focusedChannel != index) {
                                  setState(() => _focusedChannel = index);
                                }
                              },
                              child: Container(
                                decoration: BoxDecoration(
                                  border: focused
                                      ? Border.all(
                                          color: scheme.primary,
                                          width: 2,
                                        )
                                      : Border(
                                          left: BorderSide(
                                            color: selected
                                                ? scheme.primary
                                                : Colors.transparent,
                                            width: 3,
                                          ),
                                        ),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 9,
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      (displayIndex + 1).toString().padLeft(
                                        2,
                                        '0',
                                      ),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: selected
                                                ? scheme.primary
                                                : scheme.outline,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 9,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    ChannelGlyph(
                                      svg: selected ? selectedIcon : icon,
                                      size: 21,
                                      color: selected
                                          ? scheme.onSurface
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      S.t(label),
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontWeight: selected
                                                ? FontWeight.w800
                                                : FontWeight.w500,
                                            color: selected
                                                ? scheme.onSurface
                                                : scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Batch 284 (#30): on wide screens the content
            // stops at kWideContentMaxWidth and centers —
            // side margin instead of a stretched phone page.
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: wide
                      ? wideContentSideMargin(MediaQuery.sizeOf(context).width)
                      : 0,
                ),
                child: _outlet(context, borderRadius: borderRadius),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
