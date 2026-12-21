import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B322 (#6): frame interpolation tiers. All non-off tiers drive mpv's
/// native `interpolation` + `video-sync=display-resample` path; smooth
/// widens the compensation window.
enum FrameInterpMode {
  off(0, '关'),
  balanced(1, '均衡'),
  smooth(2, '流畅');

  const FrameInterpMode(this.storageValue, this.label);

  final int storageValue;
  final String label;

  static FrameInterpMode fromStorageValue(int value) => switch (value) {
        1 => FrameInterpMode.balanced,
        2 => FrameInterpMode.smooth,
        _ => FrameInterpMode.off,
      };
}

/// B322 (#7): HDR tone mapping mode, mapped onto mpv `tone-mapping`.
enum HdrToneMapMode {
  auto(0, '自动'),
  on(1, '开'),
  off(2, '关');

  const HdrToneMapMode(this.storageValue, this.label);

  final int storageValue;
  final String label;

  static HdrToneMapMode fromStorageValue(int value) => switch (value) {
        1 => HdrToneMapMode.on,
        2 => HdrToneMapMode.off,
        _ => HdrToneMapMode.auto,
      };
}

const double kMinHdrTargetPeakNits = 80;
const double kMaxHdrTargetPeakNits = 500;
const double kDefaultHdrTargetPeakNits = 203;

double clampTargetPeakNits(double value) {
  if (value.isNaN || !value.isFinite) return kDefaultHdrTargetPeakNits;
  return value
      .clamp(kMinHdrTargetPeakNits, kMaxHdrTargetPeakNits)
      .toDouble();
}

/// Pure tier -> mpv property mapping for frame interpolation.
Map<String, String> frameInterpProperties(FrameInterpMode mode) =>
    switch (mode) {
      FrameInterpMode.off => const {'interpolation': 'no'},
      FrameInterpMode.balanced => const {
          'interpolation': 'yes',
          'tscale': 'oversample',
          'video-sync': 'display-resample',
        },
      FrameInterpMode.smooth => const {
          'interpolation': 'yes',
          'tscale': 'oversample',
          'video-sync': 'display-resample',
          'tscale-clamp': '0',
          'video-sync-max-video-change': '30',
        },
    };

/// Pure mode/peak -> mpv property mapping for HDR tone mapping.
Map<String, String> hdrToneMapProperties(
  HdrToneMapMode mode,
  double targetPeakNits,
) {
  final peak = clampTargetPeakNits(targetPeakNits).round();
  return switch (mode) {
    HdrToneMapMode.auto => const {
        'tone-mapping': 'auto',
        'hdr-compute-peak': 'yes',
        'target-peak': 'auto',
      },
    HdrToneMapMode.on => {
        'tone-mapping': 'reinhard',
        'hdr-compute-peak': 'yes',
        'target-peak': '$peak',
      },
    HdrToneMapMode.off => const {
        'tone-mapping': 'clip',
        'hdr-compute-peak': 'no',
      },
  };
}

/// A single feature's application plan. Empty properties + degraded
/// means the kernel rejected the feature and we say so instead of
/// pretending it took effect.
class DisplayPlan {
  const DisplayPlan({
    required this.properties,
    required this.degraded,
    this.notice = '',
  });

  const DisplayPlan.noop()
      : properties = const {},
        degraded = false,
        notice = '';

  final Map<String, String> properties;
  final bool degraded;
  final String notice;

  bool get effective => !degraded && properties.isNotEmpty;
}

class KernelCapabilities {
  const KernelCapabilities({
    required this.frameInterp,
    required this.hdrToneMap,
  });

  final bool frameInterp;
  final bool hdrToneMap;

  static const none =
      KernelCapabilities(frameInterp: false, hdrToneMap: false);
}

/// A non-empty read of a known mpv property proves the kernel exposes
/// the feature; empty, null, or a thrown read means unsupported.
bool probePassed({required bool readOk, String? value}) =>
    readOk && value != null && value.isNotEmpty;

DisplayPlan buildFrameInterpPlan({
  required FrameInterpMode mode,
  required bool kernelSupports,
}) {
  if (!kernelSupports) {
    if (mode == FrameInterpMode.off) return const DisplayPlan.noop();
    return DisplayPlan(
      properties: const {},
      degraded: true,
      notice: S.t('当前播放内核不支持插帧，已降级为关闭'),
    );
  }
  return DisplayPlan(properties: frameInterpProperties(mode), degraded: false);
}

DisplayPlan buildHdrToneMapPlan({
  required HdrToneMapMode mode,
  required double targetPeakNits,
  required bool kernelSupports,
}) {
  if (!kernelSupports) {
    if (mode == HdrToneMapMode.off) return const DisplayPlan.noop();
    return DisplayPlan(
      properties: const {},
      degraded: true,
      notice: S.t('当前播放内核不支持 HDR 色调映射，已降级为关闭'),
    );
  }
  return DisplayPlan(
    properties: hdrToneMapProperties(mode, targetPeakNits),
    degraded: false,
  );
}

/// Stored B322 display preferences, read with safe defaults.
class DisplayEnhanceSettings {
  const DisplayEnhanceSettings({
    required this.frameInterpMode,
    required this.hdrToneMapMode,
    required this.hdrTargetPeakNits,
  });

  final FrameInterpMode frameInterpMode;
  final HdrToneMapMode hdrToneMapMode;
  final double hdrTargetPeakNits;

  static DisplayEnhanceSettings read() => DisplayEnhanceSettings(
        frameInterpMode: FrameInterpMode.fromStorageValue(
          readSettingOrDefault(SettingsKeys.frameInterpMode),
        ),
        hdrToneMapMode: HdrToneMapMode.fromStorageValue(
          readSettingOrDefault(SettingsKeys.hdrToneMapMode),
        ),
        hdrTargetPeakNits:
            clampTargetPeakNits(readSettingOrDefault(SettingsKeys.hdrTargetPeakNits)),
      );

  static Future<void> setFrameInterpMode(FrameInterpMode mode) =>
      GStorage.putSetting(SettingsKeys.frameInterpMode, mode.storageValue);

  static Future<void> setHdrToneMapMode(HdrToneMapMode mode) =>
      GStorage.putSetting(SettingsKeys.hdrToneMapMode, mode.storageValue);

  static Future<void> setHdrTargetPeakNits(double nits) => GStorage.putSetting(
        SettingsKeys.hdrTargetPeakNits,
        clampTargetPeakNits(nits),
      );
}
