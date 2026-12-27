import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:media_kit/media_kit.dart';

/// B369 (#7): picture filter presets — one-tap looks
/// expressed as mpv renderer properties (sharpen /
/// deband / brightness / contrast / saturation / gamma /
/// hue), applied live and persisted as the default for
/// future playback.
///
/// Honest limits: the bundled libmpv ships a minimal
/// libavfilter (no hqdn3d/unsharp — batch 114), so
/// "denoise" is deband-based smoothing, not a real
/// temporal denoiser, and "warm" approximates a colour
/// temperature shift with hue/gamma/saturation. The UI
/// says so.
enum VideoFilterPreset {
  off('off', '原画'),
  sharpen('sharpen', '锐化'),
  denoise('denoise', '降噪柔化'),
  color('color', '色彩增强'),
  warm('warm', '暖色护眼'),
  cinema('cinema', '影院');

  const VideoFilterPreset(this.id, this.label);

  final String id;

  /// Chinese source string, translated via S.t at the UI.
  final String label;

  static VideoFilterPreset fromId(String? id) =>
      values.firstWhere((p) => p.id == id, orElse: () => VideoFilterPreset.off);
}

abstract final class VideoFilters {
  /// Every property a preset may touch. Applying a preset
  /// always writes the full set (reset values included) so
  /// switching back to 原画 really restores the picture.
  static const managedProperties = [
    'sharpen',
    'deband',
    'brightness',
    'contrast',
    'saturation',
    'gamma',
    'hue',
  ];

  static const _reset = {
    'sharpen': '0',
    'deband': 'no',
    'brightness': '0',
    'contrast': '0',
    'saturation': '0',
    'gamma': '0',
    'hue': '0',
  };

  /// Pure preset → mpv property map (unit-testable).
  static Map<String, String> propertiesFor(VideoFilterPreset preset) {
    final props = {..._reset};
    switch (preset) {
      case VideoFilterPreset.off:
        break;
      case VideoFilterPreset.sharpen:
        props['sharpen'] = '0.7';
      case VideoFilterPreset.denoise:
        // No hqdn3d in the bundled libavfilter; deband
        // smooths banding/noise steps instead.
        props['deband'] = 'yes';
        props['sharpen'] = '-0.2';
      case VideoFilterPreset.color:
        props['saturation'] = '18';
        props['contrast'] = '6';
        props['gamma'] = '4';
      case VideoFilterPreset.warm:
        props['hue'] = '-6';
        props['saturation'] = '8';
        props['gamma'] = '6';
        props['brightness'] = '-4';
      case VideoFilterPreset.cinema:
        props['contrast'] = '10';
        props['saturation'] = '-6';
        props['gamma'] = '-4';
        props['deband'] = 'yes';
    }
    return props;
  }

  static VideoFilterPreset loadDefault() => VideoFilterPreset.fromId(
    readSettingOrDefault(SettingsKeys.videoFilterPreset),
  );

  static Future<void> saveDefault(VideoFilterPreset preset) =>
      GStorage.putSetting(SettingsKeys.videoFilterPreset, preset.id);

  /// B375: merges a picture-filter preset with the
  /// enhancement profile's overlapping properties
  /// (PlayerEnhance sharpen/deband/brightness/contrast/
  /// saturation) instead of letting either side
  /// overwrite the other. Numeric adjustments add up
  /// (clamped to mpv's ranges); deband is on when
  /// either side asks for it. Pure.
  static Map<String, String> mergedProperties(
    VideoFilterPreset preset,
    Map<String, String> enhanceProperties,
  ) {
    final props = propertiesFor(preset);
    double numOf(Map<String, String> map, String key) =>
        double.tryParse(map[key] ?? '') ?? 0;
    for (final key in const [
      'brightness',
      'contrast',
      'saturation',
      'gamma',
      'hue',
    ]) {
      if (!enhanceProperties.containsKey(key)) continue;
      final sum = (numOf(props, key) + numOf(enhanceProperties, key)).clamp(
        -100,
        100,
      );
      props[key] = sum.round().toString();
    }
    if (enhanceProperties.containsKey('sharpen')) {
      final sum =
          (numOf(props, 'sharpen') + numOf(enhanceProperties, 'sharpen')).clamp(
            -2,
            2,
          );
      props['sharpen'] = sum.toStringAsFixed(2);
    }
    if (enhanceProperties['deband'] == 'yes') {
      props['deband'] = 'yes';
    }
    return props;
  }

  /// Writes the preset to a live player, merged with
  /// [enhanceProperties] (the enhancement profile's
  /// current property map) so switching looks never
  /// wipes the enhancement settings and vice versa.
  /// Returns false when the platform has no native mpv
  /// (web) or every property was rejected, so the UI
  /// can say so instead of pretending the look changed.
  static Future<bool> applyToPlayer(
    Player? player,
    VideoFilterPreset preset, {
    Map<String, String> enhanceProperties = const {},
  }) async {
    final platform = player?.platform;
    if (platform is! NativePlayer) return false;
    var applied = 0;
    for (final entry in mergedProperties(preset, enhanceProperties).entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
        applied++;
      } catch (e) {
        AnikumoLogger().w('VideoFilters: ${entry.key} rejected', error: e);
      }
    }
    return applied > 0;
  }
}
