import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/services/notifications/playback_dnd.dart';
import 'package:anikumo/services/player/external_playback_launcher.dart';
import 'package:anikumo/pages/player/controller/player_danmaku_controller.dart';
import 'package:anikumo/pages/player/controller/player_debug_controller.dart';
import 'package:anikumo/pages/player/controller/player_models.dart';
import 'package:anikumo/pages/player/controller/player_seek_controller.dart';
import 'package:anikumo/pages/player/controller/player_aspect_ratio.dart';
import 'package:anikumo/pages/player/controller/player_panel_controller.dart';
import 'package:anikumo/pages/player/controller/player_playback_controller.dart';
import 'package:anikumo/pages/player/controller/player_super_resolution.dart';
import 'package:anikumo/pages/player/controller/player_syncplay_controller.dart';
import 'package:anikumo/pages/player/controller/player_screenshot_controller.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/app_extras.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/shaders/shader_asset_service.dart';
import 'package:anikumo/pages/download/download_controller.dart';
import 'package:anikumo/services/platform/home_widget_publisher.dart';
import 'package:anikumo/services/player/audio_controller.dart';
import 'package:anikumo/services/player/eye_care.dart';
import 'package:anikumo/services/player/subtitle_overlay.dart';
import 'package:anikumo/services/subtitle/subtitle_offset_store.dart';
import 'package:anikumo/utils/async_session.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

export 'package:anikumo/pages/player/controller/player_models.dart';

class PlayerController implements Disposable {
  PlayerController(
    this.shaderAssetService,
    DownloadController downloadController,
    this.audioController,
  ) {
    danmaku = PlayerDanmakuController(
      isLocalPlayback: () => isLocalPlayback,
      downloadController: downloadController,
    );
  }

  final ShaderAssetService shaderAssetService;
  final AudioController audioController;
  final AsyncSessionOwner _initializations = AsyncSessionOwner();
  Future<void>? _shutdownFuture;
  final PlayerPanelController panel = PlayerPanelController();
  final PlayerScreenshotController screenshots = PlayerScreenshotController();
  final PlayerDebugController debug = PlayerDebugController();

  late final PlayerDanmakuController danmaku;
  late final PlayerPlaybackController playback = PlayerPlaybackController(
    shaderAssetService: shaderAssetService,
    debug: debug,
    videoUrl: () => videoUrl,
    isLocalPlayback: () => isLocalPlayback,
  );
  late final PlayerSyncPlayController syncplay = PlayerSyncPlayController(
    bangumiId: () => bangumiId,
    currentEpisode: () => currentEpisode,
    currentRoad: () => currentRoad,
    playing: () => playback.playing,
    currentPosition: () => playback.currentPosition,
    playerPosition: () => playback.playerPosition,
    duration: () => playback.duration,
    pause: pause,
    play: play,
    seek: seek,
  );
  late final PlayerSeekController seeking = PlayerSeekController(
    playback: playback,
    danmaku: danmaku,
    pause: pause,
    play: play,
    onSeekCompleted: _onSeekCompleted,
  );
  late final ExternalPlaybackLauncher externalPlayback =
      ExternalPlaybackLauncher(
        videoUrl: () => videoUrl,
        referer: () => referer,
      );

  late int bangumiId;
  late int currentEpisode;
  late int currentDanmakuEpisodeNumber;
  late int currentRoad;
  late String referer;
  String? coverUrl;
  String videoUrl = '';
  String _bangumiName = '';
  String _episodeTitle = '';

  /// The work's display name as handed to [init] ('' for
  /// sessions that never named one). The online subtitle
  /// search seeds its query from this.
  String get bangumiName => _bangumiName;

  /// Batch 278: live machine-translation overlay switch,
  /// flipped from the subtitle sheet and watched by the
  /// overlay widget in the player page. Plain notifier —
  /// it changes at human pace and needs no MobX graph.
  final ValueNotifier<bool> liveTranslateEnabled = ValueNotifier(false);

  /// Batch 298 (#8): floating subtitle window switch,
  /// flipped from the subtitle sheet and watched by the
  /// bridge widget in the player page. Seeded from the
  /// persisted preference so it survives across sessions.
  final ValueNotifier<bool> subtitleOverlayEnabled = ValueNotifier(
    SubtitleOverlay.enabledInSettings,
  );

