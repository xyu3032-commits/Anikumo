import 'dart:convert';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';
import 'novel_vocabulary.dart';

/// B368 (#3): spaced-repetition scheduling for the
/// vocabulary book. Pure scheduling + codec; persistence
/// is one JSON setting keyed by the entry dedupe key, so
/// the vocabulary entries themselves stay untouched.

enum SrsGrade { known, fuzzy, forgot }

class SrsState {
  const SrsState({
    required this.intervalDays,
    required this.dueAtMs,
    required this.reviews,
    required this.lapses,
  });

  /// Current interval in days (0 = relearn today).
  final int intervalDays;
  final int dueAtMs;
  final int reviews;
  final int lapses;

  Map<String, Object> toJson() => {
    'i': intervalDays,
    'due': dueAtMs,
    'r': reviews,
    'l': lapses,
  };

  static SrsState? fromJson(dynamic value) {
    if (value is! Map) return null;
    // B375: a row whose fields are present but not
    // numeric (or that carries no scheduling data at
    // all) is a bad row, not a fresh state — returning
    // zeros here used to silently reset the word's
    // schedule on the next write.
    var sawNumeric = false;
    for (final key in const ['i', 'due', 'r', 'l']) {
      final field = value[key];
      if (field == null) continue;
      if (field is! num) return null;
      sawNumeric = true;
    }
    if (!sawNumeric) return null;
    int read(String key) => value[key] is num ? (value[key] as num).toInt() : 0;
    return SrsState(
      intervalDays: read('i').clamp(0, 365),
      dueAtMs: read('due'),
      reviews: read('r'),
      lapses: read('l'),
    );
  }
}

const int _dayMs = 24 * 60 * 60 * 1000;

/// Next state after grading. New words (no prior state)
/// start from a 1-day base. Pure.
SrsState srsNextState(SrsState? current, SrsGrade grade, int nowMs) {
  final base = current?.intervalDays ?? 1;
  final reviews = (current?.reviews ?? 0) + 1;
  final lapses = current?.lapses ?? 0;
  return switch (grade) {
    SrsGrade.known => () {
      final next = (base <= 1 ? 3 : (base * 2.2).round()).clamp(1, 365);
      return SrsState(
        intervalDays: next,
        dueAtMs: nowMs + next * _dayMs,
        reviews: reviews,
        lapses: lapses,
      );
    }(),
    SrsGrade.fuzzy => SrsState(
      intervalDays: 1,
      dueAtMs: nowMs + _dayMs,
      reviews: reviews,
      lapses: lapses,
    ),
    SrsGrade.forgot => SrsState(
      intervalDays: 0,
      // Relearn in 10 minutes, same session if still open.
      dueAtMs: nowMs + 10 * 60 * 1000,
      reviews: reviews,
      lapses: lapses + 1,
    ),
  };
}

/// Entries due for review at [nowMs]: never-reviewed words
/// are due immediately; reviewed words when their due
/// time passes. Oldest due first, new words last by
/// added time. Pure.
List<NovelVocabularyEntry> srsDueEntries(
  List<NovelVocabularyEntry> entries,
  Map<String, SrsState> states,
  int nowMs,
) {
  final due = <NovelVocabularyEntry>[];
  for (final entry in entries) {
    final state = states[entry.dedupeKey];
    if (state == null || state.dueAtMs <= nowMs) due.add(entry);
  }
  due.sort((a, b) {
    final sa = states[a.dedupeKey];
    final sb = states[b.dedupeKey];
    if (sa == null && sb == null) {
      return a.addedAtMs.compareTo(b.addedAtMs);
    }
    if (sa == null) return 1;
    if (sb == null) return -1;
    return sa.dueAtMs.compareTo(sb.dueAtMs);
  });
  return due;
}

/// Anki-importable TSV: word, context + source. Tabs and
/// newlines inside fields are flattened so one entry is
/// always one row. Pure.
String vocabAnkiTsv(List<NovelVocabularyEntry> entries) {
  String clean(String value) =>
      value.replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();
  return [
    for (final e in entries)
      [
        clean(e.word),
        clean(
          [
            if (e.context.isNotEmpty) e.context,
            if (e.bookTitle.isNotEmpty || e.chapterTitle.isNotEmpty)
              '— ${e.bookTitle} ${e.chapterTitle}'.trim(),
          ].join(' '),
        ),
      ].join('\t'),
  ].join('\n');
}

abstract final class VocabSrs {
  /// Reserved key under which a wholly unreadable store
  /// document is preserved verbatim on the next write
  /// instead of being overwritten (B375).
  static const corruptBackupKey = '__corrupt_backup__';

  static Map<String, SrsState> decode(String raw) => decodeRich(raw).states;

  /// B375: per-row isolation. Malformed rows are kept
  /// raw in badRows and written back verbatim; a wholly
  /// unreadable document is preserved under
  /// [corruptBackupKey]. One damaged row no longer
  /// discards every word's schedule.
  static ({Map<String, SrsState> states, Map<String, dynamic> badRows})
  decodeRich(String raw) {
    final states = <String, SrsState>{};
    final badRows = <String, dynamic>{};
    if (raw.trim().isEmpty) return (states: states, badRows: badRows);
    final Object? data;
    try {
      data = jsonDecode(raw);
    } catch (_) {
      badRows[corruptBackupKey] = raw;
      return (states: states, badRows: badRows);
    }
    if (data is! Map) {
      badRows[corruptBackupKey] = raw;
      return (states: states, badRows: badRows);
    }
    for (final entry in data.entries) {
      final key = entry.key.toString();
      if (key == corruptBackupKey) {
        badRows[key] = entry.value;
        continue;
      }
      final parsed = SrsState.fromJson(entry.value);
      if (parsed == null) {
        badRows[key] = entry.value;
      } else {
        states[key] = parsed;
      }
    }
    return (states: states, badRows: badRows);
  }

  static String encode(Map<String, SrsState> states) =>
      encodeRich(states, const {});

  static String encodeRich(
    Map<String, SrsState> states,
    Map<String, dynamic> badRows,
  ) => jsonEncode({
    for (final e in badRows.entries) e.key: e.value,
    for (final e in states.entries) e.key: e.value.toJson(),
  });

  static Map<String, SrsState> all() =>
      decode(readSettingOrDefault(SettingsKeys.vocabSrsJson));

  static Future<void> _writes = Future<void>.value();

  static Future<void> grade(String dedupeKey, SrsGrade grade, {int? nowMs}) {
    final write = _writes.then((_) async {
      final rich = decodeRich(readSettingOrDefault(SettingsKeys.vocabSrsJson));
      final states = {...rich.states};
      // Grading a word whose stored row was malformed
      // replaces that row with a real schedule; every
      // other bad row survives the write.
      final badRows = {...rich.badRows}..remove(dedupeKey);
      states[dedupeKey] = srsNextState(
        states[dedupeKey],
        grade,
        nowMs ?? DateTime.now().millisecondsSinceEpoch,
      );
      await GStorage.putSetting(
        SettingsKeys.vocabSrsJson,
        encodeRich(states, badRows),
      );
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
