import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// B362 (#55): danmaku quick phrases — a user-editable
/// list of favourite one-liners sent with one tap from
/// the player. Sending keeps the existing local-layer
/// semantics exactly (echo on screen + persist per
/// episode via LocalDanmakuStore); this file only owns
/// the phrase list. Nothing is sent to any server.

const int kDanmakuQuickPhraseMax = 24;
const int kDanmakuQuickPhraseLength = 100;

const List<String> kDanmakuQuickPhraseDefaults = [
  '前方高能',
  '名场面',
  '泪目',
  '爷青回',
  'awsl',
  '233333',
  '好耶',
  '完结撒花',
];

/// Clean a phrase list: trim, drop empties/overlong,
/// de-duplicate keeping order, cap the count. Pure.
List<String> cleanDanmakuQuickPhrases(Iterable<String> raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final item in raw) {
    final text = item.trim();
    if (text.isEmpty || text.length > kDanmakuQuickPhraseLength) continue;
    if (!seen.add(text)) continue;
    out.add(text);
    if (out.length >= kDanmakuQuickPhraseMax) break;
  }
  return out;
}

List<String> decodeDanmakuQuickPhrases(String raw) {
  if (raw.trim().isEmpty) return kDanmakuQuickPhraseDefaults;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return kDanmakuQuickPhraseDefaults;
    // An explicitly saved empty list stays empty (the
    // user deleted everything on purpose).
    return cleanDanmakuQuickPhrases([for (final e in decoded) e.toString()]);
  } catch (_) {
    return kDanmakuQuickPhraseDefaults;
  }
}

String encodeDanmakuQuickPhrases(List<String> phrases) =>
    jsonEncode(cleanDanmakuQuickPhrases(phrases));

/// Add [phrase] at the front; duplicates move to front
/// instead of doubling. Pure.
List<String> addDanmakuQuickPhrase(List<String> phrases, String phrase) {
  final text = phrase.trim();
  if (text.isEmpty) return phrases;
  return cleanDanmakuQuickPhrases([
    text,
    for (final p in phrases)
      if (p != text) p,
  ]);
}

List<String> removeDanmakuQuickPhrase(List<String> phrases, String phrase) => [
  for (final p in phrases)
    if (p != phrase) p,
];

/// Move the phrase at [from] to [to] (clamped). Pure.
List<String> moveDanmakuQuickPhrase(List<String> phrases, int from, int to) {
  if (from < 0 || from >= phrases.length) return phrases;
  final next = [...phrases];
  final item = next.removeAt(from);
  next.insert(to.clamp(0, next.length), item);
  return next;
}

abstract final class DanmakuQuickPhraseStore {
  static List<String> load() {
    try {
      return decodeDanmakuQuickPhrases(
        GStorage.getSetting(SettingsKeys.danmakuQuickPhrasesJson),
      );
    } catch (_) {
      return kDanmakuQuickPhraseDefaults;
    }
  }

  static Future<void> save(List<String> phrases) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.danmakuQuickPhrasesJson,
        encodeDanmakuQuickPhrases(phrases),
      );
    } catch (_) {}
  }
}
