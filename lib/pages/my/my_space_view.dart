import 'package:flutter/material.dart';
import 'package:anikumo/bean/widget/editorial_kit.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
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
              child: wide
                  ? _WideSpaceLayout(
                      stats: stats,
                      onOpen: onOpen,
                      onSettings: onSettings,
                      onReport: onReport,
                      notificationUnread: notificationUnread,
                    )
                  : _CompactSpaceLayout(
                      stats: stats,
                      onOpen: onOpen,
                      onSettings: onSettings,
                      onReport: onReport,
                      notificationUnread: notificationUnread,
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
  });

  final IconData icon;
  final String title;
  final String caption;
  final VoidCallback onTap;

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

class _CompactSpaceLayout extends StatelessWidget {
  const _CompactSpaceLayout({
    required this.stats,
    required this.onOpen,
    required this.onSettings,
    this.onReport,
    this.notificationUnread = 0,
  });

  final WatchStats stats;
  final ValueChanged<MyDestination> onOpen;
  final VoidCallback onSettings;
  final VoidCallback? onReport;
  final int notificationUnread;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileHead(stats: stats, onSettings: onSettings),
        const SizedBox(height: 18),
        if (onReport != null) ...[
          _ReportCard(onTap: onReport!),
          const SizedBox(height: 10),
        ],
        _FeatureRow(
          icon: AnikumoIcons.history_rounded,
          title: S.t('历史记录'),
          caption: stats.watchedBangumiCount == 0
              ? S.t('暂无观看记录')
              : S.t('查看观看记录'),
          onTap: () => onOpen(MyDestination.history),
        ),
        _FeatureRow(
          icon: AnikumoIcons.download_rounded,
          title: S.t('离线下载'),
          caption: stats.downloadTaskCount == 0
              ? S.t('管理离线内容')
              : S.f('{} 集下载任务', [stats.downloadTaskCount]),
          onTap: () => onOpen(MyDestination.downloads),
        ),
        _FeatureRow(
          icon: AnikumoIcons.movie_rounded,
          title: S.t('本地视频'),
          caption: S.t('播放设备上的视频文件'),
          onTap: () => onOpen(MyDestination.localVideo),
        ),
        _FeatureRow(
          icon: AnikumoIcons.inbox_rounded,
          title: S.t('通知中心'),
          caption: notificationUnread == 0
              ? S.t('查看更新与同步通知')
              : S.f('{} 条未读通知', [notificationUnread]),
          badgeCount: notificationUnread,
          onTap: () => onOpen(MyDestination.notifications),
        ),
        _FeatureRow(
          icon: AnikumoIcons.groups_rounded,
          title: S.t('好友动态'),
          caption: S.t('看看好友最近在看什么'),
          onTap: () => onOpen(MyDestination.friends),
        ),
        _FeatureRow(
          icon: AnikumoIcons.favorite_rounded,
          title: S.t('关注人物'),
          caption: S.t('声优与制作人员的新作品提醒'),
          onTap: () => onOpen(MyDestination.personFollows),
        ),
        _FeatureRow(
          icon: Icons.psychology_rounded,
          title: S.t('口味画像'),
          caption: S.t('本机生成的偏好权重，可调整'),
          onTap: () => onOpen(MyDestination.taste),
        ),
        _FeatureRow(
          icon: Icons.calendar_month_rounded,
          title: S.t('观影日历'),
          caption: S.t('更新日、观看与下载完成都在一页'),
          onTap: () => onOpen(MyDestination.watchCalendar),
        ),
        _FeatureRow(
          icon: Icons.timer_rounded,
          title: S.t('放送倒计时'),
          caption: S.t('追番下一集放送日倒计时，可选展示的番'),
          onTap: () => onOpen(MyDestination.broadcastCountdown),
        ),
        _FeatureRow(
          icon: Icons.health_and_safety_outlined,
          title: S.t('收藏健康度'),
          caption: S.t('失效源、重复、长期未看与进度异常检查'),
          onTap: () => onOpen(MyDestination.libraryHealth),
        ),
        _FeatureRow(
          icon: Icons.people_outline_rounded,
          title: S.t('双人同看'),
          caption: S.t('局域网房间聊天与播放同步'),
          onTap: () => onOpen(MyDestination.watchRoom),
        ),
        _FeatureRow(
          icon: Icons.bar_chart_outlined,
          title: S.t('数据年报'),
          caption: S.t('全年观看与阅读汇总，可生成分享图'),
          onTap: () => onOpen(MyDestination.annualReport),
        ),
        _FeatureRow(
          icon: Icons.wallpaper_outlined,
          title: S.t('视频壁纸'),
          caption: S.t('本地视频或下载剧集作发现页动态背景'),
          onTap: () => onOpen(MyDestination.videoWallpaper),
        ),
        _FeatureRow(
          icon: AnikumoIcons.data_usage_rounded,
          title: S.t('流量用量'),
          caption: S.t('接口与离线下载用了多少流量'),
          onTap: () => onOpen(MyDestination.traffic),
        ),
        _FeatureRow(
          icon: Icons.note_alt_outlined,
          title: S.t('观看笔记'),
          caption: S.t('时间戳笔记，按作品汇总可导出'),
          onTap: () => onOpen(MyDestination.watchNotes),
        ),
        _FeatureRow(
          icon: Icons.emoji_events_outlined,
          title: S.t('成就徽章'),
          caption: S.t('集数、连打卡、收藏、下载与弹幕徽章'),
          onTap: () => onOpen(MyDestination.achievements),
        ),
        _FeatureRow(
          icon: Icons.settings_remote_outlined,
          title: S.t('网页遥控器'),
          caption: S.t('同局域网浏览器控制播放'),
          onTap: () => onOpen(MyDestination.webRemote),
        ),
        _FeatureRow(
          icon: Icons.switch_account_rounded,
          title: S.t('档案切换'),
          caption: S.t('家人共用设备，每人独立收藏与设置'),
          onTap: () => onOpen(MyDestination.profiles),
        ),
        EditorialSectionHeader(
          index: '01',
          label: 'PREFERENCES',
          title: S.t('内容与偏好'),
        ),
        EditorialIndexRow(
          index: '01',
          icon: AnikumoIcons.extension_rounded,
          title: S.t('规则设置'),
          onTap: () => onOpen(MyDestination.rules),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '02',
          icon: AnikumoIcons.palette_rounded,
          title: S.t('外观设置'),
          onTap: () => onOpen(MyDestination.theme),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '03',
          icon: AnikumoIcons.play_circle_rounded,
          title: S.t('播放设置'),
          onTap: () => onOpen(MyDestination.player),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '04',
          icon: AnikumoIcons.subtitles_rounded,
          title: S.t('弹幕设置'),
          onTap: () => onOpen(MyDestination.danmaku),
        ),
        EditorialSectionHeader(
          index: '02',
          label: 'DATA & APP',
          title: S.t('数据与应用'),
        ),
        EditorialIndexRow(
          index: '01',
          icon: AnikumoIcons.cloud_sync_rounded,
          title: S.t('同步备份'),
          onTap: () => onOpen(MyDestination.sync),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '02',
          icon: AnikumoIcons.cleaning_services_rounded,
          title: S.t('存储管理'),
          onTap: () => onOpen(MyDestination.storage),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '03',
          icon: AnikumoIcons.info_outline_rounded,
          title: S.t('关于 Anikumo'),
          onTap: () => onOpen(MyDestination.about),
        ),
      ],
    );
  }
}

