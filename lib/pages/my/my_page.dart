import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/menu/route_visibility.dart';
import 'package:anikumo/pages/my/my_controller.dart';
import 'package:anikumo/pages/my/my_space_view.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

class MyPage extends StatefulWidget {
  const MyPage({super.key, required this.controller});

  final MyController controller;

  @override
  State<MyPage> createState() => _MyPageState();
}

class _MyPageState extends State<MyPage> {
  bool _attached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setAttached(!RouteVisibility.isCoveredOf(context));
  }

  @override
  void didUpdateWidget(covariant MyPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_attached && oldWidget.controller != widget.controller) {
      oldWidget.controller.detach();
      widget.controller.attach();
    }
  }

  @override
  void dispose() {
    _setAttached(false);
    super.dispose();
  }

  void _setAttached(bool value) {
    if (_attached == value) return;
    _attached = value;
    if (value) {
      widget.controller.attach();
    } else {
      widget.controller.detach();
    }
  }

  // B372 (#28): guest mode toggles in place from My;
  // B375: turning it OFF is verified (privacy PIN, or an
  // explicit no-PIN warning) — anyone holding the phone
  // must not simply tap it back off.
  Future<void> _toggleGuestMode() async {
    final current = PrivacyGate.guestMode;
    if (current && !await confirmExitGuestMode(context)) return;
    if (!mounted) return;
    await PrivacyGate.setGuestMode(!current);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          !current ? S.t('访客模式已开启，历史与收藏已隐藏') : S.t('访客模式已关闭，已恢复显示'),
        ),
      ),
    );
    setState(() {});
  }

  void _open(MyDestination destination) {
    // B375: personal entries are unreachable in guest mode
    // even if a stale layout still shows them.
    if (PrivacyGate.guestMode &&
        const {
          MyDestination.watchHeatmap,
          MyDestination.moodDiary,
          MyDestination.privacySpace,
          MyDestination.watchGoal,
          MyDestination.staleCollect,
          MyDestination.calendarExport,
          MyDestination.ratingBias,
          // B387 (#1/#6): no profile switching and no car
          // mode (continue/downloads/settings tiles) for
          // guests, even from a stale layout.
          MyDestination.profiles,
          MyDestination.carMode,
        }.contains(destination)) {
      return;
    }
    if (destination == MyDestination.guestMode) {
      _toggleGuestMode();
      return;
    }
    context.pushNamed(switch (destination) {
      MyDestination.theme => '/settings/theme',
      MyDestination.player => '/settings/player',
      MyDestination.danmaku => '/settings/danmaku/',
      MyDestination.rules => '/settings/plugin/',
      MyDestination.history => '/settings/history/',
      MyDestination.downloads => '/settings/download/',
      MyDestination.localVideo => '/local-video/',
      MyDestination.notifications => '/settings/notifications',
      MyDestination.friends => '/social/friends',
      MyDestination.personFollows => '/social/follows',
      MyDestination.watchCalendar => '/insights/calendar',
      MyDestination.broadcastCountdown => '/insights/countdown',
      MyDestination.libraryHealth => '/tab/collect/health',
      MyDestination.watchRoom => '/social/watch-room',
      MyDestination.annualReport => '/tab/discover/annual-report',
      MyDestination.weeklyDigest => '/tab/discover/weekly-digest',
      MyDestination.quoteSearch => '/tab/discover/quote-search',
      MyDestination.birthdays => '/tab/discover/birthdays',
      MyDestination.catchupPlan => '/tab/discover/catchup-plan',
      MyDestination.dailyPlan => '/tab/discover/daily-plan',
      MyDestination.watchGoal => '/insights/goal',
      MyDestination.staleCollect => '/insights/stale-collect',
      MyDestination.calendarExport => '/insights/calendar-export',
      MyDestination.ratingBias => '/insights/rating-bias',
      MyDestination.sceneMoments => '/tab/discover/scene-moments',
      MyDestination.seasonReview => '/tab/discover/season-review',
      MyDestination.ratingPrediction => '/tab/discover/rating-prediction',
      MyDestination.abandonedWinback => '/tab/discover/abandoned-winback',
      MyDestination.watchHeatmap => '/tab/discover/watch-heatmap',
      MyDestination.moodDiary => '/tab/discover/mood-diary',
      MyDestination.privacySpace => '/tab/discover/privacy-space',
      MyDestination.guestMode => '/tab/discover/privacy-space',
      MyDestination.carMode => '/tab/discover/car-mode',
      MyDestination.migration => '/tab/discover/migration',
      MyDestination.series => '/tab/discover/series',
      MyDestination.seasonGuide => '/tab/discover/season-guide',
      MyDestination.videoWallpaper => '/tab/discover/video-wallpaper',
      MyDestination.traffic => '/insights/traffic',
      MyDestination.watchNotes => '/insights/notes',
      MyDestination.achievements => '/tab/discover/achievements',
      MyDestination.webRemote => '/insights/remote',
      MyDestination.taste => '/insights/taste',
      MyDestination.profiles => '/profile/profiles',
      MyDestination.sync => '/settings/sync',
      MyDestination.storage => '/settings/storage',
      MyDestination.about => '/settings/about/',
    });
  }

  @override
  Widget build(BuildContext context) {
    // Batch 44: no app bar — the profile head inside the
    // view carries the title and the 全部设置 action.
    // Batch 292: scheme-1 immersive reskin scoped to
    // this page (same derivation as the home).
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: SafeArea(
          bottom: false,
          child: Observer(
            builder: (context) => MySpaceView(
              stats: widget.controller.watchStats,
              onOpen: _open,
              onSettings: () => context.pushNamed('/settings/'),
              onReport: () => context.pushNamed('/tab/discover/report/'),
              notificationUnread: NotificationInbox.unreadCount(),
            ),
          ),
        ),
      ),
    );
  }
}
