// ignore_for_file: library_private_types_in_public_api

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/player/controller/player_debug_controller.dart';
import 'package:anikumo/pages/player/controller/player_super_resolution.dart';
import 'package:anikumo/services/shaders/shader_asset_service.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/network/proxy_utils.dart';
import 'package:anikumo/services/network/system_proxy_service.dart';
import 'package:anikumo/services/player/ab_loop.dart';
import 'package:anikumo/services/player/audio_eq.dart';
import 'package:anikumo/services/player/video_filters.dart';
import 'package:anikumo/services/player/playback_cache_policy.dart';
import 'package:anikumo/services/player/playback_tuner.dart';
import 'package:anikumo/services/player/player_enhance.dart';
import 'package:anikumo/services/player/player_error_mapper.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/video_source/video_source_format.dart';
import 'package:anikumo/utils/async_serial_queue.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mobx/mobx.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/utils/media.dart';
import 'package:anikumo/services/platform/platform_environment_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/playback_dnd.dart';

part 'player_playback_controller.g.dart';

class PlayerPlaybackController = _PlayerPlaybackController
    with _$PlayerPlaybackController;

final class _OwnedPlayer {
  _OwnedPlayer(this.player);

  final Player player;
  Future<void>? _disposeFuture;

  Future<void> dispose() {
    return _disposeFuture ??= _dispose();
  }

  Future<void> _dispose() async {
    try {
      await player.dispose();
    } catch (error, stackTrace) {
      AnikumoLogger().e(
        'PlayerPlaybackController: failed to dispose media player',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await player.stop();
      } catch (_) {}
    }
  }
}

abstract class _PlayerPlaybackController with Store {
  _PlayerPlaybackController({
    required this.shaderAssetService,
    required this.debug,
    required this.videoUrl,
    required this.isLocalPlayback,
  });

  final ShaderAssetService shaderAssetService;
  final PlayerDebugController debug;
  final String Function() videoUrl;
  final bool Function() isLocalPlayback;
  late final PlaybackCachePolicy cachePolicy = PlaybackCachePolicy(
    isLocalPlayback: isLocalPlayback,
    currentPlayer: () => mediaPlayer,
  );

  _OwnedPlayer? _ownedPlayer;
  Player? get mediaPlayer => _ownedPlayer?.player;
  VideoController? videoController;

  final AsyncSerialQueue _prefetchWrites = AsyncSerialQueue();
  bool _prefetchSuspendWanted = false;

  bool hAenable = true;
  late String hardwareDecoder;
  bool androidEnableOpenSLES = true;
  bool autoPlay = true;
  bool playerDebugMode = false;
  int buttonSkipTime = 80;
  int arrowKeySkipTime = 10;

  /// 历史记录传入的 offset
  int startOffset = 0;

  /// 当前超分辨率模式
  @observable
  SuperResolutionMode superResolutionMode = SuperResolutionMode.off;

  @observable
  double volume = -1;

  /// 手势调节时的精确音量，避免 UI 节流导致累计误差
  double preciseVolume = -1;

  @observable
  bool loading = true;
  @observable
  bool playing = false;
  @observable
  bool isBuffering = true;
  @observable
  bool completed = false;

  /// Batch 277 (#2): A-B segment loop points. Session
  /// state only; cleared on every episode init.
  @observable
  Duration? abLoopA;
  @observable
  Duration? abLoopB;

  /// B368 (#1): A-B repeat target (0 = endless) and the
  /// passes already seeked back. Plain fields: the panel
  /// label refreshes off the observable points.
  int abLoopRepeatTarget = 0;
  int abLoopRepeatsDone = 0;

  @observable
  Duration currentPosition = Duration.zero;
  @observable
  Duration buffer = Duration.zero;
  @observable
  Duration duration = Duration.zero;
  @observable
  double playerSpeed = 1.0;

  bool isCurrentPlayer(Player player) {
    return identical(mediaPlayer, player);
  }

