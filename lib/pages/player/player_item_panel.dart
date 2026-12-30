import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/bean/widget/play_pause_icon.dart';
import 'package:anikumo/pages/player/player_adjustment_hud.dart';
import 'package:anikumo/pages/player/danmaku_destination_sheet.dart';
import 'package:anikumo/pages/player/danmaku_quick_phrases_sheet.dart';
import 'package:anikumo/pages/player/controller/player_aspect_ratio.dart';
import 'package:anikumo/pages/player/controller/player_super_resolution.dart';
import 'package:anikumo/bean/widget/embedded_native_control_area.dart';
import 'package:anikumo/pages/player/player_panel_hold.dart';
import 'package:anikumo/pages/player/play_queue_sheet.dart';
import 'package:anikumo/pages/player/player_track_sheets.dart';
import 'package:anikumo/pages/player/voice_control_sheet.dart';
import 'package:anikumo/pages/player/watch_environment_sheet.dart';
import 'package:anikumo/pages/player/danmaku_highlights_sheet.dart';
import 'package:anikumo/pages/player/episode_summary_sheet.dart';
import 'package:anikumo/pages/player/subtitle_vocabulary_sheet.dart';
import 'package:anikumo/pages/player/watch_companion_sheet.dart';
import 'package:anikumo/pages/player/watch_notes_sheet.dart';
import 'package:anikumo/services/player/web_remote.dart';
import 'package:anikumo/services/social/watch_room.dart';
import 'package:anikumo/services/player/voice_command.dart';
import 'package:anikumo/services/player/danmaku_heatmap.dart';
import 'package:anikumo/pages/player/pip_settings_sheet.dart';
import 'package:anikumo/services/player/pip_utils.dart';
import 'package:anikumo/services/player/skip_settings.dart';
import 'package:anikumo/services/player/skip_library.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/pages/video/video_controller.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/pages/player/cast_sheet.dart';
import 'package:anikumo/pages/player/dictation_sheet.dart';
import 'package:anikumo/pages/player/video_filter_sheet.dart';
import 'package:anikumo/pages/player/clip_export_sheet.dart';
import 'package:anikumo/pages/player/sentence_loop_sheet.dart';
import 'package:anikumo/pages/player/frame_step_sheet.dart';
import 'package:anikumo/pages/player/waveform_loop_sheet.dart';
import 'package:anikumo/services/player/frame_step.dart';
import 'package:anikumo/services/player/cast_dlna.dart';
import 'package:anikumo/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:anikumo/pages/settings/danmaku/danmaku_settings_sheet.dart';
import 'package:anikumo/pages/settings/player_enhance_page.dart';
import 'package:anikumo/services/player/player_enhance.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/services/player/timed_shutdown_service.dart';
import 'package:anikumo/utils/format.dart';
import 'package:anikumo/pages/player/player_transport_bar.dart';
import 'package:anikumo/pages/player/player_screenshot_controls.dart';
import 'package:anikumo/pages/player/player_progress_bar.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';
import 'package:anikumo/services/sync/lan_handoff.dart';
import 'package:anikumo/services/sync/lan_handoff_ui.dart';

class PlayerItemPanel extends StatefulWidget {
  const PlayerItemPanel({
    super.key,
    required this.playerController,
    required this.videoPageController,
    required this.fillsWindow,
    required this.onBackPressed,
    required this.setPlaybackSpeed,
    required this.showDanmakuSwitch,
    required this.handleFullscreen,
    required this.enterAndroidPictureInPicture,
    required this.handleScreenShot,
    required this.handleRecordGif,
    required this.showScreenshotCandidates,
    required this.onNextEpisode,
    required this.handleProgressBarDragStart,
    required this.handleProgressBarDragEnd,
    required this.handleSuperResolutionChange,
    required this.panelVisibilityController,
    this.onToggleSidePanel,
    required this.keyboardFocus,
    required this.acquirePlayerPanelHold,
    required this.onMenuVisibilityChanged,
    required this.handleDanmaku,
    required this.skipOP,
    required this.showVideoInfo,
    required this.showSyncPlayPanel,
    required this.pauseForTimedShutdown,
    required this.changeEpisode,
    this.disableAnimations = false,
    this.showSourceSwitch,
  });

  final PlayerController playerController;
  final VideoPageController videoPageController;
  final bool fillsWindow;
  final VoidCallback onBackPressed;
  final Future<void> Function(double) setPlaybackSpeed;
  final VoidCallback showDanmakuSwitch;
  final VoidCallback? onToggleSidePanel;
  final VoidCallback handleFullscreen;
  final Future<void> Function() enterAndroidPictureInPicture;
  final VoidCallback handleScreenShot;
  final VoidCallback handleRecordGif;
  final VoidCallback showScreenshotCandidates;
  final VoidCallback handleProgressBarDragStart;
  final void Function(bool cancelled) handleProgressBarDragEnd;
  final Future<void> Function(SuperResolutionMode mode)
  handleSuperResolutionChange;
  final AnimationController panelVisibilityController;
  final FocusNode keyboardFocus;
  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final ValueChanged<bool> onMenuVisibilityChanged;
  final VoidCallback handleDanmaku;
  final VoidCallback onNextEpisode;
  final VoidCallback skipOP;
  final VoidCallback showVideoInfo;
  final VoidCallback showSyncPlayPanel;
  final VoidCallback pauseForTimedShutdown;

  /// Batch 277 (#1): same-work episode switching for the
  /// play queue sheet (the page-level wrapper, so queue
  /// plays behave exactly like episode picks).
  final Future<void> Function(int episode, {int currentRoad, int offset})
  changeEpisode;
  final bool disableAnimations;

  /// Batch 116: switch the playback source from inside the player
  /// (not just the current source's lines). Null hides the entry
  /// (offline playback has no sources to switch between).
  final VoidCallback? showSourceSwitch;

  @override
  State<PlayerItemPanel> createState() => _PlayerItemPanelState();
}

class _PlayerItemPanelState extends State<PlayerItemPanel> {
  late final Animation<Offset> _topOffsetAnimation;
  late final Animation<Offset> _bottomOffsetAnimation;
  late final Animation<Offset> _rightOffsetAnimation;
  late final VideoPageController videoPageController =
      widget.videoPageController;
  late final PlayerController playerController;
  final TextEditingController textController = TextEditingController();
  final FocusNode textFieldFocus = FocusNode();
  int? _danmakuPauseTick;

  /// Whether this editor currently owns a pause. The sleep timer bumps
  /// [TimedShutdownService.expiryTicks] when it actually expires, which revokes
  /// the ownership even if the panel was rebuilt in between.
  bool get _pausedByDanmakuEdit =>
      _danmakuPauseTick == TimedShutdownService().expiryTicks.value;
  bool _holdResumeForDestinationSheet = false;
  // B347: one danmaku submission at a time — a second tap
  // (or Enter) while the destination sheet is up used to
  // stack a second sheet and record/send the text twice.
  bool _danmakuSubmitting = false;

  // B380 (#4): sleep timer with volume fade-out in the
  // last sleepFadeSeconds, then pause and restore the
  // original volume so the next play is not silent.
  double? _sleepOriginalVolume;

  void _startSleepTimer(int minutes) {
    final playback = playerController.playback;
    _sleepOriginalVolume =
        playback.volume >= 0 ? playback.volume : 100;
    TimedShutdownService().start(
      minutes,
      onExpired: () {
        widget.pauseForTimedShutdown();
        final original = _sleepOriginalVolume;
        _sleepOriginalVolume = null;
        if (original != null) {
          playerController.playback.setVolume(original);
        }
      },
      onTick: (remaining) {
        bool enabled;
        int fadeSeconds;
        try {
          enabled = GStorage.getSetting(SettingsKeys.sleepFadeEnabled);
          fadeSeconds = GStorage.getSetting(SettingsKeys.sleepFadeSeconds);
        } catch (_) {
          enabled = true;
          fadeSeconds = 30;
        }
        if (!enabled) return;
        final original = _sleepOriginalVolume;
        if (original == null) return;
        playerController.playback.setVolume(
          sleepFadeVolume(
            original: original,
            remainingSeconds: remaining,
            fadeSeconds: fadeSeconds.clamp(5, 300),
          ),
        );
      },
    );
  }

  void _cancelSleepTimer() {
    TimedShutdownService().cancel();
    final original = _sleepOriginalVolume;
    _sleepOriginalVolume = null;
    if (original != null) {
      playerController.playback.setVolume(original);
    }
  }

  String? _cachedDanmakuColorHex;
  late Widget _cachedDanmakuOnIcon;
  late final Widget _cachedDanmakuOffIcon;
  late final Widget _cachedDanmakuSettingsIcon;

  static const double _danmakuIconSize = 24.0;
  static const double _loadingIndicatorStrokeWidth = 2.0;

  @override
  void dispose() {
    WebRemote.registerControls(null);
    WatchRoomPlayer.register(null);
    textFieldFocus.removeListener(_onDanmakuEditFocusChanged);
    textController.dispose();
    textFieldFocus.dispose();
    super.dispose();
  }

