import 'dart:async';
import 'dart:io';
import 'package:audio_session/audio_session.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/deep_links/anikumo_deep_link.dart';
import 'package:anikumo/services/deep_links/app_deep_links.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/platform/platform_companions.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/player/headset_disconnect.dart';
import 'package:anikumo/services/player/headset_keys.dart';
import 'package:anikumo/services/player/lock_screen_style.dart';
import 'package:anikumo/services/player/player_gesture_map.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/network/proxy_aware_image_cache_manager.dart';
import 'package:anikumo/utils/async_session.dart';

typedef AudioCallback = Future<void> Function();
typedef AudioSeekCallback = Future<void> Function(Duration position);

/// Batch 314 (#30): headset press dispatch. The player
/// page executes the mapped action (it owns episode
/// switching, screenshots, danmaku, fullscreen).
typedef HeadsetActionCallback =
    void Function(HeadsetPress press, PlayerGestureAction action);

class AudioController {
  AudioController();

  _AnikumoAudioHandler? _handler;
  Future<void>? _initFuture;
  String? _lastMediaItemCacheKey;
  AudioSession? _audioSession;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;
  StreamSubscription<AudioDevicesChangedEvent>? _devicesChangedSubscription;
  Timer? _noisyGraceTimer;
  AudioCallback? _onPlay;
  AudioCallback? _onPause;
  bool _playInterrupted = false;
  bool? _lastAudioSessionActive;
  final AsyncSessionOwner _sessions = AsyncSessionOwner();
  AsyncSession? _boundSession;
  bool _artworkPending = false;

  /// Batch 314 (#29): current lock-screen subtitle line
  /// (null = show the episode label as before).
  String? _lockSubtitleLine;
  MediaItem? _lastMediaItem;
  Uri? _artworkUri;

  Future<void> ensureInitialized() {
    _initFuture ??= _initialize();
    return _initFuture!;
  }

