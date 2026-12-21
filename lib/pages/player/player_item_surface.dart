import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/player/audio_visualizer_overlay.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/player/audio_visualizer.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/eye_care.dart';
import 'package:anikumo/services/player/vr_gyro.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_style.dart';
import 'package:anikumo/utils/format.dart';

class PlayerItemSurface extends StatefulWidget {
  const PlayerItemSurface({super.key, required this.playerController});

  final PlayerController playerController;

  @override
  State<PlayerItemSurface> createState() => _PlayerItemSurfaceState();
}

class _PlayerItemSurfaceState extends State<PlayerItemSurface> {
  /// Batch 314 (#27/#31): gyro integration for VR look
  ///-around and flat parallax. The sensor subscription
  /// only lives while one of the two modes is on.
  final GyroParallax _gyro = GyroParallax();
  StreamSubscription<({double yaw, double pitch, int tMs})>? _gyroSub;
  int? _lastGyroMs;

  @override
  void initState() {
    super.initState();
    widget.playerController.vrEnabled.addListener(_syncGyro);
    widget.playerController.gyroParallaxEnabled.addListener(_syncGyro);
    widget.playerController.gyroRecenterTick.addListener(_recenterGyro);
    _syncGyro();
  }

  @override
  void dispose() {
    widget.playerController.vrEnabled.removeListener(_syncGyro);
    widget.playerController.gyroParallaxEnabled.removeListener(_syncGyro);
    widget.playerController.gyroRecenterTick.removeListener(_recenterGyro);
    unawaited(_gyroSub?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  void _recenterGyro() {
    _gyro.recenter();
    if (mounted) setState(() {});
  }

  void _syncGyro() {
    final active =
        widget.playerController.vrEnabled.value ||
        widget.playerController.gyroParallaxEnabled.value;
    if (!active) {
      unawaited(_gyroSub?.cancel() ?? Future<void>.value());
      _gyroSub = null;
      _gyro.recenter();
      _lastGyroMs = null;
      return;
    }
    _gyro.sensitivity = readSettingOrDefault(
      SettingsKeys.gyroSensitivity,
    ).clamp(0.2, 3);
    _gyro.recenter();
    _gyroSub ??= GyroSensor.stream.listen((sample) {
      final last = _lastGyroMs;
      _lastGyroMs = sample.tMs;
      if (last == null) return;
      _gyro.addSample(
        yawRate: sample.yaw,
        pitchRate: sample.pitch,
        dtSeconds: (sample.tMs - last) / 1000,
      );
      if (mounted) setState(() {});
    });
  }

  /// Batch 314 (#27): one eye of the VR split screen.
  /// Both eyes render the same texture; the layout math
  /// (IPD shift, picture scale, resolution cap) lives
  /// in [VrLayout].
  Widget _vrSurface(Widget Function() buildFrame) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final layout = VrLayout.compute(
          size,
          ipd: readSettingOrDefault(SettingsKeys.vrIpdOffset),
          screenScale: readSettingOrDefault(SettingsKeys.vrScreenScale),
        );
        final barrel = VrLayout.barrel(
          readSettingOrDefault(SettingsKeys.vrBarrelDistortion),
        );
        final look = _gyro.translationFor(size, strength: 140);
        Widget eye(Rect rect) {
          return Positioned.fromRect(
            rect: rect,
            child: ClipRect(
              child: Transform.translate(
                offset: look,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, barrel.perspective)
                    ..scaleByDouble(
                      barrel.scale * _gyro.edgeSafeScale,
                      barrel.scale * _gyro.edgeSafeScale,
                      1,
                      1,
                    ),
                  child: buildFrame(),
                ),
              ),
            ),
          );
        }