  Future<void> _submitDanmakuText(String message) async {
    if (_danmakuSubmitting) return;
    // The send button sits in the field's suffix, which stays
    // tappable while the field itself is disabled.
    if (!playerController.danmaku.danmakuOn) {
      AnikumoDialog.showToast(message: S.t('已关闭弹幕'));
      return;
    }
    _danmakuSubmitting = true;
    try {
      await _submitDanmakuTextOnce(message);
    } finally {
      _danmakuSubmitting = false;
    }
  }

  Future<void> _submitDanmakuTextOnce(String message) async {
    _holdResumeForDestinationSheet = true;
    textFieldFocus.unfocus();

    if (message.trim().isEmpty) {
      AnikumoDialog.showToast(message: S.t('弹幕内容为空'));
      _holdResumeForDestinationSheet = false;
      _onDanmakuEditFocusChanged();
      return;
    }

    final destination = await showDanmakuDestinationSheet(context);
    _holdResumeForDestinationSheet = false;
    if (!mounted) {
      return;
    }
    _onDanmakuEditFocusChanged();
    if (destination == null) {
      return;
    }

    widget.keyboardFocus.requestFocus();
    if (message.length > 100) {
      AnikumoDialog.showToast(message: S.t('弹幕内容过长'));
      return;
    }

    if (destination == DanmakuDestination.chatRoom) {
      if (playerController.syncplay.syncplayRoom.isEmpty) {
        AnikumoDialog.showToast(message: S.t('你还没有加入一起看，无法发送聊天室弹幕'));
        return;
      }

      final sender =
          playerController.syncplay.syncplayController?.username ?? S.t('我');
      playerController.danmaku.canvasController.addDanmaku(
        DanmakuContentItem(
          '$sender：$message',
          color: Colors.orange,
          isColorful: true,
          type: DanmakuItemType.bottom,
          extra: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      unawaited(playerController.sendSyncPlayChatMessage(message));
    } else {
      // The danmaku providers have no send API (batch
      // 182): echo on screen now, and persist the item
      // locally so it is still here on the next load of
      // this episode instead of vanishing with the echo.
      playerController.danmaku.canvasController.addDanmaku(
        DanmakuContentItem(message, selfSend: true),
      );
      playerController.danmaku.recordSentDanmaku(
        message,
        playbackPosition: playerController.playback.currentPosition,
      );
    }
    textController.clear();
  }

  // A SyncPlay room is left alone: a local pause there is either broadcast to
  // everyone or undone by the next server state message.
  void _onDanmakuEditFocusChanged() {
    if (playerController.syncplay.hasSession) return;
    if (textFieldFocus.hasFocus) {
      if (GStorage.getSetting<bool>(SettingsKeys.pauseOnDanmakuEdit) &&
          playerController.playback.playing) {
        _danmakuPauseTick = TimedShutdownService().expiryTicks.value;
        unawaited(playerController.pause(enableSync: false));
      }
    } else if (_canResumeAfterDanmakuEdit) {
      _danmakuPauseTick = null;
      unawaited(playerController.play(enableSync: false));
    }
  }

  /// Only undoes a pause this editor created, and only when nothing else owns
  /// playback: no destination sheet, no app in the background (desktop window
  /// switches report inactive), and no dialog on top.
  bool get _canResumeAfterDanmakuEdit =>
      _pausedByDanmakuEdit &&
      !_holdResumeForDestinationSheet &&
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
          AppLifecycleState.resumed &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  // Keeps the tap that dismisses the composer away from the video and the play
  // button. The region must stay in the text field's group, or the paste/copy/
  // select-all toolbar stops responding.
  Widget _danmakuEditBarrier(Widget child) {
    return ListenableBuilder(
      listenable: textFieldFocus,
      builder: (context, _) => TextFieldTapRegion(
        consumeOutsideTaps: textFieldFocus.hasFocus && _pausedByDanmakuEdit,
        child: child,
      ),
    );
  }

  Widget get _danmakuTextField {
    return Observer(
      builder: (context) {
        return PlayerPanelHoldFocusRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          child: Container(
            constraints: BoxConstraints(
              maxWidth: isDesktop() ? 500 : double.infinity,
              // Batch 346: grow with font scale instead of
              // clipping the text at 1.3x.
              maxHeight:
                  33 *
                  MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextField(
              focusNode: textFieldFocus,
              style: TextStyle(
                fontSize: isDesktop() ? 15 : 13,
                color: Colors.white,
              ),
              controller: textController,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                enabled: playerController.danmaku.danmakuOn,
                filled: true,
                // Batch 346: dark fill — white38 under white
                // text disappeared on bright frames.
                fillColor: Colors.black38,
                floatingLabelBehavior: FloatingLabelBehavior.never,
                hintText: playerController.danmaku.danmakuOn
                    ? S.t('发个友善的弹幕见证当下')
                    : S.t('已关闭弹幕'),
                hintStyle: TextStyle(
                  fontSize: isDesktop() ? 15 : 13,
                  color: Colors.white70,
                ),
                alignLabelWithHint: true,
                contentPadding: EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: isDesktop() ? 8 : 12,
                ),
                border: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(
                    Radius.circular(isDesktop() ? 8 : 20),
                  ),
                ),
                // Keep the theme's input borders (now the
                // dark immersive ones) off this pill field.
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(
                    Radius.circular(isDesktop() ? 8 : 20),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(
                    Radius.circular(isDesktop() ? 8 : 20),
                  ),
                ),
                suffixIconConstraints: const BoxConstraints(minWidth: 0),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () {
                        unawaited(_submitDanmakuText(textController.text));
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: playerController.danmaku.danmakuOn
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : Colors.white60,
                        backgroundColor: playerController.danmaku.danmakuOn
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context).disabledColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            isDesktop() ? 8 : 20,
                          ),
                        ),
                      ),
                      child: Text(S.t('发送')),
                    ),
                  ],
                ),
              ),
              onSubmitted: (msg) {
                unawaited(_submitDanmakuText(msg));
              },
              onTapOutside: (_) {
                textFieldFocus.unfocus();
                widget.keyboardFocus.requestFocus();
              },
            ),
          ),
        );
      },
    );
  }

  void _showForwardChange() {
    AnikumoDialog.show(
      immersive: true,
      // Batch 346: without a context this captured the
      // root (light app) theme over the dark player.
      context: context,
      builder: (context) {
        var input = '';
        return AlertDialog(
          title: Text(S.t('跳过秒数')),
          content: TextField(
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              floatingLabelBehavior: FloatingLabelBehavior.never,
              labelText: playerController.playback.buttonSkipTime.toString(),
            ),
            onChanged: (value) {
              input = value;
            },
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => AnikumoDialog.dismiss(),
              child: Text(
                S.t('取消'),
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            TextButton(
              onPressed: () {
                if (input.isNotEmpty) {
                  playerController.setButtonForwardTime(int.parse(input));
                }
                AnikumoDialog.dismiss();
              },
              child: Text(S.t('确定')),
            ),
          ],
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    playerController = widget.playerController;
    // Batch 313 (#26): expose this player to the LAN web
    // remote while the panel lives.
    WebRemote.registerControls(_PanelRemoteControls(this));
    // B335 (#34): expose this player to watch-together
    // room sync commands while the panel lives.
    WatchRoomPlayer.register(_PanelWatchRoomControls(this));
    textFieldFocus.addListener(_onDanmakuEditFocusChanged);
    final visibility = widget.panelVisibilityController.drive(
      CurveTween(curve: Curves.easeInOut),
    );
    _topOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero),
    );
    _bottomOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero),
    );
    _rightOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero),
    );
    _cachedDanmakuOffIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_off.svg',
        height: _danmakuIconSize,
      ),
    );

    _cachedDanmakuSettingsIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_setting.svg',
        height: _danmakuIconSize,
      ),
    );
  }

  Widget _danmakuOnIcon(BuildContext context) {
    final colorHex = Theme.of(
      context,
    ).colorScheme.primary.toARGB32().toRadixString(16).substring(2);

    if (_cachedDanmakuColorHex != colorHex) {
      _cachedDanmakuColorHex = colorHex;
      final svgString = danmakuOnSvg.replaceFirst('00AEEC', colorHex);
      _cachedDanmakuOnIcon = RepaintBoundary(
        child: SvgPicture.string(svgString, height: _danmakuIconSize),
      );
    }

    return _cachedDanmakuOnIcon;
  }

  Widget _buildDanmakuToggleButton(BuildContext context) {
    return Observer(
      builder: (context) {
        final danmakuLoading = playerController.danmaku.danmakuLoading;
        final danmakuOn = playerController.danmaku.danmakuOn;
        return IconButton(
          color: Colors.white,
          icon: danmakuLoading
              ? SizedBox(
                  width: _danmakuIconSize,
                  height: _danmakuIconSize,
                  child: CircularProgressIndicator(
                    strokeWidth: _loadingIndicatorStrokeWidth,
                  ),
                )
              : (danmakuOn ? _danmakuOnIcon(context) : _cachedDanmakuOffIcon),
          onPressed: danmakuLoading ? null : widget.handleDanmaku,
          tooltip: danmakuLoading
              ? S.t('弹幕加载中...')
              : (danmakuOn ? S.t('关闭弹幕') : S.t('打开弹幕')),
        );
      },
    );
  }

  Widget _forwardButton() {
    return Tooltip(
      message: S.f('快进{}秒，长按修改时间', [playerController.playback.buttonSkipTime]),
      child: GestureDetector(
        onLongPress: _showForwardChange,
        child: IconButton(
          icon: Image.asset(
            'assets/images/forward_80.png',
            color: Colors.white,
            height: 24,
          ),
          onPressed: widget.skipOP,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _buildPanel(
      constraints.maxWidth < MediaQuery.textScalerOf(context).scale(600),
    ),
  );

  Widget _buildPanel(bool compact) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            // Batch 346: black45 over a bright frame left
            // the white top icons near 3:1 contrast.
            height: 64,
            colors: const [Color(0xA6000000), Colors.transparent],
            offset: _topOffsetAnimation,
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            height: 120,
            colors: const [Colors.transparent, Color(0xA6000000)],
            offset: _bottomOffsetAnimation,
          ),
        ),
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              // Hidden HUDs must not observe playback ticks.
              final visible = playerController.panel.showSeekTime;
              return PlayerSeekHud(
                visible: visible,
                currentPosition: visible
                    ? playerController.playback.currentPosition
                    : Duration.zero,
                playerPosition: visible
                    ? playerController.playback.playerPosition
                    : Duration.zero,
                duration: visible
                    ? playerController.playback.duration
                    : Duration.zero,
                direction: playerController.panel.seekDirection,
                cancelPending: playerController.panel.seekCancelPending,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              return PlayerSpeedHud(
                visible: playerController.panel.showPlaySpeed,
                speed: playerController.playback.playerSpeed,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              final showVolume = playerController.panel.showVolume;
              final showBrightness = playerController.panel.showBrightness;
              return PlayerAdjustmentHud(
                visible: showVolume || showBrightness,
                type: showVolume
                    ? PlayerAdjustmentHudType.volume
                    : PlayerAdjustmentHudType.brightness,
                value: showVolume
                    ? playerController.playback.volume
                    : playerController.panel.brightness,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        if (!isDesktop())
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: Observer(
              builder: (context) {
                if ((compact || !widget.fillsWindow) &&
                    !playerController.panel.lockPanel) {
                  return const SizedBox.shrink();
                }
                return Visibility(
                  visible: widget.disableAnimations
                      ? playerController.panel.showVideoController
                      : true,
                  child: widget.disableAnimations
                      ? _rightControls
                      : SlideTransition(
                          position: _rightOffsetAnimation,
                          child: _rightControls,
                        ),
                );
              },
            ),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildTopControls(compact)
                    : SlideTransition(
                        position: _topOffsetAnimation,
                        child: _buildTopControls(compact),
                      ),
              );
            },
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildBottomControls(compact)
                    : SlideTransition(
                        position: _bottomOffsetAnimation,
                        child: _buildBottomControls(compact),
                      ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildScrim({
    required double height,
    required List<Color> colors,
    required Animation<Offset> offset,
  }) => Observer(
    builder: (context) {
      final scrim = Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ),
        ),
      );
      return Visibility(
        visible:
            !playerController.panel.lockPanel &&
            (!widget.disableAnimations ||
                playerController.panel.showVideoController),
        child: widget.disableAnimations
            ? scrim
            : SlideTransition(position: offset, child: scrim),
      );
    },
  );

  void _showDanmakuSettings() {
    showDanmakuSettingsSheet(
      context: context,
      danmakuController: playerController.danmaku.canvasController,
      onUpdateDanmakuSpeed: playerController.updateDanmakuSpeed,
      onTimelineOffsetChanged:
          playerController.danmaku.clearAndInvalidateScheduledDanmakus,
      // Batch 304 (#10): word cloud over this episode's
      // loaded danmaku; entry times are source-timeline
      // seconds, so re-apply the timeline offset on seek.
      danmakuEntries: [
        for (final list in playerController.danmaku.danDanmakus.values) ...list,
      ],
      onSeekToSecond: (second) => playerController.seek(
        Duration(
          milliseconds:
              ((second + playerController.danmaku.timelineOffsetSeconds) * 1000)
                  .round(),
        ),
      ),
    );
  }

  List<Widget> _choiceItems<T>(
    Iterable<T> values, {
    required String Function(T) label,
    required bool Function(T) selected,
    required void Function(T) onSelected,
  }) => [
    for (final value in values)
      AnikumoMenuItem(
        onPressed: () => onSelected(value),
        label: label(value),
        selected: selected(value),
      ),
  ];

  List<Widget> get _aspectRatioItems => _choiceItems(
    PlayerAspectRatio.values,
    label: (value) => S.t(value.label),
    selected: (value) => value == playerController.panel.aspectRatioMode,
    onSelected: (value) => playerController.panel.aspectRatioMode = value,
  );

  List<Widget> get _speedItems => _choiceItems(
    defaultPlaySpeedList,
    label: (value) => '${value}x',
    selected: (value) => value == playerController.playback.playerSpeed,
    onSelected: widget.setPlaybackSpeed,
  );

  List<Widget> get _superResolutionItems => _choiceItems(
    SuperResolutionMode.values,
    label: (value) => S.t(value.label),
    selected: (value) => value == playerController.playback.superResolutionMode,
    onSelected: widget.handleSuperResolutionChange,
  );

  Widget _menuButton({
    required Widget child,
    required List<Widget> items,
    String? tooltip,
  }) => PlayerPanelHoldMenuAnchor(
    acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
    onVisibilityChanged: widget.onMenuVisibilityChanged,
    builder: (context, toggle) => tooltip == null
        ? TextButton(onPressed: toggle, child: child)
        : IconButton(onPressed: toggle, icon: child, tooltip: tooltip),
    menuChildren: items,
  );

  Widget get _danmakuSettingsButton => IconButton(
    onPressed: _showDanmakuSettings,
    color: Colors.white,
    icon: _cachedDanmakuSettingsIcon,
    tooltip: S.t('弹幕设置'),
  );

  /// B362 (#55): one-tap quick phrase — same local-layer
  /// semantics as typed danmaku (echo + persist), no
  /// destination sheet in between.
  void _sendQuickPhrase(String message) {
    if (!playerController.danmaku.danmakuOn) {
      AnikumoDialog.showToast(message: S.t('已关闭弹幕'));
      return;
    }
    playerController.danmaku.canvasController.addDanmaku(
      DanmakuContentItem(message, selfSend: true),
    );
    playerController.danmaku.recordSentDanmaku(
      message,
      playbackPosition: playerController.playback.currentPosition,
    );
  }

  Widget get _danmakuQuickPhrasesButton => IconButton(
    onPressed: () =>
        DanmakuQuickPhrasesSheet.show(context, onSend: _sendQuickPhrase),
    color: Colors.white,
    icon: const Icon(Icons.bolt_rounded),
    tooltip: S.t('弹幕快捷短语'),
  );

  Widget get _desktopDanmakuControls => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildDanmakuToggleButton(context),
          _danmakuSettingsButton,
          _danmakuQuickPhrasesButton,
          if (constraints.maxWidth > 600)
            _danmakuEditBarrier(_danmakuTextField),
        ],
      ),
    ),
  );

  Widget get _syncPlayMenuItem =>
      AnikumoMenuItem(onPressed: widget.showSyncPlayPanel, label: S.t('一起看'));

  Widget get _danmakuSettingsMenuItem =>
      AnikumoMenuItem(onPressed: _showDanmakuSettings, label: S.t('弹幕设置'));

  // Batch 18: the 播放增强 profile used to live only in
  // 设置 → anikumo 增强； users asked to reach it while watching.
  // Opening it here applies the profile to the RUNNING player
  // on return (turning something off still needs the next
  // playback start, since mpv properties persist per player).
  Future<void> _openPlayerEnhance() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const PlayerEnhancePage(),
        // Batch 251: named as a settings route so the
        // mini player treats it as one (see
        // miniPlayerZoneForRoute).
        settings: const RouteSettings(name: '/settings/player-enhance'),
      ),
    );
    if (!mounted) return;
    final runningPlayer = playerController.playback.mediaPlayer;
    if (runningPlayer != null) {
      await PlayerEnhance.applyTo(runningPlayer);
    }
    if (!mounted) return;
    AnikumoDialog.showToast(message: S.t('播放增强已应用到当前播放'));
  }

  Widget get _playerEnhanceMenuItem =>
      AnikumoMenuItem(onPressed: _openPlayerEnhance, label: S.t('播放增强'));

  /// Batch 306 (#24): execute a parsed voice command
  /// against the live player; returns the feedback
  /// label the sheet shows.
  Future<String> _runVoiceCommand(VoiceCommand command) async {
    switch (command.type) {
      case VoiceCommandType.play:
        await playerController.play();
        return S.t('已播放');
      case VoiceCommandType.pause:
        await playerController.pause();
        return S.t('已暂停');
      case VoiceCommandType.togglePlay:
        await playerController.playOrPause();
        return S.t('已切换播放状态');
      case VoiceCommandType.seekForward:
        final seconds = command.seconds ?? 30;
        await playerController.seekBy(Duration(seconds: seconds));
        return S.f('已快进 {} 秒', [seconds]);
      case VoiceCommandType.seekBackward:
        final seconds = command.seconds ?? 10;
        await playerController.seekBy(Duration(seconds: -seconds));
        return S.f('已快退 {} 秒', [seconds]);
      case VoiceCommandType.nextEpisode:
        widget.onNextEpisode();
        return S.t('下一集');
      case VoiceCommandType.previousEpisode:
        final current = videoPageController.selectedEpisode.episode;
        if (current <= 1) return S.t('已经是第一集');
        await widget.changeEpisode(current - 1);
        return S.t('上一集');
      case VoiceCommandType.setSpeed:
        final speed = command.speed ?? 1;
        await widget.setPlaybackSpeed(speed);
        return S.f('倍速 {}x', [speed]);
      case VoiceCommandType.toggleDanmaku:
        widget.handleDanmaku();
        return playerController.danmaku.danmakuOn ? S.t('弹幕已打开') : S.t('弹幕已关闭');
      case VoiceCommandType.toggleFullscreen:
        widget.handleFullscreen();
        return S.t('已切换全屏');
      case VoiceCommandType.volumeUp:
        final volume = (playerController.playback.volume + 10).clamp(
          0.0,
          100.0,
        );
        await playerController.setVolume(volume);
        return S.f('音量 {}', [volume.round()]);
      case VoiceCommandType.volumeDown:
        final volume = (playerController.playback.volume - 10).clamp(
          0.0,
          100.0,
        );
        await playerController.setVolume(volume);
        return S.f('音量 {}', [volume.round()]);
      case VoiceCommandType.mute:
        await playerController.toggleMute();
        return S.t('已切换静音');
      case VoiceCommandType.unknown:
        return S.t('没听懂');
    }
  }

  Widget get _wideControls => Row(
    children: [
      if (isDesktop()) Expanded(child: _desktopDanmakuControls),
      if (!isDesktop()) ...[
        IconButton(
          color: Colors.white,
          icon: playerController.danmaku.danmakuOn
              ? _danmakuOnIcon(context)
              : _cachedDanmakuOffIcon,
          onPressed: widget.handleDanmaku,
          tooltip: playerController.danmaku.danmakuOn
              ? S.t('关闭弹幕')
              : S.t('打开弹幕'),
        ),
        if (playerController.danmaku.danmakuOn) ...[
          _danmakuSettingsButton,
          _danmakuQuickPhrasesButton,
          Expanded(child: _danmakuEditBarrier(_danmakuTextField)),
        ] else
          const Spacer(),
      ],
      _menuButton(
        child: Text(S.t('超分辨率'), style: const TextStyle(color: Colors.white)),
        items: _superResolutionItems,
      ),
      _menuButton(
        child: Text(
          playerController.playback.playerSpeed == 1
              ? S.t('倍速')
              : '${playerController.playback.playerSpeed}x',
          style: const TextStyle(color: Colors.white),
        ),
        items: _speedItems,
      ),
      _menuButton(
        child: const Icon(
          AnikumoIcons.aspect_ratio_rounded,
          color: Colors.white,
        ),
        tooltip: S.t('视频比例'),
        items: _aspectRatioItems,
      ),
      // Batch 313 (#21): watch notes entry.
      IconButton(
        color: Colors.white,
        icon: const Icon(Icons.note_alt_outlined),
        tooltip: S.t('观看笔记'),
        onPressed: () => WatchNotesSheet.show(
          context,
          workKey: 'anime:${videoPageController.bangumiItem.id}',
          workTitle: videoPageController.bangumiItem.nameCn.isEmpty
              ? videoPageController.bangumiItem.name
              : videoPageController.bangumiItem.nameCn,
          episodeLabel: S.f('第{}集', [
            videoPageController.selectedEpisode.episode,
          ]),
          currentSeconds: () =>
              playerController.playback.currentPosition.inSeconds,
          onSeek: (seconds) =>
              playerController.seek(Duration(seconds: seconds)),
        ),
      ),
      // B357 (#33): watch-environment presets entry.
      IconButton(
        color: Colors.white,
        icon: const Icon(Icons.weekend_rounded),
        tooltip: S.t('观影环境'),
        onPressed: () => WatchEnvironmentSheet.show(
          context,
          onApplyPlan: (plan) async {
            await playerController.setVolume(plan.volume);
            await widget.setPlaybackSpeed(plan.speed);
          },
        ),
      ),
      // Batch 306 (#24): voice control entry.
      if (GStorage.getSetting(SettingsKeys.voiceControlEnabled))
        IconButton(
          color: Colors.white,
          icon: const Icon(Icons.mic_rounded),
          tooltip: S.t('语音控制'),
          onPressed: () =>
              VoiceControlSheet.show(context, onCommand: _runVoiceCommand),
        ),
      if (widget.onToggleSidePanel != null)
        IconButton(
          color: Colors.white,
          icon: const Icon(AnikumoIcons.menu_open_rounded),
          tooltip: S.t('选集面板'),
          onPressed: widget.onToggleSidePanel,
        ),
    ],
  );

  Widget _buildBottomControls(bool compact) => SafeArea(
    top: false,
    bottom: !compact && widget.fillsWindow,
    left: !compact && widget.fillsWindow,
    right: !compact && widget.fillsWindow,
    child: PlayerPanelHoldMouseRegion(
      acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
      cursor:
          (videoPageController.isFullscreen &&
              !playerController.panel.showVideoController)
          ? SystemMouseCursors.none
          : SystemMouseCursors.basic,
      child: PlayerTransportBar(
        compact: compact,
        timePlacement: PlayerTimeLabelPlacement.forViewport(
          MediaQuery.sizeOf(context),
          desktop: isDesktop(),
        ),
        playPause: IconButton(
          tooltip: playerController.playback.playing ? S.t('暂停') : S.t('播放'),
          onPressed: () => playerController.playOrPause(),
          icon: PlayPauseIcon(
            iconColor: Colors.white,
            playing: playerController.playback.playing,
          ),
        ),
        nextEpisode: IconButton(
          color: Colors.white,
          icon: const Icon(AnikumoIcons.skip_next_rounded),
          tooltip: S.t('下一集'),
          onPressed: widget.onNextEpisode,
        ),
        // Playback ticks only rebuild the progress bar and its time labels.
        progressBuilder: ({required sideLabels}) => Observer(
          builder: (context) => PlayerProgressBar(
            sideLabels: sideLabels,
            progress: playerController.playback.currentPosition,
            buffered: playerController.playback.buffer,
            total: playerController.playback.duration,
            // Batch 273 (#7): danmaku density strip.
            // B380 (#3): heatmap strip can be turned off.
            heatmap: () {
              bool enabled;
              try {
                enabled = GStorage.getSetting(
                  SettingsKeys.danmakuHeatmapEnabled,
                );
              } catch (_) {
                enabled = true;
              }
              return enabled
                  ? danmakuHeatmapBuckets(
                      playerController.danmaku.danDanmakus,
                      totalSeconds:
                          playerController.playback.duration.inSeconds,
                    )
                  : const <double>[];
            }(),
            onDragStart: widget.handleProgressBarDragStart,
            onDragUpdate: (position) =>
                playerController.seeking.updateInteractiveSeek(position),
            onDragEnd: widget.handleProgressBarDragEnd,
            onSeek: playerController.seek,
          ),
        ),
        timeLabel: Observer(
          builder: (context) => Text(
            '${compact ? '    ' : ''}${durationToString(playerController.playback.currentPosition)} / ${durationToString(playerController.playback.duration)}',
            style: TextStyle(
              color: Colors.white,
              fontSize: !compact && isDesktop() ? 16 : 12,
              fontFeatures: [FontFeature.tabularFigures()],
              shadows: const [
                Shadow(
                  color: Color(0x99000000),
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
        controls: compact ? const SizedBox.shrink() : _wideControls,
        fullscreen: _buildFullscreenButton(compact),
      ),
    ),
  );

  Widget _buildFullscreenButton(bool compact) {
    if (videoPageController.isPip) {
      return compact ? const Text('    ') : const SizedBox.shrink();
    }
    if (!isDesktop() &&
        widget.fillsWindow &&
        !videoPageController.isFullscreen) {
      return const SizedBox.shrink();
    }
    return IconButton(
      color: Colors.white,
      icon: Icon(
        videoPageController.isFullscreen
            ? AnikumoIcons.fullscreen_exit_rounded
            : AnikumoIcons.fullscreen_rounded,
      ),
      tooltip: videoPageController.isFullscreen ? S.t('退出全屏') : S.t('全屏'),
      onPressed: widget.handleFullscreen,
    );
  }

  Widget _buildTopControls(bool compact) {
    return EmbeddedNativeControlArea(
      requireOffset: compact || !videoPageController.isFullscreen,
      child: SafeArea(
        top: false,
        bottom: false,
        left: !compact && widget.fillsWindow,
        right: !compact && widget.fillsWindow,
        child: PlayerPanelHoldMouseRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          cursor:
              (videoPageController.isFullscreen &&
                  !playerController.panel.showVideoController)
              ? SystemMouseCursors.none
              : SystemMouseCursors.basic,
          // Batch 346: compact top row holds up to eight
          // icon buttons; at the default 48dp that is
          // 384dp and overflows a 360dp portrait player.
          child: IconButtonTheme(
            data: IconButtonThemeData(
              style: compact
                  ? IconButton.styleFrom(
                      minimumSize: const Size(40, 48),
                      padding: EdgeInsets.zero,
                      // Without this the padded tap target
                      // still enforces 48dp wide.
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    )
                  : null,
            ),
            child: Row(
              children: [
                IconButton(
                  color: Colors.white,
                  icon: const Icon(AnikumoIcons.arrow_back_rounded),
                  tooltip: S.t('返回'),
                  onPressed: widget.onBackPressed,
                ),
                Expanded(
                  child: dtb.DragToMoveArea(
                    child: compact
                        ? const SizedBox(height: 40)
                        : Text(
                            ' ${videoPageController.title} [${videoPageController.roadList[videoPageController.selectedEpisode.road].identifier[videoPageController.selectedEpisode.episode - 1]}]',
                            maxLines: 1,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: Theme.of(
                                context,
                              ).textTheme.titleMedium!.fontSize,
                              overflow: TextOverflow.ellipsis,
                              shadows: const [
                                Shadow(
                                  color: Color(0x99000000),
                                  blurRadius: 6,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                _forwardButton(),
                if (isDesktop())
                  PlayerScreenshotControls(
                    controller: playerController.screenshots,
                    onCapture: widget.handleScreenShot,
                    onReview: widget.showScreenshotCandidates,
                  ),
                if ((isDesktop() &&
                        (compact || !videoPageController.isFullscreen)) ||
                    Platform.isAndroid)
                  // Batch 113: long-press opens the PiP settings (mode,
                  // zone hiding, mute) without leaving the player.
                  // Batch 116: the long-press lives on the button
                  // itself — a GestureDetector wrapped around it lost
                  // the gesture arena to the player's own recognizers,
                  // so the settings often never opened.
                  IconButton(
                    onLongPress: () => showPipSettingsSheet(context),
                    onPressed: () async {
                      if (isDesktop()) {
                        if (videoPageController.isPip) {
                          await PipUtils.exitDesktopPIPWindow();
                        } else {
                          await PipUtils.enterDesktopPIPWindow(
                            width: playerController.debug.playerWidth,
                            height: playerController.debug.playerHeight,
                          );
                        }
                        videoPageController.isPip = !videoPageController.isPip;
                        return;
                      }
                      if (GStorage.getSetting(SettingsKeys.pipInAppMode)) {
                        // In-app mini player: leaving the page parks
                        // playback in the floating window (the page's
                        // exit path performs the handover).
                        widget.onBackPressed();
                        return;
                      }
                      await widget.enterAndroidPictureInPicture();
                    },
                    // Batch 297 (#27): on desktop this is
                    // the mini window mode.
                    tooltip: isDesktop()
                        ? (videoPageController.isPip
                              ? S.t('退出迷你模式')
                              : S.t('迷你模式'))
                        : S.t('画中画'),
                    icon: const Icon(
                      AnikumoIcons.picture_in_picture,
                      color: Colors.white,
                    ),
                  ),
                if (compact) _buildDanmakuToggleButton(context),
                // Batch 277 (#1): play queue. Online anime
                // sessions only — queue entries resolve
                // through the anime source/history path.
                if (!videoPageController.isExternalPlayback &&
                    !videoPageController.isOfflineMode)
                  IconButton(
                    color: Colors.white,
                    icon: const Icon(AnikumoIcons.playlist_play_rounded),
                    tooltip: S.t('播放队列'),
                    onPressed: () => showPlayQueueSheet(
                      context,
                      currentBangumiId: videoPageController.bangumiItem.id,
                      currentAdapterName:
                          videoPageController.currentPlugin.name,
                      changeEpisode: widget.changeEpisode,
                    ),
                  ),
                // Batch 285 (#5): audio-only mode toggle.
                // Highlighted while the video track is off.
                Observer(
                  builder: (context) {
                    final audioMode = playerController.panel.audioMode;
                    return IconButton(
                      color: audioMode
                          ? Theme.of(context).colorScheme.primary
                          : Colors.white,
                      icon: const Icon(AnikumoIcons.headphones_rounded),
                      tooltip: S.t('音频模式'),
                      onPressed: () =>
                          playerController.setAudioMode(!audioMode),
                    );
                  },
                ),
                PlayerPanelHoldCollectButton(
                  acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
                  bangumiItem: videoPageController.bangumiItem,
                ),
                PlayerPanelHoldMenuAnchor(
                  acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
                  onVisibilityChanged: widget.onMenuVisibilityChanged,
                  builder: (context, toggle) {
                    return IconButton(
                      onPressed: toggle,
                      tooltip: S.t('更多选项'),
                      icon: const Icon(
                        AnikumoIcons.more_vert,
                        color: Colors.white,
                      ),
                    );
                  },
                  menuChildren: [
                    if (compact) ...[
                      SubmenuButton(
                        menuChildren: _aspectRatioItems,
                        child: Text(S.t('视频比例')),
                      ),
                      SubmenuButton(
                        menuChildren: _speedItems,
                        child: Text(S.t('倍速')),
                      ),
                      SubmenuButton(
                        menuChildren: _superResolutionItems,
                        child: Text(S.t('超分辨率')),
                      ),
                      _syncPlayMenuItem,
                    ],
                    AnikumoMenuItem(
                      onPressed: widget.showDanmakuSwitch,
                      label: S.t('弹幕切换'),
                    ),
                    if (widget.showSourceSwitch != null)
                      AnikumoMenuItem(
                        onPressed: widget.showSourceSwitch!,
                        label: S.t('切换片源'),
                      ),
                    _playerEnhanceMenuItem,
                    if (compact) _danmakuSettingsMenuItem,
                    AnikumoMenuItem(
                      onPressed: widget.showVideoInfo,
                      label: S.t('视频详情'),
                    ),
                    // Batch 321 (#4): AI episode summary.
                    AnikumoMenuItem(
                      onPressed: () => EpisodeSummarySheet.show(
                        context,
                        title: videoPageController.bangumiItem.nameCn.isEmpty
                            ? videoPageController.bangumiItem.name
                            : videoPageController.bangumiItem.nameCn,
                        episodeLabel: S.f('第{}集', [
                          videoPageController.selectedEpisode.episode,
                        ]),
                        summary: videoPageController.bangumiItem.summary,
                        danmakuEntries: [
                          for (final list
                              in playerController.danmaku.danDanmakus.values)
                            ...list,
                        ],
                        subtitleFilePath: playerController.subtitleFilePath,
                      ),
                      label: S.t('AI 总结本集'),
                    ),
                    // B359 (#44): AI watch companion.
                    AnikumoMenuItem(
                      onPressed: () {
                        final pos = playerController.playback.currentPosition;
                        final mm = pos.inMinutes.toString().padLeft(2, '0');
                        final ss = (pos.inSeconds % 60).toString().padLeft(
                          2,
                          '0',
                        );
                        WatchCompanionSheet.show(
                          context,
                          title: videoPageController.bangumiItem.nameCn.isEmpty
                              ? videoPageController.bangumiItem.name
                              : videoPageController.bangumiItem.nameCn,
                          episodeLabel: S.f('第{}集', [
                            videoPageController.selectedEpisode.episode,
                          ]),
                          summary: videoPageController.bangumiItem.summary,
                          danmakuEntries: [
                            for (final list
                                in playerController.danmaku.danDanmakus.values)
                              ...list,
                          ],
                          subtitleFilePath: playerController.subtitleFilePath,
                          positionLabel: '$mm:$ss',
                        );
                      },
                      label: S.t('AI 陪看助手'),
                    ),
                    // B360 (#45): subtitle word tap-reading.
                    AnikumoMenuItem(
                      onPressed: () => SubtitleVocabularySheet.show(
                        context,
                        playerController: playerController,
                        workTitle:
                            videoPageController.bangumiItem.nameCn.isEmpty
                            ? videoPageController.bangumiItem.name
                            : videoPageController.bangumiItem.nameCn,
                        episodeLabel: S.f('第{}集', [
                          videoPageController.selectedEpisode.episode,
                        ]),
                      ),
                      // B389 (#3): surface learning mode in
                      // the entry label when it is on.
                      label: S.t(
                        subtitleLearningModeEnabled
                            ? '字幕生词点读（学习模式）'
                            : '字幕生词点读',
                      ),
                    ),
                    // Batch 352 (#16): danmaku highlights.
                    AnikumoMenuItem(
                      onPressed: () => DanmakuHighlightsSheet.show(
                        context,
                        bySecond: playerController.danmaku.danDanmakus,
                        totalSeconds:
                            playerController.playback.duration.inSeconds,
                        onSeekToSecond: (second) => playerController.seek(
                          Duration(
                            milliseconds:
                                ((second +
                                            playerController
                                                .danmaku
                                                .timelineOffsetSeconds) *
                                        1000)
                                    .round(),
                          ),
                        ),
                      ),
                      label: S.t('弹幕高光时刻'),
                    ),
                    if (!playerController.isPrivateStream)
                      AnikumoMenuItem(
                        onPressed: () {
                          // Batch 309 (#1): renderers fetch the
                          // URL themselves — local files, private
                          // streams and Referer-gated sources
                          // cannot cast, and say why.
                          final blocker = castBlocker(
                            videoUrl: playerController.videoUrl,
                            isLocalPlayback: playerController.isLocalPlayback,
                            isPrivateStream: playerController.isPrivateStream,
                            referer: playerController.referer,
                          );
                          if (blocker != null) {
                            AnikumoDialog.showToast(
                              message: switch (blocker) {
                                CastBlocker.localFile => S.t(
                                  '本地文件无法投屏，电视读不到手机里的文件',
                                ),
                                CastBlocker.privateStream => S.t('该线路无法投屏'),
                                CastBlocker.needsReferer => S.t(
                                  '该线路需要来源验证，电视无法直接播放，不能投屏',
                                ),
                                CastBlocker.notHttp => S.t('该线路不是可投屏的网络地址'),
                              },
                            );
                            return;
                          }
                          final needRestart = playerController.playback.playing;
                          final position =
                              playerController.playback.currentPosition;
                          playerController.pause();
                          final road = videoPageController.selectedEpisode.road;
                          final episodeCount =
                              road >= 0 &&
                                  road < videoPageController.roadList.length
                              ? videoPageController.roadList[road].data.length
                              : 0;
                          showCastSheet(
                            context,
                            videoUrl: playerController.videoUrl,
                            title: playerController.mediaTitle,
                            startPosition: position,
                            // B366 (#70): cast remote episode
                            // picker + phone danmaku switch.
                            episodeCount: episodeCount,
                            currentEpisode:
                                videoPageController.selectedEpisode.episode,
                            onSelectEpisode: (episode) async {
                              await widget.changeEpisode(episode);
                              playerController.pause();
                              final blocker = castBlocker(
                                videoUrl: playerController.videoUrl,
                                isLocalPlayback:
                                    playerController.isLocalPlayback,
                                isPrivateStream:
                                    playerController.isPrivateStream,
                                referer: playerController.referer,
                              );
                              return blocker == null
                                  ? playerController.videoUrl
                                  : null;
                            },
                            danmakuOn: playerController.danmaku.danmakuOn,
                            onToggleDanmaku:
                                playerController.danmaku.setDanmakuEnabled,
                          ).whenComplete(() {
                            if (mounted && needRestart) {
                              playerController.play();
                            }
                          });
                        },
                        label: S.t('远程投屏'),
                      ),
                    if (!playerController.isPrivateStream)
                      AnikumoMenuItem(
                        onPressed: playerController.launchExternalPlayer,
                        label: S.t('外部播放'),
                      ),
                    // Batch 273 (#8, #51): subtitle tracks.
                    AnikumoMenuItem(
                      onPressed: () => showSubtitleSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('字幕'),
                    ),
                    // Batch 273 (#52): audio equalizer.
                    AnikumoMenuItem(
                      onPressed: () => showAudioEqSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('音频均衡器'),
                    ),
                    // B369 (#7): picture filter presets.
                    AnikumoMenuItem(
                      onPressed: () => showVideoFilterSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('画面滤镜'),
                    ),
                    // B369 (#10): clip export via stream-record.
                    AnikumoMenuItem(
                      onPressed: () => showClipExportSheet(
                        context,
                        playerController: playerController,
                        title: videoPageController.title,
                      ),
                      label: S.t('片段剪辑'),
                    ),
                    // Batch 299 (#22): clarity selection.
                    AnikumoMenuItem(
                      onPressed: () => showVideoQualitySheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('清晰度'),
                    ),
                    // Batch 273 (#12): timestamp bookmarks.
                    AnikumoMenuItem(
                      onPressed: () {
                        final selection = videoPageController.playbackEpisode;
                        final episodeRef = videoPageController.resolveEpisode(
                          selection,
                        );
                        final label =
                            episodeRef?.displayTitle ??
                            S.f('第 {} 集', [selection.episode]);
                        final workId = videoPageController.bangumiItem.id > 0
                            ? 'anime:${videoPageController.bangumiItem.id}'
                            : 'ext:${videoPageController.title}';
                        showVideoBookmarksSheet(
                          context,
                          playerController: playerController,
                          episodeKey: '$workId:$label',
                          episodeLabel: label,
                        );
                      },
                      label: S.t('时间点书签'),
                    ),
                    // Batch 273 (#10): GIF recording.
                    AnikumoMenuItem(
                      onPressed: widget.handleRecordGif,
                      label: S.t('录制 GIF'),
                    ),
                    // Batch 277 (#2): A-B segment loop. The
                    // submenu label mirrors the armed points
                    // so the state is visible before opening.
                    SubmenuButton(
                      menuChildren: [
                        AnikumoMenuItem(
                          onPressed: playerController.playback.setAbLoopA,
                          label: S.t('设为 A 点'),
                        ),
                        AnikumoMenuItem(
                          onPressed: playerController.playback.setAbLoopB,
                          label: S.t('设为 B 点'),
                        ),
                        AnikumoMenuItem(
                          onPressed: playerController.playback.clearAbLoop,
                          label: S.t('清除 AB 点'),
                        ),
                        // B368 (#1): repeat count (0 = endless).
                        for (final count in [0, 3, 5, 10])
                          AnikumoMenuItem(
                            onPressed: () => playerController.playback
                                .setAbLoopRepeatTarget(count),
                            label: count == 0
                                ? S.t('循环次数：无限')
                                : S.f('循环次数：{} 次', [count]),
                          ),
                      ],
                      child: Observer(
                        builder: (_) {
                          final a = playerController.playback.abLoopA;
                          final b = playerController.playback.abLoopB;
                          return Text(
                            a == null
                                ? S.t('AB 循环')
                                : b == null
                                ? S.f('AB 循环 · A {}', [durationToString(a)])
                                : S.f('AB 循环 · {} - {}', [
                                    durationToString(a),
                                    durationToString(b),
                                  ]),
                          );
                        },
                      ),
                    ),
                    // Batch 309 (#3): AB sentence loop （精听）.
                    AnikumoMenuItem(
                      onPressed: () => showSentenceLoopSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('AB 精听'),
                    ),
                    // B368 (#2): subtitle dictation.
                    AnikumoMenuItem(
                      onPressed: () => showDictationSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('字幕听写'),
                    ),
                    // B380 (#1): frame stepping + compare.
                    AnikumoMenuItem(
                      onPressed: () => showFrameStepSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('逐帧步进'),
                    ),
                    // B380 (#2): activity-strip segment loop.
                    AnikumoMenuItem(
                      onPressed: () => showWaveformLoopSheet(
                        context,
                        playerController: playerController,
                      ),
                      label: S.t('波形选段循环'),
                    ),
                    // B380 (#3): danmaku heatmap strip toggle.
                    AnikumoMenuItem(
                      onPressed: () async {
                        bool enabled;
                        try {
                          enabled = GStorage.getSetting(
                            SettingsKeys.danmakuHeatmapEnabled,
                          );
                        } catch (_) {
                          enabled = true;
                        }
                        await GStorage.putSetting(
                          SettingsKeys.danmakuHeatmapEnabled,
                          !enabled,
                        );
                        if (mounted) setState(() {});
                      },
                      label: S.t('弹幕热力进度条'),
                      selected: () {
                        try {
                          return GStorage.getSetting(
                            SettingsKeys.danmakuHeatmapEnabled,
                          );
                        } catch (_) {
                          return true;
                        }
                      }(),
                    ),
                    // Batch 277 (#4): accidental-touch lock.
                    // The unlock path is the hold chip on the
                    // touch-lock overlay, not this menu.
                    AnikumoMenuItem(
                      onPressed: () {
                        playerController.panel.touchLocked = true;
                      },
                      label: S.t('锁定触控'),
                    ),
                    // Batch 289 (#7): hand the current
                    // stopping point to another device on
                    // the LAN. Online anime sessions only —
                    // offline records send from the history
                    // list, where the record is authoritative.
                    if (!videoPageController.isExternalPlayback &&
                        !videoPageController.isOfflineMode &&
                        videoPageController.bangumiItem.id > 0)
                      AnikumoMenuItem(
                        onPressed: () {
                          final selection = videoPageController.playbackEpisode;
                          final episodeRef = videoPageController.resolveEpisode(
                            selection,
                          );
                          showLanHandoffSendDialog(
                            context,
                            LanHandoffPayload(
                              bangumiId: videoPageController.bangumiItem.id,
                              name: videoPageController.bangumiItem.name,
                              nameCn: videoPageController.bangumiItem.nameCn,
                              image:
                                  videoPageController
                                      .bangumiItem
                                      .images['large'] ??
                                  '',
                              adapterName:
                                  videoPageController.currentPlugin.name,
                              lastSrc: videoPageController.src,
                              entryKind: HistoryEntryKind.online,
                              episodePageUrl:
                                  videoPageController
                                      .currentHistoryIdentity
                                      ?.episodePageUrl ??
                                  '',
                              episode: selection.episode,
                              episodeName: episodeRef?.displayTitle ?? '',
                              positionSeconds: playerController
                                  .playback
                                  .playerPosition
                                  .inSeconds,
                            ),
                          );
                        },
                        label: S.t('发送到设备'),
                      ),
                    // Batch 285 (#13): eye-care warm filter
                    // quick switch; the choice persists as
                    // the default level in settings.
                    SubmenuButton(
                      menuChildren: [
                        for (final level in [0, 1, 2, 3])
                          AnikumoMenuItem(
                            onPressed: () =>
                                playerController.setEyeCareLevel(level),
                            label: switch (level) {
                              1 => S.t('弱'),
                              2 => S.t('中'),
                              3 => S.t('强'),
                              _ => S.t('关闭'),
                            },
                            selected:
                                playerController.panel.eyeCareLevel == level,
                          ),
                      ],
                      child: Observer(
                        builder: (_) => Text(
                          playerController.panel.eyeCareLevel == 0
                              ? S.t('护眼滤镜')
                              : S.f('护眼滤镜 · {}', [
                                  switch (playerController.panel.eyeCareLevel) {
                                    1 => S.t('弱'),
                                    2 => S.t('中'),
                                    _ => S.t('强'),
                                  },
                                ]),
                        ),
                      ),
                    ),
                    // Batch 314 (#27): VR split-screen mode.
                    // IPD / picture scale / barrel are
                    // persisted presets; the mode itself is
                    // per-session and starts off.
                    SubmenuButton(
                      menuChildren: [
                        AnikumoMenuItem(
                          onPressed: () => playerController.vrEnabled.value =
                              !playerController.vrEnabled.value,
                          label: playerController.vrEnabled.value
                              ? S.t('退出 VR 模式')
                              : S.t('进入 VR 模式'),
                          selected: playerController.vrEnabled.value,
                        ),
                        for (final ipd in [-0.5, 0.0, 0.5])
                          AnikumoMenuItem(
                            onPressed: () => GStorage.putSetting(
                              SettingsKeys.vrIpdOffset,
                              ipd,
                            ),
                            label: S.f('瞳距 {}', [
                              ipd == 0
                                  ? S.t('标准')
                                  : ipd < 0
                                  ? S.t('窄')
                                  : S.t('宽'),
                            ]),
                            selected:
                                GStorage.getSetting(SettingsKeys.vrIpdOffset) ==
                                ipd,
                          ),
                        for (final scale in [0.7, 0.85, 1.0])
                          AnikumoMenuItem(
                            onPressed: () => GStorage.putSetting(
                              SettingsKeys.vrScreenScale,
                              scale,
                            ),
                            label: S.f('画面大小 {}%', [(scale * 100).round()]),
                            selected:
                                GStorage.getSetting(
                                  SettingsKeys.vrScreenScale,
                                ) ==
                                scale,
                          ),
                        AnikumoMenuItem(
                          onPressed: () => GStorage.putSetting(
                            SettingsKeys.vrBarrelDistortion,
                            !GStorage.getSetting(
                              SettingsKeys.vrBarrelDistortion,
                            ),
                          ),
                          label: S.t('桶形畸变校正'),
                          selected: GStorage.getSetting(
                            SettingsKeys.vrBarrelDistortion,
                          ),
                        ),
                      ],
                      child: ValueListenableBuilder<bool>(
                        valueListenable: playerController.vrEnabled,
                        builder: (_, vr, _) =>
                            Text(vr ? S.t('VR 模式 · 开') : S.t('VR 模式')),
                      ),
                    ),
                    // Batch 314 (#31): gyro parallax.
                    SubmenuButton(
                      menuChildren: [
                        AnikumoMenuItem(
                          onPressed: () {
                            final next =
                                !playerController.gyroParallaxEnabled.value;
                            playerController.gyroParallaxEnabled.value = next;
                            GStorage.putSetting(
                              SettingsKeys.gyroParallaxEnabled,
                              next,
                            );
                          },
                          label: playerController.gyroParallaxEnabled.value
                              ? S.t('关闭陀螺仪视角')
                              : S.t('开启陀螺仪视角'),
                          selected: playerController.gyroParallaxEnabled.value,
                        ),
                        for (final sensitivity in [0.5, 1.0, 2.0])
                          AnikumoMenuItem(
                            onPressed: () => GStorage.putSetting(
                              SettingsKeys.gyroSensitivity,
                              sensitivity,
                            ),
                            label: S.f('灵敏度 {}', [
                              sensitivity == 1
                                  ? S.t('标准')
                                  : sensitivity < 1
                                  ? S.t('低')
                                  : S.t('高'),
                            ]),
                            selected:
                                GStorage.getSetting(
                                  SettingsKeys.gyroSensitivity,
                                ) ==
                                sensitivity,
                          ),
                        AnikumoMenuItem(
                          onPressed: () =>
                              playerController.gyroRecenterTick.value++,
                          label: S.t('视角回正'),
                        ),
                      ],
                      child: ValueListenableBuilder<bool>(
                        valueListenable: playerController.gyroParallaxEnabled,
                        builder: (_, gyro, _) =>
                            Text(gyro ? S.t('陀螺仪视角 · 开') : S.t('陀螺仪视角')),
                      ),
                    ),
                    // Batch 314 (#29): lock-screen subtitle.
                    AnikumoMenuItem(
                      onPressed: () => GStorage.putSetting(
                        SettingsKeys.lockScreenSubtitleEnabled,
                        !GStorage.getSetting(
                          SettingsKeys.lockScreenSubtitleEnabled,
                        ),
                      ),
                      label: S.t('锁屏显示字幕行'),
                      selected: GStorage.getSetting(
                        SettingsKeys.lockScreenSubtitleEnabled,
                      ),
                    ),
                    SubmenuButton(
                      menuChildren: [
                        AnikumoMenuItem(
                          onPressed: _cancelSleepTimer,
                          label: S.t('不开启'),
                          selected: !TimedShutdownService().isActive,
                        ),
                        for (final int minutes in [15, 30, 60])
                          AnikumoMenuItem(
                            onPressed: () {
                              _startSleepTimer(minutes);
                              AnikumoDialog.showToast(
                                message: S.f('已设置 {} 后定时关闭', [
                                  TimedShutdownService().formatMinutesToDisplay(
                                    minutes,
                                  ),
                                ]),
                              );
                            },
                            label: S.f('{} 分钟', [minutes]),
                            selected:
                                TimedShutdownService().setMinutes == minutes,
                          ),
                        AnikumoMenuItem(
                          onPressed: () {
                            TimedShutdownService.showCustomTimerDialog(
                              onExpired: () {
                                widget.pauseForTimedShutdown();
                                final original = _sleepOriginalVolume;
                                _sleepOriginalVolume = null;
                                if (original != null) {
                                  playerController.playback.setVolume(
                                    original,
                                  );
                                }
                              },
                              onTick: (remaining) {
                                _sleepOriginalVolume ??=
                                    playerController.playback.volume >= 0
                                    ? playerController.playback.volume
                                    : 100;
                                bool enabled;
                                int fadeSeconds;
                                try {
                                  enabled = GStorage.getSetting(
                                    SettingsKeys.sleepFadeEnabled,
                                  );
                                  fadeSeconds = GStorage.getSetting(
                                    SettingsKeys.sleepFadeSeconds,
                                  );
                                } catch (_) {
                                  enabled = true;
                                  fadeSeconds = 30;
                                }
                                if (!enabled) return;
                                playerController.playback.setVolume(
                                  sleepFadeVolume(
                                    original: _sleepOriginalVolume!,
                                    remainingSeconds: remaining,
                                    fadeSeconds: fadeSeconds.clamp(5, 300),
                                  ),
                                );
                              },
                            );
                          },
                          label: S.t('自定义'),
                        ),
                      ],
                      child: ValueListenableBuilder<int>(
                        valueListenable:
                            TimedShutdownService().remainingSecondsNotifier,
                        builder: (context, remainingSeconds, _) => Text(
                          remainingSeconds > 0
                              ? S.f('定时关闭 ({})', [
                                  TimedShutdownService().formatRemainingTime(),
                                ])
                              : S.t('定时关闭'),
                        ),
                      ),
                    ),
                    SubmenuButton(
                      menuChildren: [
                        AnikumoMenuItem(
                          onPressed: () => GStorage.putSetting<String>(
                            SettingsKeys.playbackMode,
                            'next',
                          ),
                          label: S.t('顺序连播'),
                          selected:
                              GStorage.getSetting<String>(
                                SettingsKeys.playbackMode,
                              ) ==
                              'next',
                        ),
                        AnikumoMenuItem(
                          onPressed: () => GStorage.putSetting<String>(
                            SettingsKeys.playbackMode,
                            'loop',
                          ),
                          label: S.t('单集循环'),
                          selected:
                              GStorage.getSetting<String>(
                                SettingsKeys.playbackMode,
                              ) ==
                              'loop',
                        ),
                        AnikumoMenuItem(
                          onPressed: () => GStorage.putSetting<String>(
                            SettingsKeys.playbackMode,
                            'stop',
                          ),
                          label: S.t('播完暂停'),
                          selected:
                              GStorage.getSetting<String>(
                                SettingsKeys.playbackMode,
                              ) ==
                              'stop',
                        ),
                      ],
                      child: Text(S.t('播放模式')),
                    ),
                    AnikumoMenuItem(
                      onPressed: _showSkipSettingsSheet,
                      label: S.t('跳过片头片尾'),
                    ),
                    if (!compact) _syncPlayMenuItem,
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Per-bangumi OP/ED skip editor. Values are the effective ones
  /// (override or global default); saving writes an override through
  /// [SkipSettings].
  void _showSkipSettingsSheet() {
    final bangumiId = videoPageController.bangumiItem.id;
    var lengths = SkipSettings.effectiveFor(bangumiId);
    // B376 (M4): remember the opening (effective)
    // values so save writes only the end(s) the user
    // actually changed; the other end keeps following
    // the global default instead of freezing it.
    final initialLengths = lengths;
    showModalBottomSheet<void>(
      context: context,
      // B378: immersive dark sheet (colours/theme only;
      // scroll structure unchanged).
      backgroundColor: ImmersivePalette.soft,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Theme(
          data: immersiveHomeTheme(Theme.of(sheetContext)),
          child: StatefulBuilder(
            builder: (context, setSheetState) {
              Widget stepper(
                String label,
                int value,
                ValueChanged<int> onChanged,
              ) {
                return ListTile(
                  title: Text(S.t(label)),
                  subtitle: Text(value <= 0 ? S.t('关闭') : S.f('{} 秒', [value])),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: S.t('减少'),
                        icon: const Icon(AnikumoIcons.remove_circle_outline),
                        onPressed: value <= 0
                            ? null
                            : () => onChanged(value - 5 < 0 ? 0 : value - 5),
                      ),
                      IconButton(
                        tooltip: S.t('增加'),
                        icon: const Icon(AnikumoIcons.add_circle_outline),
                        onPressed: () =>
                            onChanged(value + 5 > 180 ? 180 : value + 5),
                      ),
                    ],
                  ),
                );
              }

              return SafeArea(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.85,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          title: Text(S.t('跳过片头片尾（本番）')),
                          subtitle: Text(S.t('只对这部番生效，播放时自动跳过')),
                        ),
                        stepper(
                          '片头',
                          lengths.opSeconds,
                          (value) => setSheetState(
                            () => lengths = (
                              opSeconds: value,
                              edSeconds: lengths.edSeconds,
                            ),
                          ),
                        ),
                        stepper(
                          '片尾',
                          lengths.edSeconds,
                          (value) => setSheetState(
                            () => lengths = (
                              opSeconds: lengths.opSeconds,
                              edSeconds: value,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      Navigator.of(sheetContext).pop(),
                                  child: Text(S.t('取消')),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  onPressed: () async {
                                    final item =
                                        videoPageController.bangumiItem;
                                    await SkipLibrary.upsertManualEnds(
                                      bangumiId: bangumiId,
                                      title: item.nameCn.isNotEmpty
                                          ? item.nameCn
                                          : item.name,
                                      opSeconds:
                                          lengths.opSeconds !=
                                              initialLengths.opSeconds
                                          ? lengths.opSeconds
                                          : null,
                                      edSeconds:
                                          lengths.edSeconds !=
                                              initialLengths.edSeconds
                                          ? lengths.edSeconds
                                          : null,
                                    );
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop();
                                    }
                                    AnikumoDialog.showToast(
                                      message: S.t('已保存本番跳过设置'),
                                    );
                                  },
                                  child: Text(S.t('保存')),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget get _rightControls {
    return SafeArea(
      top: false,
      bottom: false,
      left: widget.fillsWindow,
      right: widget.fillsWindow,
      child: PlayerPanelHoldMouseRegion(
        acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
        cursor: SystemMouseCursors.basic,
        child: Column(
          children: [
            const Spacer(),
            if (!playerController.panel.lockPanel)
              IconButton(
                // Batch 346: no scrim runs down the right
                // edge, so these white icons need their
                // own dark backdrop over bright frames.
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0x59000000),
                ),
                icon: const Icon(
                  AnikumoIcons.photo_camera_outlined,
                  color: Colors.white,
                ),
                tooltip: S.t('截图'),
                onPressed: widget.handleScreenShot,
              ),
            IconButton(
              style: IconButton.styleFrom(
                backgroundColor: const Color(0x59000000),
              ),
              icon: Icon(
                playerController.panel.lockPanel
                    ? AnikumoIcons.lock_outline
                    : AnikumoIcons.lock_open,
                color: Colors.white,
              ),
              tooltip: playerController.panel.lockPanel
                  ? S.t('解锁面板')
                  : S.t('锁定面板'),
              onPressed: () {
                playerController.panel.lockPanel =
                    !playerController.panel.lockPanel;
              },
            ),
            const Spacer(),
          ],
        ),
      ),
    );
  }
}

/// Batch 313 (#26): web-remote sink over the live panel.
class _PanelRemoteControls implements WebRemoteControls {
  _PanelRemoteControls(this._state);

  final _PlayerItemPanelState _state;

  @override
  Future<void> run(WebRemoteCommand command) async {
    final player = _state.playerController;
    switch (command.action) {
      case WebRemoteAction.play:
        await player.play();
      case WebRemoteAction.pause:
        await player.pause();
      case WebRemoteAction.toggle:
        await player.playOrPause();
      case WebRemoteAction.seekForward:
        await player.seekBy(Duration(seconds: command.seconds));
      case WebRemoteAction.seekBack:
        await player.seekBy(Duration(seconds: -command.seconds));
      case WebRemoteAction.volumeUp:
        await player.setVolume((player.playback.volume + 10).clamp(0.0, 100.0));
      case WebRemoteAction.volumeDown:
        await player.setVolume((player.playback.volume - 10).clamp(0.0, 100.0));
      case WebRemoteAction.nextEpisode:
        _state.widget.onNextEpisode();
      case WebRemoteAction.previousEpisode:
        final current = _state.videoPageController.selectedEpisode.episode;
        if (current > 1) await _state.widget.changeEpisode(current - 1);
      case WebRemoteAction.toggleDanmaku:
        _state.widget.handleDanmaku();
      case WebRemoteAction.status:
        break;
    }
  }

  @override
  Map<String, Object?> status() {
    final player = _state.playerController;
    final item = _state.videoPageController.bangumiItem;
    return {
      'title': item.nameCn.isEmpty ? item.name : item.nameCn,
      'playing': player.playback.playing,
      'position': player.playback.currentPosition.inSeconds,
      'duration': player.playback.duration.inSeconds,
      'episode': _state.videoPageController.selectedEpisode.episode,
    };
  }
}

/// B335 (#34): applies watch-room sync commands to the
/// live player. Episode changes reload playback, so a
/// seek bundled with an episode switch is best-effort.
class _PanelWatchRoomControls implements WatchRoomControls {
  _PanelWatchRoomControls(this._state);

  final _PlayerItemPanelState _state;

  @override
  Future<void> apply(WatchRoomEvent event) async {
    final player = _state.playerController;
    switch (event.kind) {
      case WatchRoomEventKind.play:
        await player.play();
      case WatchRoomEventKind.pause:
        await player.pause();
      case WatchRoomEventKind.seek:
        final episode = event.episode;
        if (episode != null &&
            episode != _state.videoPageController.selectedEpisode.episode) {
          await _state.widget.changeEpisode(episode);
        }
        if (event.positionSeconds != null) {
          await player.seek(Duration(seconds: event.positionSeconds!));
        } else if (event.deltaSeconds != null) {
          await player.seekBy(Duration(seconds: event.deltaSeconds!));
        }
      case WatchRoomEventKind.episode:
        final episode = event.episode;
        if (episode != null) await _state.widget.changeEpisode(episode);
      case WatchRoomEventKind.chat:
      case WatchRoomEventKind.join:
      case WatchRoomEventKind.leave:
      // B366 (#69): voice/emoji are chat-only.
      case WatchRoomEventKind.voice:
      case WatchRoomEventKind.emoji:
        break;
    }
  }

  @override
  Map<String, Object?> status() {
    final player = _state.playerController;
    final item = _state.videoPageController.bangumiItem;
    return {
      'title': item.nameCn.isEmpty ? item.name : item.nameCn,
      'playing': player.playback.playing,
      'position': player.playback.currentPosition.inSeconds,
      'duration': player.playback.duration.inSeconds,
      'episode': _state.videoPageController.selectedEpisode.episode,
    };
  }
}
