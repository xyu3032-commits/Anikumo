import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/display_enhance_settings.dart';
import 'package:media_kit/media_kit.dart';

export 'package:anikumo/services/player/display_enhance_settings.dart';

class DisplayEnhanceResult {
  const DisplayEnhanceResult({
    required this.frameInterp,
    required this.hdrToneMap,
    required this.kernel,
  });

  final DisplayPlan frameInterp;
  final DisplayPlan hdrToneMap;
  final KernelCapabilities kernel;

  bool get degraded => frameInterp.degraded || hdrToneMap.degraded;

  String get notice => [
        if (frameInterp.notice.isNotEmpty) frameInterp.notice,
        if (hdrToneMap.notice.isNotEmpty) hdrToneMap.notice,
      ].join('；');
}

/// B322 (#6/#7): probes the live mpv kernel and applies the mapped
/// interpolation / HDR tone-mapping properties. Called at the end of
/// PlayerEnhance.applyTo so it wins over the legacy profile flags,
/// and on demand for a running player when the settings change.
class DisplayEnhance {
  DisplayEnhance._();

  static Player? _activePlayer;
  static String lastNotice = '';
  static KernelCapabilities? lastKernel;

  static void registerActivePlayer(Player player) => _activePlayer = player;

  static void unregisterActivePlayer(Player player) {
    if (identical(_activePlayer, player)) _activePlayer = null;
  }

  static DisplayEnhanceResult buildPlans(
    DisplayEnhanceSettings settings,
    KernelCapabilities kernel,
  ) {
    final frame = buildFrameInterpPlan(
      mode: settings.frameInterpMode,
      kernelSupports: kernel.frameInterp,
    );
    final hdr = buildHdrToneMapPlan(
      mode: settings.hdrToneMapMode,
      targetPeakNits: settings.hdrTargetPeakNits,
      kernelSupports: kernel.hdrToneMap,
    );
    final result = DisplayEnhanceResult(
      frameInterp: frame,
      hdrToneMap: hdr,
      kernel: kernel,
    );
    lastNotice = result.notice;
    lastKernel = kernel;
    if (result.degraded) {
      AnikumoLogger().w('DisplayEnhance: degraded — ${result.notice}');
    }
    return result;
  }

  static Future<KernelCapabilities> probeKernel(NativePlayer platform) async {
    final frameOk = await _probe(platform, 'interpolation');
    final hdrOk = await _probe(platform, 'tone-mapping');
    return KernelCapabilities(frameInterp: frameOk, hdrToneMap: hdrOk);
  }

  static Future<bool> _probe(NativePlayer platform, String name) async {
    try {
      final value = await platform.getProperty(name);
      return probePassed(readOk: true, value: value);
    } catch (_) {
      return false;
    }
  }

  static Future<void> writeProperties(
    NativePlayer platform,
    DisplayEnhanceResult result,
  ) async {
    final props = <String, String>{
      ...result.frameInterp.properties,
      ...result.hdrToneMap.properties,
    };
    for (final entry in props.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (e) {
        AnikumoLogger().w(
          'DisplayEnhance: property ${entry.key} rejected',
          error: e,
        );
      }
    }
  }

  static Future<DisplayEnhanceResult> applyToNative(
    NativePlayer platform,
  ) async {
    final kernel = await probeKernel(platform);
    final result = buildPlans(DisplayEnhanceSettings.read(), kernel);
    await writeProperties(platform, result);
    return result;
  }

  static Future<DisplayEnhanceResult> applyToPlayer(Player player) async {
    try {
      final platform = player.platform;
      if (platform is! NativePlayer) {
        return buildPlans(
          DisplayEnhanceSettings.read(),
          KernelCapabilities.none,
        );
      }
      await platform.waitForPlayerInitialization;
      final result = await applyToNative(platform);
      _activePlayer = player;
      return result;
    } catch (e) {
      AnikumoLogger().w('DisplayEnhance: apply failed', error: e);
      return buildPlans(
        DisplayEnhanceSettings.read(),
        KernelCapabilities.none,
      );
    }
  }

  static Future<DisplayEnhanceResult?> applyToActivePlayer() async {
    final player = _activePlayer;
    if (player == null) return null;
    return applyToPlayer(player);
  }
}
