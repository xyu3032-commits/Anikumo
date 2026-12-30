import 'dart:convert';

import 'voice_command.dart';

/// B393 (#22): user-defined voice phrases.
///
/// A phrase the user picks ("开饭了") maps to one
/// player action and wins over the built-in parser,
/// so a custom phrase can also override a built-in
/// meaning. Stored as one JSON object
/// {phrase: actionName}; corrupt entries are dropped
/// on decode instead of breaking voice control.
abstract final class VoicePhrases {
  static const maxPhrases = 50;
  static const maxPhraseLength = 40;

  /// Actions a phrase may trigger (unknown excluded;
  /// setSpeed phrases use the number spoken in the
  /// same utterance, seek phrases the spoken amount).
  static const actions = <VoiceCommandType>[
    VoiceCommandType.play,
    VoiceCommandType.pause,
    VoiceCommandType.togglePlay,
    VoiceCommandType.seekForward,
    VoiceCommandType.seekBackward,
    VoiceCommandType.nextEpisode,
    VoiceCommandType.previousEpisode,
    VoiceCommandType.setSpeed,
    VoiceCommandType.toggleDanmaku,
    VoiceCommandType.toggleFullscreen,
    VoiceCommandType.volumeUp,
    VoiceCommandType.volumeDown,
    VoiceCommandType.mute,
  ];

  static VoiceCommandType? actionNamed(String? name) {
    for (final action in actions) {
      if (action.name == name) return action;
    }
    return null;
  }

  /// Normalizes for matching/storage: trim, drop
  /// punctuation and spaces, lowercase ASCII.
  static String normalizePhrase(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s。．!！?？,，、;；:：]'), '')
      .trim();

  static bool isValidPhrase(String raw) {
    final phrase = normalizePhrase(raw);
    return phrase.isNotEmpty && phrase.length <= maxPhraseLength;
  }

  static Map<String, String> decode(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, String>{};
      for (final entry in decoded.entries) {
        final phrase = normalizePhrase(entry.key.toString());
        final action = entry.value.toString();
        if (!isValidPhrase(phrase) || actionNamed(action) == null) {
          continue;
        }
        result[phrase] = action;
        if (result.length >= maxPhrases) break;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static String encode(Map<String, String> phrases) =>
      jsonEncode(decode(jsonEncode(phrases)));

  /// Adds/replaces one phrase; returns the new map.
  /// Invalid phrase/action leaves the map unchanged.
  static Map<String, String> upsert(
    Map<String, String> phrases,
    String phrase,
    VoiceCommandType action,
  ) {
    final key = normalizePhrase(phrase);
    if (!isValidPhrase(key) || !actions.contains(action)) {
      return Map.of(phrases);
    }
    final next = Map<String, String>.of(phrases);
    if (!next.containsKey(key) && next.length >= maxPhrases) {
      return next;
    }
    next[key] = action.name;
    return next;
  }

  static Map<String, String> remove(
    Map<String, String> phrases,
    String phrase,
  ) => Map<String, String>.of(phrases)..remove(normalizePhrase(phrase));

  /// Longest custom phrase contained in [utterance]
  /// wins (so "打开弹幕" beats a shorter "弹幕" the
  /// user also defined). Null when none matches.
  static VoiceCommand? match(String utterance, Map<String, String> phrases) {
    final text = normalizePhrase(utterance);
    if (text.isEmpty || phrases.isEmpty) return null;
    String? best;
    for (final phrase in phrases.keys) {
      if (phrase.isNotEmpty && text.contains(phrase)) {
        if (best == null || phrase.length > best.length) best = phrase;
      }
    }
    if (best == null) return null;
    final action = actionNamed(phrases[best]);
    if (action == null) return null;
    return VoiceCommand(
      action,
      seconds:
          action == VoiceCommandType.seekForward ||
              action == VoiceCommandType.seekBackward
          ? parseSeekSeconds(utterance)
          : null,
      speed: action == VoiceCommandType.setSpeed
          ? _spokenSpeed(utterance)
          : null,
      raw: utterance.trim(),
    );
  }

  static double? _spokenSpeed(String utterance) {
    final match = RegExp(
      r'([0-9]+(?:\.[0-9]+)?)',
    ).firstMatch(utterance.toLowerCase());
    final speed = match == null ? null : double.tryParse(match.group(1)!);
    return speed != null && speed >= 0.25 && speed <= 4 ? speed : null;
  }
}

/// Custom phrases first, built-in parser otherwise.
VoiceCommand parseVoiceCommandWithPhrases(
  String rawText,
  Map<String, String> phrases,
) => VoicePhrases.match(rawText, phrases) ?? parseVoiceCommand(rawText);