  Future<void> _initialize() async {
    late _AnikumoAudioHandler rawHandler;
    if (Platform.isLinux) {
      AudioServiceMpris.init(
        dBusName: 'com.anikumo.app.channel.audio',
        identity: 'Anikumo Playback',
        canControl: true,
        canPlay: true,
        canPause: true,
        canGoNext: true,
        canGoPrevious: true,
      );
    }
    await AudioService.init(
      builder: () {
        rawHandler = _AnikumoAudioHandler();
        return rawHandler;
      },
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.anikumo.app.channel.audio',
        androidNotificationChannelName: 'Anikumo Playback',
        androidNotificationOngoing: true,
      ),
    );
    _handler = rawHandler;
    await _initializeAudioSession();
  }

  Future<void> _initializeAudioSession() async {
    try {
      _audioSession = await AudioSession.instance;
      await _audioSession!.configure(const AudioSessionConfiguration.music());

      _interruptionSubscription?.cancel();
      _interruptionSubscription = _audioSession!.interruptionEventStream.listen(
        _handleInterruptionEvent,
      );

      if (Platform.isAndroid || Platform.isIOS) {
        // B357 (#34): disconnect policy per headphone kind.
        // devicesChanged distinguishes wired from Bluetooth;
        // becomingNoisy is the kind-unknown fallback. The
        // service dedupes when both fire for one unplug.
        _devicesChangedSubscription?.cancel();
        _devicesChangedSubscription = _audioSession!
            .devicesChangedEventStream
            .listen((event) {
              for (final device in event.devicesRemoved) {
                if (!isHeadphoneRemoval(
                  typeName: device.type.name,
                  isOutput: device.isOutput,
                )) {
                  continue;
                }
                _handleHeadsetDisconnect(
                  classifyHeadsetType(device.type.name),
                );
                break;
              }
            });
        _becomingNoisySubscription?.cancel();
        _becomingNoisySubscription = _audioSession!.becomingNoisyEventStream
            .listen((_) {
              // B367 (#5): becomingNoisy carries no device
              // kind and would claim the wired policy first,
              // swallowing the Bluetooth device event that
              // follows. Give devicesChanged a short grace
              // window to identify the kind; the dedupe then
              // drops this fallback if a device event landed.
              _noisyGraceTimer?.cancel();
              _noisyGraceTimer = Timer(HeadsetDisconnect.noisyGrace, () {
                _handleHeadsetDisconnect(HeadsetKind.unknown);
              });
            });
      }
    } catch (e) {
      AnikumoLogger().w('AudioController: audio_session init failed', error: e);
    }
  }

  void _handleInterruptionEvent(AudioInterruptionEvent event) {
    final isPlaying = _handler?.playbackState.value.playing ?? false;
    if (event.begin) {
      if (!isPlaying) return;
      switch (event.type) {
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          _playInterrupted = true;
          unawaited(_safePause());
          break;
        case AudioInterruptionType.duck:
          break;
      }
      return;
    }

    if (event.type == AudioInterruptionType.pause && _playInterrupted) {
      _playInterrupted = false;
      unawaited(_safePlay());
      return;
    }
    _playInterrupted = false;
  }

  /// B357 (#34): run the configured disconnect action.
  void _handleHeadsetDisconnect(HeadsetKind kind) {
    final action = HeadsetDisconnect.claim(kind);
    if (action == null) return;
    final playing = _handler?.playbackState.value.playing ?? false;
    switch (action) {
      case DisconnectAction.pause:
        // B367 (#5): nothing was playing, so nothing was
        // paused — do not toast 「已暂停」.
        if (!playing) break;
        unawaited(_safePause());
        AnikumoDialog.showToast(
          message: S.t(
            kind == HeadsetKind.bluetooth ? '蓝牙耳机已断开，已暂停' : '耳机已断开，已暂停',
          ),
          force: true,
        );
      case DisconnectAction.notify:
        AnikumoDialog.showToast(
          message: S.t(
            kind == HeadsetKind.bluetooth ? '蓝牙耳机已断开' : '耳机已断开',
          ),
          force: true,
        );
      case DisconnectAction.none:
        break;
    }
  }

  Future<void> _safePause() async {
    try {
      if (_onPause != null) {
        await _onPause!();
      }
    } catch (e) {
      AnikumoLogger().w('AudioController: interruption pause failed', error: e);
    }
  }

  Future<void> _safePlay() async {
    try {
      if (_onPlay != null) {
        await _onPlay!();
      }
    } catch (e) {
      AnikumoLogger().w(
        'AudioController: interruption resume failed',
        error: e,
      );
    }
  }

  Future<void> _setAudioSessionActive(bool active) async {
    if (_lastAudioSessionActive == active) return;
    _lastAudioSessionActive = active;
    try {
      await _audioSession?.setActive(active);
    } catch (e) {
      AnikumoLogger().w('AudioController: setActive($active) failed', error: e);
    }
  }

  Future<void> bindCallbacks({
    required AudioCallback onPlay,
    required AudioCallback onPause,
    required AudioCallback onSkipToNext,
    required AudioCallback onSkipToPrevious,
    required AudioSeekCallback onSeek,
    required String? artworkUrl,
    HeadsetActionCallback? onHeadsetAction,
  }) async {
    final binding = _sessions.begin();
    _boundSession = null;
    _resetArtwork();
    _clearCallbacks();
    await ensureInitialized();
    if (binding.isStale) {
      return;
    }
    _onPlay = onPlay;
    _onPause = onPause;
    _handler?.bindCallbacks(
      onPlay: onPlay,
      onPause: onPause,
      onSkipToNext: onSkipToNext,
      onSkipToPrevious: onSkipToPrevious,
      onSeek: onSeek,
      onHeadsetAction: onHeadsetAction,
    );
    _boundSession = binding;
    if (artworkUrl != null && artworkUrl.isNotEmpty) {
      _artworkPending = true;
      unawaited(_resolveArtwork(binding, artworkUrl));
    }
  }

  void _clearCallbacks() {
    _onPlay = null;
    _onPause = null;
    _handler?.clearCallbacks();
  }

  Future<void> updateSession({
    required String mediaId,
    required String title,
    String? album,
    String? artist,
    Duration? duration,
    required bool playing,
    required bool loading,
    required bool buffering,
    required bool completed,
    required Duration updatePosition,
    required Duration bufferedPosition,
    required double speed,
    int? queueIndex,
    required bool canSkipToNext,
    required bool canSkipToPrevious,
  }) async {
    final binding = _boundSession;
    if (binding == null || binding.isStale) return;
    await ensureInitialized();
    if (binding.isStale) return;
    await _setAudioSessionActive(playing);
    if (binding.isStale || _artworkPending) return;
    final handler = _handler;
    if (handler == null) return;

    final effectiveArtist = _lockSubtitleLine ?? artist;
    // B393 (#21): lock-screen style choices — album
    // line and artwork can be withheld; the OS still
    // renders whatever is published its own way.
    final showAlbum = readSettingOrDefault(
      SettingsKeys.lockScreenShowAlbum,
    );
    final showArtwork = readSettingOrDefault(
      SettingsKeys.lockScreenShowArtwork,
    );
    final mediaItemCacheKey = [
      mediaId,
      title,
      showAlbum ? (album ?? '') : '',
      effectiveArtist ?? '',
      (duration ?? Duration.zero).inMilliseconds.toString(),
      showArtwork ? 'art' : 'noart',
    ].join('|');

    if (_lastMediaItemCacheKey != mediaItemCacheKey) {
      _lastMediaItemCacheKey = mediaItemCacheKey;
      _lastMediaItem = MediaItem(
        id: mediaId,
        title: title,
        album: showAlbum ? album : null,
        artist: effectiveArtist,
        artUri: showArtwork ? _artworkUri : null,
        duration: duration,
      );
      handler.publishMediaItem(_lastMediaItem!);
    }

    // B393 (#21): published button set per style.
    final controls = <MediaControl>[
      for (final token in LockScreenStyle.controlsFor(
        readSettingOrDefault(SettingsKeys.lockScreenControlsStyle),
        playing: playing,
        canPrevious: canSkipToPrevious,
        canNext: canSkipToNext,
      ))
        switch (token) {
          'previous' => MediaControl.skipToPrevious,
          'next' => MediaControl.skipToNext,
          'rewind' => MediaControl.rewind,
          'fastForward' => MediaControl.fastForward,
          'pause' => MediaControl.pause,
          _ => MediaControl.play,
        },
    ];

    final compactActionIndices = controls.isEmpty
        ? null
        : List<int>.generate(
            controls.length > 3 ? 3 : controls.length,
            (index) => index,
          );

    final processingState = completed
        ? AudioProcessingState.completed
        : loading
        ? AudioProcessingState.loading
        : buffering
        ? AudioProcessingState.buffering
        : AudioProcessingState.ready;

    final normalizedPosition = duration == null
        ? updatePosition
        : updatePosition > duration
        ? duration
        : updatePosition;
    final normalizedBufferedPosition = duration == null
        ? bufferedPosition
        : bufferedPosition > duration
        ? duration
        : bufferedPosition;

    handler.updatePlaybackState(
      PlaybackState(
        controls: controls,
        androidCompactActionIndices: compactActionIndices,
        systemActions: duration == null || duration == Duration.zero
            ? const {}
            : const {MediaAction.seek},
        processingState: processingState,
        playing: playing,
        updatePosition: normalizedPosition,
        bufferedPosition: normalizedBufferedPosition,
        speed: speed,
        queueIndex: queueIndex,
      ),
    );
  }

  /// Batch 314 (#29): publishes [line] as the media
  /// item's artist line (what the lock screen shows
  /// under the title), or restores the episode label
  /// when [line] is null. Throttling/dedup lives in
  /// LockScreenSubtitleGate; this only republishes
  /// while a session is bound, so a late cue can never
  /// resurrect a deactivated notification.
  void setLockScreenSubtitle(String? line) {
    if (line == _lockSubtitleLine) return;
    _lockSubtitleLine = line;
    final binding = _boundSession;
    final handler = _handler;
    final last = _lastMediaItem;
    if (binding == null || binding.isStale || handler == null || last == null) {
      return;
    }
    _lastMediaItemCacheKey = null;
    _lastMediaItem = last.copyWith(artist: line);
    handler.publishMediaItem(_lastMediaItem!);
  }

  void _resetArtwork() {
    _artworkPending = false;
    _artworkUri = null;
  }

  /// Resolves the session artwork to a local file before the media item is
  /// published, so each item reaches the platform in a single write.
  ///
  /// A follow-up write is unsafe at any point in the session: the plugin
  /// dispatches `setMediaItem` to a detached thread while `setState` runs
  /// inline, so it can land after [deactivate] and repost the notification
  /// that the idle state just cancelled.
  Future<void> _resolveArtwork(AsyncSession binding, String artworkUrl) async {
    Uri? resolved;
    try {
      final file = await ProxyAwareImageCacheManager.instance
          .getSingleFile(artworkUrl)
          .timeout(const Duration(seconds: 8));
      resolved = Uri.file(file.path);
    } catch (e) {
      AnikumoLogger().w('AudioController: artwork resolution failed', error: e);
    }
    if (binding.isStale) return;
    _artworkUri = resolved;
    _artworkPending = false;
  }

  Future<void> deactivate() {
    final deactivation = _sessions.begin();
    _boundSession = null;
    _lockSubtitleLine = null;
    _lastMediaItem = null;
    _resetArtwork();
    _clearCallbacks();
    _playInterrupted = false;
    final initialization = _initFuture;
    if (initialization == null) {
      return Future<void>.value();
    }
    return _deactivate(deactivation, initialization);
  }

  Future<void> _deactivate(
    AsyncSession deactivation,
    Future<void> initialization,
  ) async {
    await initialization;
    if (deactivation.isStale) return;
    _lastMediaItemCacheKey = null;
    _lastAudioSessionActive = null;
    await _setAudioSessionActive(false);
    if (deactivation.isStale) return;
    final handler = _handler;
    if (handler == null) return;
    // The platform only stops on a transition into idle. Retain the current
    // controls so the intermediate state cannot repaint the notification.
    final current = handler.playbackState.value;
    if (current.processingState == AudioProcessingState.idle) {
      handler.updatePlaybackState(
        current.copyWith(
          processingState: AudioProcessingState.completed,
          playing: false,
        ),
      );
    }
    handler.updatePlaybackState(
      PlaybackState(
        controls: [],
        systemActions: const {},
        processingState: AudioProcessingState.idle,
        playing: false,
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        speed: 1.0,
      ),
    );
  }
}

