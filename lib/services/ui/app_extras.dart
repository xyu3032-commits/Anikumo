import 'dart:convert';
import 'package:anikumo/utils/async_serial_queue.dart';
import 'package:anikumo/services/storage/safe_settings.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/services/manga/manga_extras.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/privacy/privacy_space.dart'
    show pinLockoutForLevel, pinMaxFailures;
import 'package:anikumo/services/storage/storage.dart';

/// Batch 15 "big features" service layer: scheduled dark mode,
/// per-anime playback speed, title filtering, saved searches,
/// PIN lock, smooth mode and history CSV export. Decision logic
/// is pure where it can be and unit-tested.

// ── Scheduled dark (G4) ──────────────────────────────────────

/// Night window for the scheduled dark mode: 21:00 → 06:00.
bool isScheduledDark(DateTime now) => now.hour >= 21 || now.hour < 6;

/// B379 （中）: when the scheduled-dark window next flips
/// (06:00 or 21:00), so the app can re-theme at the
/// boundary instead of whenever it next rebuilds.
DateTime nextScheduledDarkBoundary(DateTime now) {
  final today6 = DateTime(now.year, now.month, now.day, 6);
  final today21 = DateTime(now.year, now.month, now.day, 21);
  if (now.isBefore(today6)) return today6;
  if (now.isBefore(today21)) return today21;
  return DateTime(now.year, now.month, now.day + 1, 6);
}

// ── Per-anime playback speed (G6) ────────────────────────────

class PerAnimePlayStore {
  PerAnimePlayStore._();

  static final _writes = AsyncSerialQueue();

  static Map<String, double> _load() {
    final raw = readSettingOrDefault(SettingsKeys.perAnimePlayJson);
    if (raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.value is num && validSpeed((e.value as num).toDouble()))
            e.key.toString(): (e.value as num).toDouble(),
      };
    } catch (_) {
      return const {};
    }
  }

  static bool get enabled =>
      readSettingOrDefault(SettingsKeys.rememberWorkSpeed);

  static bool validSpeed(double speed) => speed.isFinite && speed > 0;

  static double resolveSpeed({
    double? remembered,
    required double global,
    required bool enabled,
  }) => enabled && remembered != null && validSpeed(remembered)
      ? remembered
      : (validSpeed(global) ? global : 1.0);

  static double initialSpeedFor(int bangumiId) => resolveSpeed(
    remembered: speedFor(bangumiId),
    global: readSettingOrDefault(SettingsKeys.defaultPlaySpeed),
    enabled: enabled,
  );

  static double? speedFor(int bangumiId) {
    if (!enabled || bangumiId <= 0) return null;
    return _load()[bangumiId.toString()];
  }

  static Future<void> saveSpeed(int bangumiId, double speed) => _writes.run(
    () async {
      if (!enabled || bangumiId <= 0 || !validSpeed(speed)) return;
      final map = {..._load(), bangumiId.toString(): speed};
      await GStorage.putSetting(SettingsKeys.perAnimePlayJson, jsonEncode(map));
    },
  );
}

// ── Title keyword filter (G7) ────────────────────────────────

class TitleFilterStore {
  TitleFilterStore._();

  static List<String> loadKeywords() {
    final raw = GStorage.getSetting(SettingsKeys.titleFilterJson);
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final e in decoded) e.toString()];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveKeywords(List<String> keywords) {
    return GStorage.putSetting(
      SettingsKeys.titleFilterJson,
      jsonEncode(keywords),
    );
  }
}

/// True when [title] contains any non-empty keyword
/// (case-insensitive).
bool titleBlocked(String title, List<String> keywords) {
  final lower = title.toLowerCase();
  for (final keyword in keywords) {
    final needle = keyword.trim().toLowerCase();
    if (needle.isNotEmpty && lower.contains(needle)) return true;
  }
  return false;
}

// ── Saved anime searches (G8) ────────────────────────────────

class SavedSearchStore {
  SavedSearchStore._();

  static List<String> load() {
    final raw = GStorage.getSetting(SettingsKeys.savedAnimeSearchesJson);
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final e in decoded) e.toString()];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> add(String keyword) async {
    final next = addKeywordToHistory(load(), keyword);
    await GStorage.putSetting(
      SettingsKeys.savedAnimeSearchesJson,
      jsonEncode(next),
    );
  }

  static Future<void> remove(String keyword) async {
    final next = [
      for (final k in load())
        if (k != keyword) k,
    ];
    await GStorage.putSetting(
      SettingsKeys.savedAnimeSearchesJson,
      jsonEncode(next),
    );
  }
}

// ── PIN app lock (G10) ───────────────────────────────────────

class PinLock {
  PinLock._();

  /// Session-scoped: once unlocked, stays unlocked until the
  /// process restarts.
  static bool unlockedThisSession = false;

