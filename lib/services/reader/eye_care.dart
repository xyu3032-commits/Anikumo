import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B359 (#41): reading eye-care mode for manga/novel readers.
///
/// A warm tint + extra dim overlay drawn above the page (below
/// chrome is impossible without touching every reader stack, so
/// the overlay is pointer-transparent and sits over content).
/// "Brightness floor breakthrough" is the extra dim: it darkens
/// below what the system brightness slider alone reaches, since
/// it multiplies the rendered page. It does not change the OS
/// backlight — stated in the UI.
///
/// Schedule: when enabled, the filter only applies inside the
/// [startHour, endHour) window; windows may wrap past midnight
/// (e.g. 21 → 7). Equal start/end means all day.
class EyeCareConfig {
  const EyeCareConfig({
    required this.enabled,
    required this.scheduleEnabled,
    required this.startHour,
    required this.endHour,
    required this.warmth,
    required this.extraDim,
  });

  final bool enabled;
  final bool scheduleEnabled;
  final int startHour;
  final int endHour;

  /// 0..1 warm tint strength.
  final double warmth;

  /// 0..0.6 additional black overlay alpha.
  final double extraDim;

  static EyeCareConfig load() => EyeCareConfig(
    enabled: readSettingOrDefault(SettingsKeys.eyeCareEnabled),
    scheduleEnabled: readSettingOrDefault(SettingsKeys.eyeCareSchedule),
    startHour: clampEyeCareHour(
      readSettingOrDefault(SettingsKeys.eyeCareStartHour),
    ),
    endHour: clampEyeCareHour(
      readSettingOrDefault(SettingsKeys.eyeCareEndHour),
    ),
    warmth: clampEyeCareWarmth(
      readSettingOrDefault(SettingsKeys.eyeCareWarmth),
    ),
    extraDim: clampEyeCareDim(readSettingOrDefault(SettingsKeys.eyeCareDim)),
  );

  Future<void> save() async {
    await GStorage.putSetting(SettingsKeys.eyeCareEnabled, enabled);
    await GStorage.putSetting(SettingsKeys.eyeCareSchedule, scheduleEnabled);
    await GStorage.putSetting(
      SettingsKeys.eyeCareStartHour,
      clampEyeCareHour(startHour),
    );
    await GStorage.putSetting(
      SettingsKeys.eyeCareEndHour,
      clampEyeCareHour(endHour),
    );
    await GStorage.putSetting(
      SettingsKeys.eyeCareWarmth,
      clampEyeCareWarmth(warmth),
    );
    await GStorage.putSetting(
      SettingsKeys.eyeCareDim,
      clampEyeCareDim(extraDim),
    );
  }

  EyeCareConfig copyWith({
    bool? enabled,
    bool? scheduleEnabled,
    int? startHour,
    int? endHour,
    double? warmth,
    double? extraDim,
  }) => EyeCareConfig(
    enabled: enabled ?? this.enabled,
    scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
    startHour: startHour ?? this.startHour,
    endHour: endHour ?? this.endHour,
    warmth: warmth ?? this.warmth,
    extraDim: extraDim ?? this.extraDim,
  );

  bool activeAt(DateTime now) => eyeCareActiveAt(
    enabled: enabled,
    scheduleEnabled: scheduleEnabled,
    startHour: startHour,
    endHour: endHour,
    hour: now.hour,
  );
}

int clampEyeCareHour(int hour) => hour.clamp(0, 23);

double clampEyeCareWarmth(double v) =>
    v.isNaN ? 0.5 : v.clamp(0.0, 1.0).toDouble();

double clampEyeCareDim(double v) =>
    v.isNaN ? 0.15 : v.clamp(0.0, 0.4).toDouble();

/// Pure schedule decision. Window is [start, end); wraps past
/// midnight when start > end; start == end means all day.
bool eyeCareInWindow(int hour, int startHour, int endHour) {
  final h = clampEyeCareHour(hour);
  final s = clampEyeCareHour(startHour);
  final e = clampEyeCareHour(endHour);
  if (s == e) return true;
  if (s < e) return h >= s && h < e;
  return h >= s || h < e;
}

bool eyeCareActiveAt({
  required bool enabled,
  required bool scheduleEnabled,
  required int startHour,
  required int endHour,
  required int hour,
}) {
  if (!enabled) return false;
  if (!scheduleEnabled) return true;
  return eyeCareInWindow(hour, startHour, endHour);
}

/// Warm overlay alpha for [warmth]: capped so text stays legible.
double eyeCareWarmAlpha(double warmth) =>
    (clampEyeCareWarmth(warmth) * 0.32).clamp(0.0, 0.32).toDouble();
