import 'dart:convert';

import 'package:anikumo/services/player/audio_eq.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 312 (#16): equalizer presets — built-in curves,
/// named custom presets, and shareable text codes
/// (`anikumo-eq:` + base64 JSON, also QR-encodable).
class EqPreset {
  const EqPreset({required this.name, required this.gains});

  final String name;

  /// 5 band gains in dB, same bands as [AudioEqSettings].
  final List<double> gains;

  Map<String, Object?> toJson() => {'n': name, 'g': gains};

  static EqPreset? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['n'];
    final raw = json['g'];
    if (name is! String || name.trim().isEmpty || raw is! List) return null;
    final gains = <double>[
      for (var i = 0; i < AudioEqSettings.bandFrequencies.length; i++)
        if (i < raw.length && raw[i] is num)
          (raw[i] as num).toDouble().clamp(-12, 12)
        else
          0,
    ];
    return EqPreset(name: name.trim(), gains: gains);
  }

  String encodeShareCode() =>
      'anikumo-eq:${base64UrlEncode(utf8.encode(jsonEncode(toJson())))}';

  static EqPreset? decodeShareCode(String code) {
    final trimmed = code.trim();
    if (!trimmed.startsWith('anikumo-eq:')) return null;
    try {
      final json = jsonDecode(
        utf8.decode(base64Url.decode(trimmed.substring('anikumo-eq:'.length))),
      );
      return fromJson(json);
    } catch (_) {
      return null;
    }
  }
}

abstract final class EqPresetLibrary {
  static const List<EqPreset> builtins = [
    EqPreset(name: '平直', gains: [0, 0, 0, 0, 0]),
    EqPreset(name: '低音增强', gains: [6, 4, 1, 0, 0]),
    EqPreset(name: '人声清晰', gains: [-2, 0, 3, 4, 1]),
    EqPreset(name: '夜间模式', gains: [-4, -2, 0, -1, -3]),
    EqPreset(name: '摇滚', gains: [5, 2, -1, 2, 5]),
    EqPreset(name: '古典', gains: [3, 1, 0, 1, 3]),
  ];

  static List<EqPreset> loadCustom() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.eqPresetsJson);
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final e in decoded) ?EqPreset.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveCustom(List<EqPreset> presets) =>
      GStorage.putSetting(
        SettingsKeys.eqPresetsJson,
        jsonEncode([for (final p in presets) p.toJson()]),
      );

  /// Adds or replaces a custom preset by name.
  static Future<List<EqPreset>> upsert(EqPreset preset) async {
    final next = [
      for (final p in loadCustom())
        if (p.name != preset.name) p,
      preset,
    ];
    await saveCustom(next);
    return next;
  }

  static Future<List<EqPreset>> remove(String name) async {
    final next = [
      for (final p in loadCustom())
        if (p.name != name) p,
    ];
    await saveCustom(next);
    return next;
  }
}
