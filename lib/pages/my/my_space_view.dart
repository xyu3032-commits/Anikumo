import 'package:flutter/material.dart';
import 'package:anikumo/bean/widget/editorial_kit.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/feature_customization.dart';
import 'package:anikumo/pages/discover/guest_temp_favorites_page.dart';
import 'package:anikumo/pages/profile/profile_quick_switch.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/guest_temp_favorites.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/modules/my/watch_stats.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

enum MyDestination {
  theme,
  player,
  danmaku,
  rules,
  history,
  downloads,
  localVideo,
  notifications,
  friends,
  personFollows,
  watchCalendar,
  broadcastCountdown,
  libraryHealth,
  watchRoom,
  annualReport,
  weeklyDigest,
  quoteSearch,
  birthdays,
  catchupPlan,
  dailyPlan,
  watchGoal,
  staleCollect,
  calendarExport,
  ratingBias,
  sceneMoments,
  seasonReview,
  ratingPrediction,
  abandonedWinback,
  watchHeatmap,
  moodDiary,
  privacySpace,
  guestMode,
  carMode,
  migration,
  series,
  seasonGuide,
  videoWallpaper,
  traffic,
  watchNotes,
  achievements,
  webRemote,
  taste,
  profiles,
  sync,
  storage,
  about,
}

/// Batch 44: the My tab becomes a personal archive page in
/// the zone's editorial language — a stats masthead (the
/// same real numbers the old panel showed), wide feature
/// rows for history/downloads, and the two settings groups
/// as numbered index rows. Every destination is the
/// original route; the wide layout keeps the same entries
/// in a two-column arrangement. There is still no account
/// or profile data in the app, so the header is built from
/// watch statistics only — nothing invented.
class MySpaceView extends StatelessWidget {
  const MySpaceView({
    super.key,
    required this.stats,
    required this.onOpen,
    required this.onSettings,
    this.onReport,
    this.notificationUnread = 0,
  });

  final WatchStats stats;
  final ValueChanged<MyDestination> onOpen;
  final VoidCallback onSettings;

  /// Batch 292: opens the 观看报告 (yearly report) page
  /// from the immersive report card. Null hides the card.
  final VoidCallback? onReport;

  /// Batch 282 (#20): unread rows in the notification
  /// inbox, shown as a badge on the 通知中心 row.
  final int notificationUnread;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth < 600 ? 4.0 : 12.0;
        final width = constraints.maxWidth - inset * 2;
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
        final wide = width >= 840 && !largeText;
        return SingleChildScrollView(
          key: const PageStorageKey('my-space'),
          // Batch 308: the shell reserves the capsule's
          // space; a plain tail spacer suffices.
          padding: EdgeInsets.fromLTRB(inset, 12, inset, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // B375: guest state is always visible on My.
                  if (PrivacyGate.guestMode)
                    Container(
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: ImmersivePalette.soft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.visibility_off_rounded,
                            size: 18,
                            color: ImmersivePalette.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              S.t('访客模式中：收藏、历史、分组、榜单、热力图与情绪日记已隐藏，退出需验证'),
                              style: const TextStyle(
                                color: ImmersivePalette.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          // B383 (#19): guest temp favorites.
                          TextButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const GuestTempFavoritesPage(),
                              ),
                            ),
                            child: Text(S.t('临时收藏')),
                          ),
                        ],
                      ),
                    ),
                  // B387 (#12): after guest mode the owner can
                  // still reach the guest temporary list to
                  // export or clear it.
                  if (!PrivacyGate.guestMode &&
                      GuestTempFavorites.items().isNotEmpty)
                    Container(
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: ImmersivePalette.soft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.bookmark_border_rounded,
                            size: 18,
                            color: ImmersivePalette.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              S.f('访客临时收藏里还有 {} 条，可导出或清空', [
                                GuestTempFavorites.items().length,
                              ]),
                              style: const TextStyle(
                                color: ImmersivePalette.ink,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const GuestTempFavoritesPage(),
                              ),
                            ),
                            child: Text(S.t('临时收藏')),
                          ),
                        ],
                      ),
                    ),
                  _ProfileHead(stats: stats, onSettings: onSettings),
                  const SizedBox(height: 18),
                  if (onReport != null) ...[
                    _ReportCard(onTap: onReport!),
                    const SizedBox(height: 10),
                  ],
                  _MyGroupsView(
                    stats: stats,
                    onOpen: onOpen,
                    notificationUnread: notificationUnread,
                    wide: wide,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProfileHead extends StatelessWidget {
  const _ProfileHead({required this.stats, required this.onSettings});

  final WatchStats stats;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                S.t('PROFILE · 个人档案'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.4,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: S.t('全部设置'),
                onPressed: onSettings,
                icon: const Icon(AnikumoIcons.tune_rounded),
              ),
            ],
          ),
          Text(
            S.t('我的'),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _stat(context, '${stats.watchedBangumiCount}', S.t('看过的番剧')),
              _divider(context),
              _stat(context, '${stats.watchedEpisodeCount}', S.t('观看集数')),
              _divider(context),
              _stat(context, '${stats.downloadTaskCount}', S.t('下载任务')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String value, String label) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            // Batch 292: bigger stat numerals (scheme-1
            // stats banner), accent via the scoped theme.
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w900,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider(BuildContext context) {
    return Container(
      width: 1,
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: 14),
      color: Theme.of(
        context,
      ).colorScheme.outlineVariant.withValues(alpha: 0.6),
    );
  }
}

