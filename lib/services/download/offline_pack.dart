import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/path_guard.dart';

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
    this.incremental = false,
  });

  final int bangumiId;
  final String bangumiName;
  final String bangumiCover;
  final String pluginName;

  /// episodeNumber → episode name.
  final Map<int, String> episodes;

  /// episodeNumber → resume seconds.
  final Map<int, int> resumeEpisodes;

  /// B386 (#39): true when the pack carries only the
  /// episodes that changed since the previous export;
  /// import merges onto the existing record either way.
  final bool incremental;

  Map<String, Object?> toJson() => {
    'v': 1,
    'incremental': incremental,
    'bangumiId': bangumiId,
    'bangumiName': bangumiName,
    'bangumiCover': bangumiCover,
    'pluginName': pluginName,
    'episodes': {for (final e in episodes.entries) '${e.key}': e.value},
    'resume': {for (final e in resumeEpisodes.entries) '${e.key}': e.value},
  };

  static OfflinePackManifest? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['bangumiId'];
    final name = json['bangumiName'];
    final plugin = json['pluginName'];
    if (id is! num || name is! String || plugin is! String) return null;
    // B387 (#3): a forged manifest must not smuggle a
    // traversing identity in. The plugin name is kept
    // verbatim as the record key, but it is sanitized
    // before it ever becomes a path segment (import);
    // control characters / empty / non-positive ids are
    // refused outright.
    if (id.toInt() <= 0 || plugin.trim().isEmpty) return null;
    if (plugin.codeUnits.any((c) => c < 0x20 || c == 0x7F)) return null;
    Map<int, T> parseMap<T>(Object? raw, T Function(Object?) convert) {
      if (raw is! Map) return {};
      final out = <int, T>{};
      raw.forEach((k, v) {
        final key = int.tryParse('$k');
        if (key != null && key > 0) out[key] = convert(v);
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
      resumeEpisodes: parseMap(json['resume'], (v) => v is num ? v.toInt() : 0),
      incremental: json['incremental'] == true,
    );
  }
}