class _AnikumoAudioHandler extends BaseAudioHandler with SeekHandler {
  AudioCallback? _onPlay;
  AudioCallback? _onPause;
  AudioCallback? _onSkipToNext;
  AudioCallback? _onSkipToPrevious;
  AudioSeekCallback? _onSeek;
  HeadsetActionCallback? _onHeadsetAction;
  final HeadsetClickClassifier _headsetClassifier = HeadsetClickClassifier();
  Timer? _headsetFlushTimer;

  void bindCallbacks({
    required AudioCallback onPlay,
    required AudioCallback onPause,
    required AudioCallback onSkipToNext,
    required AudioCallback onSkipToPrevious,
    required AudioSeekCallback onSeek,
    HeadsetActionCallback? onHeadsetAction,
  }) {
    _onPlay = onPlay;
    _onPause = onPause;
    _onSkipToNext = onSkipToNext;
    _onSkipToPrevious = onSkipToPrevious;
    _onSeek = onSeek;
    _onHeadsetAction = onHeadsetAction;
  }

  void clearCallbacks() {
    _onPlay = null;
    _onPause = null;
    _onSkipToNext = null;
    _onSkipToPrevious = null;
    _onSeek = null;
    _onHeadsetAction = null;
    _headsetFlushTimer?.cancel();
    _headsetClassifier.reset();
  }

