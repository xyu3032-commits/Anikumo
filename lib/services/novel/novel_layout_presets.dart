import 'dart:convert';

import 'package:anikumo/services/novel/novel_reader_layout.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B364 (#62): novel layout presets — one tap applies a
/// whole set (paper theme/background, font size, line
/// height, paragraph spacing, font family). Built-ins
/// plus user-saved customs; applying writes the existing
/// reader setting keys, so every other surface (settings
/// sliders, eye-care) keeps working on the same values.
class NovelLayoutPreset {
  const NovelLayoutPreset({
    required this.id,
    required this.name,
    required this.themeId,
    required this.fontSize,
    required this.lineHeight,
    required this.paragraphSpacing,
    this.fontFamily = '',
    this.builtin = false,
  });

  final String id;
  final String name;

  /// NovelReaderTheme id ('' = follow app theme).
  final String themeId;
  final double fontSize;
  final double lineHeight;
  final double paragraphSpacing;

  /// Imported-font family; '' = system default. A family
  /// that no longer exists resolves to default on load.
  final String fontFamily;
  final bool builtin;

  NovelLayoutPreset copyWith({String? id, String? name}) => NovelLayoutPreset(
    id: id ?? this.id,
    name: name ?? this.name,
    themeId: themeId,
    fontSize: fontSize,
    lineHeight: lineHeight,
    paragraphSpacing: paragraphSpacing,
    fontFamily: fontFamily,
    builtin: builtin,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'theme': themeId,
    'size': fontSize,
    'line': lineHeight,
    'para': paragraphSpacing,
    'font': fontFamily,
  };

  static NovelLayoutPreset? fromJson(dynamic value) {
    if (value is! Map) return null;
    final id = value['id']?.toString() ?? '';
    final name = value['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty || id.startsWith('builtin-')) return null;
    double numOf(String key, double fallback) {
      final raw = value[key];
      return raw is num && raw.isFinite ? raw.toDouble() : fallback;
    }

    return NovelLayoutPreset(
      id: id,
      name: name.length > 24 ? name.substring(0, 24) : name,
      themeId: value['theme']?.toString() ?? '',
      fontSize: numOf('size', 17).clamp(12, 30).toDouble(),
      lineHeight: clampNovelLineHeight(numOf('line', 1.85)),
      paragraphSpacing: clampNovelParagraphSpacing(numOf('para', 14)),
      fontFamily: value['font']?.toString() ?? '',
    );
  }
}

const List<NovelLayoutPreset> kNovelLayoutBuiltins = [
  NovelLayoutPreset(
    id: 'builtin-comfort',
    name: '舒适纸黄',
    themeId: 'paper',
    fontSize: 17,
    lineHeight: 1.85,
    paragraphSpacing: 14,
    builtin: true,
  ),
  NovelLayoutPreset(
    id: 'builtin-compact',
    name: '紧凑速读',
    themeId: '',
    fontSize: 15,
    lineHeight: 1.5,
    paragraphSpacing: 6,
    builtin: true,
  ),
  NovelLayoutPreset(
    id: 'builtin-large',
    name: '大字护眼',
    themeId: 'eye',
    fontSize: 20,
    lineHeight: 2.0,
    paragraphSpacing: 20,
    builtin: true,
  ),
  NovelLayoutPreset(
    id: 'builtin-night',
    name: '夜间沉浸',
    themeId: 'night',
    fontSize: 17,
    lineHeight: 1.9,
    paragraphSpacing: 16,
    builtin: true,
  ),
];

List<NovelLayoutPreset> decodeNovelLayoutPresets(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      final seen = <String>{};
      return [
        for (final e in decoded)
          if (NovelLayoutPreset.fromJson(e) case final preset?)
            if (seen.add(preset.id)) preset,
      ].take(12).toList();
    }
  } catch (_) {}
  return const [];
}

String encodeNovelLayoutPresets(List<NovelLayoutPreset> presets) =>
    jsonEncode([for (final p in presets.take(12)) p.toJson()]);

abstract final class NovelLayoutPresetStore {
  static List<NovelLayoutPreset> customs() => decodeNovelLayoutPresets(
    readSettingOrDefault(SettingsKeys.novelLayoutPresetsJson),
  );

  static List<NovelLayoutPreset> all() => [
    ...kNovelLayoutBuiltins,
    ...customs(),
  ];

  static String get activeId =>
      readSettingOrDefault(SettingsKeys.novelLayoutPresetActiveId);

  /// Current reader values as a preset draft (for saving).
  static NovelLayoutPreset currentAsPreset(String name) => NovelLayoutPreset(
    id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
    name: name.trim(),
    themeId: readSettingOrDefault(SettingsKeys.novelReaderTheme),
    fontSize: readSettingOrDefault(SettingsKeys.novelFontSize),
    lineHeight: effectiveNovelLineHeight(
      override: readSettingOrDefault(SettingsKeys.novelLineHeight),
      preset: 1.85,
    ),
    paragraphSpacing: effectiveNovelParagraphSpacing(
      readSettingOrDefault(SettingsKeys.novelParagraphSpacing),
    ),
    fontFamily: readSettingOrDefault(SettingsKeys.novelFontFamily),
  );

  static Future<void> apply(NovelLayoutPreset preset) async {
    await GStorage.putSetting(SettingsKeys.novelReaderTheme, preset.themeId);
    await GStorage.putSetting(SettingsKeys.novelFontSize, preset.fontSize);
    await GStorage.putSetting(SettingsKeys.novelLineHeight, preset.lineHeight);
    await GStorage.putSetting(
      SettingsKeys.novelParagraphSpacing,
      preset.paragraphSpacing,
    );
    await GStorage.putSetting(SettingsKeys.novelFontFamily, preset.fontFamily);
    await GStorage.putSetting(
      SettingsKeys.novelLayoutPresetActiveId,
      preset.id,
    );
  }

  static Future<void> saveCustom(NovelLayoutPreset preset) async {
    final list = customs();
    if (list.length >= 12) return;
    await GStorage.putSetting(
      SettingsKeys.novelLayoutPresetsJson,
      encodeNovelLayoutPresets([...list, preset]),
    );
  }

  static Future<void> deleteCustom(String id) async {
    await GStorage.putSetting(
      SettingsKeys.novelLayoutPresetsJson,
      encodeNovelLayoutPresets([
        for (final p in customs())
          if (p.id != id) p,
      ]),
    );
    if (activeId == id) {
      await GStorage.putSetting(SettingsKeys.novelLayoutPresetActiveId, '');
    }
  }
}