  Future<Player?> _discardIfNotCurrent(_OwnedPlayer candidate) async {
    if (identical(_ownedPlayer, candidate)) {
      return candidate.player;
    }
    await candidate.dispose();
    return null;
  }

  Future<void> _cancelDebugInfo() async {
    try {
      await debug.cancel();
    } catch (_) {}
  }

  @action
  void resetForInit() {
    playing = false;
    loading = true;
    isBuffering = true;
    currentPosition = Duration.zero;
    buffer = Duration.zero;
    duration = Duration.zero;
    completed = false;
    startOffset = 0;
    // Batch 277 (#2): A-B points belong to one episode;
    // an episode switch always drops them.
    abLoopA = null;
    abLoopB = null;
    abLoopRepeatsDone = 0;
  }

  /// Batch 277 (#2): marks point A at the playhead.
  @action
  void setAbLoopA() {
    final next = abLoopApplyA(a: abLoopA, b: abLoopB, point: currentPosition);
    abLoopA = next.a;
    abLoopB = next.b;
  }

  /// Batch 277 (#2): marks point B at the playhead.
  @action
  void setAbLoopB() {
    final next = abLoopApplyB(a: abLoopA, b: abLoopB, point: currentPosition);
    abLoopA = next.a;
    abLoopB = next.b;
  }

  @action
  void clearAbLoop() {
    abLoopA = null;
    abLoopB = null;
    abLoopRepeatsDone = 0;
  }

  /// B368 (#1): sets the repeat target (0 = endless) and
  /// restarts the pass counter.
  void setAbLoopRepeatTarget(int target) {
    abLoopRepeatTarget = target < 0 ? 0 : target;
    abLoopRepeatsDone = 0;
  }

  /// 本次会话是否从距结尾 [nearEndWatchedThreshold] 以内的位置起播。
  /// 这样的"播放完成"并非真正看完，应从头重播而非切下一集
  bool get resumedNearEnd {
    if (startOffset <= 0 || duration <= Duration.zero) {
      return false;
    }
    return Duration(seconds: startOffset) >= duration - nearEndWatchedThreshold;
  }

  /// 从头重播当前视频。[startOffset] 在重播落地后才归零，
  /// 避免自动连播在此期间抢先触发
  Future<void> restartFromBeginning() async {
    final player = mediaPlayer;
    if (player == null) {
      return;
    }
    try {
      await player.seek(Duration.zero);
      if (!isCurrentPlayer(player)) {
        return;
      }
      await player.play();
      startOffset = 0;
    } catch (e) {
      AnikumoLogger().w(
        'PlayerController: failed to restart from beginning',
        error: e,
      );
    }
  }