  /// Batch 314 (#27): VR split-screen mode for this
  /// session. Always starts off — entering VR is a
  /// deliberate per-session choice, never restored.
  final ValueNotifier<bool> vrEnabled = ValueNotifier(false);

  /// Batch 314 (#31): gyro parallax, seeded from the
  /// persisted preference; the panel toggle writes back.
  final ValueNotifier<bool> gyroParallaxEnabled = ValueNotifier(
    readSettingOrDefault(SettingsKeys.gyroParallaxEnabled),
  );

  /// Batch 314 (#31): bump to recenter the gyro pose
  /// (panel 回正 button → surface integrator).
  final ValueNotifier<int> gyroRecenterTick = ValueNotifier(0);
  bool isLocalPlayback = false;
  bool isPrivateStream = false;

  /// Batch 309 (#3): last external/online subtitle file
  /// mounted this session, so the sentence-loop sheet
  /// can parse its cues without asking again.
  String? subtitleFilePath;
  Timer? hideVolumeUITimer;
  Timer? _volumeGestureSyncTimer;
  double? _pendingGestureVolume;

  bool muted = false;
  double _preMuteVolume = 100;

  Future<void> toggleMute() async {
    if (!muted && playback.volume > 0) {
      _preMuteVolume = playback.volume;
      muted = true;
      _persistMuteState();
      await setVolume(0);
    } else {
      muted = false;
      _persistMuteState();
      await setVolume(_preMuteVolume > 0 ? _preMuteVolume : 100);
    }
  }

  void _persistMuteState() {
    if (!isDesktop()) {
      return;
    }
    unawaited(GStorage.putSetting<bool>(SettingsKeys.playerMuted, muted));
  }

  /// 在音量被主动调高（手势 / 按键 / 滚轮）时退出静音状态。
  void _clearMuteIfNeeded(double value) {
    if (muted && value > 0) {
      muted = false;
      _persistMuteState();
    }
  }

  void setVolumeDuringGesture(double value) {
    _pendingGestureVolume = value.clamp(0.0, 100.0);
    playback.updateVolume(_pendingGestureVolume!);
    _volumeGestureSyncTimer?.cancel();
    _volumeGestureSyncTimer = Timer(const Duration(milliseconds: 80), () {
      final vol = _pendingGestureVolume;
      if (vol == null) {
        return;
      }
      unawaited(playback.syncVolumeToDevice(vol));
    });
  }

  Future<void> finishVolumeGesture() async {
    _volumeGestureSyncTimer?.cancel();
    _volumeGestureSyncTimer = null;
    final vol = _pendingGestureVolume;
    _pendingGestureVolume = null;
    if (vol != null) {
      playback.volume = vol;
    }
    playback.invalidatePreciseVolume();
    await playback.syncVolumeToDevice(vol);
    final resolved = vol ?? playback.volume;
    _clearMuteIfNeeded(resolved);
    _persistDesktopVolume(resolved);
  }

  void _persistDesktopVolume(double value) {
    if (!isDesktop()) {
      return;
    }
    if (muted) {
      return;
    }
    final clamped = value.clamp(0.0, 100.0);
    final stored = GStorage.getSetting(SettingsKeys.defaultVolume);
    if (stored.round() == clamped.round()) {
      return;
    }
    unawaited(GStorage.putSetting<double>(SettingsKeys.defaultVolume, clamped));
  }

  /// Describes [videoUrl], not the episode the page may still be resolving.
  String get mediaTitle {
    final episode = _episodeTitle.isNotEmpty
        ? _episodeTitle
        : S.f('第 {} 集', [currentEpisode]);
    return _bangumiName.isEmpty ? episode : '$_bangumiName · $episode';
  }

