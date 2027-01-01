import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/pages/video/video_playback_args.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 294 (#1): local video files — the user's own
/// mp4/mkv/etc. played through the shared player page.
///
/// The library is two sources merged: files picked
/// individually (kept in the list even when they later go
/// missing, so the user can see and remove the dead row)
/// and folders scanned recursively on every open (a deleted
/// file simply stops appearing). Playback position is kept
/// per absolute path, so both sources resume the same way.
///
/// Everything persists as one JSON settings value
/// ([SettingsKeys.localVideoLibraryJson]), following the
/// anilistLinksJson pattern — no new Hive type.

/// Extensions media_kit (mpv) plays that we list. Anything
/// else in a scanned folder is ignored.
const localVideoExtensions = <String>{
  'mp4',
  'mkv',
  'webm',
  'avi',
  'mov',
  'ts',
  'm2ts',
  'flv',
  'wmv',
  'mpg',
  'mpeg',
  'm4v',
  '3gp',
  'ogv',
  'rmvb',
};

/// External subtitle extensions, in auto-match priority
/// order (same set the subtitle sheet's picker accepts).
const localSubtitleExtensions = <String>['srt', 'ass', 'ssa', 'vtt', 'sub'];

bool isLocalVideoFile(String path) {
  final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
  return localVideoExtensions.contains(ext);
}

/// Natural ordering for episode-like file names
/// ("ep2" before "ep10"), case-insensitive. Pure.
int compareNaturalNames(String a, String b) {
  final la = a.toLowerCase();
  final lb = b.toLowerCase();
  var i = 0;
  var j = 0;
  while (i < la.length && j < lb.length) {
    final ca = la.codeUnitAt(i);
    final cb = lb.codeUnitAt(j);
    final digitA = ca >= 0x30 && ca <= 0x39;
    final digitB = cb >= 0x30 && cb <= 0x39;
    if (digitA && digitB) {
      var endA = i;
      while (endA < la.length &&
          la.codeUnitAt(endA) >= 0x30 &&
          la.codeUnitAt(endA) <= 0x39) {
        endA++;
      }
      var endB = j;
      while (endB < lb.length &&
          lb.codeUnitAt(endB) >= 0x30 &&
          lb.codeUnitAt(endB) <= 0x39) {
        endB++;
      }
      // B425: hash/timestamp names carry >int64 digit runs;
      // int.parse threw and killed the whole list load.
      final sa = la.substring(i, endA).replaceFirst(RegExp(r'^0+'), '');
      final sb = lb.substring(j, endB).replaceFirst(RegExp(r'^0+'), '');
      if (sa.length != sb.length) return sa.length.compareTo(sb.length);
      final cmp = sa.compareTo(sb);
      if (cmp != 0) return cmp;
      i = endA;
      j = endB;
      continue;
    }
    if (ca != cb) return ca.compareTo(cb);
    i++;
    j++;
  }
  return (la.length - i).compareTo(lb.length - j);
}

/// Matches a same-name external subtitle for [videoPath]
/// among [siblingNames] (file names in the same folder).
/// Exact stem first ("movie.srt"), then the common
/// language-suffixed form ("movie.zh.srt",
/// "movie.cht.ass"); within each tier the extension
/// priority of [localSubtitleExtensions] decides. Returns
/// the full path, or null. Pure.
String? matchSiblingSubtitle(String videoPath, Iterable<String> siblingNames) {
  final stem = p.basenameWithoutExtension(videoPath);
  final dir = p.dirname(videoPath);
  final names = siblingNames.toList();
  String? pick(bool Function(String name) test) {
    for (final ext in localSubtitleExtensions) {
      for (final name in names) {
        if (p.extension(name).replaceFirst('.', '').toLowerCase() != ext) {
          continue;
        }
        if (test(name)) return p.join(dir, name);
      }
    }
    return null;
  }

  final exact = pick(
    (name) =>
        p.basenameWithoutExtension(name).toLowerCase() == stem.toLowerCase(),
  );
  if (exact != null) return exact;
  return pick((name) {
    final base = p.basenameWithoutExtension(name).toLowerCase();
    return base.startsWith('${stem.toLowerCase()}.');
  });
}

/// Finds the sibling subtitle of a local file on disk, or
/// null when there is none (or the folder cannot be read).
Future<String?> findSiblingSubtitleOnDisk(String videoPath) async {
  try {
    final dir = Directory(p.dirname(videoPath));
    if (!await dir.exists()) return null;
    final names = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) names.add(p.basename(entity.path));
    }
    return matchSiblingSubtitle(videoPath, names);
  } catch (e) {
    AnikumoLogger().w('LocalVideo: subtitle scan failed', error: e);
    return null;
  }
}

