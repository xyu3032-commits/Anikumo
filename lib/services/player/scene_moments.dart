import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B361 (#50): 名场面收藏夹 — one-tap scene bookmarks while
/// playing. The player cannot cut real clips/GIFs on every
/// platform, so a moment is honestly a screenshot (saved
/// through the existing screenshot album, kind 'scene')
/// plus the exact timestamp; tapping one jumps back into
/// playback at that second.
class SceneMoment {
  const SceneMoment({
    required this.id,
    required this.bangumiId,
    required this.title,
    required this.episode,
    required this.positionSeconds,
    required this.createdAtMs,
    this.note = '',
    this.gifPath = '',
  });

  final String id;
  final int bangumiId;
  final String title;
  final String episode;
  final int positionSeconds;
  final int createdAtMs;
  final String note;

  /// B369 (#9): app-private GIF file for moments recorded
  /// as real GIFs; empty for screenshot moments.
  final String gifPath;

  Map<String, dynamic> toJson() => {
    'id': id,
    'bangumiId': bangumiId,
    'title': title,
    'episode': episode,
    'positionSeconds': positionSeconds,
    'createdAtMs': createdAtMs,
    'note': note,
    'gifPath': gifPath,
  };

  static SceneMoment? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    int readInt(String key) =>
        json[key] is num ? (json[key] as num).toInt() : 0;
    return SceneMoment(
      id: id,
      bangumiId: readInt('bangumiId'),
      title: json['title']?.toString() ?? '',
      episode: json['episode']?.toString() ?? '',
      positionSeconds: readInt('positionSeconds').clamp(0, 86400),
      createdAtMs: readInt('createdAtMs'),
      note: json['note']?.toString() ?? '',
      gifPath: json['gifPath']?.toString() ?? '',
    );
  }
}

abstract final class SceneMomentCodec {
  static const maxMoments = 500;

  static List<SceneMoment> decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        // B375: one malformed row must not discard the
        // whole collection.
        final moments = <SceneMoment>[];
        for (final e in decoded) {
          try {
            final moment = SceneMoment.fromJson(e);
            if (moment != null) moments.add(moment);
          } catch (_) {}
        }
        return moments;
      }
    } catch (_) {}
    return [];
  }

  static String encode(List<SceneMoment> moments) =>
      jsonEncode([for (final m in moments) m.toJson()]);

  /// Newest first, deduped by id, capped.
  static List<SceneMoment> add(List<SceneMoment> moments, SceneMoment moment) {
    final all = [
      moment,
      for (final m in moments)
        if (m.id != moment.id) m,
    ]..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return all.length > maxMoments ? all.sublist(0, maxMoments) : all;
  }

  static String formatPosition(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }
}

abstract final class SceneMomentStore {
  static List<SceneMoment> load() => SceneMomentCodec.decode(
    readSettingOrDefault(SettingsKeys.sceneMomentsJson),
  );

  /// B375: adding past the cap evicts the oldest
  /// moments; their GIF files are deleted too instead
  /// of leaking as orphans in the app-private store.
  static Future<void> add(SceneMoment moment) async {
    final before = load();
    final after = SceneMomentCodec.add(before, moment);
    await GStorage.putSetting(
      SettingsKeys.sceneMomentsJson,
      SceneMomentCodec.encode(after),
    );
    await _deleteOrphanedGifs(before, after);
  }

  /// B375: deleting a moment deletes its GIF file here
  /// (the page also calls SceneGif.deleteIfOurs, which
  /// then simply finds nothing). A file still referenced
  /// by a surviving moment is kept.
  static Future<void> remove(String id) async {
    final before = load();
    final after = [
      for (final m in before)
        if (m.id != id) m,
    ];
    await GStorage.putSetting(
      SettingsKeys.sceneMomentsJson,
      SceneMomentCodec.encode(after),
    );
    await _deleteOrphanedGifs(before, after);
  }

  static Future<void> _deleteOrphanedGifs(
    List<SceneMoment> before,
    List<SceneMoment> after,
  ) async {
    final keptPaths = {
      for (final m in after)
        if (m.gifPath.isNotEmpty) m.gifPath,
    };
    final afterIds = {for (final m in after) m.id};
    for (final m in before) {
      if (afterIds.contains(m.id)) continue;
      if (m.gifPath.isEmpty || keptPaths.contains(m.gifPath)) continue;
      await deleteGifIfOurs(m.gifPath);
    }
  }

  /// Deletes [path] only when it really lives inside
  /// the app-private scene_gifs store. B375: the path
  /// is normalized (`.` / `..` segments collapsed) and
  /// symlinks are resolved before the prefix check —
  /// a plain startsWith on the raw path let
  /// `scene_gifs/../something` escape the store.
  static Future<void> deleteGifIfOurs(String path) async {
    if (path.isEmpty) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final storeDir = Directory('${docs.path}/scene_gifs');
      final file = File(path);
      if (!await file.exists()) return;
      final storePath = _normalizePath(await storeDir.resolveSymbolicLinks());
      final filePath = _normalizePath(await file.resolveSymbolicLinks());
      if (!filePath.startsWith('$storePath/')) return;
      await file.delete();
    } catch (_) {}
  }

  /// Lexical normalization: collapses `.` and `..`
  /// segments and duplicate separators. Pure.
  static String normalizePathForTest(String path) => _normalizePath(path);

  static String _normalizePath(String path) {
    final isAbsolute = path.startsWith('/');
    final segments = <String>[];
    for (final segment in path.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(segment);
    }
    return '${isAbsolute ? '/' : ''}${segments.join('/')}';
  }
}