        return ColoredBox(
          color: Colors.black,
          child: Stack(
            children: [
              eye(layout.leftEye),
              eye(layout.rightEye),
              // Gaze dot: tap (handled by the player's tap
              // path while VR is on) toggles play/pause.
              const Center(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white70,
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox(width: 6, height: 6),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Batch 314 (#31): flat gyro parallax — translate +
  /// edge-safe scale; pinch zoom lives on the gesture
  /// layer above and composes independently.
  Widget _parallaxSurface(Widget frame) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return ClipRect(
          child: Transform.translate(
            offset: _gyro.translationFor(size),
            child: Transform.scale(scale: _gyro.edgeSafeScale, child: frame),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final playerController = widget.playerController;
    return Observer(
      builder: (context) {
        if (playerController.playback.loading ||
            playerController.playback.videoController == null) {
          return Container(
            color: Colors.black,
            child: const Center(child: CircularProgressIndicator()),
          );
        }

        // Batch 285 (#18): user subtitle style, applied to
        // the media_kit subtitle view (embedded + external
        // tracks alike).
        final subtitleStyle = SubtitleStyleSettings.fromStorage();
        final aspectRatioMode = playerController.panel.aspectRatioMode;
        Widget buildVideo() => Video(
          controller: playerController.playback.videoController!,
          controls: NoVideoControls,
          pauseUponEnteringBackgroundMode: false,
          fit: aspectRatioMode.fit,
          subtitleViewConfiguration: SubtitleViewConfiguration(
            style: subtitleStyle.toTextStyle(),
            textAlign: TextAlign.center,
            padding: subtitleStyle.viewPadding,
          ),
        );

        final frameAspectRatio = aspectRatioMode.frameAspectRatio;
        Widget buildFrame() {
          final video = buildVideo();
          Widget frame = frameAspectRatio == null
              ? video
              : AspectRatio(aspectRatio: frameAspectRatio, child: video);
          final eyeCareLevel = playerController.panel.eyeCareLevel;
          if (EyeCare.isEnabled(eyeCareLevel)) {
            frame = Stack(
              children: [
                frame,
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: EyeCare.tintColor.withValues(
                        alpha: EyeCare.opacityForLevel(eyeCareLevel),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          return frame;
        }

        Widget frame = buildFrame();

        // Batch 285 (#13): eye-care tint is applied inside
        // buildFrame so both VR eyes get it.

        // Batch 285 (#5): audio mode — the video track is
        // disabled on the player; the surface swaps the
        // (blank) picture for a cover/title/progress
        // layout. The Video widget stays mounted under
        // the cover so its texture never detaches.
        // B328 (#18): level visualization overlay (opt-in).
        Widget? visualizer;
        if (readSettingOrDefault(SettingsKeys.audioVisualizerEnabled)) {
          visualizer = Positioned.fill(
            child: AudioVisualizerOverlay(
              volume: () => playerController.playback.volume,
              playing: () => playerController.playback.playing,
              style: audioVisualizerStyleFromInt(
                readSettingOrDefault(SettingsKeys.audioVisualizerStyle),
              ),
            ),
          );
        }
        if (playerController.panel.audioMode) {
          return Stack(
            children: [
              frame,
              Positioned.fill(
                child: _AudioModeView(playerController: playerController),
              ),
              ?visualizer,
            ],
          );
        }
        // Batch 314 (#27/#31): VR split-screen wins over
        // flat parallax; both default off.
        final surface = ValueListenableBuilder<bool>(
          valueListenable: playerController.vrEnabled,
          builder: (context, vr, _) {
            if (vr) return _vrSurface(buildFrame);
            return ValueListenableBuilder<bool>(
              valueListenable: playerController.gyroParallaxEnabled,
              builder: (context, gyro, _) =>
                  gyro ? _parallaxSurface(frame) : frame,
            );
          },
        );
        if (visualizer == null) return surface;
        return Stack(children: [surface, visualizer]);
      },
    );
  }
}

/// Batch 285 (#5): the audio-mode picture — cover art,
/// work/episode title and a progress readout. Display
/// only; transport stays on the regular panel layer.
class _AudioModeView extends StatelessWidget {
  const _AudioModeView({required this.playerController});

  final PlayerController playerController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final coverUrl = playerController.coverUrl;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 168,
                    height: 224,
                    child: coverUrl != null && coverUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: coverUrl,
                            // B348b: 168dp cover, display-size decode.
                            memCacheWidth:
                                (168 * MediaQuery.devicePixelRatioOf(context))
                                    .round(),
                            fit: BoxFit.cover,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            errorWidget: (context, _, _) =>
                                const _CoverFallback(),
                          )
                        : const _CoverFallback(),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  playerController.mediaTitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      AnikumoIcons.headphones_rounded,
                      size: 14,
                      color: Colors.white54,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      S.t('音频模式'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Observer(
                  builder: (context) {
                    final position = playerController.playback.currentPosition;
                    final duration = playerController.playback.duration;
                    final totalMs = duration.inMilliseconds;
                    final value = totalMs > 0
                        ? (position.inMilliseconds / totalMs)
                              .clamp(0.0, 1.0)
                              .toDouble()
                        : 0.0;
                    return Column(
                      children: [
                        LinearProgressIndicator(
                          value: value,
                          backgroundColor: Colors.white24,
                          color: Colors.white,
                          minHeight: 3,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${durationToString(position)} / ${durationToString(duration)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.white70,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CoverFallback extends StatelessWidget {
  const _CoverFallback();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFF26222E),
      child: Center(
        child: Icon(
          AnikumoIcons.music_note_rounded,
          size: 48,
          color: Colors.white38,
        ),
      ),
    );
  }
}