  void publishMediaItem(MediaItem item) {
    mediaItem.add(item);
  }

  void updatePlaybackState(PlaybackState state) {
    playbackState.add(state);
  }

  @override
  Future<void> play() async {
    if (_onPlay != null) {
      await _onPlay!();
    }
  }

  @override
  Future<void> pause() async {
    if (_onPause != null) {
      await _onPause!();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_onSeek != null) {
      await _onSeek!(position);
    }
  }

  // B393 (#21): lock-screen seek buttons jump ±10s
  // from the estimated current position.
  Future<void> _seekRelative(int deltaSeconds) async {
    if (_onSeek == null) return;
    final state = playbackState.value;
    final target = LockScreenStyle.relativeSeekTarget(
      publishedPosition: state.updatePosition,
      elapsed: DateTime.now().difference(state.updateTime),
      playing: state.playing,
      speed: state.speed,
      deltaSeconds: deltaSeconds,
      duration: mediaItem.value?.duration,
    );
    await _onSeek!(target);
  }

  @override
  Future<void> rewind() =>
      _seekRelative(-LockScreenStyle.seekStepSeconds);

  @override
  Future<void> fastForward() =>
      _seekRelative(LockScreenStyle.seekStepSeconds);

  @override
  Future<void> skipToNext() async {
    if (_onSkipToNext != null) {
      await _onSkipToNext!();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_onSkipToPrevious != null) {
      await _onSkipToPrevious!();
    }
  }