  Future<bool> init(PlaybackInitParams params) async {
    if (_initializations.isClosed) {
      return false;
    }
    final initialization = _initializations.begin();

    videoUrl = params.videoUrl;
    _bangumiName = params.bangumiName ?? '';
    _episodeTitle = params.episodeTitle.trim();
    isLocalPlayback = params.isLocalPlayback;
    isPrivateStream = params.privateStream;
    bangumiId = params.bangumiId;
    currentEpisode = params.episode;
    currentDanmakuEpisodeNumber = params.danmakuEpisodeNumber;
    currentRoad = params.currentRoad;
    referer = params.referer;

    if (!params.privateStream) {
      AnikumoLogger().i(
        'PlayerController: ${params.isLocalPlayback ? "local" : "online"} playback, url: ${params.videoUrl}',
      );
    }

    playback.resetForInit();
    debug.playerLogLevel = GStorage.getSetting(SettingsKeys.playerLogLevel);
    // Batch 15 (G6): a per-anime speed override wins over the
    // global default.
    playback.playerSpeed = PerAnimePlayStore.initialSpeedFor(params.bangumiId);
    panel.aspectRatioMode = PlayerAspectRatio.fromStorageValue(
      GStorage.getSetting(SettingsKeys.defaultAspectRatioType),
    );

    playback.buttonSkipTime = GStorage.getSetting(SettingsKeys.buttonSkipTime);
    playback.arrowKeySkipTime = GStorage.getSetting(
      SettingsKeys.arrowKeySkipTime,
    );
    // Batch 285 (#13): the eye-care level is a persisted
    // preference; the panel mirrors it for the surface.
    panel.eyeCareLevel = GStorage.getSetting(SettingsKeys.eyeCareLevel);
    try {
      await _releasePlaybackResources();
    } catch (_) {}
    if (initialization.isStale) {
      return false;
    }

    final Player? player;
    try {
      player = await playback.createVideoController(
        params.httpHeaders,
        params.adBlockerEnabled,
        canInstall: () => initialization.isActive,
        offset: params.offset,
        videoSourceFormat: params.videoSourceFormat,
        privateStream: params.privateStream,
      );
    } catch (e) {
      if (initialization.isStale) {
        return false;
      }
      playback.loading = false;
      AnikumoLogger().e(
        'PlayerController: failed to initialize video',
        error: params.privateStream ? null : e,
      );
      return false;
    }
    if (player == null || !_ownsInitialization(initialization, player)) {
      return false;
    }

    if (isDesktop()) {
      final freshStart = playback.volume == -1;
      if (freshStart) {
        muted = GStorage.getSetting(SettingsKeys.playerMuted);
        final remembered = GStorage.getSetting(SettingsKeys.defaultVolume);
        _preMuteVolume = remembered > 0 ? remembered : 100;
        playback.volume = muted ? 0 : remembered;
      }
      await setVolume(playback.volume);
      if (!_ownsInitialization(initialization, player)) {
        return false;
      }
    } else {
      await FlutterVolumeController.getVolume().then((value) {
        playback.volume = (value ?? 0.0) * 100;
      });
      if (!_ownsInitialization(initialization, player)) {
        return false;
      }

      await FlutterVolumeController.updateShowSystemUI(false);
      if (!_ownsInitialization(initialization, player)) {
        await FlutterVolumeController.updateShowSystemUI(true);
        return false;
      }

      FlutterVolumeController.addListener(
        (volume) {
          if (player == null || !_ownsInitialization(initialization, player)) {
            return;
          }
          if (panel.volumeSeeking) {
            return;
          }
          playback.applyExternalVolume(volume * 100);
          if (!Platform.isAndroid && !panel.volumeSeeking) {
            panel.showVolume = true;
            hideVolumeUITimer?.cancel();
            hideVolumeUITimer = Timer(const Duration(seconds: 1), () {
              panel.showVolume = false;
              hideVolumeUITimer = null;
            });
          }
        },
        category: AudioSessionCategory.playback,
        emitOnStart: false,
      );
      if (!_ownsInitialization(initialization, player)) {
        return false;
      }
    }
    await setPlaybackSpeed(playback.playerSpeed, remember: false);
    if (!_ownsInitialization(initialization, player)) {
      return false;
    }
    // Batch 285 (#5): every init builds a fresh player,
    // so a live audio-mode session must re-disable the
    // video track on the new instance (episode/road
    // switches keep the mode).
    if (panel.audioMode) {
      try {
        await player.setVideoTrack(VideoTrack.no());
      } catch (_) {}
      if (!_ownsInitialization(initialization, player)) {
        return false;
      }
    }
    // B349 (#2): apply this work's remembered subtitle offset
    // at playback start (init runs per episode/road switch),
    // instead of waiting for the subtitle sheet to open.
    final subPlatform = player.platform;
    if (subPlatform is NativePlayer) {
      try {
        await subPlatform.setProperty(
          'sub-delay',
          SubtitleOffsetStore.initApplyValue(
            SubtitleOffsetStore.all(),
            SubtitleOffsetStore.workKeyForBangumi(params.bangumiId),
          ).toStringAsFixed(2),
        );
      } catch (e) {
        AnikumoLogger().w('Subtitle: init sub-delay unsupported', error: e);
      }
      if (!_ownsInitialization(initialization, player)) {
        return false;
      }
    }
    AnikumoLogger().i('PlayerController: video initialized');
    playback.loading = false;

    coverUrl = params.coverUrl;

    if (syncplay.syncplayController?.isConnected ?? false) {
      if (syncplay.syncplayController!.currentFileName !=
          "$bangumiId[$currentEpisode]") {
        setSyncPlayPlayingBangumi(
          forceSyncPlaying: true,
          forceSyncPosition: 0.0,
        );
      }
    }
    return true;
  }

