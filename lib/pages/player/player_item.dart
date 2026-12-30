import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:anikumo/pages/player/live_translate_overlay.dart';
import 'package:anikumo/pages/player/lock_screen_subtitle_bridge.dart';
import 'package:anikumo/pages/player/subtitle_overlay_bridge.dart';
import 'package:anikumo/services/player/headset_keys.dart';
import 'package:anikumo/pages/player/local_danmaku_mount.dart';
import 'package:anikumo/pages/player/player_item_panel.dart';
import 'package:anikumo/pages/player/player_keyboard_shortcuts.dart';
import 'package:anikumo/pages/player/controller/player_super_resolution.dart';
import 'package:anikumo/pages/player/player_panel_hold.dart';
import 'package:anikumo/pages/player/player_pointer_interaction.dart';
import 'package:anikumo/pages/player/player_gesture_detector.dart';
import 'package:anikumo/pages/player/play_queue_sheet.dart';
import 'package:anikumo/pages/player/touch_lock_overlay.dart';
import 'package:anikumo/services/player/play_queue.dart';
import 'package:anikumo/services/player/player_gesture_map.dart';
import 'package:anikumo/services/player/screenshot_watermark.dart';
import 'package:anikumo/services/player/focus_mode.dart';
import 'package:anikumo/services/player/watch_environment.dart';
import 'package:anikumo/services/player/smart_speed.dart';
import 'package:anikumo/services/player/adaptive_quality.dart';
import 'package:anikumo/services/player/video_quality.dart';
import 'package:anikumo/services/subtitle/subtitle_fonts.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';
import 'package:anikumo/pages/player/player_screenshot_feedback_overlay.dart';
import 'package:anikumo/pages/player/player_screenshot_sheet.dart';
import 'package:anikumo/pages/player/controller/player_screenshot_controller.dart';
import 'package:anikumo/pages/player/syncplay_sheet.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/pip_utils.dart';
import 'package:anikumo/services/platform/home_widget_publisher.dart';
import 'package:anikumo/services/player/skip_learn.dart';
import 'package:anikumo/services/player/scene_gif.dart';
import 'package:anikumo/services/player/scene_moments.dart';
import 'package:anikumo/services/player/skip_library.dart';
import 'package:anikumo/services/player/skip_settings.dart';
import 'package:anikumo/services/sync/webdav.dart';
import 'package:flutter/gestures.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/video/video_controller.dart';
import 'package:window_manager/window_manager.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/video_details_sheet.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:anikumo/pages/history/history_controller.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/pages/player/controller/player_danmaku_controller.dart';
import 'package:anikumo/pages/player/danmaku_source_sheet.dart';
import 'package:anikumo/pages/player/player_item_surface.dart';
import 'package:mobx/mobx.dart' as mobx;
import 'package:anikumo/pages/my/my_controller.dart';
import 'package:saver_gallery/saver_gallery.dart';
import 'package:anikumo/services/player/audio_controller.dart';
import 'package:anikumo/services/player/rest_reminder.dart';
import 'package:anikumo/services/player/low_battery.dart';
import 'package:anikumo/services/player/timed_shutdown_service.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/services/platform/player_menu_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import '../../utils/error_message.dart';

class PlayerItem extends StatefulWidget {
  const PlayerItem({
    super.key,
    required this.playerController,
    required this.videoPageController,
    required this.fillsWindow,
    this.onToggleSidePanel,
    required this.changeEpisode,
    required this.onBackPressed,
    required this.keyboardFocus,
    required this.pauseForTimedShutdown,
    this.disableAnimations = false,
    this.onSwitchSource,
  });

  final PlayerController playerController;
  final VideoPageController videoPageController;
  final bool fillsWindow;
  final VoidCallback? onToggleSidePanel;

  /// Batch 116: open the in-player source switcher (page-level,
  /// because applying a pick reloads the page's playback state).
  final VoidCallback? onSwitchSource;
  final Future<void> Function(int episode, {int currentRoad, int offset})
  changeEpisode;
  final VoidCallback onBackPressed;
  final FocusNode keyboardFocus;
  final bool disableAnimations;
  final VoidCallback pauseForTimedShutdown;

  @override
  State<PlayerItem> createState() => _PlayerItemState();
}