/// A wide feature row (history / downloads): icon block,
/// title + live caption, arrow.
class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.caption,
    required this.onTap,
    this.badgeCount = 0,
    this.onLongPress,
  });

  final IconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// When > 0, a small count badge sits before the
  /// trailing arrow (Batch 282: notification unread).
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 24, color: scheme.primary),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        caption,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (badgeCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.error,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onError,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Icon(
                  AnikumoIcons.arrow_forward_ios_rounded,
                  size: 14,
                  color: scheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Batch 292: the yearly-report entry card (scheme-1
/// 我的 screen) — warm accent gradient over the dark
/// page, opens the existing 观看报告 route.
class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3A2E22), Color(0xFF1B1B23)],
            ),
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: Row(
                children: [
                  const Icon(
                    AnikumoIcons.insights_outlined,
                    size: 30,
                    color: ImmersivePalette.accent,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.t('观看报告'),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: ImmersivePalette.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          S.t('月度总结与热力图'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ImmersivePalette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    AnikumoIcons.arrow_forward_ios_rounded,
                    size: 14,
                    color: ImmersivePalette.accent,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// B376: one My-page entry. [title] is the S.t source
/// string; [caption] is already resolved (dynamic
/// captions read stats/unread at table build time).
class _MyEntry {
  const _MyEntry(
    this.destination,
    this.icon,
    this.title, {
    this.caption = '',
    this.badge = false,
    this.guestHidden = false,
    this.editorial = false,
  });

  final MyDestination destination;
  final IconData icon;
  final String title;
  final String caption;
  final bool badge;

  /// B375: hidden while guest mode is on.
  final bool guestHidden;

  /// Settings-group rows render as editorial index rows;
  /// everything else as feature rows.
  final bool editorial;
}

class _MyGroup {
  const _MyGroup(this.index, this.label, this.title, this.entries);

  final String index;
  final String label;
  final String title;
  final List<_MyEntry> entries;
}

/// B376: the single entry table both layouts render —
/// 观看 / 数据 / 工具 / 设置, all 43 destinations exactly
/// once (36 feature rows + 7 editorial settings rows).
/// Guest-hidden entries are filtered here so compact
/// and wide can never drift apart on B375 hiding.
List<_MyGroup> _myGroups(WatchStats stats, int notificationUnread) {
  final groups = <_MyGroup>[
    _MyGroup('01', 'WATCH', '观看', [
      _MyEntry(
        MyDestination.history,
        AnikumoIcons.history_rounded,
        '历史记录',
        caption: stats.watchedBangumiCount == 0 ? S.t('暂无观看记录') : S.t('查看观看记录'),
      ),
      _MyEntry(
        MyDestination.downloads,
        AnikumoIcons.download_rounded,
        '离线下载',
        caption: stats.downloadTaskCount == 0
            ? S.t('管理离线内容')
            : S.f('{} 集下载任务', [stats.downloadTaskCount]),
      ),
      _MyEntry(
        MyDestination.localVideo,
        AnikumoIcons.movie_rounded,
        '本地视频',
        caption: S.t('播放设备上的视频文件'),
      ),
      _MyEntry(
        MyDestination.watchCalendar,
        Icons.calendar_month_rounded,
        '观影日历',
        caption: S.t('更新日、观看与下载完成都在一页'),
      ),
      _MyEntry(
        MyDestination.broadcastCountdown,
        Icons.timer_rounded,
        '放送倒计时',
        caption: S.t('追番下一集放送日倒计时，可选展示的番'),
      ),
      _MyEntry(
        MyDestination.watchRoom,
        Icons.people_outline_rounded,
        '双人同看',
        caption: S.t('局域网房间聊天与播放同步'),
      ),
      _MyEntry(
        MyDestination.catchupPlan,
        Icons.celebration_rounded,
        '补番计划',
        caption: S.t('完结撒花与每日补番排期'),
      ),
      _MyEntry(
        MyDestination.dailyPlan,
        Icons.today_rounded,
        '每日计划',
        caption: S.t('按空闲时间排今天追什么'),
      ),
      _MyEntry(
        MyDestination.watchGoal,
        Icons.flag_rounded,
        '观看目标与番茄钟',
        caption: S.t('每日分钟/集数目标与专注休息循环'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.staleCollect,
        Icons.hourglass_bottom_rounded,
        '收藏过期提醒',
        caption: S.t('久未观看、疑似完结未看完与想看久置'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.calendarExport,
        Icons.event_repeat_rounded,
        '追番订阅导出',
        caption: S.t('在看番剧放送日历导出为 .ics 订阅文件'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.ratingBias,
        Icons.balance_rounded,
        '评分分布与个人偏差',
        caption: S.t('我的打分与社区评分分布对比'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.series,
        Icons.account_tree_outlined,
        '系列合集',
        caption: S.t('同系列自动归组，观看顺序与进度'),
      ),
      _MyEntry(
        MyDestination.seasonGuide,
        Icons.new_releases_outlined,
        '季度新番导视',
        caption: S.t('本季新番按你的口味排序推荐'),
      ),
      _MyEntry(
        MyDestination.sceneMoments,
        Icons.bookmark_rounded,
        '名场面收藏夹',
        caption: S.t('播放时收藏的截图与时间点'),
      ),
      _MyEntry(
        MyDestination.quoteSearch,
        Icons.subtitles_outlined,
        '台词搜索',
        caption: S.t('搜一句台词，跳到那一集那一秒'),
      ),
      _MyEntry(
        MyDestination.carMode,
        Icons.directions_car_rounded,
        '车载大按钮模式',
        caption: S.t('大字大钮横屏界面，继续观看/搜索/下载/设置'),
        // B387 (#6): car mode tiles lead to continue /
        // downloads / settings — guest-hidden.
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.videoWallpaper,
        Icons.wallpaper_outlined,
        '视频壁纸',
        caption: S.t('本地视频或下载剧集作发现页动态背景'),
      ),
    ]),
    _MyGroup('02', 'DATA', '数据', [
      _MyEntry(
        MyDestination.annualReport,
        Icons.bar_chart_outlined,
        '数据年报',
        caption: S.t('全年观看与阅读汇总，可生成分享图'),
      ),
      _MyEntry(
        MyDestination.weeklyDigest,
        Icons.auto_awesome_rounded,
        'AI 观影周报',
        caption: S.t('每周生成周报卡并推送提醒'),
      ),
      _MyEntry(
        MyDestination.watchHeatmap,
        Icons.grid_on_rounded,
        '观看热力图',
        caption: S.t('全年每天观看记录日历，点某天看详情'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.moodDiary,
        Icons.favorite_rounded,
        '情绪日记',
        caption: S.t('看完的心情记录与月度曲线'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.taste,
        Icons.psychology_rounded,
        '口味画像',
        caption: S.t('本机生成的偏好权重，可调整'),
      ),
      _MyEntry(
        MyDestination.ratingPrediction,
        Icons.star_half_rounded,
        '评分预测',
        caption: S.t('按你的打分习惯预测想看作品'),
      ),
      _MyEntry(
        MyDestination.abandonedWinback,
        Icons.favorite_border_rounded,
        '弃番挽回',
        caption: S.t('搁置与抛弃作品的每周提醒'),
      ),
      _MyEntry(
        MyDestination.seasonReview,
        Icons.auto_stories_rounded,
        '整季回顾',
        caption: S.t('看完一季，AI 生成回顾长文'),
      ),
      _MyEntry(
        MyDestination.libraryHealth,
        Icons.health_and_safety_outlined,
        '收藏健康度',
        caption: S.t('失效源、重复、长期未看与进度异常检查'),
      ),
      _MyEntry(
        MyDestination.traffic,
        AnikumoIcons.data_usage_rounded,
        '流量用量',
        caption: S.t('接口与离线下载用了多少流量'),
      ),
      _MyEntry(
        MyDestination.watchNotes,
        Icons.note_alt_outlined,
        '观看笔记',
        caption: S.t('时间戳笔记，按作品汇总可导出'),
      ),
      _MyEntry(
        MyDestination.achievements,
        Icons.emoji_events_outlined,
        '成就徽章',
        caption: S.t('集数、连打卡、收藏、下载与弹幕徽章'),
      ),
      _MyEntry(
        MyDestination.birthdays,
        Icons.cake_rounded,
        '生日提醒',
        caption: S.t('收藏角色与关注声优的生日'),
      ),
    ]),
    _MyGroup('03', 'TOOLS', '工具', [
      _MyEntry(
        MyDestination.notifications,
        AnikumoIcons.inbox_rounded,
        '通知中心',
        caption: notificationUnread == 0
            ? S.t('查看更新与同步通知')
            : S.f('{} 条未读通知', [notificationUnread]),
        badge: true,
      ),
      _MyEntry(
        MyDestination.friends,
        AnikumoIcons.groups_rounded,
        '好友动态',
        caption: S.t('看看好友最近在看什么'),
      ),
      _MyEntry(
        MyDestination.personFollows,
        AnikumoIcons.favorite_rounded,
        '关注人物',
        caption: S.t('声优与制作人员的新作品提醒'),
      ),
      _MyEntry(
        MyDestination.migration,
        Icons.move_to_inbox_rounded,
        '迁移助手',
        caption: S.t('导入其他追番应用的 JSON/CSV/TXT 名单'),
      ),
      _MyEntry(
        MyDestination.webRemote,
        Icons.settings_remote_outlined,
        '网页遥控器',
        caption: S.t('同局域网浏览器控制播放'),
      ),
      _MyEntry(
        MyDestination.profiles,
        Icons.switch_account_rounded,
        '档案切换',
        caption: S.t('家人共用设备，每人独立收藏与设置'),
        // B387 (#1): profile switching is unreachable in
        // guest mode — entry hidden, long-press included.
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.privacySpace,
        Icons.lock_rounded,
        '隐私空间',
        caption: S.t('隐藏指定收藏夹与作品，验证后显示'),
        guestHidden: true,
      ),
      _MyEntry(
        MyDestination.guestMode,
        Icons.visibility_off_rounded,
        '访客模式',
        caption: S.t('一键隐藏历史、收藏与继续观看'),
      ),
    ]),
    _MyGroup('04', 'SETTINGS', '设置', [
      _MyEntry(
        MyDestination.rules,
        AnikumoIcons.extension_rounded,
        '规则设置',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.theme,
        AnikumoIcons.palette_rounded,
        '外观设置',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.player,
        AnikumoIcons.play_circle_rounded,
        '播放设置',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.danmaku,
        AnikumoIcons.subtitles_rounded,
        '弹幕设置',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.sync,
        AnikumoIcons.cloud_sync_rounded,
        '同步备份',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.storage,
        AnikumoIcons.cleaning_services_rounded,
        '存储管理',
        editorial: true,
      ),
      _MyEntry(
        MyDestination.about,
        AnikumoIcons.info_outline_rounded,
        '关于 Anikumo',
        editorial: true,
      ),
    ]),
  ];
  final guestFiltered = !PrivacyGate.guestMode
      ? groups
      : [
          for (final group in groups)
            _MyGroup(group.index, group.label, group.title, [
              for (final entry in group.entries)
                if (!entry.guestHidden) entry,
            ]),
        ];
  // B425: user hide/order layout, applied within each
  // group; empty groups drop out. Guest hiding above
  // always wins over the user's layout.
  final def = featureSurfaceDef(FeatureSurface.my);
  final layout = FeatureLayouts.of(FeatureSurface.my);
  final rank = {
    for (final (i, id) in effectiveOrder(def, layout).indexed) id: i,
  };
  return [
    for (final group in guestFiltered)
      if (group.entries.any((e) => !isHidden(def, layout, e.destination.name)))
        _MyGroup(group.index, group.label, group.title, [
          for (final entry
              in [...group.entries]..sort(
                (a, b) => (rank[a.destination.name] ?? 1 << 20).compareTo(
                  rank[b.destination.name] ?? 1 << 20,
                ),
              ))
            if (!isHidden(def, layout, entry.destination.name)) entry,
        ]),
  ];
}

/// Shared renderer: compact stacks entries, wide pairs
/// feature rows two-across. Same table, same order.
/// B425 UI slimming: groups collapse into layers — only
/// the first group starts expanded on compact layouts,
/// the rest are one tap away (nothing removed). The
/// collapsed set is static so it survives tab switches.
class _MyGroupsView extends StatefulWidget {
  const _MyGroupsView({
    required this.stats,
    required this.onOpen,
    required this.notificationUnread,
    required this.wide,
  });

  final WatchStats stats;
  final ValueChanged<MyDestination> onOpen;
  final int notificationUnread;
  final bool wide;

  @override
  State<_MyGroupsView> createState() => _MyGroupsViewState();
}

class _MyGroupsViewState extends State<_MyGroupsView> {
  static final Set<String> _collapsed = {'数据', '工具', '设置'};

  WatchStats get stats => widget.stats;
  ValueChanged<MyDestination> get onOpen => widget.onOpen;
  int get notificationUnread => widget.notificationUnread;
  bool get wide => widget.wide;

  Widget _feature(_MyEntry entry) => Builder(
    builder: (context) {
      // B383 (#18): disguised privacy entry wears a plain
      // settings name/icon/caption chosen by the user.
      final disguised =
          entry.destination == MyDestination.privacySpace &&
          readSettingOrDefault(SettingsKeys.privacyDisguiseEnabled);
      final disguiseName = readSettingOrDefault(
        SettingsKeys.privacyDisguiseName,
      ).trim();
      return _FeatureRow(
        icon: disguised ? Icons.tune_rounded : entry.icon,
        title: disguised
            ? (disguiseName.isEmpty ? S.t('数据管理') : disguiseName)
            : S.t(entry.title),
        caption: disguised
            ? S.t('管理本机数据与显示选项')
            : entry.destination == MyDestination.profiles
            ? S.t('家人共用设备，每人独立收藏与设置；长按快速切换')
            : entry.caption,
        badgeCount: entry.badge ? notificationUnread : 0,
        onTap: () => onOpen(entry.destination),
        // B383 (#17): long-press quick profile switch.
        onLongPress:
            entry.destination == MyDestination.profiles &&
                !PrivacyGate.guestMode
            ? () => showProfileQuickSwitch(context)
            : null,
      );
    },
  );

  List<Widget> _groupChildren(_MyGroup group) {
    final collapsed = !wide && _collapsed.contains(group.title);
    final children = <Widget>[
      EditorialSectionHeader(
        index: group.index,
        label: group.label,
        title: S.t(group.title),
        subtitle: collapsed
            ? S.f('{} 个入口，点展开查看', [group.entries.length])
            : null,
        actionLabel: wide ? null : S.t(collapsed ? '展开' : '收起'),
        onAction: wide
            ? null
            : () => setState(() {
                if (collapsed) {
                  _collapsed.remove(group.title);
                } else {
                  _collapsed.add(group.title);
                }
              }),
      ),
    ];
    if (collapsed) return children;
    final features = [
      for (final e in group.entries)
        if (!e.editorial) e,
    ];
    if (wide) {
      for (var i = 0; i < features.length; i += 2) {
        children.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _feature(features[i])),
              Expanded(
                child: i + 1 < features.length
                    ? _feature(features[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      }
    } else {
      children.addAll(features.map(_feature));
    }
    final editorial = [
      for (final e in group.entries)
        if (e.editorial) e,
    ];
    Widget indexRow(int i) => EditorialIndexRow(
      index: (i + 1).toString().padLeft(2, '0'),
      icon: editorial[i].icon,
      title: S.t(editorial[i].title),
      onTap: () => onOpen(editorial[i].destination),
    );
    if (wide && editorial.isNotEmpty) {
      final half = (editorial.length + 1) ~/ 2;
      children.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                children: [
                  for (var i = 0; i < half; i++) ...[
                    if (i > 0) const EditorialHairline(),
                    indexRow(i),
                  ],
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  for (var i = half; i < editorial.length; i++) ...[
                    if (i > half) const EditorialHairline(),
                    indexRow(i),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      for (var i = 0; i < editorial.length; i++) {
        if (i > 0) children.add(const EditorialHairline());
        children.add(indexRow(i));
      }
    }
    return children;
  }

  @override
  Widget build(BuildContext context) {
    // B425: live-apply layout edits from the customize page.
    return ValueListenableBuilder<int>(
      valueListenable: FeatureLayouts.revision,
      builder: (context, _, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in _myGroups(stats, notificationUnread))
            ..._groupChildren(group),
        ],
      ),
    );
  }
}

/// Kept for compatibility with the old app-bar action; the
/// redesigned page head uses a plain IconButton instead.
class MySettingsButton extends StatelessWidget {
  const MySettingsButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: S.t('全部设置'),
      onPressed: onTap,
      icon: const Icon(AnikumoIcons.tune_rounded),
    );
  }
}
