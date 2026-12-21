import 'dart:convert';

/// Batch 315 (#35): 小说朗读多音色 presets.
///
/// A preset is a rate/pitch pair plus voice-name hints:
/// system engines name their voices freely, so a preset
/// first looks for an engine voice whose name/locale
/// matches its hints (e.g. a female zh voice) and only
/// falls back to pitch-shifting the default voice when
/// none matches. The UI says which lane applied — a
/// pitch-shifted default is not sold as a real voice.

class TtsVoicePreset {
  const TtsVoicePreset({
    required this.id,
    required this.label,
    required this.rate,
    required this.pitch,
    this.voiceHints = const [],
  });

  final String id;

  /// Chinese source label (i18n key).
  final String label;
  final double rate;
  final double pitch;

  /// Lowercase substrings matched against voice
  /// name + locale.
  final List<String> voiceHints;
}

const ttsVoicePresets = <TtsVoicePreset>[
  TtsVoicePreset(id: 'standard', label: '标准', rate: 1.0, pitch: 1.0),
  TtsVoicePreset(
    id: 'male',
    label: '男声',
    rate: 0.95,
    pitch: 0.85,
    voiceHints: ['male', 'man', '男', 'kangkang', 'yunyang', 'yunxi'],
  ),
  TtsVoicePreset(
    id: 'female',
    label: '女声',
    rate: 1.0,
    pitch: 1.15,
    voiceHints: ['female', 'woman', '女', 'xiaoxiao', 'xiaoyi', 'huihui'],
  ),
  TtsVoicePreset(
    id: 'child',
    label: '童声',
    rate: 1.05,
    pitch: 1.45,
    voiceHints: ['child', 'kid', '童', 'xiaoyou'],
  ),
  TtsVoicePreset(
    id: 'announcer',
    label: '播音腔',
    rate: 0.9,
    pitch: 0.95,
    voiceHints: ['announcer', 'news', '播音', 'yunze'],
  ),
  TtsVoicePreset(id: 'soothing', label: '舒缓', rate: 0.8, pitch: 0.9),
  TtsVoicePreset(id: 'brisk', label: '明快', rate: 1.25, pitch: 1.1),
];

TtsVoicePreset? ttsPresetById(String id) {
  for (final preset in ttsVoicePresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// Picks the engine voice matching [preset]'s hints, or
/// '' when none match (caller keeps the default voice
/// and the preset's pitch does the work). Pure.
String matchPresetVoice(
  TtsVoicePreset preset,
  List<Map<String, String>> voices,
) {
  if (preset.voiceHints.isEmpty) return '';
  for (final voice in voices) {
    final haystack =
        '${voice['name'] ?? ''} ${voice['locale'] ?? ''}'.toLowerCase();
    for (final hint in preset.voiceHints) {
      if (haystack.contains(hint)) return voice['name'] ?? '';
    }
  }
  return '';
}

/// Per-book voice map codec (storageKey -> voice name,
/// '' entries dropped). Pure.
abstract final class TtsVoiceByBookCodec {
  static Map<String, String> decode(String raw) {
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is String && (entry.value as String).isNotEmpty)
            entry.key.toString(): entry.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  static String encode(Map<String, String> map) => jsonEncode({
        for (final entry in map.entries)
          if (entry.value.isNotEmpty) entry.key: entry.value,
      });

  static Map<String, String> withVoice(
    Map<String, String> map,
    String storageKey,
    String voiceName,
  ) {
    final next = {...map};
    if (voiceName.isEmpty) {
      next.remove(storageKey);
    } else {
      next[storageKey] = voiceName;
    }
    return next;
  }
}
