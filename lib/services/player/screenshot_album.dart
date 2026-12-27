import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 354 (#24): screenshot / quote-card album.
/// Every screenshot or quote card the user saves is
/// also copied into the app-private
/// `anikumo_screenshots` folder and indexed here, so
/// the album page can group by work and batch
/// export/delete. The user's own export destination
/// is untouched — this is an extra copy, and album
/// deletes only remove the album copy.
class ScreenshotAlbumEntry {
  const ScreenshotAlbumEntry({
    required this.id,
    required this.fileName,
    required this.title,
    required this.episode,
    required this.kind,
    required this.createdAtMs,
  });

  final String id;
  final String fileName;
  final String title;
  final String episode;

  /// 'shot' or 'quote'.
  final String kind;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'fileName': fileName,
    'title': title,
    'episode': episode,
    'kind': kind,
    'createdAtMs': createdAtMs,
  };

  static ScreenshotAlbumEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final id = json['id']?.toString() ?? '';
    final fileName = json['fileName']?.toString() ?? '';
    if (id.isEmpty || fileName.isEmpty) return null;
    return ScreenshotAlbumEntry(
      id: id,
      fileName: fileName,
      title: json['title']?.toString() ?? '',
      episode: json['episode']?.toString() ?? '',
      kind: json['kind']?.toString() == 'quote' ? 'quote' : 'shot',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Pure index codec + grouping, split out for tests.
abstract final class ScreenshotAlbumCodec {
  static List<ScreenshotAlbumEntry> decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final e in decoded) ?ScreenshotAlbumEntry.fromJson(e)];
      }
    } catch (_) {}
    return [];
  }

  static String encode(List<ScreenshotAlbumEntry> entries) =>
      jsonEncode([for (final e in entries) e.toJson()]);

  /// Newest first inside each work; works ordered by
  /// their newest entry. Untitled entries group
  /// under [untitledLabel].
  static Map<String, List<ScreenshotAlbumEntry>> groupByWork(
    List<ScreenshotAlbumEntry> entries, {
    required String untitledLabel,
  }) {
    final sorted = [...entries]
      ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    final groups = <String, List<ScreenshotAlbumEntry>>{};
    for (final entry in sorted) {
      final key = entry.title.trim().isEmpty ? untitledLabel : entry.title;
      groups.putIfAbsent(key, () => []).add(entry);
    }
    return groups;
  }
}

abstract final class ScreenshotAlbum {
  static Future<Directory> albumDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/anikumo_screenshots');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static List<ScreenshotAlbumEntry> loadIndex() => ScreenshotAlbumCodec.decode(
    readSettingOrDefault(SettingsKeys.screenshotAlbumJson),
  );

  static Future<void> _saveIndex(List<ScreenshotAlbumEntry> entries) =>
      GStorage.putSetting(
        SettingsKeys.screenshotAlbumJson,
        ScreenshotAlbumCodec.encode(entries),
      );

  /// Copies [bytes] into the album and indexes it.
  /// Best-effort: album failures never block the
  /// user's own save.
  static Future<void> add({
    required String id,
    required Uint8List bytes,
    required String title,
    required String episode,
    required String kind,
  }) async {
    try {
      final dir = await albumDirectory();
      final safeId = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'album_${stamp}_$safeId.png';
      await File('${dir.path}/$fileName').writeAsBytes(bytes, flush: true);
      final entries = loadIndex()
        ..removeWhere((e) => e.id == id)
        ..insert(
          0,
          ScreenshotAlbumEntry(
            id: id,
            fileName: fileName,
            title: title,
            episode: episode,
            kind: kind,
            createdAtMs: stamp,
          ),
        );
      await _saveIndex(entries);
    } catch (_) {}
  }

  static Future<File?> fileFor(ScreenshotAlbumEntry entry) async {
    final dir = await albumDirectory();
    final file = File('${dir.path}/${entry.fileName}');
    return await file.exists() ? file : null;
  }

  /// Deletes the album copies + index rows for [ids].
  /// Returns how many index rows were removed.
  static Future<int> deleteEntries(Set<String> ids) async {
    if (ids.isEmpty) return 0;
    final entries = loadIndex();
    final dir = await albumDirectory();
    var removed = 0;
    final kept = <ScreenshotAlbumEntry>[];
    for (final entry in entries) {
      if (!ids.contains(entry.id)) {
        kept.add(entry);
        continue;
      }
      removed++;
      try {
        await File('${dir.path}/${entry.fileName}').delete();
      } catch (_) {}
    }
    if (removed > 0) await _saveIndex(kept);
    return removed;
  }
}
