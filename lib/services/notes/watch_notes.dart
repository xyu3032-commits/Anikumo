import 'dart:convert';

import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 313 (#21): timestamped watch/read notes.
///
/// One model for every zone: anime/film notes carry an
/// episode label + position seconds, manga/novel notes
/// carry a chapter label + page/paragraph index in
/// [positionSeconds] (the locator is zone-shaped, the
/// note itself is not). Stored as one JSON list in
/// settings, mirroring the notification inbox shape:
/// pure codec + list operations for tests, thin storage
/// wrappers for the app.
class WatchNote {
  final String id;

  /// 'anime' | 'film' | 'manga' | 'novel'
  final String zone;

  /// Stable per-work key (bangumi id / source:id / ...).
  final String workKey;
  final String workTitle;

  /// Human episode/chapter label, e.g. 第3集 / 第12话.
  final String episodeLabel;

  /// Seconds into the episode, or page/paragraph index
  /// for reading zones.
  final int positionSeconds;
  final String text;
  final int createdMs;

  const WatchNote({
    required this.id,
    required this.zone,
    required this.workKey,
    required this.workTitle,
    required this.episodeLabel,
    required this.positionSeconds,
    required this.text,
    required this.createdMs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'z': zone,
        'wk': workKey,
        'wt': workTitle,
        'ep': episodeLabel,
        'pos': positionSeconds,
        't': text,
        'at': createdMs,
      };

  static WatchNote? fromJson(dynamic json) {
    if (json is! Map) return null;
    final text = json['t']?.toString() ?? '';
    final workKey = json['wk']?.toString() ?? '';
    if (text.isEmpty || workKey.isEmpty) return null;
    return WatchNote(
      id: json['id']?.toString() ?? '',
      zone: json['z']?.toString() ?? 'anime',
      workKey: workKey,
      workTitle: json['wt']?.toString() ?? '',
      episodeLabel: json['ep']?.toString() ?? '',
      positionSeconds: (json['pos'] as num?)?.toInt() ?? 0,
      text: text,
      createdMs: (json['at'] as num?)?.toInt() ?? 0,
    );
  }

  /// mm:ss (or h:mm:ss) for playback zones; reading
  /// zones show the raw locator.
  String get positionLabel {
    if (zone == 'manga' || zone == 'novel') return '$positionSeconds';
    final s = positionSeconds < 0 ? 0 : positionSeconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = sec.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }
}

abstract final class WatchNotes {
  static const int maxNotes = 2000;

  static List<WatchNote> decodeAll(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final item in decoded) ?WatchNote.fromJson(item)];
      }
    } catch (_) {}
    return const [];
  }

  static String encodeAll(List<WatchNote> notes) =>
      jsonEncode([for (final n in notes) n.toJson()]);

  /// Grouped order for the notes page: work title, then
  /// episode label, then position, then creation time.
  static List<WatchNote> sorted(List<WatchNote> notes) {
    final all = [...notes];
    all.sort((a, b) {
      var c = a.workTitle.compareTo(b.workTitle);
      if (c != 0) return c;
      c = a.episodeLabel.compareTo(b.episodeLabel);
      if (c != 0) return c;
      c = a.positionSeconds.compareTo(b.positionSeconds);
      if (c != 0) return c;
      return a.createdMs.compareTo(b.createdMs);
    });
    return all;
  }

  static List<WatchNote> search(List<WatchNote> notes, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return notes;
    return [
      for (final n in notes)
        if (n.text.toLowerCase().contains(q) ||
            n.workTitle.toLowerCase().contains(q) ||
            n.episodeLabel.toLowerCase().contains(q))
          n,
    ];
  }

  static List<WatchNote> forWork(List<WatchNote> notes, String workKey) =>
      [for (final n in notes) if (n.workKey == workKey) n];

  /// Plain-text export, grouped by work.
  static String exportText(List<WatchNote> notes) {
    final buffer = StringBuffer();
    String? lastWork;
    for (final n in sorted(notes)) {
      if (n.workKey != lastWork) {
        if (lastWork != null) buffer.writeln();
        buffer.writeln('《${n.workTitle}》');
        lastWork = n.workKey;
      }
      buffer.writeln(
        '[${n.episodeLabel} ${n.positionLabel}] ${n.text}',
      );
    }
    return buffer.toString().trimRight();
  }

  // ---- storage wrappers ----

  /// Unfiltered stored notes. Internal only: add/remove
  /// must round-trip through this, never through [all],
  /// or saving would delete guest-hidden / space-hidden
  /// works' notes for good.
  static List<WatchNote> _allRaw() {
    try {
      return decodeAll(GStorage.getSetting(SettingsKeys.watchNotesJson));
    } catch (_) {
      return const [];
    }
  }

  /// B389: visible notes. Guest mode shows none of the
  /// owner's notes; works hidden in the (locked) privacy
  /// space are filtered by their `zone:id` work key,
  /// matching PrivacySpace's key shape. Data is only
  /// hidden, never deleted.
  static List<WatchNote> all() {
    if (PrivacyGate.guestMode) return const [];
    final notes = _allRaw();
    final hidden = PrivacySpace.hiddenChecker();
    return [for (final n in notes) if (!hidden(n.workKey)) n];
  }

  static Future<void> _saveAll(List<WatchNote> notes) =>
      GStorage.putSetting(SettingsKeys.watchNotesJson, encodeAll(notes));

  static Future<WatchNote> add({
    required String zone,
    required String workKey,
    required String workTitle,
    required String episodeLabel,
    required int positionSeconds,
    required String text,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final note = WatchNote(
      id: '$now-${text.hashCode}',
      zone: zone,
      workKey: workKey,
      workTitle: workTitle,
      episodeLabel: episodeLabel,
      positionSeconds: positionSeconds,
      text: text.trim(),
      createdMs: now,
    );
    // B389: guest mode never writes owner notes. The
    // note is returned unsaved so callers keep their
    // shape; the sheet blocks the entry point earlier
    // and tells the user why.
    if (PrivacyGate.guestMode) return note;
    final notes = [..._allRaw(), note];
    await _saveAll(
      notes.length > maxNotes
          ? notes.sublist(notes.length - maxNotes)
          : notes,
    );
    return note;
  }

  static Future<void> remove(String id) async {
    // B389: no writes at all in guest mode.
    if (PrivacyGate.guestMode) return;
    await _saveAll([for (final n in _allRaw()) if (n.id != id) n]);
  }
}
