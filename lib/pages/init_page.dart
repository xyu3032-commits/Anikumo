import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/my/my_controller.dart';
import 'package:anikumo/services/sync/bangumi_sync_service.dart';
import 'package:anikumo/services/sync/danmaku_shield_sync_service.dart';
import 'package:anikumo/services/sync/webdav.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/startup_page.dart';
import 'package:anikumo/plugins/plugins_controller.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/shaders/shader_asset_service.dart';
import 'package:anikumo/pages/download/download_controller.dart';
import 'package:anikumo/services/download/background_download_service.dart';
import 'package:anikumo/services/danmaku/shield_word_subscription.dart';
import 'package:anikumo/services/platform/app_shortcuts.dart';
import 'package:anikumo/services/platform/desktop_global_hotkeys.dart';
import 'package:anikumo/services/platform/windows_shortcut.dart';
import 'package:anikumo/services/platform/platform_environment_service.dart';
import 'package:anikumo/services/platform/app_exit.dart';
import 'package:anikumo/services/announcement/announcement_service.dart';
import 'package:anikumo/services/backup/auto_backup.dart';
import 'package:anikumo/services/backup/cloud_backup.dart';
import 'package:anikumo/services/sync/auto_sync.dart';
import 'package:anikumo/services/platform/home_widget_publisher.dart';
import 'package:anikumo/services/notifications/daily_digest.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/collect/abandoned_winback.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/services/anime/finale_reminder.dart';
import 'package:anikumo/services/social/birthday_reminders.dart';
import 'package:anikumo/services/anime/season_review.dart';
import 'package:anikumo/services/stats/watch_goal_weekly.dart';
import 'package:anikumo/services/stats/weekly_digest.dart';
import 'package:anikumo/services/collect/auto_archive.dart';
import 'package:anikumo/services/player/resume_prompt.dart';
import 'package:anikumo/services/storage/library_housekeeping.dart';
import 'package:anikumo/services/update/startup_update_check.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';

class InitPage extends StatefulWidget {
  const InitPage({
    super.key,
    required this.pluginsController,
    required this.collectController,
    required this.shaderAssetService,
    required this.myController,
    required this.downloadController,
    required this.danmakuShieldSync,
  });

  final PluginsController pluginsController;
  final CollectController collectController;
  final ShaderAssetService shaderAssetService;
  final MyController myController;
  final DownloadController downloadController;
  final DanmakuShieldSyncService danmakuShieldSync;

  @override
  State<InitPage> createState() => _InitPageState();
}

