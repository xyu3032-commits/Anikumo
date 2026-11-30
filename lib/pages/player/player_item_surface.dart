import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/player/player_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/eye_care.dart';
import 'package:anikumo/services/subtitle/subtitle_style.dart';
import 'package:anikumo/utils/format.dart';

class PlayerItemSurface extends StatefulWidget {
  const PlayerItemSurface({
    super.key,
    required this.playerController,
  });

  final PlayerController playerController;

  @override
  State<PlayerItemSurface> createState() => _PlayerItemSurfaceState();
}

class _PlayerItemSurfaceState extends State<PlayerItemSurface> {
  @override
  Widget build(BuildContext context) {
    final playerController = widget.playerController;
    return Observer(builder: (context) {
      if (playerController.playback.loading ||
          playerController.playback.videoController == null) {
        return Container(
          color: Colors.black,
          child: const Center(
            child: CircularProgressIndicator(),
          ),
        );
      }

      // Batch 285 (#18): user subtitle style, applied to
      // the media_kit subtitle view (embedded + external
      // tracks alike).
      final subtitleStyle = SubtitleStyleSettings.fromStorage();
      final aspectRatioMode = playerController.panel.aspectRatioMode;
      final video = Video(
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
      Widget frame = frameAspectRatio == null
          ? video
          : AspectRatio(
              aspectRatio: frameAspectRatio,
              child: video,
            );

      // Batch 285 (#13): eye-care warm tint over the
      // picture only — the danmaku canvas and the
      // control layer are siblings above this surface,
      // so they stay untinted.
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

      // Batch 285 (#5): audio mode — the video track is
      // disabled on the player; the surface swaps the
      // (blank) picture for a cover/title/progress
      // layout. The Video widget stays mounted under
      // the cover so its texture never detaches.
      if (playerController.panel.audioMode) {
        return Stack(
          children: [
            frame,
            Positioned.fill(
              child: _AudioModeView(playerController: playerController),
            ),
          ],
        );
      }
      return frame;
    });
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
                Observer(builder: (context) {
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
                          fontFeatures: const [
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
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