  /// Batch 314 (#30): headset hook handling. Opt-in:
  /// with the toggle off this is exact system behavior
  /// (super.click). With it on, hook clicks are grouped
  /// into single/double/triple and dispatched through
  /// the user's map; next/previous buttons (how some
  /// ROMs report double/triple hook presses) dispatch
  /// the double/triple mapping directly.
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    if (!HeadsetKeys.enabled || _onHeadsetAction == null) {
      return super.click(button);
    }
    final map = HeadsetKeys.load();
    void dispatch(HeadsetPress press) =>
        _onHeadsetAction!(press, map.actionFor(press));
    switch (button) {
      case MediaButton.next:
        dispatch(HeadsetPress.double);
      case MediaButton.previous:
        dispatch(HeadsetPress.triple);
      case MediaButton.media:
        final immediate = _headsetClassifier.addClick(DateTime.now());
        if (immediate != null) {
          _headsetFlushTimer?.cancel();
          dispatch(immediate);
          return;
        }
        _headsetFlushTimer?.cancel();
        _headsetFlushTimer = Timer(
          _headsetClassifier.window + const Duration(milliseconds: 30),
          () {
            final press = _headsetClassifier.flush(DateTime.now());
            if (press != null) dispatch(press);
          },
        );
    }
  }

  // Batch 307 (#14): Android Auto browse tree. The car
  // sees continue-watching and favorites (audio-capable
  // zones only); picking one opens that work on the phone
  // through the deep-link path, after which the existing
  // media-session controls (play/pause/next/previous)
  // drive playback from the car. A cold-start, UI-less
  // audio session is not claimed: without the phone UI
  // there is no player to bind.
  Map<String, List<CarMediaNode>>? _carTree;

  Future<Map<String, List<CarMediaNode>>> _loadCarTree() async {
    final continueEntries = <CompanionEntry>[];
    try {
      for (final entry in await CrossZoneLibrary.continueEntries()) {
        continueEntries.add(
          CompanionEntry(
            id: entry.bangumiItem != null
                ? 'bangumi-${entry.bangumiItem!.id}'
                : '${entry.zone}-${entry.title}',
            title: entry.title,
            subtitle: entry.subtitle,
            zone: entry.zone,
            coverUrl: entry.coverUrl,
            deepLink: entry.bangumiItem != null
                ? 'anikumo://bangumi/${entry.bangumiItem!.id}'
                : 'anikumo://continue',
          ),
        );
      }
    } catch (_) {}
    final favorites = <CompanionEntry>[];
    try {
      final collected =
          GStorage.collectibles.values
              .where((c) => c.type == 1 || c.type == 2)
              .toList()
            ..sort((a, b) => b.time.compareTo(a.time));
      for (final c in collected.take(24)) {
        final item = c.bangumiItem;
        favorites.add(
          CompanionEntry(
            id: 'bangumi-${item.id}',
            title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
            subtitle: '',
            zone: 'anime',
            coverUrl: item.images['common'] ?? '',
            deepLink: 'anikumo://bangumi/${item.id}',
          ),
        );
      }
    } catch (_) {}
    return CarMediaTree.build(
      continueEntries: continueEntries,
      favorites: favorites,
      continueLabel: S.t('继续观看'),
      favoritesLabel: S.t('我的收藏'),
    );
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (!readSettingOrDefault(SettingsKeys.androidAutoEnabled)) {
      return const [];
    }
    final tree = _carTree = await _loadCarTree();
    final nodes = tree[parentMediaId] ?? const <CarMediaNode>[];
    return [
      for (final node in nodes)
        MediaItem(
          id: node.id,
          title: node.title,
          album: node.subtitle.isEmpty ? null : node.subtitle,
          artUri: node.coverUrl.isEmpty ? null : Uri.tryParse(node.coverUrl),
          playable: node.playable,
          extras: {'browsable': node.browsable},
        ),
    ];
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    if (!readSettingOrDefault(SettingsKeys.androidAutoEnabled)) return;
    final tree = _carTree ??= await _loadCarTree();
    final node = CarMediaTree.findPlayable(tree, mediaId);
    if (node == null) return;
    final link = AnikumoDeepLink.parse(Uri.parse(node.deepLink));
    if (link != null) {
      await AppDeepLinks().openParsedLink(link);
    }
  }
}