class _PlayerItemState extends State<PlayerItem>
    with
        WindowListener,
        WidgetsBindingObserver,
        TickerProviderStateMixin,
        AnikumoDialogOwner {
  late final PlayerController playerController;
  late final VideoPageController videoPageController =
      widget.videoPageController;
  final HistoryController historyController = inject<HistoryController>();
  final MyController myController = inject<MyController>();
  AudioController get _audioController => playerController.audioController;
  late final Map<String, PlayerShortcutAction> keyboardActions;
  late final Map<String, PlayerLongPressShortcutActions>
  keyboardLongPressActions;

  late bool webDavEnable;
  late bool webDavEnableHistory;

  final _danmuKey = GlobalKey();
  final _panelKey = GlobalKey();
  final _videoSurfaceKey = GlobalKey();
  late bool _border;
  late double _opacity;
  double get _fontSize => GStorage.getSetting(
    SettingsKeys.danmakuFontSize,
    context: SettingContext(
      compactLayout: MediaQuery.sizeOf(context).shortestSide < 600,
    ),
  );
  late double _danmakuArea;
  late bool _hideTop;
  late bool _hideBottom;
  late bool _hideScroll;
  late bool _massiveMode;
  late bool _danmakuColor;
  late bool _danmakuBiliBiliSource;
  late bool _danmakuGamerSource;
  late bool _danmakuDanDanSource;
  late double _danmakuDuration;
  late double _danmakuLineHeight;
  late int _danmakuFontWeight;
  late bool _danmakuUseSystemFont;
  late double _danmakuBorderSize;

  late bool autoPlayNext;
  late bool backgroundPlayback;
  late bool brightnessVolumeGesture;

  // Playback enhancements: per-episode guards for OP/ED skip, the
  // mid-playback prefetch retry, single-loop and the next-episode
  // countdown (value = seconds remaining, null = hidden).
  String? _opSkipHandledKey;
  String? _edSkipHandledKey;
  // B368 (#6): skip-point learning observation state.
  String? _skipLearnKey;
  Duration? _skipLearnPrevPosition;
  int _skipLearnPlayedSeconds = 0;
  String? _midPrefetchKey;
  String? _loopHandledKey;
  String? _countdownSuppressedKey;

  // Batch 277 (#1, #3): per-episode guards for the
  // play-queue completion advance and the 80% late
  // prefetch.
  String? _queueAdvanceKey;
  bool _queueAdvanceFailed = false;
  String? _latePrefetchKey;
  final ValueNotifier<int?> _nextCountdownSeconds = ValueNotifier<int?>(null);

  // Auto-hide delay in milliseconds.
  late int playerControllerLayerDisappearTime;

  Timer? hideTimer;
  Timer? playerTimer;
  Timer? mouseScrollerTimer;
  Timer? _adjustmentHudHideTimer;
  final Set<PlayerPanelHold> _playerPanelHolds = <PlayerPanelHold>{};
  int _openPlayerMenuCount = 0;
  PlayerPanelHold? _progressBarDragHold;
  PointerDeviceKind? _lastTapPointerKind;
  PointerDeviceKind? _lastDoubleTapPointerKind;

  /// Batch 273 (#54): horizontal position (0..1) of the
  /// last double tap, for the side-seek action mode.
  double? _lastDoubleTapFraction;

  /// Batch 305 (#19): two-finger tap tracking for the
  /// customizable gesture map. [_twoFingerDownAt] also
  /// lets the single-tap handler stand down when the
  /// user mapped the two-finger gesture.
  final Set<int> _activePointers = {};
  final Map<int, Offset> _pointerStarts = {};
  DateTime? _twoFingerDownAt;
  bool _twoFingerMoved = false;

  late final AnimationController _panelVisibilityController;
  late final AnimationController _screenshotFeedbackController;
  late final Animation<double> _screenshotFeedbackAnimation;
  late final PlayerScreenshotController _screenshots =
      playerController.screenshots;
  bool _screenshotSheetOpen = false;

  /// Batch 346: sheets/dialogs launched from this State
  /// must capture the panel's dark immersive theme, not
  /// the app theme above it — the panel element sits
  /// under that Theme, this State does not. Falls back
  /// to this context while the panel is unmounted (PiP).
  BuildContext get _sheetContext => _panelKey.currentContext ?? context;

  double lastPlayerSpeed = 1.0;
  late double longPressPlaySpeed;
  bool? _lastPipPlaying;
  bool? _lastPipDanmakuEnabled;
  Rect? _lastPipSourceRect;
  bool _pipSourceRectSyncScheduled = false;
  bool _pipEnterRequested = false;
  late mobx.ReactionDisposer _playerSizeListener;

  late mobx.ReactionDisposer _fullscreenListener;

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _scheduleAndroidPIPSourceRectSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _savePlaybackProgressNow();
    }
    if (state == AppLifecycleState.paused && !backgroundPlayback) {
      // Suspend before awaiting pause so a later resume wins; pause alone keeps prefetching.
      final suspend = playerController.playback.setPrefetchSuspended(true);
      if (playerController.playback.mediaPlayer != null &&
          playerController.playback.playerPlaying) {
        try {
          await playerController.pause(enableSync: false);
        } catch (_) {}
      }
      await suspend;
      return;
    }
    if (state == AppLifecycleState.resumed) {
      await playerController.playback.setPrefetchSuspended(false);
    }
    try {
      if (playerController.playback.playerPlaying) {
        playerController.danmaku.canvasController.resume();
      }
    } catch (_) {}
  }

  Future<void> _syncAndroidAutoEnterPIPSetting() async {
    if (!Platform.isAndroid) {
      return;
    }
    // Batch 116: go through the single effective-value sync — the
    // raw auto-enter switch alone must not re-enable the system
    // PiP while the in-app mini mode is on.
    try {
      await PipUtils.syncAndroidAutoEnterPIP();
    } catch (e) {
      AnikumoLogger().w(
        'PlayerItem: failed to sync android auto enter pip setting',
        error: e,
      );
    }
  }

  Future<void> _syncAndroidPIPPlayerPageState(bool inPlayerPage) async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await PipUtils.setAndroidPIPInPlayerPage(inPlayerPage);
    } catch (e) {
      AnikumoLogger().w(
        'PlayerItem: failed to sync android pip player page state',
        error: e,
      );
    }
  }

  Future<void> _updateAndroidPIPActions({bool force = false}) async {
    if (!Platform.isAndroid) {
      return;
    }
    final bool playing = playerController.playback.playing;
    final bool danmakuEnabled = playerController.danmaku.danmakuOn;
    // In picture in picture the measured rect is the small window itself.
    final Rect? sourceRect = videoPageController.isPip
        ? _lastPipSourceRect
        : _androidPIPSourceRect();
    if (!force &&
        _lastPipPlaying == playing &&
        _lastPipDanmakuEnabled == danmakuEnabled &&
        _lastPipSourceRect == sourceRect) {
      return;
    }

    _lastPipPlaying = playing;
    _lastPipDanmakuEnabled = danmakuEnabled;
    _lastPipSourceRect = sourceRect;
    await PipUtils.updateAndroidPIPActions(
      playing: playing,
      danmakuEnabled: danmakuEnabled,
      width: playerController.debug.playerWidth,
      height: playerController.debug.playerHeight,
      sourceRect: sourceRect,
    );
  }

  // Android PiP expects the letterboxed video bounds in physical pixels.
  Rect? _androidPIPSourceRect() {
    if (!mounted) {
      return null;
    }
    final renderObject = _videoSurfaceKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return null;
    }
    final Size size = renderObject.size;
    if (size.isEmpty) {
      return null;
    }
    Rect rect = Offset.zero & size;
    final int videoWidth = playerController.debug.playerWidth;
    final int videoHeight = playerController.debug.playerHeight;
    if (videoWidth > 0 && videoHeight > 0) {
      final double scale =
          (rect.width / videoWidth) < (rect.height / videoHeight)
          ? rect.width / videoWidth
          : rect.height / videoHeight;
      rect = Rect.fromCenter(
        center: rect.center,
        width: videoWidth * scale,
        height: videoHeight * scale,
      );
    }
    // Convert the fitted video rectangle to window coordinates for native PiP.
    rect = MatrixUtils.transformRect(renderObject.getTransformTo(null), rect);
    final double ratio = MediaQuery.devicePixelRatioOf(context);
    return Rect.fromLTRB(
      rect.left * ratio,
      rect.top * ratio,
      rect.right * ratio,
      rect.bottom * ratio,
    );
  }

  // Remove controls before PiP entry to avoid rebuilding during the resize animation.
  Future<void> enterAndroidPictureInPicture() async {
    if (!Platform.isAndroid || !mounted) {
      return;
    }
    final bool supported = await PipUtils.isAndroidPIPSupported();
    if (!mounted) {
      return;
    }
    if (!supported) {
      AnikumoDialog.showToast(message: S.t('当前设备不支持画中画'));
      return;
    }
    setState(() {
      _pipEnterRequested = true;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) {
      return;
    }
    await _updateAndroidPIPActions(force: true);
    final bool entered = await PipUtils.enterAndroidPIPWindow(
      width: playerController.debug.playerWidth,
      height: playerController.debug.playerHeight,
    );
    if (entered || !mounted) {
      return;
    }
    AnikumoDialog.showToast(message: S.t('进入画中画失败'));
    setState(() {
      _pipEnterRequested = false;
    });
  }

  void _handleAndroidPIPModeChanged(bool inPipMode) {
    if (!mounted || videoPageController.isPip == inPipMode) {
      return;
    }
    setState(() {
      videoPageController.isPip = inPipMode;
    });
    if (!inPipMode) {
      _pipEnterRequested = false;
      _scheduleAndroidPIPSourceRectSync();
    }
  }

  void _scheduleAndroidPIPSourceRectSync() {
    if (!Platform.isAndroid || _pipSourceRectSyncScheduled) {
      return;
    }
    _pipSourceRectSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pipSourceRectSyncScheduled = false;
      if (!mounted) {
        return;
      }
      unawaited(_updateAndroidPIPActions());
    });
  }

  Future<void> _syncPIPAspectWhenVideoSizeReady() async {
    if (playerController.debug.playerWidth <= 0 ||
        playerController.debug.playerHeight <= 0) {
      return;
    }
    if (Platform.isAndroid) {
      await _updateAndroidPIPActions(force: true);
      return;
    }
    if (isDesktop() && videoPageController.isPip) {
      await PipUtils.enterDesktopPIPWindow(
        width: playerController.debug.playerWidth,
        height: playerController.debug.playerHeight,
      );
    }
  }

  void _initKeyboardActions() {
    keyboardActions = {
      'playorpause': () => playerController.playOrPause(),
      'forward': handleShortcutForwardDown,
      'rewind': handleShortcutRewind,
      'next': () => handlePreNextEpisode('next'),
      'prev': () => handlePreNextEpisode('prev'),
      'volumeup': () => handleShortcutVolumeChange('up'),
      'volumedown': () => handleShortcutVolumeChange('down'),
      'togglemute': () => handleShortcutVolumeChange('mute'),
      'fullscreen': () => handleShortcutFullscreen(),
      'screenshot': handleScreenshot,
      'skip': skipOP,
      'exitfullscreen': () => handleShortcutExitFullscreen(),
      'toggledanmaku': () => handleDanmaku(),
      'speed1': () => setPlaybackSpeed(1.0),
      'speed2': () => setPlaybackSpeed(2.0),
      'speed3': () => setPlaybackSpeed(3.0),
      'speedup': () => handleSpeedChange('up'),
      'speeddown': () => handleSpeedChange('down'),
      'search': () => context.pushNamed('/search/'),
    };
    keyboardLongPressActions = {
      'forward': PlayerLongPressShortcutActions(
        onRepeat: handleShortcutForwardRepeat,
        onRelease: handleShortcutForwardUp,
      ),
    };
  }

  void _initPlayerMenu() {
    unawaited(PlayerMenuService.initialize(keyboardActions));
  }

  void _disposePlayerMenu() {
    unawaited(PlayerMenuService.dispose());
  }

  Future<void> handlePreNextEpisode(String direction) async {
    if (videoPageController.loading) return;
    final selection = videoPageController.selectedEpisode;
    final currentRoad = selection.road;
    final episodes = videoPageController.roadList[currentRoad].data;
    int targetEpisode;
    if (direction == 'next') {
      targetEpisode = selection.episode + 1;
    } else if (direction == 'prev') {
      targetEpisode = selection.episode - 1;
    } else {
      return;
    }

    if (targetEpisode > episodes.length) {
      AnikumoDialog.showToast(message: S.t('已经是最新一集'));
      return;
    }
    if (targetEpisode <= 0) {
      AnikumoDialog.showToast(message: S.t('已经是第一集'));
      return;
    }

    final targetSelection = VideoEpisodeSelection(
      episode: targetEpisode,
      road: currentRoad,
    );
    final targetRef = videoPageController.resolveEpisode(targetSelection);
    if (targetRef != null) {
      AnikumoDialog.showToast(message: S.f('正在加载{}', [targetRef.displayTitle]));
    }
    widget.changeEpisode(targetEpisode, currentRoad: currentRoad);
  }

  Future<void> handleShortcutRewind() async {
    try {
      await _seekWithPlayerTimer(
        () => playerController.seekBy(
          Duration(seconds: -playerController.playback.arrowKeySkipTime),
        ),
      );
    } catch (e) {
      AnikumoLogger().e('PlayerController: seek failed', error: e);
    }
  }

  void handleShortcutForwardDown() {
    lastPlayerSpeed = playerController.playback.playerSpeed;
  }

  Future<void> handleShortcutForwardRepeat() async {
    final double defaultShortcutForwardPlaySpeed = GStorage.getSetting(
      SettingsKeys.defaultShortcutForwardPlaySpeed,
    );
    if (playerController.playback.playerSpeed <
        defaultShortcutForwardPlaySpeed) {
      playerController.panel.showPlaySpeed = true;
      await setPlaybackSpeed(defaultShortcutForwardPlaySpeed, remember: false);
    }
  }

  Future<void> handleShortcutForwardUp() async {
    if (playerController.panel.showPlaySpeed) {
      playerController.panel.showPlaySpeed = false;
      await setPlaybackSpeed(lastPlayerSpeed, remember: false);
    } else {
      try {
        await _seekWithPlayerTimer(
          () => playerController.seekBy(
            Duration(seconds: playerController.playback.arrowKeySkipTime),
          ),
        );
      } catch (e) {
        AnikumoLogger().e('PlayerController: seek failed', error: e);
      }
    }
  }

  void handleShortcutFullscreen() {
    if (!videoPageController.isPip) handleFullscreen();
  }

  void handleShortcutExitFullscreen() {
    if (videoPageController.isFullscreen) {
      unawaited(videoPageController.fullscreen.setFullscreen(false));
    } else if (isDesktop() && !Platform.isMacOS) {
      playerController.pause();
      windowManager.hide();
    }
  }

  void _toggleVideoController() {
    if (playerController.panel.showVideoController) {
      hideVideoController();
    } else {
      showVideoController();
    }
  }

  void _handleTap(PointerDeviceKind? pointerKind) {
    // Batch 305 (#19): when the two-finger tap is mapped,
    // hold the single tap briefly so a two-finger tap
    // does not also toggle playback. Unmapped (the
    // default) keeps the zero-latency legacy path.
    final twoFinger = PlayerGestures.customMap()?.actionFor(
      PlayerGesture.twoFingerTap,
    );
    if (twoFinger != null && twoFinger != PlayerGestureAction.none) {
      final downAt = _twoFingerDownAt;
      if (downAt != null &&
          DateTime.now().difference(downAt) <
              const Duration(milliseconds: 600)) {
        return;
      }
      Future<void>.delayed(const Duration(milliseconds: 280), () {
        if (!mounted) return;
        final at = _twoFingerDownAt;
        if (at != null &&
            DateTime.now().difference(at) < const Duration(milliseconds: 600)) {
          return;
        }
        _handleTapNow(pointerKind);
      });
      return;
    }
    _handleTapNow(pointerKind);
  }

  void _handleTapNow(PointerDeviceKind? pointerKind) {
    // Batch 314 (#27): in VR the gaze dot is the cursor
    // and a tap is play/pause — panel toggling makes no
    // sense inside a headset.
    if (playerController.vrEnabled.value) {
      playerController.playOrPause();
      return;
    }
    if (shouldToggleControllerOnPrimaryTap(
      isDesktop: isDesktop(),
      pointerKind: pointerKind,
    )) {
      _toggleVideoController();
      return;
    }
    playerController.playOrPause();
  }

  /// Batch 305 (#19): run one mapped gesture action.
  /// Brightness/volume/speedBoost are continuous/hold
  /// actions handled by their own gesture paths and
  /// never dispatched here.
  void _runGestureAction(PlayerGestureAction action) {
    switch (action) {
      case PlayerGestureAction.none:
      case PlayerGestureAction.brightness:
      case PlayerGestureAction.volume:
      case PlayerGestureAction.speedBoost:
        return;
      case PlayerGestureAction.playPause:
        playerController.playOrPause();
      case PlayerGestureAction.seekBack:
        final target =
            playerController.playback.currentPosition -
            Duration(seconds: PlayerGestures.seekSeconds);
        playerController.seek(target < Duration.zero ? Duration.zero : target);
      case PlayerGestureAction.seekForward:
        playerController.seek(
          playerController.playback.currentPosition +
              Duration(seconds: PlayerGestures.seekSeconds),
        );
      case PlayerGestureAction.speedCycle:
        const speeds = [1.0, 1.25, 1.5, 2.0, 3.0];
        final current = playerController.playback.playerSpeed;
        final next = speeds.firstWhere(
          (s) => s > current + 0.01,
          orElse: () => speeds.first,
        );
        unawaited(setPlaybackSpeed(next));
      case PlayerGestureAction.screenshot:
        unawaited(handleScreenshot());
      case PlayerGestureAction.lock:
        setState(() => playerController.panel.touchLocked = true);
      case PlayerGestureAction.nextEpisode:
        handlePreNextEpisode('next');
      case PlayerGestureAction.prevEpisode:
        handlePreNextEpisode('prev');
      case PlayerGestureAction.danmakuToggle:
        handleDanmaku();
      case PlayerGestureAction.fullscreen:
        handleFullscreen();
    }
  }

  void _handleDoubleTap(PointerDeviceKind? pointerKind) {
    // Batch 305 (#19): a customized gesture map decides
    // per zone; uncustomized keeps the legacy setting.
    final custom = PlayerGestures.customMap();
    if (custom != null) {
      final fraction = _lastDoubleTapFraction ?? 0.5;
      final gesture = fraction < 1 / 3
          ? PlayerGesture.doubleTapLeft
          : fraction > 2 / 3
          ? PlayerGesture.doubleTapRight
          : PlayerGesture.doubleTapCenter;
      _runGestureAction(custom.actionFor(gesture));
      return;
    }
    // Batch 273 (#54): the double-tap action is a user
    // setting — classic play/pause toggle, side seek,
    // or fullscreen.
    final action = GStorage.getSetting(SettingsKeys.doubleTapAction);
    if (action == 'fullscreen') {
      handleFullscreen();
      return;
    }
    if (action == 'seek' && _lastDoubleTapFraction != null) {
      final fraction = _lastDoubleTapFraction!;
      if (fraction < 1 / 3) {
        final target =
            playerController.playback.currentPosition -
            const Duration(seconds: 10);
        playerController.seek(target < Duration.zero ? Duration.zero : target);
        return;
      }
      if (fraction > 2 / 3) {
        playerController.seek(
          playerController.playback.currentPosition +
              const Duration(seconds: 10),
        );
        return;
      }
      playerController.playOrPause();
      return;
    }
    if (shouldToggleFullscreenOnDoubleTap(
      isDesktop: isDesktop(),
      isPip: videoPageController.isPip,
      pointerKind: pointerKind,
    )) {
      handleFullscreen();
      return;
    }
    playerController.playOrPause();
  }

  void _handleMouseScroller() {
    playerController.panel.showVolume = true;
    mouseScrollerTimer?.cancel();
    mouseScrollerTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        playerController.panel.showVolume = false;
      }
      mouseScrollerTimer = null;
    });
  }

  void _cancelAdjustmentHudHideTimer() {
    _adjustmentHudHideTimer?.cancel();
    _adjustmentHudHideTimer = null;
  }

  void _showVolumeAdjustmentHud() {
    _cancelAdjustmentHudHideTimer();
    playerController.panel.showBrightness = false;
    playerController.panel.showVolume = true;
  }

  void _showBrightnessAdjustmentHud() {
    _cancelAdjustmentHudHideTimer();
    playerController.panel.showVolume = false;
    playerController.panel.showBrightness = true;
  }

  void _scheduleAdjustmentHudHide({
    Duration delay = const Duration(milliseconds: 650),
  }) {
    _cancelAdjustmentHudHideTimer();
    _adjustmentHudHideTimer = Timer(delay, () {
      if (mounted) {
        playerController.panel.showVolume = false;
        playerController.panel.showBrightness = false;
      }
      _adjustmentHudHideTimer = null;
    });
  }

  void _finishAdjustmentGesture() {
    if (!brightnessVolumeGesture) {
      return;
    }
    if (playerController.panel.volumeSeeking) {
      playerController.panel.volumeSeeking = false;
      unawaited(playerController.finishVolumeGesture());
    }
    if (playerController.panel.brightnessSeeking) {
      playerController.panel.brightnessSeeking = false;
    }
    _scheduleAdjustmentHudHide();
  }

  Future<void> skipOP() async {
    await playerController.seekBy(
      Duration(seconds: playerController.playback.buttonSkipTime),
    );
  }

  void handleDanmaku() {
    playerController.danmaku.canvasController.clear();
    if (playerController.danmaku.danmakuOn) {
      playerController.danmaku.setDanmakuEnabled(false);
      GStorage.putSetting(SettingsKeys.danmakuEnabledByDefault, false);
      unawaited(_updateAndroidPIPActions(force: true));
      return;
    }
    if (playerController.danmaku.danDanmakus.isEmpty) {
      showDanmakuSwitch();
      unawaited(_updateAndroidPIPActions(force: true));
      return;
    }
    playerController.danmaku.setDanmakuEnabled(true);
    GStorage.putSetting(SettingsKeys.danmakuEnabledByDefault, true);
    unawaited(_updateAndroidPIPActions(force: true));
  }

  Future<void> _syncHistoryWithWebDav() async {
    if (webDavEnable && webDavEnableHistory) {
      try {
        var webDav = WebDav();
        await webDav.syncHistory();
      } catch (e) {
        AnikumoLogger().w('WebDav: auto history sync failed', error: e);
      }
    }
  }

  Future<void> _bindAudioService() async {
    try {
      await _audioController.bindCallbacks(
        onPlay: () => playerController.play(),
        onPause: () => playerController.pause(),
        onSkipToNext: () => handlePreNextEpisode('next'),
        onSkipToPrevious: () => handlePreNextEpisode('prev'),
        onSeek: (position) => playerController.seek(position),
        artworkUrl: videoPageController.bangumiItem.images['large'],
        // Batch 314 (#30): headset presses run through
        // the same action executor as gestures; the
        // triple-press default (seekBack in the shared
        // action set) means previous episode here.
        onHeadsetAction: (press, action) {
          if (!mounted) return;
          if (press == HeadsetPress.triple &&
              action == PlayerGestureAction.seekBack) {
            handlePreNextEpisode('prev');
            return;
          }
          _runGestureAction(action);
        },
      );
      _syncAudioServiceState();
    } catch (e) {
      AnikumoLogger().w('AudioController: failed to bind callbacks', error: e);
    }
  }

  void _syncAudioServiceState() {
    try {
      final selection = videoPageController.playbackEpisode;
      final currentRoad = selection.road;
      final currentEpisode = selection.episode;
      if (videoPageController.roadList.isEmpty ||
          currentRoad < 0 ||
          currentRoad >= videoPageController.roadList.length) {
        return;
      }
      final currentRoadData = videoPageController.roadList[currentRoad];
      if (currentEpisode <= 0 || currentRoadData.data.isEmpty) return;
      final episodeRef = videoPageController.resolveEpisode(selection);
      if (episodeRef == null) return;
      final queueIndex = episodeRef.listIndex - 1;

      if (playerController.playback.duration <= Duration.zero) return;

      final canSkipToPrevious = currentEpisode > 1;
      final canSkipToNext = currentEpisode < currentRoadData.data.length;
      final bangumiTitle = videoPageController.bangumiItem.nameCn.isNotEmpty
          ? videoPageController.bangumiItem.nameCn
          : videoPageController.bangumiItem.name;

      // Batch 289 (#14): mirror the same state to the
      // player-control home-screen widget (deduplicated
      // inside the publisher — this runs about once a
      // second while playing).
      unawaited(
        HomeWidgetPublisher.publishPlayer(
          active: true,
          title: bangumiTitle,
          subtitle: episodeRef.displayTitle,
          playing: playerController.playback.playing,
          canPrevious: canSkipToPrevious,
          canNext: canSkipToNext,
        ),
      );

      unawaited(
        _audioController.updateSession(
          mediaId:
              '${videoPageController.bangumiItem.id}_${currentRoad}_$currentEpisode',
          title: bangumiTitle,
          album: videoPageController.isOfflineMode
              ? videoPageController.offlinePluginName
              : videoPageController.currentPlugin.name,
          artist: episodeRef.displayTitle,
          duration: playerController.playback.duration,
          playing: playerController.playback.playing,
          loading: playerController.playback.loading,
          buffering: playerController.playback.isBuffering,
          completed: playerController.playback.completed,
          updatePosition: playerController.playback.currentPosition,
          bufferedPosition: playerController.playback.buffer,
          speed: playerController.playback.playerSpeed,
          queueIndex: queueIndex,
          canSkipToNext: canSkipToNext,
          canSkipToPrevious: canSkipToPrevious,
        ),
      );
    } catch (e) {
      AnikumoLogger().w(
        'AudioController: failed to sync playback state',
        error: e,
      );
    }
  }

  void _handleFullscreenChange() async {
    playerController.panel.lockPanel = false;
    _releasePlayerPanelHolds();
    playerController.danmaku.canvasController.clear();
    _scheduleAndroidPIPSourceRectSync();

    await _syncHistoryWithWebDav();
  }

  void handleProgressBarDragStart() {
    _beginInteractiveSeek();
    _syncAudioServiceState();
    _progressBarDragHold = acquirePlayerPanelHold();
  }

  void handleProgressBarDragEnd(bool cancelled) {
    unawaited(_finishInteractiveSeek(cancelled: cancelled));
  }

  void _beginInteractiveSeek() {
    _progressBarDragHold?.release();
    _progressBarDragHold = null;
    playerTimer?.cancel();
    playerController.seeking.beginInteractiveSeek();
  }

  Future<void> _finishInteractiveSeek({bool cancelled = false}) async {
    var completed = false;
    try {
      completed = await playerController.seeking.finishInteractiveSeek(
        cancelled: cancelled,
      );
    } catch (e) {
      AnikumoLogger().e('PlayerController: interactive seek failed', error: e);
    }
    if (!mounted ||
        (!completed && playerController.seeking.hasActiveInteractiveSeek)) {
      return;
    }
    _progressBarDragHold?.release();
    _progressBarDragHold = null;
    if (completed) {
      _syncAudioServiceState();
    }
    _restartPlayerTimer();
  }

  void _restartPlayerTimer() {
    playerTimer?.cancel();
    playerTimer = getPlayerTimer();
  }

  Future<void> _seekWithPlayerTimer(Future<void> Function() seekAction) async {
    playerTimer?.cancel();
    try {
      await seekAction();
    } finally {
      if (mounted) {
        _restartPlayerTimer();
      }
    }
  }

  bool _recordingGif = false;

  /// Batch 273 (#10): records a short GIF from the
  /// playing video — ten frames over three seconds,
  /// downscaled to 480px wide, saved where the user
  /// picks. Frame capture reuses the screenshot path.
  Future<void> handleRecordGif() async {
    if (_recordingGif || !mounted) return;
    // B375 (#6): claim synchronously before any await.
    _recordingGif = true;
    try {
      final player = playerController.playback.mediaPlayer;
      if (player == null || videoPageController.loading) {
        AnikumoDialog.showToast(message: S.t('暂未获取到画面，请等视频显示后重试'));
        return;
      }
      if (!playerController.playback.playing) {
        AnikumoDialog.showToast(message: S.t('请先播放视频再录制 GIF'));
        return;
      }
      AnikumoDialog.showToast(message: S.t('正在录制 GIF…'));
      final startPosition = playerController.playback.currentPosition;
      final startEpisode = videoPageController.playbackEpisode;
      final pngFrames = <Uint8List>[];
      for (var i = 0; i < 10; i++) {
        // B375 (#6): pausing or switching episode
        // mid-capture cancels instead of filing frozen /
        // next-episode frames under this moment.
        if (!mounted ||
            !playerController.playback.playing ||
            videoPageController.playbackEpisode != startEpisode) {
          if (mounted) {
            AnikumoDialog.showToast(message: S.t('录制中播放状态变化，GIF 已取消'));
          }
          return;
        }
        final png = await playerController.screenshotPng();
        if (png != null) pngFrames.add(png);
        if (i < 9) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
      }
      // B369 (#9): encode through the shared service and
      // file the result into the scene-moment collection;
      // the save-as picker stays as an extra export.
      final bytes = SceneGif.encodePngFrames(pngFrames);
      if (bytes == null || !mounted) {
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('GIF 录制失败，可改用截图收藏名场面'));
        }
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final gifFile = await SceneGif.save('scene-$now', bytes);
      final episode = videoPageController.playbackEpisode;
      await SceneMomentStore.add(
        SceneMoment(
          id: 'scene-$now',
          bangumiId: videoPageController.bangumiItem.id,
          title: videoPageController.title,
          episode:
              videoPageController.resolveEpisode(episode)?.displayTitle ??
              S.f('第 {} 集', [episode.episode]),
          positionSeconds: startPosition.inSeconds,
          createdAtMs: now,
          gifPath: gifFile.path,
        ),
      );
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('GIF 已收藏到名场面'));
      }
      // B375 (#6): save-as is its own outcome — bytes go
      // to the picker (mobile SAF), cancel stays silent,
      // and a save failure no longer contradicts the
      // "collected" toast with a recording failure.
      try {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: S.t('保存 GIF'),
          fileName: 'anikumo_$now.gif',
          type: FileType.custom,
          allowedExtensions: ['gif'],
          bytes: bytes,
        );
        if (path == null) return;
        if (!Platform.isAndroid && !Platform.isIOS) {
          await File(path).writeAsBytes(bytes);
        }
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('GIF 已保存'));
        }
      } catch (e) {
        AnikumoLogger().w('GifRecord: save-as failed', error: e);
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('GIF 已收藏，但另存失败'));
        }
      }
    } catch (e) {
      AnikumoLogger().w('GifRecord: failed', error: e);
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('GIF 录制失败'));
      }
    } finally {
      _recordingGif = false;
    }
  }

  Future<void> handleScreenshot() async {
    if (!mounted) return;
    if (!isDesktop()) {
      await _saveScreenshotToGallery();
      return;
    }
    if (_screenshots.busy || _screenshotSheetOpen) return;
    final episode = videoPageController.playbackEpisode;
    final source = videoPageController.src;
    final player = playerController.playback.mediaPlayer;
    if (videoPageController.loading || player == null) {
      AnikumoDialog.showToast(message: S.t('暂未获取到画面，请等视频显示后重试'));
      return;
    }
    final episodeLabel =
        videoPageController.resolveEpisode(episode)?.displayTitle ??
        S.f('第 {} 集', [episode.episode]);
    final added = await _screenshots.capture(
      // Batch 305 (#29): watermark burns in at capture,
      // so picker/export/share all carry the same image.
      capturePng: () async {
        final png = await playerController.screenshotPng();
        if (png == null) return null;
        return ScreenshotWatermark.apply(
          png,
          title: videoPageController.title,
          episode: episodeLabel,
        );
      },
      title: videoPageController.title,
      episode: episodeLabel,
      position: player.state.position,
      isCurrent: () =>
          mounted &&
          !videoPageController.loading &&
          videoPageController.playbackEpisode == episode &&
          videoPageController.src == source &&
          identical(playerController.playback.mediaPlayer, player),
    );
    if (!mounted) return;
    if (added) _playScreenshotFeedback();
    if (!_screenshotSheetOpen) {
      showVideoController();
      if (!added || _screenshots.candidates.length == 1) {
        AnikumoDialog.showToast(
          message: added
              ? S.t('已截取画面，点击右上角图库挑选保存')
              : _screenshots.message ?? S.t('截图失败，请重试'),
          showActionButton: _screenshots.candidates.isNotEmpty,
          actionLabel: S.t('挑选截图'),
          onActionPressed: showScreenshotCandidates,
        );
      }
    }
  }

  Future<void> _saveScreenshotToGallery() async {
    _playScreenshotFeedback();
    try {
      final raw = await playerController.screenshotPng();
      if (!mounted) return;
      if (raw == null || raw.isEmpty) {
        AnikumoDialog.showToast(message: S.t('截图失败：未获取到图像'));
        return;
      }
      // Batch 305 (#29): optional watermark, off by
      // default (bytes pass through untouched).
      final episode = videoPageController.playbackEpisode;
      final screenshot = await ScreenshotWatermark.apply(
        raw,
        title: videoPageController.title,
        episode:
            videoPageController.resolveEpisode(episode)?.displayTitle ??
            S.f('第 {} 集', [episode.episode]),
      );
      if (!mounted) return;
      final result = await SaverGallery.saveImage(
        screenshot,
        fileName: DateTime.timestamp().millisecondsSinceEpoch.toString(),
        extension: 'png',
        skipIfExists: false,
      );
      if (mounted && !result.isSuccess) {
        AnikumoDialog.showToast(
          message: S.f('截图保存失败：{}', [result.errorMessage]),
        );
      }
    } catch (e) {
      if (mounted)
        AnikumoDialog.showToast(message: S.f('截图失败：{}', [friendlyError(e)]));
    }
  }

  Future<void> showScreenshotCandidates() async {
    if (!isDesktop() || !mounted || _screenshotSheetOpen || _screenshots.busy) {
      return;
    }
    _screenshotSheetOpen = true;
    final hold = acquirePlayerPanelHold();
    final player = playerController.playback.mediaPlayer;
    final episode = videoPageController.playbackEpisode;
    final source = videoPageController.src;
    final resume =
        playerController.playback.playing &&
        !playerController.syncplay.hasSession;
    final sleepRemaining =
        TimedShutdownService().remainingSecondsNotifier.value;
    final sleepDeadline = sleepRemaining > 0
        ? DateTime.now().add(Duration(seconds: sleepRemaining))
        : null;
    try {
      if (resume) await playerController.pause(enableSync: false);
      if (!mounted) return;
      await showPlayerScreenshotSheet(_sheetContext, controller: _screenshots);
    } finally {
      _screenshotSheetOpen = false;
      if (mounted) {
        hold.release();
        widget.keyboardFocus.requestFocus();
        // Resume only the same local playback, respecting the sleep timer.
        if (resume &&
            identical(player, playerController.playback.mediaPlayer) &&
            videoPageController.playbackEpisode == episode &&
            videoPageController.src == source &&
            !videoPageController.loading &&
            !playerController.syncplay.hasSession &&
            (sleepDeadline == null || DateTime.now().isBefore(sleepDeadline)) &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed &&
            (ModalRoute.of(context)?.isCurrent ?? false)) {
          await playerController.play(enableSync: false);
        }
      } else {
        hold.releaseSilently();
      }
    }
  }

  void _playScreenshotFeedback() {
    if (!mounted ||
        widget.disableAnimations ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _screenshotFeedbackController.forward(from: 0);
  }

  Future<void> handleSuperResolutionChange(SuperResolutionMode mode) async {
    if (!mounted) return;

    // The mediacodec_embed renderer cannot apply super-resolution shaders.
    if (Platform.isAndroid && mode != SuperResolutionMode.off) {
      final String androidVideoRenderer = GStorage.getSetting(
        SettingsKeys.androidVideoRenderer,
      );

      if (androidVideoRenderer == 'mediacodec_embed') {
        await AnikumoDialog.show(
          immersive: true,
          builder: (context) {
            return AlertDialog(
              title: Text(S.t('兼容性提示')),
              content: Text(
                S.t(
                  'MediaCodec 渲染器不支持超分辨率功能。\n\n如需使用超分辨率，请在播放设置中将视频渲染器切换为 gpu 或 gpu-next。',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    AnikumoDialog.dismiss(context: context);
                  },
                  child: Text(S.t('确定')),
                ),
              ],
            );
          },
        );
        return;
      }
    }

    final bool requiresPerformanceWarning = mode == SuperResolutionMode.quality;
    final bool warningDisabled = GStorage.getSetting(
      SettingsKeys.disableSuperResolutionWarning,
    );

    if (requiresPerformanceWarning && !warningDisabled) {
      bool confirmed = false;

      await AnikumoDialog.show(
        immersive: true,
        builder: (context) {
          bool dontAskAgain = false;

          return StatefulBuilder(
            builder: (context, setState) {
              return AlertDialog(
                title: Text(S.t('性能提示')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(S.t('启用超分辨率（质量档）可能会造成设备卡顿，是否继续？')),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: dontAskAgain,
                          onChanged: (value) =>
                              setState(() => dontAskAgain = value ?? false),
                        ),
                        Text(S.t('下次不再询问')),
                      ],
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      if (dontAskAgain) {
                        await GStorage.putSetting(
                          SettingsKeys.disableSuperResolutionWarning,
                          true,
                        );
                      }
                      if (!context.mounted) return;
                      AnikumoDialog.dismiss(context: context);
                    },
                    child: Text(S.t('取消')),
                  ),
                  TextButton(
                    onPressed: () async {
                      confirmed = true;
                      if (dontAskAgain) {
                        await GStorage.putSetting(
                          SettingsKeys.disableSuperResolutionWarning,
                          true,
                        );
                      }
                      if (!context.mounted) return;
                      AnikumoDialog.dismiss(context: context);
                    },
                    child: Text(S.t('确认')),
                  ),
                ],
              );
            },
          );
        },
      );

      if (confirmed && mounted) {
        playerController.setShader(mode);
      }
    } else {
      playerController.setShader(mode);
    }
  }

  void handleFullscreen() {
    if (!videoPageController.isPip) {
      unawaited(videoPageController.fullscreen.toggle());
    }
  }

  bool get _canHidePlayerPanel =>
      playerController.panel.canHidePlayerPanel && _playerPanelHolds.isEmpty;

  void showVideoController({bool restartHideTimer = true}) {
    // Re-forwarding restarts the ticker and stalls a frame, so hover must not.
    if (!_panelVisibilityController.isForwardOrCompleted) {
      _panelVisibilityController.forward();
    }
    playerController.panel.showVideoController = true;
    if (restartHideTimer && _canHidePlayerPanel) {
      _startHideTimer();
    }
  }

  void hideVideoController() {
    if (!_canHidePlayerPanel) {
      return;
    }
    _panelVisibilityController.reverse();
    _cancelHideTimer();
    playerController.panel.showVideoController = false;
  }

  PlayerPanelHold acquirePlayerPanelHold() {
    late final PlayerPanelHold hold;
    hold = PlayerPanelHold(
      onRelease: () {
        _playerPanelHolds.remove(hold);
        if (_playerPanelHolds.isNotEmpty) {
          return;
        }
        playerController.panel.canHidePlayerPanel = true;
        _startHideTimer();
      },
    );
    _playerPanelHolds.add(hold);
    playerController.panel.canHidePlayerPanel = false;
    _cancelHideTimer();
    showVideoController(restartHideTimer: false);
    return hold;
  }

  void _handlePlayerMenuVisibilityChanged(bool isOpen) {
    if (isOpen) {
      _openPlayerMenuCount++;
    } else if (_openPlayerMenuCount > 0) {
      _openPlayerMenuCount--;
    }
  }

  // Fullscreen and system overlays can dispose controls before their holds are released.
  void _releasePlayerPanelHolds() {
    for (final hold in _playerPanelHolds.toList()) {
      hold.releaseSilently();
    }
    _playerPanelHolds.clear();
    _progressBarDragHold = null;
    playerController.panel.canHidePlayerPanel = true;
    _startHideTimer();
  }

  // B332 (#27): smart speed gate; manual speed pauses it.
  final SmartSpeedGate _smartSpeedGate = SmartSpeedGate();
  double? _smartBaseSpeed;
  String? _smartEpisodeKey;
  int _smartTick = 0;
  // B350 (#5): parsed external-subtitle cues for the
  // subtitle-density signal; null = no external subtitle
  // mounted (embedded tracks stay unparsed, degraded).
  String? _smartSubtitlePath;
  List<({double startSeconds, double endSeconds, int chars})>?
  _smartSubtitleCues;
  bool _smartSubtitleLoading = false;

  void _ensureSmartSubtitleCues() {
    final path = playerController.subtitleFilePath;
    if (path == _smartSubtitlePath || _smartSubtitleLoading) return;
    _smartSubtitlePath = path;
    _smartSubtitleCues = null;
    if (path == null || path.isEmpty) return;
    _smartSubtitleLoading = true;
    () async {
      try {
        final bytes = await File(path).readAsBytes();
        final format = path.contains('.') ? path.split('.').last : 'srt';
        final cues = parseSubtitleDocument(format, decodeSubtitleBytes(bytes));
        if (_smartSubtitlePath == path && cues.isNotEmpty) {
          _smartSubtitleCues = [
            for (final cue in cues)
              (
                startSeconds: cue.start.inMilliseconds / 1000,
                endSeconds: cue.end.inMilliseconds / 1000,
                chars: stripSubtitleMarkup(
                  cue.text,
                ).replaceAll(RegExp(r'\s+'), '').length,
              ),
          ];
        }
      } catch (_) {
        // Unreadable subtitle file: density stays null.
      } finally {
        _smartSubtitleLoading = false;
      }
    }();
  }

  Future<void> setPlaybackSpeed(double speed, {bool remember = true}) async {
    if (remember) {
      _smartSpeedGate.noteManualSpeed();
      _smartBaseSpeed = speed;
    }
    await playerController.setPlaybackSpeed(speed, remember: remember);
  }

  /// B332 (#27): every ~5s, classify the stretch around
  /// the playhead by danmaku density and nudge the rate.
  /// No danmaku loaded -> decision keeps the base speed.
  void _tickSmartSpeed() {
    bool enabled;
    try {
      enabled = GStorage.getSetting(SettingsKeys.smartSpeedEnabled);
    } catch (_) {
      enabled = false;
    }
    if (!enabled || !playerController.playback.playerPlaying) return;
    final episodeKey =
        '${videoPageController.bangumiItem.id}:${videoPageController.playbackEpisode.episode}';
    if (_smartEpisodeKey != episodeKey) {
      _smartEpisodeKey = episodeKey;
      _smartSpeedGate.resume();
      _smartBaseSpeed = playerController.playback.playerSpeed;
    }
    if (++_smartTick % 5 != 0) return;
    _smartBaseSpeed ??= playerController.playback.playerSpeed;
    _ensureSmartSubtitleCues();
    final positionSeconds =
        playerController.playback.currentPosition.inMilliseconds / 1000;
    final density = danmakuDensityPerMinute(
      playerController.danmaku.danDanmakus,
      positionSeconds,
    );
    final decision = decideSmartSpeed(
      baseSpeed: _smartBaseSpeed!,
      intensity: smartSpeedIntensityFromName(
        GStorage.getSetting(SettingsKeys.smartSpeedIntensity),
      ),
      danmakuPerMinute: density,
      subtitleCharsPerMinute: subtitleDensityPerMinute(
        _smartSubtitleCues,
        positionSeconds,
      ),
      quietRate: () {
        try {
          return GStorage.getSetting(SettingsKeys.smartSpeedQuietRate);
        } catch (_) {
          return 1.5;
        }
      }(),
    );
    final apply = _smartSpeedGate.apply(decision);
    if (apply != null) {
      unawaited(playerController.setPlaybackSpeed(apply, remember: false));
    }
  }

  // B356 (#29): adaptive quality — downgrade on sustained
  // buffering, upgrade after a long stable stretch, never
  // above the user's height cap. Track switches keep the
  // playhead; a single-rendition line never switches.
  final AdaptiveQualityController _adaptiveQuality =
      AdaptiveQualityController();
  String? _adaptiveEpisodeKey;
  bool _adaptiveSwitching = false;

  // B372 (#26): long-session rest reminder. Fires at
  // pause / episode end, never mid-scene (logic defers).
  bool _restDialogShowing = false;

  void _tickRestReminder() {
    if (_restDialogShowing) return;
    // B375: film （影视区） sessions play on this same
    // page as external playback, so this tick covers
    // them too — no isExternalPlayback exclusion here.
    final tick = RestReminder.tickPlayback(
      playing: playerController.playback.playerPlaying,
      episodeEnded: playerController.playback.completed,
    );
    if (tick.decision != RestDecision.remindNow || !mounted) return;
    _restDialogShowing = true;
    final minutes = tick.playingMinutes;
    showDialog<void>(
      context: context,
      // B378: immersive dark dialog over the player.
      builder: (dialogContext) => Theme(
        data: immersiveHomeTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: Text(S.t('休息一下吧')),
          content: Text(S.f('已经连续观看 {} 分钟了。看看远处、活动一下眼睛，20 秒后再回来。', [minutes])),
          actions: [
            TextButton(
              onPressed: () {
                RestReminder.logic().snooze();
                Navigator.pop(dialogContext);
              },
              child: Text(S.t('稍后提醒')),
            ),
            TextButton(
              onPressed: () async {
                await GStorage.putSetting(
                  SettingsKeys.restReminderEnabled,
                  false,
                );
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: Text(S.t('关闭提醒')),
            ),
            FilledButton(
              onPressed: () {
                RestReminder.resetSession();
                playerController.pause();
                Navigator.pop(dialogContext);
              },
              child: Text(S.t('休息一下')),
            ),
          ],
        ),
      ),
    ).whenComplete(() => _restDialogShowing = false);
  }

  // B373 (#31): low-battery mode, checked every 30s.
  bool _lowBatteryActive = false;
  bool _lowBatteryDanmakuWasOn = false;
  double? _lowBatteryBrightnessBefore;
  DateTime? _lowBatteryCheckedAt;
  // B375: the quality track before low-battery lowered
  // it, and the lowered track id. Exit restores the
  // original only while the lowered track is still the
  // one playing — a manual quality change in between
  // is the user's and stays.
  String? _lowBatteryTrackIdBefore;
  String? _lowBatteryTrackIdLowered;

  /// B375: if the user turns danmaku back on by hand
  /// during low-battery mode, low-battery no longer
  /// owns the switch: exiting must not force danmaku
  /// on again after a later manual off. Observed every
  /// second from the player timer.
  void _observeLowBatteryDanmaku() {
    if (_lowBatteryActive &&
        _lowBatteryDanmakuWasOn &&
        playerController.danmaku.danmakuOn) {
      _lowBatteryDanmakuWasOn = false;
    }
  }

  void _tickLowBattery() {
    final now = DateTime.now();
    if (_lowBatteryCheckedAt != null &&
        now.difference(_lowBatteryCheckedAt!) < const Duration(seconds: 30)) {
      return;
    }
    _lowBatteryCheckedAt = now;
    final config = LowBatteryConfig.load();
    if (!config.enabled && !_lowBatteryActive) return;
    unawaited(() async {
      final snapshot = await LowBattery.read();
      if (!mounted) return;
      final transition = lowBatteryTransition(
        wasLow: _lowBatteryActive,
        config: config,
        snapshot: snapshot,
      );
      if (transition == LowBatteryTransition.entered) {
        _lowBatteryActive = true;
        _lowBatteryDanmakuWasOn = false;
        _lowBatteryTrackIdBefore = null;
        _lowBatteryTrackIdLowered = null;
        if (config.disableDanmaku && playerController.danmaku.danmakuOn) {
          _lowBatteryDanmakuWasOn = true;
          playerController.danmaku.canvasController.clear();
          playerController.danmaku.setDanmakuEnabled(false);
        }
        if (config.dimBrightness) {
          try {
            _lowBatteryBrightnessBefore =
                await ScreenBrightnessPlatform.instance.application;
            await ScreenBrightnessPlatform.instance
                .setApplicationScreenBrightness(0.3);
          } catch (_) {}
        }
        if (config.lowerQuality) {
          final player = playerController.playback.mediaPlayer;
          if (player != null) {
            final options = qualityOptionsFromTracks(player.state.tracks.video);
            final currentId = player.state.track.video.id;
            final lowest = options.length > 1 ? options.last : null;
            if (lowest != null &&
                lowest.track != null &&
                lowest.id != currentId) {
              try {
                await player.setVideoTrack(lowest.track!);
                _lowBatteryTrackIdBefore = currentId;
                _lowBatteryTrackIdLowered = lowest.id;
              } catch (_) {}
            }
          }
        }
        if (mounted) {
          AnikumoDialog.showToast(
            message: S.f('电量 {}%，已进入低电量模式', [snapshot!.level]),
          );
        }
      } else if (transition == LowBatteryTransition.exited) {
        _lowBatteryActive = false;
        if (_lowBatteryDanmakuWasOn) {
          _lowBatteryDanmakuWasOn = false;
          // Only restore when still off: a manual toggle
          // during low-battery mode wins.
          if (!playerController.danmaku.danmakuOn) {
            playerController.danmaku.setDanmakuEnabled(true);
          }
        }
        // B375: restore the original quality track.
        final trackBefore = _lowBatteryTrackIdBefore;
        final trackLowered = _lowBatteryTrackIdLowered;
        _lowBatteryTrackIdBefore = null;
        _lowBatteryTrackIdLowered = null;
        if (trackBefore != null && trackLowered != null) {
          final player = playerController.playback.mediaPlayer;
          if (player != null && player.state.track.video.id == trackLowered) {
            final options = qualityOptionsFromTracks(player.state.tracks.video);
            for (final option in options) {
              if (option.id == trackBefore && option.track != null) {
                try {
                  await player.setVideoTrack(option.track!);
                } catch (_) {}
                break;
              }
            }
          }
        }
        final before = _lowBatteryBrightnessBefore;
        _lowBatteryBrightnessBefore = null;
        if (before != null) {
          try {
            await ScreenBrightnessPlatform.instance
                .setApplicationScreenBrightness(before);
          } catch (_) {}
        }
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('已退出低电量模式'));
        }
      }
    }());
  }

  void _tickAdaptiveQuality() {
    bool enabled;
    int maxHeight;
    try {
      enabled = GStorage.getSetting(SettingsKeys.adaptiveQualityEnabled);
      maxHeight = GStorage.getSetting(SettingsKeys.adaptiveQualityMaxHeight);
    } catch (_) {
      return;
    }
    if (!enabled || _adaptiveSwitching) return;
    final player = playerController.playback.mediaPlayer;
    if (player == null) return;
    final episodeKey =
        '${videoPageController.bangumiItem.id}:${videoPageController.playbackEpisode.episode}';
    if (_adaptiveEpisodeKey != episodeKey) {
      _adaptiveEpisodeKey = episodeKey;
      _adaptiveQuality.reset();
    }
    final options = qualityOptionsFromTracks(player.state.tracks.video);
    if (options.length <= 1) return;
    final tiers = [
      for (final option in options)
        QualityTier(
          id: option.id,
          height: option.height,
          bitrate: option.bitrate,
        ),
    ];
    final allowed = tiersUnderCap(tiers, maxHeight);
    final currentId = player.state.track.video.id;
    var index = tiers.indexWhere((tier) => tier.id == currentId);
    if (index < 0) index = 0;
    // Above the cap (e.g. the cap was just lowered):
    // come down to the best allowed tier immediately.
    final capIndex = initialTierIndex(tiers, maxHeight);
    final position = playerController.playback.currentPosition;
    final bufferAhead = playerController.playback.playerBuffer - position;
    final action = index < capIndex
        ? AdaptiveAction.stepDown
        : _adaptiveQuality.observe(
            AdaptiveSample(
              playing: playerController.playback.playerPlaying,
              buffering: playerController.playback.playerBuffering,
              bufferAhead: bufferAhead.isNegative ? Duration.zero : bufferAhead,
              now: DateTime.now(),
            ),
            tierIndex: index,
            tierCount: tiers.length,
          );
    if (action == AdaptiveAction.hold) return;
    var target = action == AdaptiveAction.stepDown ? index + 1 : index - 1;
    if (action == AdaptiveAction.stepDown && index < capIndex) {
      target = capIndex;
    }
    if (target < capIndex) target = capIndex;
    if (target < 0 || target >= tiers.length || target == index) return;
    if (!allowed.contains(tiers[target]) && action == AdaptiveAction.stepUp) {
      return;
    }
    final option = options[target];
    final track = option.track;
    if (track == null) return;
    _adaptiveSwitching = true;
    unawaited(() async {
      try {
        await player.setVideoTrack(track);
        if (mounted) {
          AnikumoDialog.showToast(
            message: S.f('画质自适应：已切换到 {}', [option.label]),
          );
        }
      } catch (_) {
        // A failed switch keeps the current rendition.
      } finally {
        _adaptiveSwitching = false;
      }
    }());
  }

  Future<void> handleSpeedChange(String type) async {
    try {
      final currentSpeed = playerController.playback.playerSpeed;
      int index = defaultPlaySpeedList.indexOf(currentSpeed);
      if (type == "up") {
        if (index < defaultPlaySpeedList.length - 1) {
          index++;
          setPlaybackSpeed(defaultPlaySpeedList[index]);
        } else {
          AnikumoDialog.showToast(message: S.t('已达倍速上限'));
        }
      } else if (type == "down") {
        if (index > 0) {
          index--;
          setPlaybackSpeed(defaultPlaySpeedList[index]);
        } else {
          AnikumoDialog.showToast(message: S.t('已达倍速下限'));
        }
      }
    } catch (e) {
      AnikumoLogger().e('PlayerController: speed change failed', error: e);
    }
  }

  Future<void> handleShortcutVolumeChange(String type) async {
    try {
      switch (type) {
        case 'up':
          await playerController.setVolume(
            playerController.playback.volume + 10,
          );
          break;
        case 'down':
          await playerController.setVolume(
            playerController.playback.volume - 10,
          );
          break;
        case 'mute':
          await playerController.toggleMute();
          break;
        default:
          return;
      }
      _showVolumeAdjustmentHud();
      _scheduleAdjustmentHudHide(delay: const Duration(seconds: 1));
    } catch (e) {
      AnikumoLogger().e('PlayerController: volume change failed', error: e);
    }
  }

  Future<void> setBrightness(double value) async {
    try {
      await ScreenBrightnessPlatform.instance.setApplicationScreenBrightness(
        value,
      );
    } catch (_) {}
  }

  void _startHideTimer() {
    _cancelHideTimer();
    if (!_canHidePlayerPanel) {
      return;
    }
    hideTimer = Timer(
      Duration(milliseconds: playerControllerLayerDisappearTime),
      () {
        if (mounted) {
          hideVideoController();
        }
        hideTimer = null;
      },
    );
  }

  void _cancelHideTimer() {
    hideTimer?.cancel();
    hideTimer = null;
  }

  bool _isDanmakuSourceEnabled(DanmakuEntry danmaku) {
    if (!_danmakuBiliBiliSource && danmaku.source.contains('BiliBili')) {
      return false;
    }
    if (!_danmakuGamerSource && danmaku.source.contains('Gamer')) {
      return false;
    }
    if (!_danmakuDanDanSource &&
        !(danmaku.source.contains('BiliBili') ||
            danmaku.source.contains('Gamer'))) {
      return false;
    }
    return true;
  }

  DanmakuItemType _danmakuItemType(DanmakuEntry danmaku) {
    if (danmaku.type == 4) {
      return DanmakuItemType.bottom;
    }
    if (danmaku.type == 5) {
      return DanmakuItemType.top;
    }
    return DanmakuItemType.scroll;
  }

  void _emitDanmakusForCurrentPosition() {
    if (playerController.playback.currentPosition.inMicroseconds == 0 ||
        playerController.playback.playerPlaying != true ||
        playerController.danmaku.danmakuOn != true) {
      return;
    }

    final danmakus = playerController.danmaku.danmakusForPlaybackPosition(
      playerController.playback.currentPosition,
    );
    final danmakuCount = danmakus.length;
    // Batch 18: run the shield check BEFORE creating any
    // stagger timer — dense bursts used to allocate a timer
    // per comment only to drop most of them inside it.
    // Batch 20: quantize the stagger into 100 ms buckets and
    // run ONE timer per bucket — a 100-comment burst now
    // allocates at most 10 timers instead of 100, and the
    // whole bucket is dropped at once when playback state
    // changes underneath it.
    final buckets = <int, List<DanmakuEntry>>{};
    for (final entry in danmakus.asMap().entries) {
      final danmaku = entry.value;
      if (!_isDanmakuSourceEnabled(danmaku)) {
        continue;
      }
      if (myController.isDanmakuBlocked(danmaku.message)) {
        continue;
      }
      final delay = DanmakuTimeline.staggerDelayMilliseconds(
        index: entry.key,
        total: danmakuCount,
      );
      final bucket = delay ~/ 100 * 100;
      buckets.putIfAbsent(bucket, () => []).add(danmaku);
    }
    if (buckets.isEmpty) {
      return;
    }
    final scheduledDanmakuGeneration =
        playerController.danmaku.scheduledDanmakuGeneration;
    buckets.forEach((delay, items) {
      Future.delayed(Duration(milliseconds: delay), () {
        if (!mounted ||
            !playerController.playback.playerPlaying ||
            playerController.playback.playerBuffering ||
            !playerController.danmaku.danmakuOn ||
            playerController.danmaku.scheduledDanmakuGeneration !=
                scheduledDanmakuGeneration) {
          return;
        }
        for (final danmaku in items) {
          if (myController.isDanmakuBlocked(danmaku.message)) {
            continue;
          }
          playerController.danmaku.canvasController.addDanmaku(
            DanmakuContentItem(
              danmaku.message,
              color: _danmakuColor ? danmaku.color : Colors.white,
              type: _danmakuItemType(danmaku),
            ),
          );
        }
      });
    });
  }

  /// Batch 348a: persist the current position. The 1-second timer
  /// only saves while playing, so pause -> seek -> back (or
  /// backgrounding, or closing the page) used to lose the seek
  /// target entirely; dispose/lifecycle now save once more.
  /// Position 0 is never written here: before the resume seek
  /// lands it would clobber the saved progress with a restart.
  // B376: last progress write, for the 5-second periodic
  // throttle below. Immediate saves (dispose, lifecycle)
  // always run and refresh this stamp.
  DateTime? _lastProgressSaveAt;

  void _savePlaybackProgressNow() {
    _lastProgressSaveAt = DateTime.now();
    if (videoPageController.loading) return;
    playerController.syncPlaybackState();
    final position = playerController.playback.playerPosition;
    final duration = playerController.playback.playerDuration;
    if (position <= Duration.zero || duration <= Duration.zero) return;
    final historyIdentity = videoPageController.currentHistoryIdentity;
    if (historyIdentity != null && historyIdentity.canRecord) {
      unawaited(
        historyController.updateHistory(
          historyIdentity,
          position,
          duration: duration,
        ),
      );
    }
    // Batch 208: external sessions report progress to their
    // owning zone instead of the anime history above.
    if (videoPageController.isExternalPlayback) {
      videoPageController.reportExternalProgress(position, duration);
    }
  }

  Timer getPlayerTimer() {
    return Timer.periodic(const Duration(seconds: 1), (timer) {
      playerController.syncPlaybackState();
      _tickSmartSpeed();
      _tickAdaptiveQuality();
      _tickRestReminder();
      _observeLowBatteryDanmaku();
      _tickLowBattery();
      unawaited(_updateAndroidPIPActions());
      _syncAudioServiceState();
      _emitDanmakusForCurrentPosition();
      if (!playerController.panel.volumeSeeking) {
        if (isDesktop()) {
          playerController.playback.applyExternalVolume(
            playerController.playback.playerVolume,
          );
        }
      }
      if (!isDesktop() && !playerController.panel.brightnessSeeking) {
        ScreenBrightnessPlatform.instance.application.then((value) {
          if (!mounted) return;
          playerController.panel.brightness = value;
        });
      }
      if (playerController.playback.playerPlaying) {
        // B376: periodic history writes throttle to one
        // per 5 seconds (was every 1-second tick); the
        // dispose/lifecycle immediate saves are unchanged,
        // so leaving or backgrounding still lands the
        // exact position.
        final lastSave = _lastProgressSaveAt;
        if (lastSave == null ||
            DateTime.now().difference(lastSave) >= const Duration(seconds: 5)) {
          _savePlaybackProgressNow();
        }
      }
      final playingSelection = videoPageController.playbackEpisode;
      final playingRoadData =
          videoPageController.roadList[playingSelection.road];
      if (playerController.playback.completed && !videoPageController.loading) {
        final playbackMode = GStorage.getSetting(SettingsKeys.playbackMode);
        if (playbackMode == 'loop') {
          final loopKey =
              '${videoPageController.bangumiItem.id}:${playingSelection.episode}:${playingSelection.road}';
          if (_loopHandledKey != loopKey) {
            _loopHandledKey = loopKey;
            unawaited(playerController.playback.restartFromBeginning());
          }
        } else if (playbackMode == 'stop') {
          // Stay on the ended episode.
        } else if (playerController.playback.resumedNearEnd) {
          // Replay stale near-end resumes instead of advancing to the next episode.
          unawaited(playerController.playback.restartFromBeginning());
        } else if (_handleQueueAdvance(playingSelection)) {
          // Batch 277 (#1): a queued episode owns this
          // completion; the advance runs asynchronously
          // inside _handleQueueAdvance.
        } else if (playingSelection.episode < playingRoadData.data.length &&
            autoPlayNext &&
            _countdownSuppressedKey !=
                '${videoPageController.bangumiItem.id}:${playingSelection.episode}:${playingSelection.road}') {
          final nextSelection = VideoEpisodeSelection(
            episode: playingSelection.episode + 1,
            road: playingSelection.road,
          );
          // Let the controller report resolution failures without retrying every tick.
          final nextRef = videoPageController.resolveEpisode(nextSelection);
          if (nextRef != null) {
            AnikumoDialog.showToast(
              message: S.f('正在加载{}', [nextRef.displayTitle]),
            );
          }
          try {
            playerTimer!.cancel();
          } catch (_) {}
          widget.changeEpisode(
            playingSelection.episode + 1,
            currentRoad: playingSelection.road,
          );
        }
      }
      playerController.setSyncPlayCurrentPosition();
      _handlePlaybackEnhancements();
    });
  }

  String _episodeKey(VideoEpisodeSelection selection) =>
      '${videoPageController.bangumiItem.id}:${selection.episode}:${selection.road}';

  /// Batch 277 (#1): plays a queue entry from this player
  /// (in-place switch for the same work, a pushed player
  /// page for any other work).
  Future<bool> _playQueueEntry(PlayQueueEntry entry) {
    return playPlayQueueEntry(
      context,
      entry: entry,
      currentBangumiId: videoPageController.bangumiItem.id,
      currentAdapterName: videoPageController.isOfflineMode
          ? ''
          : videoPageController.currentPlugin.name,
      changeEpisode: widget.changeEpisode,
    );
  }

  /// Batch 277 (#1): when a completed episode leaves a
  /// non-empty play queue, the queue head plays next
  /// instead of the regular auto-next episode. Returns
  /// true while a queue advance owns this completion
  /// (running or done); false falls through to auto-next —
  /// including after a failed cross-work resolve, so one
  /// dead source cannot stall playback for good.
  bool _handleQueueAdvance(VideoEpisodeSelection selection) {
    if (videoPageController.isExternalPlayback ||
        videoPageController.isOfflineMode) {
      return false;
    }
    final key = _episodeKey(selection);
    if (_queueAdvanceKey != key) {
      _queueAdvanceKey = null;
      _queueAdvanceFailed = false;
    }
    if (_queueAdvanceFailed) return false;
    if (_queueAdvanceKey == key) return true;
    final head = PlayQueue.head;
    if (head == null) return false;
    _queueAdvanceKey = key;
    unawaited(_runQueueAdvance(head));
    return true;
  }

  Future<void> _runQueueAdvance(PlayQueueEntry head) async {
    var ok = false;
    try {
      ok = await _playQueueEntry(head);
    } catch (_) {}
    if (ok) {
      // Consume only if the head is still the entry that
      // just played (the user may have edited the queue
      // from the sheet in the meantime).
      final currentHead = PlayQueue.head;
      if (currentHead != null && currentHead.sameTarget(head)) {
        await PlayQueue.consumeHead();
      }
    } else {
      _queueAdvanceFailed = true;
    }
  }

  /// B368 (#6): persists a learned skip point for this
  /// work. B375: only the learned end is written — the
  /// other end keeps its own mark (or stays unset so the
  /// global default still applies instead of being
  /// frozen into this work), and a manual mark on the
  /// learned end is never overwritten. The toast only
  /// shows when something was actually saved.
  Future<void> _saveLearnedSkip(LearnedSkip learned) async {
    final item = videoPageController.bangumiItem;
    if (item.id <= 0) return;
    final saved = await SkipLibrary.upsertLearned(
      bangumiId: item.id,
      title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
      opSeconds: switch (learned) {
        LearnedOpSkip(:final opSeconds) => opSeconds,
        LearnedEdSkip() => null,
      },
      edSeconds: switch (learned) {
        LearnedOpSkip() => null,
        LearnedEdSkip(:final edSeconds) => edSeconds,
      },
    );
    if (!saved) return;
    AnikumoDialog.showToast(
      message: switch (learned) {
        LearnedOpSkip(:final opSeconds) => S.f('已记住本番片头跳过点 {} 秒', [opSeconds]),
        LearnedEdSkip(:final edSeconds) => S.f('已记住本番片尾跳过点 {} 秒', [edSeconds]),
      },
    );
  }

  /// Per-second playback enhancements: OP/ED skip, mid-playback
  /// prefetch retry and the next-episode countdown chip.
  void _handlePlaybackEnhancements() {
    if (videoPageController.loading) {
      _opSkipHandledKey = null;
      _edSkipHandledKey = null;
      _midPrefetchKey = null;
      _latePrefetchKey = null;
      _nextCountdownSeconds.value = null;
      return;
    }
    final playback = playerController.playback;
    if (!playback.completed) {
      _loopHandledKey = null;
      _queueAdvanceKey = null;
      _queueAdvanceFailed = false;
    }
    if (!playback.playerPlaying || playback.playerCompleted) {
      _nextCountdownSeconds.value = null;
      return;
    }
    final selection = videoPageController.playbackEpisode;
    final key = _episodeKey(selection);
    final position = playback.playerPosition;
    final duration = playback.playerDuration;
    if (duration <= Duration.zero) return;

    // B368 (#6): learn skip points from manual seeks.
    final skipLearnMode = skipLearnModeFromName(
      GStorage.getSetting(SettingsKeys.skipLearnMode),
    );
    if (_skipLearnKey != key) {
      _skipLearnKey = key;
      _skipLearnPrevPosition = null;
      _skipLearnPlayedSeconds = 0;
    } else {
      _skipLearnPlayedSeconds++;
      final prev = _skipLearnPrevPosition;
      if (prev != null && skipLearnMode != SkipLearnMode.off) {
        final learned = classifyManualSkip(
          from: prev,
          to: position,
          duration: duration,
          playedSeconds: _skipLearnPlayedSeconds,
          currentOpSeconds: SkipSettings.effectiveFor(
            videoPageController.bangumiItem.id,
          ).opSeconds,
        );
        if (learned != null) {
          unawaited(_saveLearnedSkip(learned));
        }
      }
    }
    _skipLearnPrevPosition = position;

    // OP skip: once per episode, only near the start.
    if (_opSkipHandledKey != key) {
      _opSkipHandledKey = key;
      final opSeconds = SkipSettings.effectiveFor(
        videoPageController.bangumiItem.id,
      ).opSeconds;
      if (opSeconds > 0 && position < Duration(seconds: opSeconds)) {
        if (skipLearnMode == SkipLearnMode.prompt) {
          AnikumoDialog.showToast(
            message: S.t('检测到片头跳过点'),
            showActionButton: true,
            actionLabel: S.t('跳过片头'),
            duration: const Duration(seconds: 6),
            onActionPressed: () =>
                unawaited(playerController.seek(Duration(seconds: opSeconds))),
          );
        } else {
          unawaited(playerController.seek(Duration(seconds: opSeconds)));
          AnikumoDialog.showToast(message: S.t('已跳过片头'));
        }
      }
    }

    // Mid-playback prefetch retry: the prefetch fired at episode
    // start may have failed on a flaky network.
    if (_midPrefetchKey != key &&
        position.inMilliseconds * 2 >= duration.inMilliseconds) {
      _midPrefetchKey = key;
      videoPageController.ensureNextEpisodePrefetch();
    }

    // Batch 277 (#3): late prefetch — past 80% the
    // start-of-episode prefetch may have failed, or its
    // cached resolution expired during a long episode, so
    // refresh the next episode's resolution once more
    // before the switch actually happens.
    if (_latePrefetchKey != key &&
        position.inMilliseconds * 5 >= duration.inMilliseconds * 4) {
      _latePrefetchKey = key;
      videoPageController.ensureNextEpisodePrefetch();
    }

    final hasNext =
        selection.road >= 0 &&
        selection.road < videoPageController.roadList.length &&
        selection.episode <
            videoPageController.roadList[selection.road].data.length;

    // ED skip: seek to the end and let the completion logic above
    // take over (auto-next / loop / stop per the playback mode).
    final edSeconds = SkipSettings.effectiveFor(
      videoPageController.bangumiItem.id,
    ).edSeconds;
    if (edSeconds > 0 && _edSkipHandledKey != key) {
      final remaining = duration - position;
      if (remaining > Duration.zero &&
          remaining <= Duration(seconds: edSeconds) &&
          position.inMilliseconds * 2 >= duration.inMilliseconds) {
        _edSkipHandledKey = key;
        if (skipLearnMode == SkipLearnMode.prompt) {
          AnikumoDialog.showToast(
            message: S.t('检测到片尾跳过点'),
            showActionButton: true,
            actionLabel: S.t('跳过片尾'),
            duration: const Duration(seconds: 6),
            onActionPressed: () => unawaited(playerController.seek(duration)),
          );
        } else {
          _nextCountdownSeconds.value = null;
          unawaited(playerController.seek(duration));
          AnikumoDialog.showToast(message: S.t('已跳过片尾'));
          return;
        }
      }
    }

    // Next-episode countdown during the last 5 seconds.
    if (autoPlayNext &&
        hasNext &&
        GStorage.getSetting(SettingsKeys.playbackMode) == 'next' &&
        _countdownSuppressedKey != key) {
      final remaining = duration - position;
      if (remaining > Duration.zero &&
          remaining <= const Duration(seconds: 5)) {
        _nextCountdownSeconds.value = remaining.inSeconds + 1;
        return;
      }
    }
    _nextCountdownSeconds.value = null;
  }

  void showDanmakuSwitch() {
    // Batch 208: external sessions do not use the anime
    // danmaku services; the owning zone adds its own source.
    // Batch 272 (#33): that source is a local danmaku
    // file the user mounts (XML / JSON / ASS).
    if (videoPageController.isExternalPlayback) {
      unawaited(
        mountLocalDanmakuFile(
          _sheetContext,
          danmakuController: playerController.danmaku,
        ),
      );
      return;
    }
    unawaited(
      showDanmakuSourceSheet(
        _sheetContext,
        bangumiId: videoPageController.bangumiItem.id,
        initialKeyword: videoPageController.title,
        danmakuController: playerController.danmaku,
        onBeforeApply: videoPageController.cancelAutomaticDanmakuLoad,
      ),
    );
  }

  void showVideoInfo() {
    showVideoDetailsSheet(_sheetContext, playerController: playerController);
  }

  void showSyncPlayPanel() {
    showSyncPlaySheet(
      _sheetContext,
      playerController: playerController,
      changeEpisode: widget.changeEpisode,
    );
  }

  @override
  void onWindowRestore() {
    playerController.danmaku.canvasController.clear();
  }

  @override
  void initState() {
    super.initState();
    playerController = widget.playerController;
    // Batch 305 (#20): make sure the imported subtitle
    // font (if any) is registered before subtitles paint.
    unawaited(SubtitleFonts.loadSelected());
    _initKeyboardActions();
    _initPlayerMenu();
    _fullscreenListener = mobx.reaction<bool>(
      (_) => videoPageController.isFullscreen,
      (_) {
        _handleFullscreenChange();
      },
    );
    _playerSizeListener = mobx.reaction<String>(
      (_) =>
          '${playerController.debug.playerWidth}:${playerController.debug.playerHeight}',
      (_) {
        unawaited(_syncPIPAspectWhenVideoSizeReady());
      },
    );
    if (Platform.isAndroid) {
      PipUtils.initPipHandler(
        onAction: (action) async {
          if (!mounted) return;

          switch (action) {
            case 'play_pause':
              playerController.playOrPause();
              break;

            case 'toggle_danmaku':
              handleDanmaku();
              break;

            case 'forward':
              await skipOP();
              break;
          }

          await _updateAndroidPIPActions(force: true);
        },
        onModeChanged: _handleAndroidPIPModeChanged,
      );
      unawaited(_syncAndroidAutoEnterPIPSetting());
      unawaited(_syncAndroidPIPPlayerPageState(true));
      unawaited(_updateAndroidPIPActions(force: true));
      _scheduleAndroidPIPSourceRectSync();
    }
    WidgetsBinding.instance.addObserver(this);
    _panelVisibilityController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    _screenshotFeedbackController = AnimationController(
      duration: const Duration(milliseconds: 420),
      vsync: this,
    );
    _screenshotFeedbackAnimation = CurvedAnimation(
      parent: _screenshotFeedbackController,
      curve: Curves.linear,
    );
    webDavEnable = GStorage.getSetting(SettingsKeys.webDavEnable);
    webDavEnableHistory = GStorage.getSetting(SettingsKeys.webDavEnableHistory);
    // B349 (#1): focus mode (either zone) keeps danmaku off
    // even when the by-default preference would enable it.
    playerController.danmaku.setDanmakuEnabled(
      danmakuEnabledForSession(
        focus: FocusMode.load(),
        defaultEnabled: GStorage.getSetting(
          SettingsKeys.danmakuEnabledByDefault,
        ),
      ),
    );
    _border = GStorage.getSetting(SettingsKeys.danmakuBorder);
    _opacity = GStorage.getSetting(SettingsKeys.danmakuOpacity);
    _danmakuArea = GStorage.getSetting(SettingsKeys.danmakuArea);
    _hideTop = !GStorage.getSetting(SettingsKeys.danmakuTop);
    _hideBottom = !GStorage.getSetting(SettingsKeys.danmakuBottom);
    _hideScroll = !GStorage.getSetting(SettingsKeys.danmakuScroll);
    _massiveMode = GStorage.getSetting(SettingsKeys.danmakuMassive);
    _danmakuColor = GStorage.getSetting(SettingsKeys.danmakuColor);
    _danmakuDuration = GStorage.getSetting(SettingsKeys.danmakuDuration);
    _danmakuLineHeight = GStorage.getSetting(SettingsKeys.danmakuLineHeight);
    _danmakuBiliBiliSource = GStorage.getSetting(
      SettingsKeys.danmakuBiliBiliSource,
    );
    _danmakuGamerSource = GStorage.getSetting(SettingsKeys.danmakuGamerSource);
    _danmakuDanDanSource = GStorage.getSetting(
      SettingsKeys.danmakuDanDanSource,
    );
    _danmakuFontWeight = GStorage.getSetting(SettingsKeys.danmakuFontWeight);
    _danmakuUseSystemFont = GStorage.getSetting(SettingsKeys.useSystemFont);
    _danmakuBorderSize = GStorage.getSetting(SettingsKeys.danmakuBorderSize);
    autoPlayNext = GStorage.getSetting(SettingsKeys.autoPlayNext);
    backgroundPlayback = GStorage.getSetting(SettingsKeys.backgroundPlayback);
    brightnessVolumeGesture = GStorage.getSetting(
      SettingsKeys.brightnessVolumeGesture,
    );
    playerControllerLayerDisappearTime = GStorage.getSetting(
      SettingsKeys.playerControllerLayerDisappearTime,
    );
    longPressPlaySpeed = GStorage.getSetting(
      SettingsKeys.defaultShortcutForwardPlaySpeed,
    );
    unawaited(_bindAudioService());
    playerTimer = getPlayerTimer();
    windowManager.addListener(this);
    // B367 (#1): a watch-environment preset applied mid-playback
    // rewrites the persisted danmaku density; re-read it live
    // instead of keeping the init-time values until re-entry.
    WatchEnvironment.appliedRevision.addListener(_onWatchEnvApplied);
    showVideoController();
  }

  void _onWatchEnvApplied() {
    if (!mounted) return;
    setState(() {
      _opacity = GStorage.getSetting(SettingsKeys.danmakuOpacity);
      _danmakuArea = GStorage.getSetting(SettingsKeys.danmakuArea);
    });
    // DanmakuScreen reads its option only at init (no
    // didUpdateWidget), so push the density through the
    // canvas controller like the danmaku settings sheet.
    try {
      final canvas = playerController.danmaku.canvasController;
      canvas.updateOption(
        canvas.option.copyWith(area: _danmakuArea, opacity: _opacity),
      );
    } catch (_) {
      // Canvas not created yet; the init-time option read
      // above already carries the new values.
    }
  }

  @override
  void dispose() {
    _savePlaybackProgressNow();
    WatchEnvironment.appliedRevision.removeListener(_onWatchEnvApplied);
    // The route-scoped PlayerController owns playback disposal.
    _fullscreenListener();
    _playerSizeListener();
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    playerController.seeking.invalidateInteractiveSeek();
    _nextCountdownSeconds.dispose();
    playerTimer?.cancel();
    hideTimer?.cancel();
    mouseScrollerTimer?.cancel();
    _adjustmentHudHideTimer?.cancel();
    _panelVisibilityController.dispose();
    _screenshotFeedbackController.dispose();
    _disposePlayerMenu();
    if (Platform.isAndroid) {
      unawaited(_syncAndroidPIPPlayerPageState(false));
      PipUtils.disposePipHandler();
    }
    playerController.panel.reset();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        return ClipRect(
          child: Container(
            color: Colors.black,
            child: MouseRegion(
              cursor:
                  (videoPageController.isFullscreen &&
                      !playerController.panel.showVideoController)
                  ? SystemMouseCursors.none
                  : SystemMouseCursors.basic,
              onHover: (PointerEvent pointerEvent) {
                // Android taps can emit hover events.
                if (isDesktop()) {
                  if (pointerEvent.position.dy > 50 &&
                      pointerEvent.position.dy <
                          MediaQuery.of(context).size.height - 70) {
                    showVideoController();
                  } else {
                    if (!playerController.panel.showVideoController) {
                      _panelVisibilityController.forward();
                      playerController.panel.showVideoController = true;
                    }
                  }
                }
              },
              child: Listener(
                onPointerSignal: (pointerSignal) {
                  if (pointerSignal is PointerScrollEvent) {
                    _handleMouseScroller();
                    final scrollDelta = pointerSignal.scrollDelta;
                    final double volume =
                        playerController.playback.volume - scrollDelta.dy / 60;
                    playerController.setVolume(volume);
                  }
                },
                child: SizedBox.expand(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PlayerKeyboardShortcuts(
                        focusScopeNode: widget.keyboardFocus,
                        actions: keyboardActions,
                        longPressActions: keyboardLongPressActions,
                        isBlocked: () => _openPlayerMenuCount > 0,
                      ),
                      Center(
                        key: _videoSurfaceKey,
                        child: PlayerItemSurface(
                          playerController: playerController,
                        ),
                      ),
                      (playerController.playback.isBuffering ||
                              videoPageController.loading)
                          ? const Positioned.fill(
                              child: Center(child: CircularProgressIndicator()),
                            )
                          : Container(),
                      Listener(
                        // Batch 305 (#19): two-finger tap
                        // detection for the gesture map;
                        // inert while unmapped.
                        onPointerDown: (event) {
                          _activePointers.add(event.pointer);
                          _pointerStarts[event.pointer] = event.position;
                          if (_activePointers.length == 2) {
                            _twoFingerDownAt = DateTime.now();
                            _twoFingerMoved = false;
                          }
                        },
                        onPointerMove: (event) {
                          final start = _pointerStarts[event.pointer];
                          if (start != null &&
                              (event.position - start).distance > 24) {
                            _twoFingerMoved = true;
                          }
                        },
                        onPointerUp: (event) {
                          final wasTwo = _activePointers.length == 2;
                          _activePointers.remove(event.pointer);
                          _pointerStarts.remove(event.pointer);
                          if (!wasTwo || _twoFingerMoved) return;
                          final downAt = _twoFingerDownAt;
                          if (downAt == null ||
                              DateTime.now().difference(downAt) >
                                  const Duration(milliseconds: 400)) {
                            return;
                          }
                          final action = PlayerGestures.customMap()?.actionFor(
                            PlayerGesture.twoFingerTap,
                          );
                          if (action != null &&
                              !playerController.panel.lockPanel) {
                            _runGestureAction(action);
                          }
                        },
                        onPointerCancel: (event) {
                          _activePointers.remove(event.pointer);
                          _pointerStarts.remove(event.pointer);
                        },
                        child: GestureDetector(
                          onTapDown: (details) {
                            _lastTapPointerKind = details.kind;
                          },
                          onTap: () {
                            _handleTap(_lastTapPointerKind);
                            _lastTapPointerKind = null;
                          },
                          onTapCancel: () {
                            _lastTapPointerKind = null;
                          },
                          onDoubleTapDown: (playerController.panel.lockPanel)
                              ? null
                              : (details) {
                                  _lastDoubleTapPointerKind = details.kind;
                                  final width = MediaQuery.sizeOf(
                                    context,
                                  ).width;
                                  _lastDoubleTapFraction = width > 0
                                      ? details.globalPosition.dx / width
                                      : null;
                                },
                          onDoubleTap: (playerController.panel.lockPanel)
                              ? null
                              : () {
                                  _handleDoubleTap(
                                    _lastDoubleTapPointerKind ??
                                        _lastTapPointerKind,
                                  );
                                  _lastDoubleTapPointerKind = null;
                                  _lastTapPointerKind = null;
                                },
                          onLongPressStart: (_) {
                            if (playerController.panel.lockPanel) {
                              return;
                            }
                            // Batch 305 (#19): customized
                            // long-press runs its action;
                            // speedBoost (and uncustomized)
                            // keeps the hold-to-boost.
                            final action = PlayerGestures.customMap()
                                ?.actionFor(PlayerGesture.longPress);
                            if (action != null &&
                                action != PlayerGestureAction.speedBoost) {
                              _runGestureAction(action);
                              return;
                            }
                            setState(() {
                              playerController.panel.showPlaySpeed = true;
                            });
                            lastPlayerSpeed =
                                playerController.playback.playerSpeed;
                            setPlaybackSpeed(
                              longPressPlaySpeed,
                              remember: false,
                            );
                          },
                          onLongPressEnd: (_) {
                            if (playerController.panel.lockPanel) {
                              return;
                            }
                            final action = PlayerGestures.customMap()
                                ?.actionFor(PlayerGesture.longPress);
                            if (action != null &&
                                action != PlayerGestureAction.speedBoost) {
                              return;
                            }
                            setState(() {
                              playerController.panel.showPlaySpeed = false;
                            });
                            setPlaybackSpeed(lastPlayerSpeed, remember: false);
                          },
                          child: Container(
                            color: Colors.transparent,
                            width: double.infinity,
                            height: double.infinity,
                          ),
                        ),
                      ),
                      // Batch 18: isolate the danmaku canvas —
                      // it repaints continuously while comments
                      // move; the video and panel layers must not
                      // repaint with it.
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: DanmakuScreen(
                            key: _danmuKey,
                            createdController: (DanmakuController e) {
                              playerController.danmaku.canvasController = e;
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                playerController.updateDanmakuSpeed();
                              });
                            },
                            option: DanmakuOption(
                              hideTop: _hideTop,
                              hideScroll: _hideScroll,
                              hideBottom: _hideBottom,
                              area: _danmakuArea,
                              opacity: _opacity,
                              fontSize: _fontSize,
                              // Speed scaling is applied after canvas creation.
                              duration: _danmakuDuration,
                              lineHeight: _danmakuLineHeight,
                              // Batch 21: stroked text is the
                              // canvas danmaku's most expensive
                              // paint; SmoothMode drops the stroke
                              // (fill only) for a smoother canvas.
                              strokeWidth: (_border && !SmoothMode.enabled)
                                  ? _danmakuBorderSize
                                  : 0.0,
                              fontWeight: _danmakuFontWeight,
                              massiveMode: _massiveMode,
                              fontFamily: _danmakuUseSystemFont
                                  ? null
                                  : customAppFontFamily,
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: PlayerScreenshotFeedbackOverlay(
                          animation: _screenshotFeedbackAnimation,
                        ),
                      ),
                      (Platform.isAndroid &&
                              (videoPageController.isPip || _pipEnterRequested))
                          ? const SizedBox.shrink()
                          // Batch 346: the player is a dark
                          // surface; scope the immersive dark
                          // theme to the panel so its menus,
                          // HUDs and every sheet/dialog launched
                          // from it (cast, queue, tracks,
                          // danmaku settings, PiP, skip editor)
                          // stop inheriting the light app theme.
                          : Theme(
                              data: immersiveHomeTheme(Theme.of(context)),
                              child: PlayerItemPanel(
                                key: _panelKey,
                                fillsWindow: widget.fillsWindow,
                                playerController: playerController,
                                videoPageController: videoPageController,
                                onBackPressed: widget.onBackPressed,
                                setPlaybackSpeed: setPlaybackSpeed,
                                showDanmakuSwitch: showDanmakuSwitch,
                                onToggleSidePanel: widget.onToggleSidePanel,
                                handleFullscreen: handleFullscreen,
                                enterAndroidPictureInPicture:
                                    enterAndroidPictureInPicture,
                                handleProgressBarDragStart:
                                    handleProgressBarDragStart,
                                handleProgressBarDragEnd:
                                    handleProgressBarDragEnd,
                                handleSuperResolutionChange:
                                    handleSuperResolutionChange,
                                onNextEpisode: () =>
                                    handlePreNextEpisode('next'),
                                panelVisibilityController:
                                    _panelVisibilityController,
                                keyboardFocus: widget.keyboardFocus,
                                acquirePlayerPanelHold: acquirePlayerPanelHold,
                                onMenuVisibilityChanged:
                                    _handlePlayerMenuVisibilityChanged,
                                handleDanmaku: handleDanmaku,
                                showVideoInfo: showVideoInfo,
                                showSyncPlayPanel: showSyncPlayPanel,
                                pauseForTimedShutdown:
                                    widget.pauseForTimedShutdown,
                                disableAnimations: widget.disableAnimations,
                                showSourceSwitch: widget.onSwitchSource,
                                handleScreenShot: handleScreenshot,
                                handleRecordGif: handleRecordGif,
                                showScreenshotCandidates:
                                    showScreenshotCandidates,
                                skipOP: skipOP,
                                changeEpisode: widget.changeEpisode,
                              ),
                            ),
                      ValueListenableBuilder<int?>(
                        valueListenable: _nextCountdownSeconds,
                        builder: (context, seconds, _) {
                          if (seconds == null) {
                            return const SizedBox.shrink();
                          }
                          return Positioned(
                            right: 16,
                            bottom: 96,
                            child: Material(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(24),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(left: 14),
                                    child: Text(
                                      S.f('{} 秒后播放下一集', [seconds]),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      _countdownSuppressedKey = _episodeKey(
                                        videoPageController.playbackEpisode,
                                      );
                                      _nextCountdownSeconds.value = null;
                                    },
                                    child: Text(S.t('取消连播')),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      Positioned.fill(
                        left: 16,
                        top: 25,
                        right: 15,
                        bottom: 15,
                        child: (isDesktop() || playerController.panel.lockPanel)
                            ? Container()
                            : PlayerGestureDetector(
                                // B386 (#40): opt-in edge swipe
                                // switches episodes; read live so
                                // toggling applies immediately.
                                edgeSwipeEnabled: GStorage.getSetting(
                                  SettingsKeys.edgeSwipeEpisodeEnabled,
                                ),
                                edgeSwipeSensitivity: GStorage.getSetting(
                                  SettingsKeys.edgeSwipeSensitivity,
                                ),
                                onEdgeSwipe: (direction) =>
                                    handlePreNextEpisode(
                                      direction > 0 ? 'next' : 'prev',
                                    ),
                                // B389: fast 左滑 / 右滑 run
                                // their mapped action; unmapped
                                // (default) keeps the seek drag.
                                isHorizontalSwipeMapped: (direction) {
                                  final action = PlayerGestures.customMap()
                                      ?.actionFor(
                                        direction < 0
                                            ? PlayerGesture
                                                  .horizontalSwipeLeft
                                            : PlayerGesture
                                                  .horizontalSwipeRight,
                                      );
                                  return action != null &&
                                      action != PlayerGestureAction.none;
                                },
                                onHorizontalSwipe: (direction) async {
                                  final action = PlayerGestures.customMap()
                                      ?.actionFor(
                                        direction < 0
                                            ? PlayerGesture
                                                  .horizontalSwipeLeft
                                            : PlayerGesture
                                                  .horizontalSwipeRight,
                                      );
                                  if (action == null ||
                                      action == PlayerGestureAction.none) {
                                    return;
                                  }
                                  // The detector already ended
                                  // the seek as cancelled; wait
                                  // for the preview rollback /
                                  // resume so e.g. playPause and
                                  // seek actions act on the real
                                  // position, not the preview.
                                  await _finishInteractiveSeek(
                                    cancelled: true,
                                  );
                                  if (!mounted) return;
                                  _runGestureAction(action);
                                },
                                onSeekStart: () {
                                  playerController.panel.seekDirection = 0;
                                  playerController.panel.seekCancelPending =
                                      false;
                                  _beginInteractiveSeek();
                                },
                                onSeekUpdate: (delta, cancelPending) {
                                  playerController.panel.showSeekTime = true;
                                  playerController.panel.seekCancelPending =
                                      cancelPending;
                                  if (delta == 0) return;
                                  playerController.panel.seekDirection =
                                      delta > 0 ? 1 : -1;
                                  final double scale =
                                      180000 / MediaQuery.sizeOf(context).width;
                                  playerController.seeking
                                      .updateInteractiveSeek(
                                        playerController
                                                .playback
                                                .currentPosition +
                                            Duration(
                                              milliseconds: (delta * scale)
                                                  .round(),
                                            ),
                                      );
                                },
                                onSeekEnd: (cancelled) {
                                  playerController.panel.showSeekTime = false;
                                  playerController.panel.seekCancelPending =
                                      false;
                                  playerController.panel.seekDirection = 0;
                                  unawaited(
                                    _finishInteractiveSeek(
                                      cancelled: cancelled,
                                    ),
                                  );
                                },
                                onVerticalDragUpdate:
                                    (DragUpdateDetails details) async {
                                      if (!brightnessVolumeGesture) {
                                        return;
                                      }
                                      final double totalWidth =
                                          MediaQuery.sizeOf(context).width;
                                      final double totalHeight =
                                          MediaQuery.sizeOf(context).height;
                                      final double tapPosition =
                                          details.localPosition.dx;
                                      final double sectionWidth =
                                          totalWidth / 2;
                                      final double delta = details.delta.dy;

                                      // Batch 305 (#19): a
                                      // customized map decides
                                      // what each vertical zone
                                      // adjusts (or nothing);
                                      // uncustomized is the
                                      // legacy left-brightness /
                                      // right-volume split.
                                      final custom = PlayerGestures.customMap();
                                      final zoneAction = custom?.actionFor(
                                        tapPosition < sectionWidth
                                            ? PlayerGesture.verticalLeft
                                            : PlayerGesture.verticalRight,
                                      );
                                      if (zoneAction ==
                                          PlayerGestureAction.none) {
                                        return;
                                      }
                                      final adjustBrightness =
                                          zoneAction == null
                                          ? tapPosition < sectionWidth
                                          : zoneAction ==
                                                PlayerGestureAction.brightness;

                                      if (adjustBrightness) {
                                        playerController
                                                .panel
                                                .brightnessSeeking =
                                            true;
                                        _showBrightnessAdjustmentHud();
                                        final double level = (totalHeight) * 2;
                                        final double brightness =
                                            playerController.panel.brightness -
                                            delta / level;
                                        final double result = brightness.clamp(
                                          0.0,
                                          1.0,
                                        );
                                        setBrightness(result);
                                        playerController.panel.brightness =
                                            result;
                                      } else {
                                        _showVolumeAdjustmentHud();
                                        if (!playerController
                                            .panel
                                            .volumeSeeking) {
                                          playerController.panel.volumeSeeking =
                                              true;
                                          playerController.playback
                                              .invalidatePreciseVolume();
                                        }
                                        final double baseVolume =
                                            playerController
                                                    .playback
                                                    .preciseVolume >=
                                                0
                                            ? playerController
                                                  .playback
                                                  .preciseVolume
                                            : playerController.playback.volume;
                                        final double level =
                                            (totalHeight) * 0.03;
                                        final double volume =
                                            baseVolume - delta / level;
                                        playerController.setVolumeDuringGesture(
                                          volume,
                                        );
                                      }
                                    },
                                onVerticalDragEnd: (_) {
                                  _finishAdjustmentGesture();
                                },
                                onVerticalDragCancel: () {
                                  _finishAdjustmentGesture();
                                },
                              ),
                      ),
                      // Batch 278: live machine-translation
                      // line, painted under the touch-lock
                      // shield (display-only, never hit-tested).
                      LiveTranslateOverlay(playerController: playerController),
                      // Batch 298 (#8): floating subtitle
                      // window bridge (paints nothing).
                      SubtitleOverlayBridge(playerController: playerController),
                      // Batch 314 (#29): lock-screen subtitle
                      // line bridge (paints nothing).
                      LockScreenSubtitleBridge(
                        playerController: playerController,
                        episodeLabel: () {
                          final selection = videoPageController.playbackEpisode;
                          return videoPageController
                                  .resolveEpisode(selection)
                                  ?.displayTitle ??
                              S.f('第 {} 集', [selection.episode]);
                        },
                      ),
                      // Batch 277 (#4): touch lock shield —
                      // topmost in the stack so no gesture
                      // layer or panel control stays reachable
                      // while the lock is on.
                      if (playerController.panel.touchLocked)
                        Positioned.fill(
                          child: TouchLockOverlay(
                            onUnlock: () =>
                                playerController.panel.touchLocked = false,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