  bool get playerPlaying {
    try {
      return mediaPlayer?.state.playing ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerBuffering {
    try {
      return mediaPlayer?.state.buffering ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerCompleted {
    try {
      return mediaPlayer?.state.completed ?? false;
    } catch (_) {
      return false;
    }
  }

  double get playerVolume {
    try {
      return mediaPlayer?.state.volume ?? volume;
    } catch (_) {
      return volume;
    }
  }

  Duration get playerPosition {
    try {
      return mediaPlayer?.state.position ?? currentPosition;
    } catch (_) {
      return currentPosition;
    }
  }

  Duration get playerBuffer {
    try {
      return mediaPlayer?.state.buffer ?? buffer;
    } catch (_) {
      return buffer;
    }
  }

  Duration get playerDuration {
    try {
      return mediaPlayer?.state.duration ?? duration;
    } catch (_) {
      return duration;
    }
  }

  /// Android blocks network access for backgrounded apps; a prefetching
  /// demuxer then burns through ffmpeg's reconnect/segment retries and marks
  /// the stream EOF, leaving playback permanently stuck once foregrounded.
  /// Suspending zeroes the readahead window so no new requests are issued
  /// while buffered data stays available; restore values are mpv defaults,
  /// which media_kit leaves untouched. Writes are serialized and apply the
  /// latest requested state, so rapid lifecycle flips cannot reorder.
  Future<void> setPrefetchSuspended(bool suspended) async {
    if (!Platform.isAndroid) {
      return;
    }
    _prefetchSuspendWanted = suspended;
    await _prefetchWrites.run(() async {
      final wanted = _prefetchSuspendWanted;
      final player = mediaPlayer;
      if (player == null) {
        return;
      }
      try {
        final pp = player.platform as NativePlayer;
        await pp.setProperty('cache-secs', wanted ? '0' : '36000');
        if (!isCurrentPlayer(player)) {
          return;
        }
        await pp.setProperty('demuxer-readahead-secs', wanted ? '0' : '1');
      } catch (e) {
        AnikumoLogger().w(
          'PlayerController: failed to ${wanted ? 'suspend' : 'resume'} demuxer prefetch',
          error: e,
        );
      }
    });
  }

  Future<Player?> createVideoController(
    Map<String, String> httpHeaders,
    bool adBlockerEnabled, {
    required bool Function() canInstall,
    int offset = 0,
    VideoSourceFormat videoSourceFormat = VideoSourceFormat.auto,
    bool privateStream = false,
  }) async {
    startOffset = offset;
    superResolutionMode = SuperResolutionMode.fromStorageValue(
      GStorage.getSetting(SettingsKeys.defaultSuperResolutionMode),
    );
    hAenable = GStorage.getSetting(SettingsKeys.hAenable);
    androidEnableOpenSLES = GStorage.getSetting(
      SettingsKeys.androidEnableOpenSLES,
    );
    hardwareDecoder = GStorage.getSetting(SettingsKeys.hardwareDecoder);
    autoPlay = GStorage.getSetting(SettingsKeys.autoPlay);
    playerDebugMode = GStorage.getSetting(SettingsKeys.playerDebugMode);

    if (!canInstall()) {
      return null;
    }
    final candidate = _OwnedPlayer(
      Player(
        configuration: PlayerConfiguration(
          bufferSize: cachePolicy.bufferSize,
          osc: false,
          logLevel: privateStream
              ? MPVLogLevel.error
              : MPVLogLevel.values[debug.playerLogLevel],
          adBlocker: adBlockerEnabled,
        ),
      ),
    );
    final player = candidate.player;
    if (!canInstall()) {
      await candidate.dispose();
      return null;
    }
    _ownedPlayer = candidate;
    cachePolicy.startWatching();

    try {
      debug.playerLog.clear();
      await debug.setup(
        player,
        isCurrentPlayer: isCurrentPlayer,
        playerDebugMode: playerDebugMode,
        privateStream: privateStream,
      );
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      var pp = player.platform as NativePlayer;
      // media-kit 默认启用硬盘作为双重缓存，这可以维持大缓存的前提下减轻内存压力
      // media-kit 内部硬盘缓存目录按照 Linux 配置，这导致该功能在其他平台上被损坏
      // 该设置可以在所有平台上正确启用双重缓存
      await pp.setProperty("demuxer-cache-dir", await getPlayerTempPath());
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      await cachePolicy.apply();
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      // Batch 273 (#52): the chain keeps the baseline
      // tempo filter and adds the saved equalizer.
      // Batch 299 (#23): plus voice enhancement when on.
      await pp.setProperty(
        "af",
        buildMpvAudioFilterChain(
          AudioEqSettings.load(),
          voiceEnhance: VoiceEnhance.load(),
        ),
      );
      // B369 (#7): saved picture filter preset.
      await VideoFilters.applyToPlayer(
        player,
        VideoFilters.loadDefault(),
        enhanceProperties: PlayerEnhance.currentProperties(),
      );
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      if (Platform.isAndroid) {
        await pp.setProperty("volume-max", "100");
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
        if (androidEnableOpenSLES) {
          await pp.setProperty("ao", "opensles");
        } else {
          await pp.setProperty("ao", "audiotrack");
        }
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      if (privateStream) {
        // Keep the loopback stream on libavformat, where a nonempty value
        // without http:// overrides the environment without enabling a proxy.
        // curl-enabled is ignored by older mpv builds without that backend.
        await pp.setProperty("curl-enabled", "no");
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
        await pp.setProperty("http-proxy", "direct");
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      } else {
        final bool proxyEnable = GStorage.getSetting(SettingsKeys.proxyEnable);
        if (proxyEnable) {
          final String proxyUrl = GStorage.getSetting(SettingsKeys.proxyUrl);
          final formattedProxy = ProxyUtils.getFormattedProxyUrl(proxyUrl);
          if (formattedProxy != null) {
            await pp.setProperty("http-proxy", formattedProxy);
            if (!isCurrentPlayer(player)) {
              return await _discardIfNotCurrent(candidate);
            }
            AnikumoLogger().i('Player: HTTP 代理设置成功 $formattedProxy');
          }
        } else if (SystemProxyService.isActive) {
          final proxy = SystemProxyService.proxyFor('https');
          if (proxy != null) {
            await pp.setProperty(
              "http-proxy",
              'http://${proxy.$1}:${proxy.$2}',
            );
            if (!isCurrentPlayer(player)) {
              return await _discardIfNotCurrent(candidate);
            }
            AnikumoLogger().i('Player: 跟随系统代理 http://${proxy.$1}:${proxy.$2}');
          }
        }
      }

      await player.setAudioTrack(AudioTrack.auto());
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      // Batch 16: the user's playback enhancement profile
      // applies after the built-in property sequence so it
      // wins where they overlap.
      await PlayerEnhance.applyTo(player);
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      // Batch 19: runtime playback tuner — adaptive cache-secs
      // plus the frame-drop guardian, bound to this player and
      // self-disposing when it is replaced.
      if (PlayerEnhance.autoCacheSecsEnabled ||
          PlayerEnhance.autoDropGuardEnabled) {
        PlaybackTunerSession.start(
          player: player,
          isCurrent: () => isCurrentPlayer(player),
          onNotice: (message) => AnikumoDialog.showToast(message: message),
          adaptCache: PlayerEnhance.autoCacheSecsEnabled && !isLocalPlayback(),
          dropGuard: PlayerEnhance.autoDropGuardEnabled,
          maxCacheIndex:
              GStorage.getSetting(SettingsKeys.bufferProfile) == 'saver'
              ? 1
              : 3,
          vfChainActive: PlayerEnhance.currentProperties().containsKey('vf'),
          srActive: () => superResolutionMode != SuperResolutionMode.off,
          baselineBytes: () => cachePolicy.bufferSize,
          capBytes: cachePolicy.bufferSize <= 4 * 1024 * 1024
              ? cachePolicy.bufferSize
              : 512 * 1024 * 1024,
          isSuspended: () => _prefetchSuspendWanted,
          stepDownSuperResolution: () async {
            final mode = superResolutionMode;
            if (mode == SuperResolutionMode.off) return false;
            await setShader(
              mode == SuperResolutionMode.quality
                  ? SuperResolutionMode.efficiency
                  : SuperResolutionMode.off,
              player: player,
            );
            return true;
          },
        );
      }

      String? videoRenderer;
      if (Platform.isAndroid) {
        final String androidVideoRenderer = GStorage.getSetting(
          SettingsKeys.androidVideoRenderer,
        );

        if (androidVideoRenderer == 'auto') {
          // Android 14 及以上使用基于 Vulkan 的 MPV GPU-NEXT 视频输出，着色器性能更好
          // GPU-NEXT 需要 Vulkan 1.2 支持
          // 避免 Android 13 及以下设备上部分机型 Vulkan 支持不佳导致的黑屏问题
          final int androidSdkVersion =
              await PlatformEnvironmentService.getAndroidSdkVersion();
          if (!isCurrentPlayer(player)) {
            return await _discardIfNotCurrent(candidate);
          }
          if (androidSdkVersion >= 34) {
            videoRenderer = 'gpu-next';
          } else {
            videoRenderer = 'gpu';
          }
        } else {
          videoRenderer = androidVideoRenderer;
        }
      }

      if (videoRenderer == 'mediacodec_embed') {
        hAenable = true;
        hardwareDecoder = 'mediacodec';
        superResolutionMode = SuperResolutionMode.off;
      }

      videoController ??= VideoController(
        player,
        configuration: VideoControllerConfiguration(
          vo: videoRenderer,
          enableHardwareAcceleration: hAenable,
          enableAndroidSurfaceProducer: false,
          hwdec: hAenable ? hardwareDecoder : 'no',
          androidAttachSurfaceAfterVideoParameters: false,
        ),
      );
      player.setPlaylistMode(PlaylistMode.none);
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      bool showPlayerError = GStorage.getSetting(SettingsKeys.showPlayerError);
      player.stream.error.listen((event) {
        if (privateStream) {
          // The NAS source reports sanitized network errors separately.
          if (isCurrentPlayer(player) && showPlayerError) {
            AnikumoDialog.showToast(message: S.t('无法播放 NAS 视频'));
          }
          return;
        }
        if (isCurrentPlayer(player)) {
          final actionableMessage = PlayerErrorMapper.toActionableMessage(
            event,
            isBuffering: playerBuffering,
          );
          if (actionableMessage != null) {
            AnikumoDialog.showToast(
              message: actionableMessage,
              showActionButton: true,
            );
          } else if (showPlayerError) {
            AnikumoDialog.showToast(
              message: S.f('播放器内部错误 {} {}', [event.toString(), videoUrl()]),
              duration: const Duration(seconds: 5),
              showActionButton: true,
            );
          }
        }
        AnikumoLogger().e(
          'PlayerController: Player intent error ${videoUrl()}',
          error: event,
        );
      });

      if (superResolutionMode != SuperResolutionMode.off) {
        await setShader(superResolutionMode, player: player);
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      if (videoSourceFormat == VideoSourceFormat.hls) {
        await pp.setProperty('demuxer-lavf-format', 'hls');
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      await player.open(
        Media(
          videoUrl(),
          start: Duration(seconds: offset),
          httpHeaders: httpHeaders,
        ),
        play: autoPlay,
      );
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      if (cachePolicy.networkAutomatic) {
        AnikumoDialog.showToast(message: S.t('移动数据下已自动开启低内存模式，可在播放设置中改为始终关闭'));
      }

      return player;
    } catch (error, stackTrace) {
      if (identical(_ownedPlayer, candidate)) {
        cachePolicy.stopWatching();
        _ownedPlayer = null;
        videoController = null;
      }
      await candidate.dispose();
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> setShader(SuperResolutionMode mode, {Player? player}) async {
    final currentPlayer = player ?? mediaPlayer;
    if (currentPlayer == null) return;
    try {
      var pp = currentPlayer.platform as NativePlayer;
      await pp.waitForPlayerInitialization;
      await pp.waitForVideoControllerInitializationIfAttached;
      if (!identical(mediaPlayer, currentPlayer)) {
        return;
      }
      switch (mode) {
        case SuperResolutionMode.efficiency:
          await pp.command([
            'change-list',
            'glsl-shaders',
            'set',
            buildShadersAbsolutePath(
              shaderAssetService.shadersDirectory.path,
              mpvAnime4KShadersLite,
            ),
          ]);
          break;
        case SuperResolutionMode.quality:
          await pp.command([
            'change-list',
            'glsl-shaders',
            'set',
            buildShadersAbsolutePath(
              shaderAssetService.shadersDirectory.path,
              mpvAnime4KShaders,
            ),
          ]);
          break;
        case SuperResolutionMode.off:
          await pp.command(['change-list', 'glsl-shaders', 'clr', '']);
          break;
      }
      superResolutionMode = mode;
    } catch (e) {
      AnikumoLogger().w('PlayerController: failed to set shader', error: e);
    }
  }

  Future<void> setPlaybackSpeed(double playerSpeed) async {
    this.playerSpeed = playerSpeed;
    try {
      mediaPlayer!.setRate(playerSpeed);
    } catch (e) {
      AnikumoLogger().e(
        'PlayerController: failed to set playback speed',
        error: e,
      );
    }
  }

  Future<void> setVolume(double value) async {
    updateVolume(value);
    await syncVolumeToDevice(preciseVolume >= 0 ? preciseVolume : volume);
  }

  @action
  void updateVolume(double value) {
    value = value.clamp(0.0, 100.0);
    preciseVolume = value;
    if (volume.toInt() == value.toInt()) {
      return;
    }
    volume = value;
  }

  /// 外部来源（硬件键、系统面板等）变更音量时同步，并清除手势缓存
  @action
  void applyExternalVolume(double value) {
    value = value.clamp(0.0, 100.0);
    preciseVolume = -1;
    volume = value;
  }

  void invalidatePreciseVolume() {
    preciseVolume = -1;
  }

  Future<void> syncVolumeToDevice([double? value]) async {
    final vol = (value ?? volume).clamp(0.0, 100.0);
    try {
      if (isDesktop()) {
        await mediaPlayer!.setVolume(vol);
      } else {
        await FlutterVolumeController.setVolume(vol / 100);
      }
    } catch (_) {}
  }

  @action
  void syncPlaybackState() {
    final player = mediaPlayer;
    if (player == null) return;

    final PlayerState state;
    try {
      state = player.state;
    } catch (_) {
      return;
    }
    if (playing != state.playing) {
      playing = state.playing;
      // B374 (#36): playback DND queue/flush transitions.
      PlaybackDnd.setPlaying(state.playing);
    }
    if (isBuffering != state.buffering) {
      isBuffering = state.buffering;
    }
    if (currentPosition != state.position) {
      currentPosition = state.position;
    }
    if (buffer != state.buffer) {
      buffer = state.buffer;
    }
    if (duration != state.duration) {
      duration = state.duration;
    }
    if (completed != state.completed) {
      completed = state.completed;
    }
    // Batch 277 (#2): A-B loop — once the playhead reaches
    // point B, jump back to point A. Fires on the regular
    // 1-second state sync, which is precise enough for a
    // segment loop and costs nothing while unarmed.
    final abAction = abLoopDecision(
      position: state.position,
      a: abLoopA,
      b: abLoopB,
      repeatsDone: abLoopRepeatsDone,
      repeatTarget: abLoopRepeatTarget,
    );
    if (abAction == AbLoopAction.repeat) {
      abLoopRepeatsDone++;
      unawaited(player.seek(abLoopA!).catchError((_) {}));
    } else if (abAction == AbLoopAction.finish) {
      // Counted loop done: disarm, play on past B.
      abLoopA = null;
      abLoopB = null;
      abLoopRepeatsDone = 0;
    }
  }

  Future<void> playOrPause({
    required Future<void> Function() pause,
    required Future<void> Function() play,
  }) async {
    if (playerPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> stop() async {
    cachePolicy.stopWatching();
    final ownedPlayer = _ownedPlayer;
    _ownedPlayer = null;
    videoController = null;
    playing = false;
    loading = true;
    // media_kit stops playback as part of disposal before releasing native
    // resources. Debug subscriptions can be cancelled concurrently.
    await Future.wait([
      ownedPlayer?.dispose() ?? Future<void>.value(),
      _cancelDebugInfo(),
    ]);
  }

  Future<Uint8List?> screenshotPng() async {
    final player = mediaPlayer;
    if (player == null) {
      return null;
    }
    // Encode the captured frame natively; PlayerState dimensions may be stale.
    return player.safeScreenshot(format: 'image/png');
  }
}
