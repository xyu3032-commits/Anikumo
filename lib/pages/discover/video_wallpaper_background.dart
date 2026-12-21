import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:anikumo/services/ui/video_wallpaper.dart';

/// B337 (#37): muted looping video behind the discover page,
/// under a dim scrim so text stays readable. Renders nothing
/// when the wallpaper is off or its file is gone; pauses the
/// decoder for power-save / reduce-motion / background states
/// (see VideoWallpaperState) instead of decoding unseen frames.
class VideoWallpaperBackground extends StatefulWidget {
  const VideoWallpaperBackground({super.key, this.config});

  /// Injectable for previews/tests; defaults to stored config.
  final VideoWallpaperConfig? config;

  @override
  State<VideoWallpaperBackground> createState() =>
      _VideoWallpaperBackgroundState();
}

class _VideoWallpaperBackgroundState extends State<VideoWallpaperBackground>
    with WidgetsBindingObserver {
  Player? _player;
  VideoController? _controller;
  String _openedPath = '';
  bool _foreground = true;

  VideoWallpaperConfig get _config =>
      widget.config ?? VideoWallpaperConfig.load();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _foreground && mounted) {
      setState(() => _foreground = foreground);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player?.dispose();
    super.dispose();
  }

  void _sync(VideoWallpaperState state, String path) {
    if (!wallpaperShouldMount(state)) {
      if (_player != null) {
        _player?.dispose();
        _player = null;
        _controller = null;
        _openedPath = '';
      }
      return;
    }
    final created = _player == null;
    _player ??= Player();
    _controller ??= VideoController(_player!);
    if (created && mounted) setState(() {});
    if (_openedPath != path) {
      _openedPath = path;
      final player = _player!;
      // Muted, looping, no audio track work beyond decode.
      player.setVolume(0);
      player.setPlaylistMode(PlaylistMode.loop);
      player.open(Media(path), play: wallpaperShouldPlay(state));
    } else if (wallpaperShouldPlay(state)) {
      _player!.play();
    } else {
      _player!.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = _config;
    final state = config.state(
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      foreground: _foreground,
    );
    // Player calls are side effects; keep them out of build's
    // synchronous phase.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync(state, config.path);
    });
    if (!wallpaperShouldMount(state) || _controller == null) {
      return const SizedBox.expand();
    }
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Video(
            controller: _controller!,
            controls: NoVideoControls,
            fit: BoxFit.cover,
            pauseUponEnteringBackgroundMode: true,
          ),
          ColoredBox(color: scheme.surface.withValues(alpha: config.dim)),
        ],
      ),
    );
  }
}