/// Per-file playback memory, keyed by absolute path.
class LocalVideoProgress {
  const LocalVideoProgress({
    this.positionSeconds = 0,
    this.durationSeconds = 0,
    this.lastPlayedMs = 0,
  });

  final int positionSeconds;

  /// Learned while playing; 0 = not known yet. The list
  /// shows it as the file's duration once known.
  final int durationSeconds;
  final int lastPlayedMs;

  Map<String, Object?> toJson() => {
    'pos': positionSeconds,
    'dur': durationSeconds,
    'at': lastPlayedMs,
  };

  static LocalVideoProgress? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int readInt(String key) {
      final value = raw[key];
      return value is num ? value.toInt() : 0;
    }

    return LocalVideoProgress(
      positionSeconds: readInt('pos'),
      durationSeconds: readInt('dur'),
      lastPlayedMs: readInt('at'),
    );
  }

  /// Resume point for a fresh open: a position at (or past)
  /// the end means "finished" and restarts from 0.
  int get resumeSeconds {
    if (positionSeconds <= 0) return 0;
    if (durationSeconds > 0 && positionSeconds >= durationSeconds - 10) {
      return 0;
    }
    return positionSeconds;
  }
}

/// The persisted library state (one JSON settings value).
class LocalVideoLibraryState {
  const LocalVideoLibraryState({
    this.importedPaths = const [],
    this.folders = const [],
    this.progress = const {},
  });

  final List<String> importedPaths;
  final List<String> folders;
  final Map<String, LocalVideoProgress> progress;

  LocalVideoLibraryState copyWith({
    List<String>? importedPaths,
    List<String>? folders,
    Map<String, LocalVideoProgress>? progress,
  }) {
    return LocalVideoLibraryState(
      importedPaths: importedPaths ?? this.importedPaths,
      folders: folders ?? this.folders,
      progress: progress ?? this.progress,
    );
  }

  String encode() => jsonEncode({
    'imported': importedPaths,
    'folders': folders,
    'progress': {
      for (final entry in progress.entries) entry.key: entry.value.toJson(),
    },
  });

  /// Tolerant decode: anything malformed degrades to the
  /// empty library instead of throwing at startup.
  static LocalVideoLibraryState decode(String raw) {
    if (raw.trim().isEmpty) return const LocalVideoLibraryState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const LocalVideoLibraryState();
      List<String> readList(String key) {
        final value = decoded[key];
        if (value is! List) return const [];
        return value.whereType<String>().toList();
      }

      final progress = <String, LocalVideoProgress>{};
      final rawProgress = decoded['progress'];
      if (rawProgress is Map) {
        for (final entry in rawProgress.entries) {
          final parsed = LocalVideoProgress.fromJson(entry.value);
          if (parsed != null) progress[entry.key.toString()] = parsed;
        }
      }
      return LocalVideoLibraryState(
        importedPaths: readList('imported'),
        folders: readList('folders'),
        progress: progress,
      );
    } catch (_) {
      return const LocalVideoLibraryState();
    }
  }
}

/// One row of the local library list.
class LocalVideoEntry {
  const LocalVideoEntry({
    required this.path,
    required this.sizeBytes,
    required this.missing,
    required this.fromFolder,
    this.progress,
  });

  final String path;

  /// 0 when the file is missing or its size is unknown.
  final int sizeBytes;

  /// The file no longer exists at [path] (deleted/moved).
  /// Only individually imported files can be missing —
  /// scanned ones just stop appearing.
  final bool missing;

  /// True when the row comes from a scanned folder (removing
  /// it means removing the folder, not the row).
  final bool fromFolder;

  final LocalVideoProgress? progress;

  String get name => p.basename(path);
  String get title => p.basenameWithoutExtension(path);
  int get durationSeconds => progress?.durationSeconds ?? 0;
  int get positionSeconds => progress?.positionSeconds ?? 0;
}