class _InitPageState extends State<InitPage> with WidgetsBindingObserver {
  PluginsController get pluginsController => widget.pluginsController;
  CollectController get collectController => widget.collectController;
  ShaderAssetService get shaderAssetService => widget.shaderAssetService;
  MyController get myController => widget.myController;
  DownloadController get downloadController => widget.downloadController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeApp());
  }

  Future<void> _initializeApp() async {
    widget.danmakuShieldSync.start();
    // Batch 276 (#62): launcher shortcuts registration.
    AppShortcuts.initialize();
    // B325 #13/#12: desktop hotkeys + stale shield-word refresh.
    DesktopGlobalHotkeys.instance.install();
    unawaited(ShieldWordSubscriptions.instance.refreshStale());
    _migrateStorage();
    _loadShaders();
    unawaited(myController.loadShieldList());
    _webDavInit();
    _bangumiInit();
    // Batch 268: the nav callbacks are cheap and must be
    // registered before any notification tap can arrive,
    // but restoring download state can take real time and
    // used to block the first navigation. It now runs after
    // the app shell is up (see the end of this method).
    _setupBackgroundDownloadNavigation();
    unawaited(_initDownloadsDeferred());

    await _checkRunningOnX11();
    await _showShortcutDialog();

    if (!mounted) {
      return;
    }
    // B376: plugin loading no longer blocks the first
    // navigation for returning users — the shell comes up
    // first and the rule list fills in behind it (the
    // list is observable, so open pages update). Only a
    // not-yet-onboarded install still waits, because the
    // onboarding decision needs to know whether any rules
    // already exist.
    if (!GStorage.getSetting(SettingsKeys.onboardingCompleted)) {
      await _pluginInit();
      if (!mounted) {
        return;
      }
      // Installs that predate the flag already have rules; don't re-onboard them.
      if (pluginsController.pluginList.isEmpty) {
        context.navigate('/onboarding');
        return;
      }
    } else {
      unawaited(_pluginInit());
    }

    final updateController = myController;
    unawaited(
      runStartupUpdateCheck(
        isEnabled: () => GStorage.getSetting(SettingsKeys.autoUpdate),
        checkForUpdate: () => updateController.checkUpdate(type: 'auto'),
      ),
    );
    // Batch 267: community announcement (published from the
    // Discord community into the repo's announcement.json).
    unawaited(runStartupAnnouncementCheck());
    // Batch 282 (#24): timed auto sync periodic re-checks;
    // the first run is in the deferred table below.
    AutoSyncService.startPeriodicChecks();
    // B376: every deferred startup hook (delays unchanged
    // from the old per-hook Future.delayed chain) now runs
    // through one merged scheduler instead of ~17 timers.
    // Each service still self-gates on its toggle and its
    // own throttle stamp, as before.
    // B387 (#7/#14): guest/lock flips republish widgets
    // and shortcuts immediately, clearing residue.
    PrivacySpace.onVisibilityChanged = () {
      unawaited(HomeWidgetPublisher.refreshForPrivacyChange());
    };
    _scheduleDeferredHooks([
      // Batch 285 (#12): resume prompt, once the shell is up.
      (8, ResumePromptService.maybeShow),
      // Batch 269: update notifications for watching works.
      (10, () => UpdateNotificationService.runChecksIfEnabled()),
      // Batch 303 (#8): followed-person new-work check.
      (12, () => PersonFollowStore.checkNewWorks()),
      // Batch 312 (#17): finale reminders.
      (14, () => FinaleReminder.check()),
      // Batch 274 (#41): scheduled local backup.
      (15, () => AutoBackupService.runIfDue()),
      // B355 (#25/#27): weekly digest + birthday checks.
      (16, () => WeeklyDigestService.checkAndNotify()),
      // B394 (#30): weekly watch-goal report push.
      (17, () => WatchGoalWeeklyReport.checkAndNotify()),
      (17, () => BirthdayReminderStore.checkAndNotify()),
      // B364 (#63): season-review prompt.
      (18, () => SeasonReviewStore.checkAndPrompt()),
      // Batch 282 (#24): first timed auto-sync run.
      (18, () => AutoSyncService.runIfDue()),
      // B365 (#67): weekly abandoned-work win-back.
      (19, () => AbandonedWinback.checkAndNotify()),
      // Batch 276 (#61): home-screen continue widget.
      (20, HomeWidgetPublisher.publishContinue),
      // Batch 289 (#14): reset player-control widget.
      (21, HomeWidgetPublisher.publishPlayerCleared),
      // Batch 283 (#23): finished-show auto archive.
      (22, AutoArchiveService.runIfDue),
      // Batch 283 (#27/#28): cache/retention housekeeping.
      (24, LibraryHousekeeping.runStartupChecks),
      // Batch 284 (#32): home-screen calendar widget.
      (26, HomeWidgetPublisher.publishCalendar),
      // B384 (#21): today-updates widget.
      (27, HomeWidgetPublisher.publishUpdates),
      // B392 (#20): favorites shortcut widget.
      (29, HomeWidgetPublisher.publishFavorites),
      // Batch 287 (#3): scheduled encrypted cloud backup.
      (28, () => CloudBackupService.runIfDue()),
      // B374 (#35): daily update digest.
      (30, () => DailyDigest.checkAndNotify()),
    ]);
    // B379 （高5): single startup-page source.
    context.navigate(StartupPage.resolve());
  }

  /// B376: merged deferred-hook scheduler. One timer chain
  /// fires each hook at its delay (seconds from scheduling,
  /// ties in list order); a failing hook is logged and
  /// never blocks the rest of the table.
  void _scheduleDeferredHooks(
    List<(int, FutureOr<void> Function())> hooks,
  ) {
    final ordered = [
      for (var i = 0; i < hooks.length; i++) (hooks[i].$1, i, hooks[i].$2),
    ]..sort((a, b) {
        final byDelay = a.$1.compareTo(b.$1);
        return byDelay != 0 ? byDelay : a.$2.compareTo(b.$2);
      });
    final start = DateTime.now();
    var index = 0;
    void arm() {
      if (index >= ordered.length) return;
      final due = start.add(Duration(seconds: ordered[index].$1));
      final wait = due.difference(DateTime.now());
      Timer(wait.isNegative ? Duration.zero : wait, () {
        while (index < ordered.length &&
            !start
                .add(Duration(seconds: ordered[index].$1))
                .isAfter(DateTime.now())) {
          final hook = ordered[index++].$3;
          try {
            final result = hook();
            if (result is Future<void>) {
              unawaited(
                result.catchError((Object e) {
                  AnikumoLogger().w('InitPage: deferred hook failed: $e');
                }),
              );
            }
          } catch (e) {
            AnikumoLogger().w('InitPage: deferred hook failed: $e');
          }
        }
        arm();
      });
    }

    arm();
  }

  /// Batch 268: download state restore, deferred until
  /// after the first navigation so a cold start reaches the
  /// home page without waiting on it.
  Future<void> _initDownloadsDeferred() async {
    try {
      await downloadController.init();
    } catch (e) {
      AnikumoLogger().e('InitPage: downloadController.init() failed', error: e);
    }
  }

  void _setupBackgroundDownloadNavigation() {
    final backgroundService = BackgroundDownloadService();

    backgroundService.onNavigateToDownloadRequested = () {
      Future.delayed(const Duration(milliseconds: 300), () {
        try {
          final navigationContext = rootNavigatorKey.currentContext;
          if (navigationContext == null || !navigationContext.mounted) return;
          final path = navigationContext.routeState(listen: false).uri.path;
          if (path.contains('/download')) return;
          navigationContext.pushNamed('/settings/download/');
        } catch (e) {
          AnikumoLogger().w(
            'InitPage: failed to navigate to download page',
            error: e,
          );
        }
      });
    };

    backgroundService.onNotificationPermissionRequired = () async {
      final result = await AnikumoDialog.show<bool>(
        clickMaskDismiss: false,
        builder: (context) {
          return AlertDialog(
            title: Text(S.t('需要通知权限')),
            content: Text(
              S.t(
                '开启通知权限后，可以在后台下载时显示进度，并防止系统终止下载任务。\n\n如果拒绝，下载功能仍可使用，但在后台时可能被系统中断。',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => AnikumoDialog.dismiss(popWith: false),
                child: Text(
                  S.t('稍后再说'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => AnikumoDialog.dismiss(popWith: true),
                child: Text(S.t('允许')),
              ),
            ],
          );
        },
      );
      return result ?? false;
    };
  }

  // migrate collect from old version (favorites)
  Future<void> _migrateStorage() async {
    await collectController.migrateCollect();
  }

  Future<void> _loadShaders() async {
    await shaderAssetService.copyShadersToExternalDirectory();
  }

  Future<void> _webDavInit() async {
    bool webDavEnable = await GStorage.getSetting(SettingsKeys.webDavEnable);
    bool webDavEnableHistory = await GStorage.getSetting(
      SettingsKeys.webDavEnableHistory,
    );
    if (webDavEnable) {
      var webDav = WebDav();
      AnikumoLogger().i('WebDav: Starting WebDav initialization');
      try {
        await webDav.init();
        await widget.danmakuShieldSync.syncIfEnabled();
        if (webDavEnableHistory) {
          try {
            await webDav.syncHistory();
            AnikumoLogger().i('WebDav: Completed syncing watch history');
          } catch (e, stackTrace) {
            AnikumoLogger().w(
              'WebDav: automatic watch history sync failed',
              error: e,
              stackTrace: stackTrace,
            );
          }
        }
      } catch (e, stackTrace) {
        AnikumoLogger().w(
          'WebDav: automatic initialization failed',
          error: e,
          stackTrace: stackTrace,
        );
      }
    }
  }

  Future<void> _bangumiInit() async {
    final bangumiEnable = GStorage.getSetting(SettingsKeys.bangumiSyncEnable);
    if (bangumiEnable) {
      final bangumi = BangumiSyncService();
      AnikumoLogger().i('Bangumi: Starting Bangumi initialization');
      try {
        await bangumi.ping();
      } catch (e) {
        AnikumoLogger().w(
          'Bangumi: initialization failed; keeping sync enabled for retry',
          error: e,
        );
        AnikumoDialog.showToast(
          message: S.f('Bangumi 暂未连接，同步设置已保留：{}', [
            BangumiSyncService.describeError(e),
          ]),
        );
      }
    }
  }

  Future<void> _checkRunningOnX11() async {
    if (!Platform.isLinux) {
      return;
    }
    bool isRunningOnX11 = await PlatformEnvironmentService.isRunningOnX11();
    if (isRunningOnX11) {
      await AnikumoDialog.show(
        clickMaskDismiss: false,
        builder: (context) {
          return PopScope(
            canPop: false,
            child: AlertDialog(
              title: Text(S.t('X11环境检测')),
              content: Text(
                S.t(
                  '检测到您当前运行在X11环境下，Anikumo在X11环境下可能出现性能问题或界面异常，建议切换到Wayland以获得更好的体验。您是否希望在X11下继续使用Anikumo？',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: AppExit.quit,
                  child: Text(
                    S.t('退出'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    AnikumoDialog.dismiss();
                  },
                  child: Text(S.t('继续')),
                ),
              ],
            ),
          );
        },
      );
    }
  }

  Future<void> _showShortcutDialog() async {
    if (!Platform.isWindows) return;
    if (GStorage.getSetting(SettingsKeys.shortcutDialogShown)) {
      return;
    }

    final create = await AnikumoDialog.show<bool>(
      clickMaskDismiss: false,
      builder: (context) => AlertDialog(
        title: Text(S.t('创建桌面快捷方式')),
        content: Text(S.t('是否在桌面创建 anikumo 的快捷方式？')),
        actions: [
          TextButton(
            onPressed: () => AnikumoDialog.dismiss(popWith: false),
            child: Text(
              S.t('暂不创建'),
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () => AnikumoDialog.dismiss(popWith: true),
            child: Text(S.t('创建')),
          ),
        ],
      ),
    );

    await GStorage.putSetting(SettingsKeys.shortcutDialogShown, true);
    if (create ?? false) {
      final success = await WindowsShortcut.createDesktopShortcut();
      AnikumoDialog.showToast(
        message: success ? S.t('桌面快捷方式已创建') : S.t('桌面快捷方式创建失败'),
      );
    }
  }

  Future<void> _pluginInit() async {
    try {
      await pluginsController.init();
      // Batch 59: no rule catalog — no startup update check.
    } catch (error, stackTrace) {
      AnikumoLogger().e(
        'Plugin: failed to initialize rules',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Batch 298 (#9): keep the continue-watching widget
    // fresh — republish on resume; the publisher itself
    // dedupes unchanged state.
    if (state == AppLifecycleState.resumed) {
      unawaited(HomeWidgetPublisher.publishContinue());
      unawaited(HomeWidgetPublisher.publishFavorites());
    }
  }

  @override
  Widget build(BuildContext context) {
    return const LoadingWidget();
  }
}

class LoadingWidget extends StatelessWidget {
  const LoadingWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(body: Container());
  }
}