  static String hashPin(String pin) =>
      sha256.convert(utf8.encode('anikumo-pin:$pin')).toString();

  static bool get isEnabled =>
      GStorage.getSetting(SettingsKeys.pinLockHash).isNotEmpty;

  static bool verify(String pin) {
    if (lockRemainingSeconds() > 0) return false;
    final stored = GStorage.getSetting(SettingsKeys.pinLockHash);
    return stored.isNotEmpty && stored == hashPin(pin);
  }

  // B375: attempt limiter. [verify] is probed at every
  // plausible PIN length by the pad, so failures are
  // registered explicitly by callers only on a definitive
  // wrong entry (full-length mismatch / submitted change).
  // State persists in its own setting so a restart does
  // not reset the wait.
  static ({int fails, int level, int untilMs}) _attempts() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.pinAttemptStateJson);
      if (raw.isEmpty) return (fails: 0, level: 0, untilMs: 0);
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return (
        fails: (j['fails'] as num?)?.toInt() ?? 0,
        level: (j['level'] as num?)?.toInt() ?? 0,
        untilMs: (j['untilMs'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return (fails: 0, level: 0, untilMs: 0);
    }
  }

  static void _saveAttempts(int fails, int level, int untilMs) {
    GStorage.putSetting(
      SettingsKeys.pinAttemptStateJson,
      jsonEncode({'fails': fails, 'level': level, 'untilMs': untilMs}),
    );
  }

  static int lockRemainingSeconds({DateTime? now}) {
    final until = _attempts().untilMs;
    if (until <= 0) return 0;
    final left =
        until - (now ?? DateTime.now()).millisecondsSinceEpoch;
    return left <= 0 ? 0 : (left / 1000).ceil();
  }

  static void registerFailure() {
    final a = _attempts();
    if (lockRemainingSeconds() > 0) return;
    final fails = a.fails + 1;
    if (fails >= pinMaxFailures) {
      _saveAttempts(
        0,
        a.level + 1,
        DateTime.now()
            .add(pinLockoutForLevel(a.level))
            .millisecondsSinceEpoch,
      );
    } else {
      _saveAttempts(fails, a.level, 0);
    }
  }

  static void registerSuccess() => _saveAttempts(0, 0, 0);

  static Future<void> setPin(String pin) {
    registerSuccess();
    unlockedThisSession = true;
    return GStorage.putSetting(SettingsKeys.pinLockHash, hashPin(pin));
  }

  static Future<void> clear() {
    unlockedThisSession = false;
    return GStorage.putSetting(SettingsKeys.pinLockHash, '');
  }
}

// ── Smooth mode (G12) ────────────────────────────────────────

/// Master "smooth / power-save" switch. When on, entrance
/// animations render statically (see FadeSlideIn) and the
/// settings page orchestrates glass/data-saver settings.
class SmoothMode {
  SmoothMode._();

  static final ValueNotifier<bool> notifier = ValueNotifier<bool>(_stored());

  static bool _stored() {
    try {
      return GStorage.getSetting(SettingsKeys.smoothMode);
    } catch (_) {
      return false;
    }
  }

  static bool get enabled => notifier.value;

  static Future<void> setEnabled(bool value) async {
    notifier.value = value;
    await GStorage.putSetting(SettingsKeys.smoothMode, value);
  }
}

// ── History CSV export (G11) ─────────────────────────────────

String _csvCell(String value) {
  if (value.contains(',') || value.contains('"') || value.contains('\n')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

/// Anime watch history as CSV rows.
String buildAnimeHistoryCsv(List<History> histories) {
  final buffer = StringBuffer('type,title,episode,time,source\n');
  final sorted = [...histories]
    ..sort((a, b) => b.lastWatchTime.compareTo(a.lastWatchTime));
  for (final history in sorted) {
    buffer.writeln(
      [
        'anime',
        _csvCell(
          history.bangumiItem.nameCn.isNotEmpty
              ? history.bangumiItem.nameCn
              : history.bangumiItem.name,
        ),
        history.lastWatchEpisode.toString(),
        history.lastWatchTime.toIso8601String(),
        _csvCell(history.adapterName),
      ].join(','),
    );
  }
  return buffer.toString();
}

/// Manga reading progress as CSV rows.
String buildMangaHistoryCsv(List<MangaProgress> progress) {
  final buffer = StringBuffer('type,title,chapter,page,time,source\n');
  final sorted = [...progress]
    ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  for (final entry in sorted) {
    buffer.writeln(
      [
        'manga',
        _csvCell(entry.mangaTitle),
        _csvCell(entry.chapterLabel),
        (entry.page + 1).toString(),
        DateTime.fromMillisecondsSinceEpoch(
          entry.updatedAtMs,
        ).toIso8601String(),
        _csvCell(entry.mangaSource),
      ].join(','),
    );
  }
  return buffer.toString();
}
