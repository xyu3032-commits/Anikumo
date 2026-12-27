import 'dart:convert';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 329 (#20): viewing mood log.
///
/// After an episode/film the viewer can tag how it felt
/// (preset mood + one line), stored locally per work and
/// episode. The detail page shows the mood trajectory
/// (chronological list + average score). Pure codec/list
/// logic for tests, thin storage wrappers for the app,
/// mirroring WatchNotes.
class MoodPreset {
  final String id;

  /// Chinese source string, translated via S.t at use.
  final String label;

  /// -2..2 valence for the trajectory summary.
  final int score;

  const MoodPreset(this.id, this.label, this.score);
}

const List<MoodPreset> kMoodPresets = [
  MoodPreset('moved', '感动', 2),
  MoodPreset('happy', '开心', 2),
  MoodPreset('excited', '热血', 1),
  MoodPreset('calm', '平静', 0),
  MoodPreset('tense', '紧张', -1),
  MoodPreset('sad', '难过', -1),
  MoodPreset('angry', '生气', -2),
  MoodPreset('bored', '无聊', -2),
];

MoodPreset? moodPresetById(String id) {
  for (final preset in kMoodPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

class MoodEntry {
  final String id;
  final String workKey;
  final String workTitle;
  final String episodeLabel;
  final String moodId;
  final String note;
  final int createdMs;

  const MoodEntry({
    required this.id,
    required this.workKey,
    required this.workTitle,
    required this.episodeLabel,
    required this.moodId,
    required this.note,
    required this.createdMs,
  });

  int get score => moodPresetById(moodId)?.score ?? 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'wk': workKey,
    'wt': workTitle,
    'ep': episodeLabel,
    'm': moodId,
    'n': note,
    'at': createdMs,
  };

  static MoodEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final workKey = json['wk']?.toString() ?? '';
    final moodId = json['m']?.toString() ?? '';
    if (workKey.isEmpty || moodPresetById(moodId) == null) return null;
    return MoodEntry(
      id: json['id']?.toString() ?? '',
      workKey: workKey,
      workTitle: json['wt']?.toString() ?? '',
      episodeLabel: json['ep']?.toString() ?? '',
      moodId: moodId,
      note: json['n']?.toString() ?? '',
      createdMs: (json['at'] as num?)?.toInt() ?? 0,
    );
  }
}

/// B349 (#3): whether finishing an episode should pop the
/// mood-record sheet. Only when the user left the prompt on,
/// the episode actually finished (completed, or switched away
/// after watching at least [moodPromptWatchedRatio] of it),
/// this episode was not already prompted in this session, and
/// focus mode is not suppressing popups.
const double moodPromptWatchedRatio = 0.9;

bool shouldPromptMood({
  required bool promptEnabled,
  required bool completed,
  required double watchedRatio,
  required bool alreadyPrompted,
  required bool focusActive,
}) {
  if (!promptEnabled || alreadyPrompted || focusActive) return false;
  if (completed) return true;
  return watchedRatio.isFinite && watchedRatio >= moodPromptWatchedRatio;
}

/// B349 (#3): per-episode prompt de-dupe key for one session.
String moodPromptKey(String workKey, String episodeLabel) =>
    '$workKey|$episodeLabel';

abstract final class MoodLog {
  static const int maxEntries = 2000;

  static List<MoodEntry> decodeAll(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final item in decoded) ?MoodEntry.fromJson(item)];
      }
    } catch (_) {}
    return const [];
  }

  static String encodeAll(List<MoodEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);

  /// Trajectory for one work, oldest first.
  static List<MoodEntry> trajectory(List<MoodEntry> entries, String workKey) {
    final mine = [
      for (final e in entries)
        if (e.workKey == workKey) e,
    ];
    mine.sort((a, b) => a.createdMs.compareTo(b.createdMs));
    return mine;
  }

  /// Mean valence -2..2, null when no entries.
  static double? averageScore(List<MoodEntry> entries) {
    if (entries.isEmpty) return null;
    final sum = entries.fold<int>(0, (acc, e) => acc + e.score);
    return sum / entries.length;
  }

  /// Most frequent mood id, null when empty.
  static String? dominantMood(List<MoodEntry> entries) {
    if (entries.isEmpty) return null;
    final counts = <String, int>{};
    for (final e in entries) {
      counts[e.moodId] = (counts[e.moodId] ?? 0) + 1;
    }
    return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  // ---- storage wrappers ----

  static List<MoodEntry> all() {
    try {
      return decodeAll(GStorage.getSetting(SettingsKeys.moodLogJson));
    } catch (_) {
      return const [];
    }
  }

  static bool promptEnabled() {
    try {
      return GStorage.getSetting(SettingsKeys.moodPromptEnabled);
    } catch (_) {
      return true;
    }
  }

  static Future<void> setPromptEnabled(bool value) =>
      GStorage.putSetting(SettingsKeys.moodPromptEnabled, value);

  static Future<MoodEntry> add({
    required String workKey,
    required String workTitle,
    required String episodeLabel,
    required String moodId,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = MoodEntry(
      id: '$now-$moodId',
      workKey: workKey,
      workTitle: workTitle,
      episodeLabel: episodeLabel,
      moodId: moodId,
      note: note.trim(),
      createdMs: now,
    );
    final entries = [...all(), entry];
    await GStorage.putSetting(
      SettingsKeys.moodLogJson,
      encodeAll(
        entries.length > maxEntries
            ? entries.sublist(entries.length - maxEntries)
            : entries,
      ),
    );
    return entry;
  }

  static Future<void> remove(String id) => GStorage.putSetting(
    SettingsKeys.moodLogJson,
    encodeAll([
      for (final e in all())
        if (e.id != id) e,
    ]),
  );
}