  bool _ownsInitialization(AsyncSession initialization, Player player) {
    return initialization.isActive && playback.isCurrentPlayer(player);
  }

  Future<void> setShader(SuperResolutionMode mode, {Player? player}) async {
    await playback.setShader(mode, player: player);
  }

  /// Batch 285 (#5): audio-only mode — disables the
  /// video track so only audio decodes, and the surface
  /// swaps the picture for the cover/title/progress
  /// layout. Independent of the background-playback
  /// setting; the mode lives on the panel so it
  /// survives episode switches within this page.
  Future<void> setAudioMode(bool enabled) async {
    panel.audioMode = enabled;
    final player = playback.mediaPlayer;
    if (player == null) {
      return;
    }
    try {
      await player.setVideoTrack(enabled ? VideoTrack.no() : VideoTrack.auto());
    } catch (e) {
      AnikumoLogger().w('PlayerController: setVideoTrack failed', error: e);
    }
  }

  /// Batch 285 (#13): sets the eye-care filter level
  /// and persists it as the default for future plays.
  void setEyeCareLevel(int level) {
    final clamped = level.clamp(0, EyeCare.maxLevel);
    panel.eyeCareLevel = clamped;
    unawaited(GStorage.putSetting(SettingsKeys.eyeCareLevel, clamped));
  }

  Future<void> setPlaybackSpeed(
    double playerSpeed, {
    bool remember = true,
  }) async {
    if (!PerAnimePlayStore.validSpeed(playerSpeed)) return;
    // Persistence must never prevent playback, even with unavailable storage.
    if (remember) {
      try {
        await PerAnimePlayStore.saveSpeed(bangumiId, playerSpeed);
      } catch (_) {}
    }
    await playback.setPlaybackSpeed(playerSpeed);
    try {
      updateDanmakuSpeed();
    } catch (_) {}
  }

  void updateDanmakuSpeed() {
    danmaku.updateDanmakuSpeed(playback.playerSpeed);
  }

  Future<void> setVolume(double value) async {
    await playback.setVolume(value);
    _clearMuteIfNeeded(value);
    _persistDesktopVolume(value);
  }

  void syncPlaybackState() {
    playback.syncPlaybackState();
  }

  Future<void> playOrPause() async {
    await playback.playOrPause(pause: pause, play: play);
  }

  Future<void> seek(Duration duration, {bool enableSync = true}) =>
      seeking.seekTo(duration, enableSync: enableSync);

  Future<void> seekBy(Duration offset, {bool enableSync = true}) =>
      seeking.seekBy(offset, enableSync: enableSync);

