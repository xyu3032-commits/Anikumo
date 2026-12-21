import 'dart:io';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B337 (#37): in-app video wallpaper — a local video or a
/// downloaded episode looping muted behind the discover page.
///
/// Degradation, stated in the UI: this is an in-app background
/// only. The app cannot set a system live wallpaper (that needs
/// a platform wallpaper service per OS), and it cannot read the
/// OS battery-saver state without a new plugin, so power saving
/// is the in-app switch below plus honouring the system
/// "reduce motion" signal (which battery savers commonly set)
/// and pausing whenever the app leaves the foreground.
enum VideoWallpaperState {
  /// Switch off, or no source picked yet.
  off,

  /// Picked source file no longer exists.
  missing,

  /// In-app power-save switch is on: keep the still frame /
  /// plain background instead of decoding video.
  powerSave,

  /// System reduce-motion is on: do not animate.
  reducedMotion,

  /// App is not in the foreground.
  backgrounded,

  /// Should be playing (muted, looping).
  playing,
}

/// Pure playback decision, unit-tested in batch337.
VideoWallpaperState decideVideoWallpaper({
  required bool enabled,
  required String path,
  required bool fileExists,
  required bool powerSave,
  required bool reduceMotion,
  required bool foreground,
}) {
  if (!enabled || path.trim().isEmpty) return VideoWallpaperState.off;
  if (!fileExists) return VideoWallpaperState.missing;
  if (powerSave) return VideoWallpaperState.powerSave;
  if (reduceMotion) return VideoWallpaperState.reducedMotion;
  if (!foreground) return VideoWallpaperState.backgrounded;
  return VideoWallpaperState.playing;
}

/// Whether [state] should keep a decoder running. Paused states
/// keep the last frame; off/missing render nothing.
bool wallpaperShouldPlay(VideoWallpaperState state) =>
    state == VideoWallpaperState.playing;

/// Whether [state] should mount the video surface at all.
bool wallpaperShouldMount(VideoWallpaperState state) =>
    state != VideoWallpaperState.off && state != VideoWallpaperState.missing;

/// Clamps the dim-overlay opacity so text stays readable and
/// the video never disappears entirely.
double clampWallpaperDim(double value) {
  if (value.isNaN) return 0.55;
  return value.clamp(0.25, 0.85);
}

/// Video file extensions the picker accepts for a wallpaper.
const videoWallpaperExtensions = <String>[
  'mp4',
  'mkv',
  'webm',
  'mov',
  'm4v',
  'avi',
  'm3u8',
];

bool isVideoWallpaperPath(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return false;
  return videoWallpaperExtensions.contains(
    path.substring(dot + 1).toLowerCase(),
  );
}

/// Persisted wallpaper configuration.
class VideoWallpaperConfig {
  const VideoWallpaperConfig({
    required this.enabled,
    required this.path,
    required this.powerSave,
    required this.dim,
  });

  final bool enabled;
  final String path;
  final bool powerSave;
  final double dim;

  static VideoWallpaperConfig load() => VideoWallpaperConfig(
    enabled: readSettingOrDefault(SettingsKeys.videoWallpaperEnabled),
    path: readSettingOrDefault(SettingsKeys.videoWallpaperPath),
    powerSave: readSettingOrDefault(SettingsKeys.videoWallpaperPowerSave),
    dim: clampWallpaperDim(
      readSettingOrDefault(SettingsKeys.videoWallpaperDim),
    ),
  );

  bool get fileExists => path.isNotEmpty && File(path).existsSync();

  VideoWallpaperState state({
    required bool reduceMotion,
    required bool foreground,
  }) => decideVideoWallpaper(
    enabled: enabled,
    path: path,
    fileExists: fileExists,
    powerSave: powerSave,
    reduceMotion: reduceMotion,
    foreground: foreground,
  );

  Future<void> save() async {
    await GStorage.putSetting(SettingsKeys.videoWallpaperEnabled, enabled);
    await GStorage.putSetting(SettingsKeys.videoWallpaperPath, path);
    await GStorage.putSetting(SettingsKeys.videoWallpaperPowerSave, powerSave);
    await GStorage.putSetting(
      SettingsKeys.videoWallpaperDim,
      clampWallpaperDim(dim),
    );
  }

  VideoWallpaperConfig copyWith({
    bool? enabled,
    String? path,
    bool? powerSave,
    double? dim,
  }) => VideoWallpaperConfig(
    enabled: enabled ?? this.enabled,
    path: path ?? this.path,
    powerSave: powerSave ?? this.powerSave,
    dim: dim ?? this.dim,
  );
}
