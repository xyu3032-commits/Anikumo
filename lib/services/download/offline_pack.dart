import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 312 (#19): whole-season offline pack export /
/// import. One zip per work: `manifest.json` (record +
/// episode metadata + resume points) plus each completed
/// episode's download directory under `episodes/<n>/`.
/// Import restores files under the download base and
/// re-creates the download record, so the library and
/// offline playback work on the other device.
class OfflinePackManifest {
  const OfflinePackManifest({
    required this.bangumiId,
    required this.bangumiName,
    required this.bangumiCover,
    required this.pluginName,
    required this.episodes,
    required this.resumeEpisodes,
  });

  final int bangumiId;
  final String bangumiName;
  final String bangumiCover;
  final String pluginName;

  /// episodeNumber → episode name.
  final Map<int, String> episodes;

  /// episodeNumber → resume seconds.
  final Map<int, int> resumeEpisodes;

  Map<String, Object?> toJson() => {
        'v': 1,
        'bangumiId': bangumiId,
        'bangumiName': bangumiName,
        'bangumiCover': bangumiCover,
        'pluginName': pluginName,
        'episodes': {
          for (final e in episodes.entries) '${e.key}': e.value,
        },
        'resume': {
          for (final e in resumeEpisodes.entries) '${e.key}': e.value,
        },
      };

  static OfflinePackManifest? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['bangumiId'];
    final name = json['bangumiName'];
    final plugin = json['pluginName'];
    if (id is! num || name is! String || plugin is! String) return null;
    Map<int, T> parseMap<T>(Object? raw, T Function(Object?) convert) {
      if (raw is! Map) return {};
      final out = <int, T>{};
      raw.forEach((k, v) {
        final key = int.tryParse('$k');
        if (key != null) out[key] = convert(v);
      });
      return out;
    }

    return OfflinePackManifest(
      bangumiId: id.toInt(),
      bangumiName: name,
      bangumiCover: json['bangumiCover'] is String
          ? json['bangumiCover'] as String
          : '',
      pluginName: plugin,
      episodes: parseMap(json['episodes'], (v) => '$v'),
      resumeEpisodes:
          parseMap(json['resume'], (v) => v is num ? v.toInt() : 0),
    );
  }
}

abstract final class OfflinePack {
  /// Completed episodes of [record] that have files.
  static List<DownloadEpisode> exportableEpisodes(DownloadRecord record) => [
        for (final ep in record.episodes.values)
          if (ep.downloadDirectory.isNotEmpty &&
              Directory(ep.downloadDirectory).existsSync())
            ep,
      ]..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));

  static OfflinePackManifest manifestFor(
    DownloadRecord record, {
    Map<int, int> resumeEpisodes = const {},
  }) =>
      OfflinePackManifest(
        bangumiId: record.bangumiId,
        bangumiName: record.bangumiName,
        bangumiCover: record.bangumiCover,
        pluginName: record.pluginName,
        episodes: {
          for (final ep in exportableEpisodes(record))
            ep.episodeNumber: ep.episodeName,
        },
        resumeEpisodes: resumeEpisodes,
      );

  /// Zips [record]'s completed episodes to [outFile].
  /// [onProgress] reports files packed / total files.
  /// Returns the manifest, or null when nothing to pack.
  static Future<OfflinePackManifest?> export(
    DownloadRecord record,
    File outFile, {
    Map<int, int> resumeEpisodes = const {},
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final episodes = exportableEpisodes(record);
    if (episodes.isEmpty) return null;
    final manifest = manifestFor(record, resumeEpisodes: resumeEpisodes);
    final files = <(File, String)>[];
    for (final ep in episodes) {
      final dir = Directory(ep.downloadDirectory);
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) {
          final rel = path.relative(entity.path, from: dir.path);
          files.add((entity, 'episodes/${ep.episodeNumber}/$rel'));
        }
      }
    }
    final encoder = ZipFileEncoder();
    encoder.create(outFile.path);
    var closed = false;
    try {
      encoder.addArchiveFile(ArchiveFile(
        'manifest.json',
        0,
        utf8.encode(jsonEncode(manifest.toJson())),
      ));
      var done = 0;
      for (final (file, arcName) in files) {
        if (cancelled?.call() == true) {
          await encoder.close();
          closed = true;
          if (await outFile.exists()) await outFile.delete();
          return null;
        }
        await encoder.addFile(file, arcName);
        onProgress?.call(++done, files.length);
      }
    } catch (_) {
      if (!closed) await encoder.close();
      rethrow;
    }
    if (!closed) await encoder.close();
    return manifest;
  }

  /// Imports a pack: extracts episodes under
  /// `<downloadBase>/<bangumiId>_<plugin>/<n>/` and
  /// restores the download record. Existing records for
  /// the same work are merged (imported episodes win).
  /// Returns the manifest or null on a bad pack.
  static Future<OfflinePackManifest?> import(
    File packFile, {
    required String downloadBase,
  }) async {
    final input = InputFileStream(packFile.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      ArchiveFile? manifestFile;
      for (final f in archive.files) {
        if (f.name == 'manifest.json') manifestFile = f;
      }
      if (manifestFile == null) return null;
      final manifest = OfflinePackManifest.fromJson(
        jsonDecode(utf8.decode(manifestFile.content as List<int>)),
      );
      if (manifest == null) return null;

      final workDir = path.join(
        downloadBase,
        '${manifest.bangumiId}_${manifest.pluginName}',
      );
      for (final file in archive.files) {
        if (!file.isFile || file.name == 'manifest.json') continue;
        // Path-traversal guard: only episodes/<n>/... inside workDir.
        final parts = path.split(file.name);
        if (parts.length < 3 || parts.first != 'episodes') continue;
        if (int.tryParse(parts[1]) == null) continue;
        final target = path.normalize(
            path.join(workDir, path.joinAll(parts.sublist(1))));
        if (!path.isWithin(workDir, target)) continue;
        final out = File(target);
        await out.parent.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>, flush: true);
      }

      final key = '${manifest.pluginName}_${manifest.bangumiId}';
      final existing = GStorage.downloads.get(key);
      final episodes = <int, DownloadEpisode>{
        ...?existing?.episodes,
      };
      for (final entry in manifest.episodes.entries) {
        final dir = path.join(workDir, '${entry.key}');
        // The player expects the m3u8 inside the episode
        // dir; find it by extension.
        var m3u8 = '';
        final dirEntity = Directory(dir);
        if (await dirEntity.exists()) {
          await for (final e in dirEntity.list(recursive: true)) {
            if (e is File && e.path.endsWith('.m3u8')) {
              m3u8 = e.path;
              break;
            }
          }
        }
        episodes[entry.key] = DownloadEpisode(
          entry.key,
          entry.value,
          0,
          3, // completed
          100,
          0,
          0,
          m3u8,
          dir,
          '',
          DateTime.now(),
          '',
          0,
          '',
        );
      }
      await GStorage.downloads.put(
        key,
        DownloadRecord(
          manifest.bangumiId,
          manifest.bangumiName,
          manifest.bangumiCover,
          manifest.pluginName,
          episodes,
          existing?.createdAt ?? DateTime.now(),
        ),
      );
      return manifest;
    } catch (_) {
      return null;
    } finally {
      input.close();
    }
  }
}