abstract final class OfflinePack {
  /// B387 (#9): truly completed episodes of [record]
  /// that have files. The old check only required the
  /// directory to exist, so a paused/failed episode's
  /// partial segments were packed and re-imported as
  /// "completed"; an empty directory likewise produced
  /// a completed record with no playable file.
  static List<DownloadEpisode> exportableEpisodes(DownloadRecord record) => [
    for (final ep in record.episodes.values)
      if (ep.status == DownloadStatus.completed &&
          ep.downloadDirectory.isNotEmpty &&
          _episodeFiles(ep).isNotEmpty)
        ep,
  ]..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));

  /// Regular files under the episode directory.
  /// Symlinks are not followed: a planted link must not
  /// pull files from outside the download tree into a
  /// pack (or, on import, write through one).
  static List<File> _episodeFiles(DownloadEpisode ep) {
    try {
      final dir = Directory(ep.downloadDirectory);
      if (!dir.existsSync()) return const [];
      return [
        for (final entity in dir.listSync(recursive: true, followLinks: false))
          if (entity is File) entity,
      ];
    } catch (_) {
      return const [];
    }
  }

  static OfflinePackManifest manifestFor(
    DownloadRecord record, {
    Map<int, int> resumeEpisodes = const {},
    bool incremental = false,
    Iterable<DownloadEpisode>? onlyEpisodes,
  }) => OfflinePackManifest(
    bangumiId: record.bangumiId,
    bangumiName: record.bangumiName,
    bangumiCover: record.bangumiCover,
    pluginName: record.pluginName,
    episodes: {
      for (final ep in onlyEpisodes ?? exportableEpisodes(record))
        ep.episodeNumber: ep.episodeName,
    },
    resumeEpisodes: resumeEpisodes,
    incremental: incremental,
  );

  /// Zips [record]'s completed episodes to [outFile].
  /// [onProgress] reports files packed / total files.
  /// Returns the manifest, or null when nothing to pack.
  ///
  /// B387 (#9): transactional overwrite — the zip is
  /// written to a sibling temp file and atomically
  /// renamed over [outFile] only once complete. A
  /// cancel/failure deletes the temp, never the file
  /// that was already at [outFile] (the old code
  /// truncated it on create and deleted it on cancel).
  /// The manifest lists exactly the episodes whose
  /// files were packed; an empty file set produces no
  /// pack and no completion record.
  static Future<OfflinePackManifest?> export(
    DownloadRecord record,
    File outFile, {
    Map<int, int> resumeEpisodes = const {},
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
    bool incremental = false,
  }) async {
    final files = <(File, String)>[];
    final packed = <DownloadEpisode>[];
    for (final ep in exportableEpisodes(record)) {
      final epFiles = _episodeFiles(ep);
      if (epFiles.isEmpty) continue;
      final before = files.length;
      for (final file in epFiles) {
        final rel = path.relative(file.path, from: ep.downloadDirectory);
        // Archive names are always posix-style; a rel
        // path escaping the episode dir is refused.
        final arcRel = rel.replaceAll(r'\', '/');
        if (arcRel == '..' || arcRel.startsWith('../')) continue;
        files.add((file, 'episodes/${ep.episodeNumber}/$arcRel'));
      }
      if (files.length > before) packed.add(ep);
    }
    if (packed.isEmpty || files.isEmpty) return null;
    final manifest = manifestFor(
      record,
      resumeEpisodes: resumeEpisodes,
      incremental: incremental,
      onlyEpisodes: packed,
    );
    await outFile.parent.create(recursive: true);
    final tmpFile = File(
      '${outFile.path}.tmp-$pid-'
      '${DateTime.now().microsecondsSinceEpoch}',
    );
    final encoder = ZipFileEncoder();
    var closed = false;
    try {
      encoder.create(tmpFile.path);
      encoder.addArchiveFile(
        ArchiveFile(
          'manifest.json',
          0,
          utf8.encode(jsonEncode(manifest.toJson())),
        ),
      );
      var done = 0;
      for (final (file, arcName) in files) {
        if (cancelled?.call() == true) {
          await encoder.close();
          closed = true;
          if (await tmpFile.exists()) await tmpFile.delete();
          return null;
        }
        await encoder.addFile(file, arcName);
        onProgress?.call(++done, files.length);
      }
      await encoder.close();
      closed = true;
      if (cancelled?.call() == true) {
        if (await tmpFile.exists()) await tmpFile.delete();
        return null;
      }
      await renameFileOver(tmpFile, outFile);
    } catch (_) {
      if (!closed) {
        try {
          await encoder.close();
        } catch (_) {}
      }
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    }
    return manifest;
  }

  /// Imports a pack: extracts episodes under
  /// `<downloadBase>/<bangumiId>_<plugin>/<n>/` and
  /// restores the download record. Existing records for
  /// the same work are merged (imported episodes win).
  /// Returns the manifest (episodes actually imported)
  /// or null on a bad pack.
  ///
  /// B387 (#3/#9): the plugin name is sanitized before
  /// it becomes a path segment; archive entries are
  /// refused when absolute, backslashed, traversing
  /// (`..`/`.`/empty segments) or for an episode the
  /// manifest does not declare. Files land in a staging
  /// directory first and each episode directory is
  /// swapped in by rename (old one kept as backup until
  /// the swap succeeds), so a bad pack never destroys
  /// the existing download. Episodes with no extracted
  /// files get no "completed" record; a pack with no
  /// importable episode creates no record at all.
  /// B396 (#9): reads only `manifest.json` from a
  /// pack, without extracting anything, so callers
  /// can verify the pack's identity (work id +
  /// source/plugin name) before importing it. Null
  /// on a bad/oversize manifest.
  static OfflinePackManifest? peekManifest(File packFile) {
    final input = InputFileStream(packFile.path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final f in archive.files) {
        if (f.name != 'manifest.json') continue;
        if (f.size > 1024 * 1024) return null;
        final manifest = OfflinePackManifest.fromJson(
          jsonDecode(utf8.decode(f.content as List<int>)),
        );
        return (manifest == null || manifest.episodes.isEmpty)
            ? null
            : manifest;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      input.close();
    }
  }

  static Future<OfflinePackManifest?> import(
    File packFile, {
    required String downloadBase,
  }) async {
    final input = InputFileStream(packFile.path);
    Directory? staging;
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
      if (manifest == null || manifest.episodes.isEmpty) return null;

      final workDir = path.join(
        downloadBase,
        '${manifest.bangumiId}_'
        '${sanitizePluginNameSegment(manifest.pluginName)}',
      );
      if (!isPathWithinRoot(downloadBase, workDir)) return null;
      // A planted symlink at the work dir would redirect
      // every write outside the download base.
      if (await FileSystemEntity.type(workDir, followLinks: false) ==
          FileSystemEntityType.link) {
        return null;
      }

      staging = Directory(
        path.join(
          downloadBase,
          '.anikumo-pack-import-$pid-'
          '${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await staging.create(recursive: true);
      for (final file in archive.files) {
        if (!file.isFile || file.name == 'manifest.json') continue;
        final name = file.name;
        if (name.contains(r'\') ||
            name.startsWith('/') ||
            RegExp(r'^[A-Za-z]:').hasMatch(name)) {
          continue;
        }
        final parts = name.split('/');
        if (parts.length < 3 || parts.first != 'episodes') continue;
        final epNumber = int.tryParse(parts[1]);
        if (epNumber == null ||
            epNumber <= 0 ||
            !manifest.episodes.containsKey(epNumber)) {
          continue;
        }
        final rest = parts.sublist(2);
        if (rest.any((seg) => seg.isEmpty || seg == '.' || seg == '..')) {
          continue;
        }
        final target = path.normalize(
          path.joinAll([staging.path, '$epNumber', ...rest]),
        );
        if (!isPathWithinRoot(staging.path, target)) continue;
        final out = File(target);
        await out.parent.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>, flush: true);
      }

      // Only episodes that really extracted files count.
      final imported = <int, String>{};
      for (final entry in manifest.episodes.entries) {
        final stagedEp = Directory(path.join(staging.path, '${entry.key}'));
        if (!await stagedEp.exists()) continue;
        var hasFile = false;
        await for (final e in stagedEp.list(
          recursive: true,
          followLinks: false,
        )) {
          if (e is File) {
            hasFile = true;
            break;
          }
        }
        if (hasFile) imported[entry.key] = entry.value;
      }
      if (imported.isEmpty) return null;

      await Directory(workDir).create(recursive: true);
      for (final epNumber in imported.keys) {
        final stagedEp = Directory(path.join(staging.path, '$epNumber'));
        final dest = path.join(workDir, '$epNumber');
        final backup = path.join(
          workDir,
          '.ep$epNumber.bak-$pid-'
          '${DateTime.now().microsecondsSinceEpoch}',
        );
        final destType = await FileSystemEntity.type(dest, followLinks: false);
        if (destType != FileSystemEntityType.notFound) {
          await _renameEntity(dest, destType, backup);
        }
        try {
          await stagedEp.rename(dest);
        } catch (_) {
          // Restore the previous episode directory.
          if (await FileSystemEntity.type(backup, followLinks: false) !=
              FileSystemEntityType.notFound) {
            await _renameEntity(
              backup,
              await FileSystemEntity.type(backup, followLinks: false),
              dest,
            );
          }
          rethrow;
        }
        final backupType = await FileSystemEntity.type(
          backup,
          followLinks: false,
        );
        if (backupType != FileSystemEntityType.notFound) {
          try {
            if (backupType == FileSystemEntityType.directory) {
              await Directory(backup).delete(recursive: true);
            } else {
              await File(backup).delete();
            }
          } catch (_) {}
        }
      }

      final key = '${manifest.pluginName}_${manifest.bangumiId}';
      final existing = GStorage.downloads.get(key);
      final episodes = <int, DownloadEpisode>{...?existing?.episodes};
      for (final entry in imported.entries) {
        final dir = path.join(workDir, '${entry.key}');
        var m3u8 = '';
        var totalBytes = 0;
        await for (final e in Directory(
          dir,
        ).list(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          try {
            totalBytes += await e.length();
          } catch (_) {}
          if (m3u8.isEmpty && e.path.endsWith('.m3u8')) m3u8 = e.path;
        }
        episodes[entry.key] = DownloadEpisode(
          entry.key,
          entry.value,
          0,
          DownloadStatus.completed,
          100,
          0,
          0,
          m3u8,
          dir,
          '',
          DateTime.now(),
          '',
          totalBytes,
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
      return OfflinePackManifest(
        bangumiId: manifest.bangumiId,
        bangumiName: manifest.bangumiName,
        bangumiCover: manifest.bangumiCover,
        pluginName: manifest.pluginName,
        episodes: imported,
        resumeEpisodes: manifest.resumeEpisodes,
        incremental: manifest.incremental,
      );
    } catch (_) {
      return null;
    } finally {
      input.close();
      try {
        if (staging != null && await staging.exists()) {
          await staging.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  static Future<void> _renameEntity(
    String from,
    FileSystemEntityType type,
    String to,
  ) async {
    if (type == FileSystemEntityType.directory) {
      await Directory(from).rename(to);
    } else if (type == FileSystemEntityType.link) {
      await Link(from).rename(to);
    } else {
      await File(from).rename(to);
    }
  }
}

/// B386 (#39): per-episode export signature — file
/// count, total bytes and newest mtime. Cheap to
/// compute (stat only, no hashing of gigabytes) and
/// enough to spot a re-downloaded or newly finished
/// episode.
class OfflineEpisodeSignature {
  const OfflineEpisodeSignature({
    required this.fileCount,
    required this.totalBytes,
    required this.newestMtimeMs,
  });

  final int fileCount;
  final int totalBytes;
  final int newestMtimeMs;

  bool sameAs(OfflineEpisodeSignature other) =>
      fileCount == other.fileCount &&
      totalBytes == other.totalBytes &&
      newestMtimeMs == other.newestMtimeMs;

  Map<String, Object?> toJson() => {
    'n': fileCount,
    'b': totalBytes,
    'm': newestMtimeMs,
  };

  static OfflineEpisodeSignature? fromJson(Object? json) {
    if (json is! Map) return null;
    final n = json['n'];
    final b = json['b'];
    final m = json['m'];
    if (n is! num || b is! num || m is! num) return null;
    return OfflineEpisodeSignature(
      fileCount: n.toInt(),
      totalBytes: b.toInt(),
      newestMtimeMs: m.toInt(),
    );
  }
}

/// Pure diff: episode numbers that are new or whose
/// signature changed since [previous].
List<int> changedOfflineEpisodes(
  Map<int, OfflineEpisodeSignature> previous,
  Map<int, OfflineEpisodeSignature> current,
) {
  final changed = <int>[
    for (final entry in current.entries)
      if (previous[entry.key] == null ||
          !previous[entry.key]!.sameAs(entry.value))
        entry.key,
  ]..sort();
  return changed;
}

extension OfflinePackIncremental on OfflinePack {
  static String _stateKey(DownloadRecord record) =>
      '${record.pluginName}_${record.bangumiId}';

  static Map<String, Map<int, OfflineEpisodeSignature>> _loadState() {
    try {
      final raw = GStorage.getSetting(SettingsKeys.offlinePackExportStateJson);
      if (raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final work in decoded.entries)
          if (work.value is Map)
            '${work.key}': {
              for (final ep in (work.value as Map).entries)
                if (int.tryParse('${ep.key}') != null &&
                    OfflineEpisodeSignature.fromJson(ep.value) != null)
                  int.parse('${ep.key}'): OfflineEpisodeSignature.fromJson(
                    ep.value,
                  )!,
            },
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveState(
    Map<String, Map<int, OfflineEpisodeSignature>> state,
  ) => GStorage.putSetting(
    SettingsKeys.offlinePackExportStateJson,
    jsonEncode({
      for (final work in state.entries)
        work.key: {
          for (final ep in work.value.entries) '${ep.key}': ep.value.toJson(),
        },
    }),
  );

  /// Signatures of every exportable episode of [record].
  static Map<int, OfflineEpisodeSignature> signaturesFor(
    DownloadRecord record,
  ) {
    final out = <int, OfflineEpisodeSignature>{};
    for (final ep in OfflinePack.exportableEpisodes(record)) {
      var count = 0;
      var bytes = 0;
      var newest = 0;
      for (final entity in Directory(
        ep.downloadDirectory,
      ).listSync(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final stat = entity.statSync();
        count++;
        bytes += stat.size;
        final ms = stat.modified.millisecondsSinceEpoch;
        if (ms > newest) newest = ms;
      }
      out[ep.episodeNumber] = OfflineEpisodeSignature(
        fileCount: count,
        totalBytes: bytes,
        newestMtimeMs: newest,
      );
    }
    return out;
  }

  /// Episodes an incremental export would pack right
  /// now (empty = nothing changed since last export).
  static List<int> pendingIncrementalEpisodes(DownloadRecord record) {
    final previous = _loadState()[_stateKey(record)] ?? const {};
    return changedOfflineEpisodes(previous, signaturesFor(record));
  }

  /// Records signatures as exported. Called after a
  /// successful full or incremental export so the next
  /// incremental diff starts here.
  ///
  /// B387 (#9): only [onlyEpisodes] (the set actually
  /// packed, from the returned manifest) is recorded,
  /// merged over the previous state. Recording every
  /// current signature marked episodes that finished
  /// during packing — or were dropped for having no
  /// files — as exported, so incremental exports then
  /// skipped them forever. Without [onlyEpisodes] the
  /// whole current set is recorded (legacy callers).
  static Future<void> rememberExported(
    DownloadRecord record, {
    Iterable<int>? onlyEpisodes,
  }) async {
    final current = signaturesFor(record);
    final state = _loadState();
    if (onlyEpisodes == null) {
      state[_stateKey(record)] = current;
    } else {
      final merged = {...?state[_stateKey(record)]};
      for (final epNumber in onlyEpisodes) {
        final signature = current[epNumber];
        if (signature != null) merged[epNumber] = signature;
      }
      state[_stateKey(record)] = merged;
    }
    await _saveState(state);
  }

  /// Incremental export: packs only new/changed
  /// episodes. Returns null when nothing changed (the
  /// caller tells the user instead of writing an empty
  /// zip). Importing the result merges onto the
  /// existing record on the other device.
  static Future<OfflinePackManifest?> exportIncremental(
    DownloadRecord record,
    File outFile, {
    Map<int, int> resumeEpisodes = const {},
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final changed = pendingIncrementalEpisodes(record).toSet();
    if (changed.isEmpty) return null;
    final subset = DownloadRecord(
      record.bangumiId,
      record.bangumiName,
      record.bangumiCover,
      record.pluginName,
      {
        for (final ep in record.episodes.entries)
          if (changed.contains(ep.key)) ep.key: ep.value,
      },
      record.createdAt,
    );
    final manifest = await OfflinePack.export(
      subset,
      outFile,
      resumeEpisodes: resumeEpisodes,
      onProgress: onProgress,
      cancelled: cancelled,
      incremental: true,
    );
    if (manifest == null) return null;
    await rememberExported(record, onlyEpisodes: manifest.episodes.keys);
    return manifest;
  }
}