class _WideSpaceLayout extends StatelessWidget {
  const _WideSpaceLayout({
    required this.stats,
    required this.onOpen,
    required this.onSettings,
    this.onReport,
    this.notificationUnread = 0,
  });

  final WatchStats stats;
  final ValueChanged<MyDestination> onOpen;
  final VoidCallback onSettings;
  final VoidCallback? onReport;
  final int notificationUnread;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileHead(stats: stats, onSettings: onSettings),
        const SizedBox(height: 18),
        if (onReport != null) ...[
          _ReportCard(onTap: onReport!),
          const SizedBox(height: 10),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _FeatureRow(
                icon: AnikumoIcons.history_rounded,
                title: S.t('历史记录'),
                caption: stats.watchedBangumiCount == 0
                    ? S.t('暂无观看记录')
                    : S.t('查看观看记录'),
                onTap: () => onOpen(MyDestination.history),
              ),
            ),
            Expanded(
              child: _FeatureRow(
                icon: AnikumoIcons.download_rounded,
                title: S.t('离线下载'),
                caption: stats.downloadTaskCount == 0
                    ? S.t('管理离线内容')
                    : S.f('{} 集下载任务', [stats.downloadTaskCount]),
                onTap: () => onOpen(MyDestination.downloads),
              ),
            ),
          ],
        ),
        _FeatureRow(
          icon: AnikumoIcons.movie_rounded,
          title: S.t('本地视频'),
          caption: S.t('播放设备上的视频文件'),
          onTap: () => onOpen(MyDestination.localVideo),
        ),
        _FeatureRow(
          icon: AnikumoIcons.inbox_rounded,
          title: S.t('通知中心'),
          caption: notificationUnread == 0
              ? S.t('查看更新与同步通知')
              : S.f('{} 条未读通知', [notificationUnread]),
          badgeCount: notificationUnread,
          onTap: () => onOpen(MyDestination.notifications),
        ),
        _FeatureRow(
          icon: AnikumoIcons.groups_rounded,
          title: S.t('好友动态'),
          caption: S.t('看看好友最近在看什么'),
          onTap: () => onOpen(MyDestination.friends),
        ),
        _FeatureRow(
          icon: AnikumoIcons.favorite_rounded,
          title: S.t('关注人物'),
          caption: S.t('声优与制作人员的新作品提醒'),
          onTap: () => onOpen(MyDestination.personFollows),
        ),
        _FeatureRow(
          icon: Icons.psychology_rounded,
          title: S.t('口味画像'),
          caption: S.t('本机生成的偏好权重，可调整'),
          onTap: () => onOpen(MyDestination.taste),
        ),
        _FeatureRow(
          icon: Icons.calendar_month_rounded,
          title: S.t('观影日历'),
          caption: S.t('更新日、观看与下载完成都在一页'),
          onTap: () => onOpen(MyDestination.watchCalendar),
        ),
        _FeatureRow(
          icon: Icons.timer_rounded,
          title: S.t('放送倒计时'),
          caption: S.t('追番下一集放送日倒计时，可选展示的番'),
          onTap: () => onOpen(MyDestination.broadcastCountdown),
        ),
        _FeatureRow(
          icon: Icons.health_and_safety_outlined,
          title: S.t('收藏健康度'),
          caption: S.t('失效源、重复、长期未看与进度异常检查'),
          onTap: () => onOpen(MyDestination.libraryHealth),
        ),
        _FeatureRow(
          icon: Icons.people_outline_rounded,
          title: S.t('双人同看'),
          caption: S.t('局域网房间聊天与播放同步'),
          onTap: () => onOpen(MyDestination.watchRoom),
        ),
        _FeatureRow(
          icon: Icons.bar_chart_outlined,
          title: S.t('数据年报'),
          caption: S.t('全年观看与阅读汇总，可生成分享图'),
          onTap: () => onOpen(MyDestination.annualReport),
        ),
        _FeatureRow(
          icon: Icons.wallpaper_outlined,
          title: S.t('视频壁纸'),
          caption: S.t('本地视频或下载剧集作发现页动态背景'),
          onTap: () => onOpen(MyDestination.videoWallpaper),
        ),
        _FeatureRow(
          icon: AnikumoIcons.data_usage_rounded,
          title: S.t('流量用量'),
          caption: S.t('接口与离线下载用了多少流量'),
          onTap: () => onOpen(MyDestination.traffic),
        ),
        _FeatureRow(
          icon: Icons.note_alt_outlined,
          title: S.t('观看笔记'),
          caption: S.t('时间戳笔记，按作品汇总可导出'),
          onTap: () => onOpen(MyDestination.watchNotes),
        ),
        _FeatureRow(
          icon: Icons.emoji_events_outlined,
          title: S.t('成就徽章'),
          caption: S.t('集数、连打卡、收藏、下载与弹幕徽章'),
          onTap: () => onOpen(MyDestination.achievements),
        ),
        _FeatureRow(
          icon: Icons.settings_remote_outlined,
          title: S.t('网页遥控器'),
          caption: S.t('同局域网浏览器控制播放'),
          onTap: () => onOpen(MyDestination.webRemote),
        ),
        _FeatureRow(
          icon: Icons.switch_account_rounded,
          title: S.t('档案切换'),
          caption: S.t('家人共用设备，每人独立收藏与设置'),
          onTap: () => onOpen(MyDestination.profiles),
        ),
        EditorialSectionHeader(
          index: '01',
          label: 'PREFERENCES',
          title: S.t('内容与偏好'),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                children: [
                  EditorialIndexRow(
                    index: '01',
                    icon: AnikumoIcons.extension_rounded,
                    title: S.t('规则设置'),
                    onTap: () => onOpen(MyDestination.rules),
                  ),
                  const EditorialHairline(),
                  EditorialIndexRow(
                    index: '02',
                    icon: AnikumoIcons.palette_rounded,
                    title: S.t('外观设置'),
                    onTap: () => onOpen(MyDestination.theme),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  EditorialIndexRow(
                    index: '03',
                    icon: AnikumoIcons.play_circle_rounded,
                    title: S.t('播放设置'),
                    onTap: () => onOpen(MyDestination.player),
                  ),
                  const EditorialHairline(),
                  EditorialIndexRow(
                    index: '04',
                    icon: AnikumoIcons.subtitles_rounded,
                    title: S.t('弹幕设置'),
                    onTap: () => onOpen(MyDestination.danmaku),
                  ),
                ],
              ),
            ),
          ],
        ),
        EditorialSectionHeader(
          index: '02',
          label: 'DATA & APP',
          title: S.t('数据与应用'),
        ),
        EditorialIndexRow(
          index: '01',
          icon: AnikumoIcons.cloud_sync_rounded,
          title: S.t('同步备份'),
          onTap: () => onOpen(MyDestination.sync),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '02',
          icon: AnikumoIcons.cleaning_services_rounded,
          title: S.t('存储管理'),
          onTap: () => onOpen(MyDestination.storage),
        ),
        const EditorialHairline(),
        EditorialIndexRow(
          index: '03',
          icon: AnikumoIcons.info_outline_rounded,
          title: S.t('关于 Anikumo'),
          onTap: () => onOpen(MyDestination.about),
        ),
      ],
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