  Future<void> _onSeekCompleted(bool enableSync) async {
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition();
      if (enableSync) {
        await requestSyncPlaySync(doSeek: true);
      }
    }
  }

  Future<void> pause({bool enableSync = true}) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    danmaku.canvasController.pause();
    try {
      await player.pause();
    } catch (_) {
      return;
    }
    playback.playing = false;
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition();
      if (enableSync) {
        await requestSyncPlaySync();
      }
    }
  }

  Future<void> play({bool enableSync = true}) async {
    final player = playback.mediaPlayer;
    if (player == null) return;
    danmaku.canvasController.resume();
    try {
      await player.play();
    } catch (_) {
      return;
    }
    playback.playing = true;
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition();
      if (enableSync) {
        await requestSyncPlaySync();
      }
    }
  }

  /// Batch 113: while the in-app mini player session owns this
  /// controller, route-scope disposal must not stop playback; the
  /// session runs the real teardown via [disposeAfterMini].
  bool adoptedByMiniPlayer = false;

  @override
  void dispose() {
    if (adoptedByMiniPlayer) {
      return;
    }
    // B374 (#36): leaving the player flushes queued toasts.
    PlaybackDnd.setPlaying(false);
    beginShutdown();
  }

  /// Real teardown for a controller the mini session adopted.
  void disposeAfterMini() {
    adoptedByMiniPlayer = false;
    beginShutdown();
  }

  /// Starts the idempotent player shutdown without blocking route navigation.
  ///
  /// Native media and audio-session cleanup may finish after the route is
  /// removed. Immediate ownership detachment happens synchronously before this
  /// method returns.
  void beginShutdown() {
    _initializations.close();
    if (_shutdownFuture != null) {
      return;
    }
    liveTranslateEnabled.dispose();
    subtitleOverlayEnabled.dispose();
    vrEnabled.dispose();
    gyroParallaxEnabled.dispose();
    gyroRecenterTick.dispose();
    screenshots.dispose();
    final shutdown = _shutdownResources();
    _shutdownFuture = shutdown;
    unawaited(
      shutdown.catchError((Object error, StackTrace stackTrace) {
        AnikumoLogger().e(
          'PlayerController: failed to dispose asynchronously',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  Future<void> _shutdownResources() async {
    await Future.wait([_releasePlaybackResources(), syncplay.dispose()]);
  }

  Future<void> _releasePlaybackResources() async {
    hideVolumeUITimer?.cancel();
    _volumeGestureSyncTimer?.cancel();
    FlutterVolumeController.removeListener();
    await Future.wait([
      audioController.deactivate(),
      playback.stop(),
      _restoreSystemVolumeUi(),
      // Batch 289 (#14): the player widget falls back
      // to its idle face once no session is loaded.
      HomeWidgetPublisher.publishPlayerCleared(),
    ]);
  }

  Future<void> _restoreSystemVolumeUi() async {
    try {
      await FlutterVolumeController.updateShowSystemUI(true);
    } catch (error, stackTrace) {
      AnikumoLogger().w(
        'PlayerController: failed to restore the system volume UI',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> stop() async {
    _initializations.cancel();
    await _releasePlaybackResources();
  }

  Future<Uint8List?> screenshotPng() => playback.screenshotPng();

  void setButtonForwardTime(int time) {
    playback.buttonSkipTime = time;
    GStorage.putSetting(SettingsKeys.buttonSkipTime, time);
  }

  void setArrowKeyForwardTime(int time) {
    playback.arrowKeySkipTime = time;
    GStorage.putSetting(SettingsKeys.arrowKeySkipTime, time);
  }

  Future<void> launchExternalPlayer() async {
    if (isPrivateStream) return;
    await externalPlayback.launch();
  }

  Future<void> createSyncPlayRoom(
    String room,
    String username,
    Future<void> Function(int episode, {int currentRoad, int offset})
    changeEpisode,
  ) async {
    await syncplay.createRoom(room, username, changeEpisode);
  }

  void setSyncPlayCurrentPosition({
    bool? forceSyncPlaying,
    double? forceSyncPosition,
  }) {
    syncplay.setCurrentPosition(
      forceSyncPlaying: forceSyncPlaying,
      forceSyncPosition: forceSyncPosition,
    );
  }

  Future<void> setSyncPlayPlayingBangumi({
    bool? forceSyncPlaying,
    double? forceSyncPosition,
  }) async {
    await syncplay.setPlayingBangumi(
      forceSyncPlaying: forceSyncPlaying,
      forceSyncPosition: forceSyncPosition,
    );
  }

  Future<void> requestSyncPlaySync({bool? doSeek}) async {
    await syncplay.requestSync(doSeek: doSeek);
  }

  Future<void> sendSyncPlayChatMessage(String message) async {
    await syncplay.sendChatMessage(message);
  }

  Future<void> exitSyncPlayRoom() async {
    await syncplay.exitRoom();
  }
}