/// Merges imported paths and scanned folder files into the
/// display list: deduped by path (an imported file inside
/// a scanned folder appears once, as imported so it stays
/// removable), imported first in import order, then scanned
/// files in natural name order. Pure given [exists] and
/// [sizeOf] probes.
List<LocalVideoEntry> mergeLocalEntries({
  required List<String> importedPaths,
  required List<String> scannedPaths,
  required Map<String, LocalVideoProgress> progress,
  required bool Function(String path) exists,
  required int Function(String path) sizeOf,
}) {
  final seen = <String>{};
  final entries = <LocalVideoEntry>[];
  for (final path in importedPaths) {
    if (!seen.add(path)) continue;
    final present = exists(path);
    entries.add(
      LocalVideoEntry(
        path: path,
        sizeBytes: present ? sizeOf(path) : 0,
        missing: !present,
        fromFolder: false,
        progress: progress[path],
      ),
    );
  }
  final scanned = scannedPaths.where(seen.add).toList()
    ..sort((a, b) => compareNaturalNames(p.basename(a), p.basename(b)));
  for (final path in scanned) {
    entries.add(
      LocalVideoEntry(
        path: path,
        sizeBytes: sizeOf(path),
        missing: false,
        fromFolder: true,
        progress: progress[path],
      ),
    );
  }
  return entries;
}

/// Recursively lists video files under [folderPath].
/// Unreadable folders yield an empty list, never a throw.
Future<List<String>> scanLocalVideoFolder(String folderPath) async {
  final found = <String>[];
  try {
    final dir = Directory(folderPath);
    if (!await dir.exists()) return found;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File && isLocalVideoFile(entity.path)) {
        found.add(entity.path);
      }
    }
  } catch (e) {
    AnikumoLogger().w('LocalVideo: folder scan failed: $folderPath', error: e);
  }
  return found;
}

/// Reads/writes the library state. Storage is injectable
/// for tests; the default rides the settings box.
class LocalVideoLibraryStore {
  LocalVideoLibraryStore({
    String Function()? read,
    void Function(String)? write,
  }) : _read = read ?? _readSetting,
       _write = write ?? _writeSetting;

  final String Function() _read;
  final void Function(String) _write;

  LocalVideoLibraryState? _cache;
  int _lastProgressPersistMs = 0;

  static String _readSetting() {
    try {
      return GStorage.getSetting(SettingsKeys.localVideoLibraryJson);
    } catch (_) {
      return '';
    }
  }

  static void _writeSetting(String value) {
    try {
      // Fire-and-forget like the other JSON stores; the
      // in-memory cache is the session's source of truth.
      GStorage.putSetting(SettingsKeys.localVideoLibraryJson, value);
    } catch (_) {}
  }

  LocalVideoLibraryState load() {
    return _cache ??= LocalVideoLibraryState.decode(_read());
  }

  void _save(LocalVideoLibraryState state) {
    _cache = state;
    _write(state.encode());
  }

  /// Returns how many paths were actually added (B425:
  /// the page toasts 新增/跳过 instead of silent no-op).
  /// Duplicate detection also matches by file name+size
  /// for picker cache copies, whose directory changes on
  /// every import of the same file.
  int addImported(Iterable<String> paths) {
    final state = load();
    final merged = [...state.importedPaths];
    var added = 0;
    String nameSize(String path) {
      try {
        return '${p.basename(path)}:${File(path).lengthSync()}';
      } catch (_) {
        return path;
      }
    }

    final known = {for (final e in merged) nameSize(e)};
    for (final path in paths) {
      if (!isLocalVideoFile(path) || merged.contains(path)) continue;
      if (path.contains('/cache/file_picker/') && !known.add(nameSize(path))) {
        continue;
      }
      merged.add(path);
      added++;
    }
    if (added > 0) {
      _save(state.copyWith(importedPaths: merged));
    }
    return added;
  }

  void removeImported(String path) {
    final state = load();
    if (!state.importedPaths.contains(path)) return;
    // B425: picker cache copies are ours to clean up;
    // real user files are never deleted.
    if (path.contains('/cache/file_picker/')) {
      try {
        File(path).deleteSync();
      } catch (_) {}
    }
    _save(
      state.copyWith(
        importedPaths: state.importedPaths.where((e) => e != path).toList(),
      ),
    );
  }

  void addFolder(String folderPath) {
    final state = load();
    if (state.folders.contains(folderPath)) return;
    _save(state.copyWith(folders: [...state.folders, folderPath]));
  }

  void removeFolder(String folderPath) {
    final state = load();
    if (!state.folders.contains(folderPath)) return;
    _save(
      state.copyWith(
        folders: state.folders.where((e) => e != folderPath).toList(),
      ),
    );
  }

  LocalVideoProgress? progressFor(String path) => load().progress[path];

  /// Records a playback tick. The player reports every
  /// second; persisting is throttled to every 5s (the
  /// cache always updates, and a learned duration persists
  /// immediately so the list can show it).
  void saveProgress(
    String path,
    Duration position,
    Duration duration, {
    int? nowMs,
  }) {
    final state = load();
    final previous = state.progress[path];
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final next = LocalVideoProgress(
      positionSeconds: position.inSeconds,
      durationSeconds: duration.inSeconds > 0
          ? duration.inSeconds
          : (previous?.durationSeconds ?? 0),
      lastPlayedMs: now,
    );
    final updated = state.copyWith(progress: {...state.progress, path: next});
    _cache = updated;
    final durationLearned =
        next.durationSeconds > 0 &&
        next.durationSeconds != (previous?.durationSeconds ?? 0);
    if (durationLearned || now - _lastProgressPersistMs >= 5000) {
      _lastProgressPersistMs = now;
      _write(updated.encode());
    }
  }

  /// Full display list: imported rows (missing ones marked)
  /// plus every remembered folder rescanned.
  Future<List<LocalVideoEntry>> loadEntries() async {
    final state = load();
    final scanned = <String>[];
    for (final folder in state.folders) {
      scanned.addAll(await scanLocalVideoFolder(folder));
    }
    int sizeOf(String path) {
      try {
        return File(path).lengthSync();
      } catch (_) {
        return 0;
      }
    }

    return mergeLocalEntries(
      importedPaths: state.importedPaths,
      scannedPaths: scanned,
      progress: state.progress,
      exists: (path) => File(path).existsSync(),
      sizeOf: sizeOf,
    );
  }
}

/// Synthetic catalogue id for a local session — negative so
/// it can never collide with a Bangumi id or the film
/// zone's 1e9+ range.
int localVideoBangumiIdFor(String path) {
  var hash = 0x811c9dc5;
  for (final unit in path.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return -1000000000 - hash % 100000000;
}

/// Builds player-page args for a local playlist: the whole
/// (playable) list becomes one road so next/previous and
/// the episode panel walk the folder, progress reports
/// back per file path, and each file resumes at its own
/// saved position. [entries] must already exclude missing
/// files; [startIndex] indexes into it.
OfflineVideoPlaybackArgs buildLocalVideoArgs({
  required List<LocalVideoEntry> entries,
  required int startIndex,
  required LocalVideoLibraryStore store,
  required String libraryTitle,
}) {
  final downloaded = <DownloadEpisode>[];
  final paths = <String, String>{};
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    downloaded.add(
      DownloadEpisode(
        i + 1,
        entry.title,
        0,
        DownloadStatus.completed,
        100,
        0,
        0,
        entry.path,
        p.dirname(entry.path),
        '',
        null,
        '',
        entry.sizeBytes,
        '',
      ),
    );
    paths['0:${i + 1}'] = entry.path;
  }
  final start = entries[startIndex];
  int resumeFor(int episode) {
    if (episode < 1 || episode > entries.length) return 0;
    return store.progressFor(entries[episode - 1].path)?.resumeSeconds ?? 0;
  }

  return OfflineVideoPlaybackArgs(
    bangumiItem: BangumiItem(
      id: localVideoBangumiIdFor(start.path),
      type: 2,
      name: libraryTitle,
      nameCn: libraryTitle,
      summary: '',
      airDate: '',
      airWeekday: 0,
      rank: 0,
      images: const {},
      tags: const [],
      alias: const [],
      ratingScore: 0,
      votes: 0,
      votesCount: const [],
      info: '',
    ),
    pluginName: 'local',
    episodeNumber: startIndex + 1,
    road: 0,
    downloadedEpisodes: downloaded,
    externalPlayback: true,
    localPathsByKey: paths,
    initialOffsetSeconds: resumeFor(startIndex + 1),
    onProgress: (episode, road, position, duration) {
      if (episode < 1 || episode > entries.length) return;
      store.saveProgress(entries[episode - 1].path, position, duration);
    },
    offsetForEpisode: (episode, road) => resumeFor(episode),
  );
}
