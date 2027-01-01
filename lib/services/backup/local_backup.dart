import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:anikumo/services/wanshu/wanshu_engine.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/modules/history/history_sync.dart';
import 'package:anikumo/modules/search/search_history_module.dart';
import 'package:anikumo/services/library/user_library.dart';
import 'package:anikumo/services/manga/manga_downloads.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/manga/manga_sources.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/novel/novel_sources.dart';
import 'package:anikumo/services/storage/history_storage_coordinator.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/glass_style.dart';
import 'package:anikumo/utils/path_guard.dart';

/// A parsed local backup, ready to be previewed and applied.
class LocalBackupData {
  const LocalBackupData({
    required this.histories,
    required this.collectibles,
    required this.searchHistories,
    required this.userLists,
    required this.notes,
    required this.glassLevel,
    this.mangaFavorites = const [],
    this.mangaProgress = const {},
    this.novelFavorites = const [],
    this.novelProgress = const [],
    this.mangaDownloads = const [],
    this.animeDownloads = const [],
    this.mangaJsSourcesJson = '',
    this.novelSourcesJson = '',
  });

  final List<History> histories;
  final List<CollectedBangumi> collectibles;
  final List<SearchHistory> searchHistories;
  final List<UserList> userLists;
  final Map<int, String> notes;
  final int? glassLevel;

  // Batch 83: the manga / novel zones and the download
  // records. Format v1 backups simply leave these empty.
  final List<MangaFavorite> mangaFavorites;
  final Map<String, MangaProgress> mangaProgress;
  final List<NovelItem> novelFavorites;
  final List<NovelProgress> novelProgress;
  final List<MangaDownloadEntry> mangaDownloads;
  final List<DownloadRecord> animeDownloads;
  final String mangaJsSourcesJson;
  final String novelSourcesJson;
}

/// What a restore actually did, so the page can report
/// honestly — download records whose media files are not
/// on this device are skipped, not resurrected as zombies.
class LocalBackupApplyReport {
  const LocalBackupApplyReport({
    this.downloadsRestored = 0,
    this.downloadsSkipped = 0,
  });

  final int downloadsRestored;
  final int downloadsSkipped;
}

/// Local backup and restore for the user's own data.
///
/// Originally this covered only the anime zone (watch
/// history, collections, search history, custom lists,
/// bangumi notes, glass level). Batch 83 adds the manga
/// and novel libraries, both zones' source registries, and
/// the download RECORDS of both download systems. Media
/// files themselves never travel inside a JSON backup:
/// restoring on a device that still has the files revives
/// the downloads fully; records whose files are gone are
/// skipped and counted in the apply report.
///
/// History/bangumi serialization reuses [HistorySyncCodec],
/// the same codec the WebDAV sync already trusts, so the
/// two cannot drift apart. Restoring merges: same-key
/// records are overwritten, nothing is ever deleted.
class LocalBackup {
  LocalBackup._();

  static const int formatVersion = 2;

  static Future<String> exportJson() async {
    final mangaDownloads = await MangaDownloadStore.loadIndex();
    final payload = <String, dynamic>{
      'app': 'anikumo',
      'formatVersion': formatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'histories':
          GStorage.histories.values.map(HistorySyncCodec.historyToJson).toList(),
      'collectibles': GStorage.collectibles.values
          .map((item) => <String, dynamic>{
                'bangumiItem':
                    HistorySyncCodec.bangumiItemToJson(item.bangumiItem),
                'time': item.time.toIso8601String(),
                'type': item.type,
              })
          .toList(),
      'searchHistories': GStorage.searchHistory.values
          .map((history) => <String, dynamic>{
                'keyword': history.keyword,
                'timestamp': history.timestamp,
              })
          .toList(),
      'userLists': UserListsStore.load().map((list) => list.toJson()).toList(),
      'notes': BangumiNotesStore.load()
          .map((id, text) => MapEntry(id.toString(), text)),
      'glassLevel': GlassStyle.level,
      'mangaFavorites': [
        for (final f in MangaLibraryStore.loadFavorites()) f.toJson(),
      ],
      'mangaProgress': MangaLibraryStore.loadProgressMap()
          .map((key, value) => MapEntry(key, value.toJson())),
      'novelFavorites': [
        for (final f in NovelLibraryStore.loadFavorites()) f.toJson(),
      ],
      'novelProgress': [
        for (final p in NovelLibraryStore.loadProgressList()) p.toJson(),
      ],
      'mangaDownloads': [for (final e in mangaDownloads) e.toJson()],
      'animeDownloads': [
        for (final r in GStorage.downloads.values) downloadRecordToJson(r),
      ],
      'mangaJsSourcesJson':
          GStorage.getSetting(SettingsKeys.mangaJsSourcesJson),
      'novelSourcesJson':
          GStorage.getSetting(SettingsKeys.novelInstalledSourcesJson),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Batch 271: the full bundle — the same JSON payload
  /// plus the downloaded manga chapters' page files, so a
  /// restore brings offline reading back too (the plain
  /// JSON backup only carries the download records, and
  /// apply() skips records whose files are missing).
  static Future<Uint8List> exportBundleBytes() async {
    final archive = Archive();
    final jsonBytes = utf8.encode(await exportJson());
    archive.addFile(ArchiveFile('backup.json', jsonBytes.length, jsonBytes));
    final root = await MangaDownloadStore.root();
    if (await root.exists()) {
      await for (final entity in root.list(recursive: true)) {
        if (entity is! File) continue;
        final relative = entity.path
            .substring(root.path.length + 1)
            .replaceAll('\\', '/');
        final bytes = await entity.readAsBytes();
        archive.addFile(
          ArchiveFile('manga_downloads/$relative', bytes.length, bytes),
        );
      }
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Whether [bytes] look like a bundle zip (PK header).
  static bool isBundle(List<int> bytes) =>
      bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  /// The backup.json text inside a bundle, or null.
  static String? bundleJson(List<int> zipBytes) {
    try {
      final archive = ZipDecoder().decodeBytes(zipBytes);
      for (final file in archive.files) {
        if (file.name == 'backup.json') {
          return utf8.decode(file.content as List<int>);
        }
      }
    } catch (_) {}
    return null;
  }

  /// B367: relative bundle path of one archive entry,
  /// or null when the entry is not a chapter file or
  /// tries to escape the downloads root. Pure, so the
  /// traversal rules are unit-testable.
  static String? bundleRelativePath(String entryName) {
    final name = entryName.replaceAll(r'\', '/');
    if (!name.startsWith('manga_downloads/')) return null;
    final relative = name.substring('manga_downloads/'.length);
    if (relative.isEmpty || relative.startsWith('/')) return null;
    final segments = relative.split('/');
    if (segments.any(
      (segment) =>
          segment.isEmpty || segment == '.' || segment == '..',
    )) {
      return null;
    }
    // The index is merged by apply() from the JSON
    // payload; never overwrite the local one wholesale
    // (that would orphan downloads the backup lacks).
    if (relative == 'index.json') return null;
    return relative;
  }

  /// B367: extracts a bundle's chapter files into a
  /// staging directory OUTSIDE the downloads root and
  /// returns it. Nothing under the root changes until
  /// [commitStagedBundleFiles]; abandoning the restore
  /// is [discardStagedBundleFiles]. Returns null when
  /// the bundle carries no chapter files.
  static Future<Directory?> stageBundleFiles(List<int> zipBytes) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    Directory? staging;
    try {
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final relative = bundleRelativePath(file.name);
        if (relative == null) continue;
        staging ??= await Directory.systemTemp
            .createTemp('anikumo-backup-stage-');
        final target = File('${staging.path}/$relative');
        if (!isPathWithinRoot(staging.path, target.path)) continue;
        await target.parent.create(recursive: true);
        await target.writeAsBytes(file.content as List<int>, flush: true);
      }
    } catch (_) {
      await discardStagedBundleFiles(staging);
      rethrow;
    }
    return staging;
  }

  /// B367: moves staged chapter files into the manga
  /// downloads root (merge-overwrite per file, matching
  /// apply()'s merge semantics), each via a temp sibling
  /// + rename. Every target is re-validated inside the
  /// root, symlinks resolved. Returns files landed.
  /// The staging directory is consumed either way.
  static Future<int> commitStagedBundleFiles(Directory staging) async {
    final root = await MangaDownloadStore.root();
    var written = 0;
    try {
      await for (final entity in staging.list(recursive: true)) {
        if (entity is! File) continue;
        final relative = entity.path
            .substring(staging.path.length + 1)
            .replaceAll(r'\', '/');
        if (bundleRelativePath('manga_downloads/$relative') == null) {
          continue;
        }
        final target = File('${root.path}/$relative');
        if (!await isPathWithinRootResolved(root.path, target.path)) {
          continue;
        }
        await target.parent.create(recursive: true);
        final tmp = File(
          '${target.path}.tmp-$pid-'
          '${DateTime.now().microsecondsSinceEpoch}',
        );
        await entity.copy(tmp.path);
        await renameFileOver(tmp, target);
        written++;
      }
    } finally {
      await discardStagedBundleFiles(staging);
    }
    return written;
  }

  /// Deletes a staging directory from [stageBundleFiles].
  /// Refuses anything not named like one, so a stray
  /// path can never turn this into a general delete.
  static Future<void> discardStagedBundleFiles(
    Directory? staging,
  ) async {
    if (staging == null) return;
    final name = staging.path.replaceAll(r'\', '/').split('/').last;
    if (!name.startsWith('anikumo-backup-stage-')) return;
    try {
      if (await staging.exists()) {
        await staging.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Extracts a bundle's downloaded-chapter files into
  /// the manga downloads root; returns how many files
  /// landed. Entries outside manga_downloads/ and any
  /// path escaping the root are refused. Kept for
  /// callers that restore without a confirmation step;
  /// the backup page stages + confirms instead (B367).
  static Future<int> extractBundleFiles(List<int> zipBytes) async {
    try {
      final staging = await stageBundleFiles(zipBytes);
      if (staging == null) return 0;
      return await commitStagedBundleFiles(staging);
    } catch (_) {
      return 0;
    }
  }

  static Map<String, dynamic> downloadRecordToJson(DownloadRecord record) {
    return <String, dynamic>{
      'bangumiId': record.bangumiId,
      'bangumiName': record.bangumiName,
      'bangumiCover': record.bangumiCover,
      'pluginName': record.pluginName,
      'createdAt': record.createdAt.toIso8601String(),
      'episodes': {
        for (final entry in record.episodes.entries)
          entry.key.toString(): _downloadEpisodeToJson(entry.value),
      },
    };
  }

  static Map<String, dynamic> _downloadEpisodeToJson(DownloadEpisode ep) {
    return <String, dynamic>{
      'episodeNumber': ep.episodeNumber,
      'episodeName': ep.episodeName,
      'road': ep.road,
      'status': ep.status,
      'progressPercent': ep.progressPercent,
      'totalSegments': ep.totalSegments,
      'downloadedSegments': ep.downloadedSegments,
      'localM3u8Path': ep.localM3u8Path,
      'downloadDirectory': ep.downloadDirectory,
      'networkM3u8Url': ep.networkM3u8Url,
      'completedAt': ep.completedAt?.toIso8601String(),
      'errorMessage': ep.errorMessage,
      'totalBytes': ep.totalBytes,
      'episodePageUrl': ep.episodePageUrl,
      'danmakuData': ep.danmakuData,
      'danDanBangumiID': ep.danDanBangumiID,
    };
  }

  static DownloadRecord? downloadRecordFromJson(Map<dynamic, dynamic> json) {
    final bangumiId = (json['bangumiId'] as num?)?.toInt();
    if (bangumiId == null) return null;
    final episodes = <int, DownloadEpisode>{};
    final episodesRaw = json['episodes'];
    if (episodesRaw is Map) {
      for (final entry in episodesRaw.entries) {
        final number = int.tryParse(entry.key.toString());
        if (number == null || entry.value is! Map) continue;
        final ep = Map<dynamic, dynamic>.from(entry.value as Map);
        episodes[number] = DownloadEpisode(
          (ep['episodeNumber'] as num?)?.toInt() ?? number,
          ep['episodeName']?.toString() ?? '',
          (ep['road'] as num?)?.toInt() ?? 0,
          (ep['status'] as num?)?.toInt() ?? 0,
          (ep['progressPercent'] as num?)?.toDouble() ?? 0,
          (ep['totalSegments'] as num?)?.toInt() ?? 0,
          (ep['downloadedSegments'] as num?)?.toInt() ?? 0,
          ep['localM3u8Path']?.toString() ?? '',
          ep['downloadDirectory']?.toString() ?? '',
          ep['networkM3u8Url']?.toString() ?? '',
          DateTime.tryParse(ep['completedAt']?.toString() ?? ''),
          ep['errorMessage']?.toString() ?? '',
          (ep['totalBytes'] as num?)?.toInt() ?? 0,
          ep['episodePageUrl']?.toString() ?? '',
          danmakuData: ep['danmakuData']?.toString() ?? '',
          danDanBangumiID: (ep['danDanBangumiID'] as num?)?.toInt() ?? 0,
        );
      }
    }
    return DownloadRecord(
      bangumiId,
      json['bangumiName']?.toString() ?? '',
      json['bangumiCover']?.toString() ?? '',
      json['pluginName']?.toString() ?? '',
      episodes,
      DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  /// Parses [raw] backup text. Returns null when the content is not a
  /// recognizable backup (not JSON, wrong format version, or a record
  /// the sync codec cannot read). Format v1 files (anime zone only)
  /// still parse; their batch-83 sections read as empty.
  static LocalBackupData? parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final version = (map['formatVersion'] as num?)?.toInt();
      if (version == null || version < 1 || version > formatVersion) {
        return null;
      }
      final histories = ((map['histories'] as List?) ?? const [])
          .whereType<Map>()
          .map((entry) =>
              HistorySyncCodec.historyFromJson(Map<String, dynamic>.from(entry)))
          .toList();
      final collectibles = ((map['collectibles'] as List?) ?? const [])
          .whereType<Map>()
          .map((entry) {
        final item = Map<String, dynamic>.from(entry);
        return CollectedBangumi(
          HistorySyncCodec.bangumiItemFromJson(
            Map<String, dynamic>.from(item['bangumiItem'] as Map),
          ),
          DateTime.tryParse(item['time'] as String? ?? '') ?? DateTime.now(),
          (item['type'] as num?)?.toInt() ?? 1,
        );
      }).toList();
      final searchHistories = ((map['searchHistories'] as List?) ?? const [])
          .whereType<Map>()
          .map((entry) {
            final item = Map<String, dynamic>.from(entry);
            return SearchHistory(
              item['keyword'] as String? ?? '',
              (item['timestamp'] as num?)?.toInt() ?? 0,
            );
          })
          .where((history) => history.keyword.isNotEmpty)
          .toList();
      final userLists = ((map['userLists'] as List?) ?? const [])
          .whereType<Map>()
          .map((entry) => UserList.fromJson(Map<String, dynamic>.from(entry)))
          .where((list) => list.id.isNotEmpty)
          .toList();
      final notesRaw = map['notes'];
      final notes = notesRaw is Map
          ? BangumiNotesCodec.decode(
              jsonEncode(Map<String, dynamic>.from(notesRaw)),
            )
          : <int, String>{};
      final mangaFavorites = <MangaFavorite>[
        for (final entry in (map['mangaFavorites'] as List?) ?? const [])
          if (entry is Map) ?MangaFavorite.fromJson(entry),
      ];
      final mangaProgress = <String, MangaProgress>{};
      final mangaProgressRaw = map['mangaProgress'];
      if (mangaProgressRaw is Map) {
        for (final entry in mangaProgressRaw.entries) {
          if (entry.value is Map) {
            final parsed = MangaProgress.fromJson(
              (entry.value as Map).cast<dynamic, dynamic>(),
            );
            if (parsed != null) mangaProgress[parsed.key] = parsed;
          }
        }
      }
      final novelFavorites = <NovelItem>[
        for (final entry in (map['novelFavorites'] as List?) ?? const [])
          if (entry is Map)
            ?NovelItem.fromJson(entry.cast<dynamic, dynamic>()),
      ];
      final novelProgress = <NovelProgress>[
        for (final entry in (map['novelProgress'] as List?) ?? const [])
          if (entry is Map)
            NovelProgress.fromJson(Map<String, dynamic>.from(entry)),
      ];
      final mangaDownloads = <MangaDownloadEntry>[
        for (final entry in (map['mangaDownloads'] as List?) ?? const [])
          if (entry is Map) ?MangaDownloadEntry.fromJson(entry),
      ];
      final animeDownloads = <DownloadRecord>[
        for (final entry in (map['animeDownloads'] as List?) ?? const [])
          if (entry is Map) ?downloadRecordFromJson(entry),
      ];
      return LocalBackupData(
        histories: histories,
        collectibles: collectibles,
        searchHistories: searchHistories,
        userLists: userLists,
        notes: notes,
        glassLevel: (map['glassLevel'] as num?)?.toInt(),
        mangaFavorites: mangaFavorites,
        mangaProgress: mangaProgress,
        novelFavorites: novelFavorites,
        novelProgress: novelProgress,
        mangaDownloads: mangaDownloads,
        animeDownloads: animeDownloads,
        mangaJsSourcesJson: map['mangaJsSourcesJson']?.toString() ?? '',
        novelSourcesJson: map['novelSourcesJson']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Batch 348a: per-episode progress merge for one history
  /// record. The record with the newer [History.lastWatchTime]
  /// provides the headline fields, but each episode's progress
  /// is kept from whichever side updated it last — restoring an
  /// older backup used to roll every episode back with it.
  static History mergeHistoryForRestore(History? local, History incoming) {
    if (local == null) return incoming;
    // B426: WanShu history.merge picks the newer record;
    // failure keeps the Dart comparison.
    final merged = WanShuEngine.mergeHistory(
      [
        {'id': local.key, 'updatedAt': local.lastWatchTime.millisecondsSinceEpoch}
      ],
      [
        {
          'id': incoming.key,
          'updatedAt': incoming.lastWatchTime.millisecondsSinceEpoch
        }
      ],
    )?['items'];
    final wanshuNewer = merged is List && merged.isNotEmpty
        ? (merged.first as Map)['updatedAt']
        : null;
    final base = wanshuNewer is num
        ? (wanshuNewer >= incoming.lastWatchTime.millisecondsSinceEpoch &&
                incoming.lastWatchTime.isAfter(local.lastWatchTime)
            ? incoming
            : local)
        : (incoming.lastWatchTime.isAfter(local.lastWatchTime)
            ? incoming
            : local);
    final other = identical(base, incoming) ? local : incoming;
    for (final entry in other.progresses.entries) {
      final kept = base.progresses[entry.key];
      if (kept == null ||
          entry.value.effectiveUpdatedAtMs(other.lastWatchTime) >
              kept.effectiveUpdatedAtMs(base.lastWatchTime)) {
        base.progresses[entry.key] = entry.value;
      }
    }
    return base;
  }

  /// Batch 348a: user lists merge by id instead of replacing the
  /// whole set (local-only lists vanished on restore). Same-id
  /// lists keep the local name/order and gain any ids only the
  /// backup had.
  static List<UserList> mergeUserLists(
    List<UserList> local,
    List<UserList> incoming,
  ) {
    final merged = <UserList>[
      for (final list in local)
        UserList(
          id: list.id,
          name: list.name,
          bangumiIds: [...list.bangumiIds],
        ),
    ];
    final byId = {for (final list in merged) list.id: list};
    for (final list in incoming) {
      final existing = byId[list.id];
      if (existing == null) {
        final copy = UserList(
          id: list.id,
          name: list.name,
          bangumiIds: [...list.bangumiIds],
        );
        merged.add(copy);
        byId[list.id] = copy;
      } else {
        for (final id in list.bangumiIds) {
          if (!existing.bangumiIds.contains(id)) {
            existing.bangumiIds.add(id);
          }
        }
      }
    }
    return merged;
  }

  /// Batch 348a: union of two installed-source registries (JSON
  /// arrays). Restoring used to overwrite the registry wholesale,
  /// uninstalling every source installed since the backup. Local
  /// entries win on the same identity so a restore cannot
  /// downgrade a source updated after the backup was taken.
  static String mergeSourceRegistryJson(String localRaw, String incomingRaw) {
    List<dynamic> decode(String raw) {
      if (raw.isEmpty) return const [];
      try {
        final decoded = jsonDecode(raw);
        return decoded is List ? decoded : const [];
      } catch (_) {
        return const [];
      }
    }

    String identityOf(dynamic entry) {
      if (entry is Map) {
        for (final field in const ['key', 'bookSourceUrl', 'id']) {
          final value = entry[field]?.toString() ?? '';
          if (value.isNotEmpty) return '$field:$value';
        }
      }
      return 'raw:${jsonEncode(entry)}';
    }

    final merged = <dynamic>[];
    final seen = <String>{};
    for (final entry in [...decode(localRaw), ...decode(incomingRaw)]) {
      if (seen.add(identityOf(entry))) merged.add(entry);
    }
    return jsonEncode(merged);
  }

  /// Merges [data] into local storage. Existing records with the same
  /// key are overwritten; records absent from the backup are kept.
  /// Batch 348a: "overwritten" is now newer-wins / union per
  /// section (see the merge helpers above) — an older backup no
  /// longer rolls back newer local progress, collections, lists,
  /// downloads or installed sources.
  static Future<LocalBackupApplyReport> apply(LocalBackupData data) async {
    // Serialized with playback progress writes so a tick landing
    // mid-restore cannot be overwritten by the older backup copy
    // (or overwrite it with a half-merged record).
    await HistoryStorageCoordinator().run(() async {
      final writes = <String, History>{};
      for (final history in data.histories) {
        final local = writes[history.key] ?? GStorage.histories.get(history.key);
        writes[history.key] = mergeHistoryForRestore(local, history);
      }
      if (writes.isNotEmpty) {
        await GStorage.histories.putAll(writes);
        await GStorage.histories.flush();
      }
    });
    await GStorage.applyRestoredCollectibles(data.collectibles);
    for (final history in data.searchHistories) {
      // Same timestamp, different keyword: nudge the key instead
      // of overwriting the other entry (mirrors the repository).
      var timestamp = history.timestamp;
      while (true) {
        final existing = GStorage.searchHistory.get(timestamp.toString());
        if (existing == null || existing.keyword == history.keyword) break;
        timestamp++;
      }
      await GStorage.searchHistory.put(
        timestamp.toString(),
        SearchHistory(history.keyword, timestamp),
      );
    }
    if (data.searchHistories.isNotEmpty) {
      await GStorage.searchHistory.flush();
    }
    if (data.userLists.isNotEmpty) {
      await UserListsStore.save(
        mergeUserLists(UserListsStore.load(), data.userLists),
      );
    }
    if (data.notes.isNotEmpty) {
      // Local notes win: the backup copy may predate an edit.
      final merged = {...data.notes, ...BangumiNotesStore.load()};
      await BangumiNotesStore.save(merged);
    }
    final glassLevel = data.glassLevel;
    if (glassLevel != null) {
      await GlassStyle.setLevel(glassLevel);
    }
    await MangaLibraryStore.mergeBackup(
      favorites: data.mangaFavorites,
      progress: data.mangaProgress,
    );
    await NovelLibraryStore.mergeBackup(
      favorites: data.novelFavorites,
      progress: data.novelProgress,
    );
    var downloadsRestored = 0;
    var downloadsSkipped = 0;
    final mangaResult =
        await MangaDownloadStore.mergeIndexEntries(data.mangaDownloads);
    downloadsRestored += mangaResult.$1;
    downloadsSkipped += mangaResult.$2;
    for (final record in data.animeDownloads) {
      // Only completed episodes whose local playlist file
      // is still on this device come back; anything else
      // would list as a download that cannot play.
      final kept = <int, DownloadEpisode>{};
      for (final entry in record.episodes.entries) {
        final episode = entry.value;
        if (episode.status == DownloadStatus.completed &&
            episode.localM3u8Path.isNotEmpty &&
            File(episode.localM3u8Path).existsSync()) {
          kept[entry.key] = episode;
        }
      }
      if (kept.isEmpty) {
        if (record.episodes.isNotEmpty) downloadsSkipped++;
        continue;
      }
      // Merge into the local record: episodes downloaded since
      // the backup must not be dropped by the restore.
      final local = GStorage.downloads.get(record.key);
      if (local == null) {
        record.episodes
          ..clear()
          ..addAll(kept);
        await GStorage.downloads.put(record.key, record);
      } else {
        for (final entry in kept.entries) {
          final existing = local.episodes[entry.key];
          if (existing == null ||
              existing.status != DownloadStatus.completed) {
            local.episodes[entry.key] = entry.value;
          }
        }
        await GStorage.downloads.put(local.key, local);
      }
      downloadsRestored++;
    }
    if (data.animeDownloads.isNotEmpty) {
      await GStorage.downloads.flush();
    }
    if (data.mangaJsSourcesJson.isNotEmpty) {
      await GStorage.putSetting(
        SettingsKeys.mangaJsSourcesJson,
        mergeSourceRegistryJson(
          GStorage.getSetting(SettingsKeys.mangaJsSourcesJson),
          data.mangaJsSourcesJson,
        ),
      );
      MangaSources.invalidateInstalledCaches();
    }
    if (data.novelSourcesJson.isNotEmpty) {
      await GStorage.putSetting(
        SettingsKeys.novelInstalledSourcesJson,
        mergeSourceRegistryJson(
          GStorage.getSetting(SettingsKeys.novelInstalledSourcesJson),
          data.novelSourcesJson,
        ),
      );
      NovelSources.invalidateImportedCache();
    }
    return LocalBackupApplyReport(
      downloadsRestored: downloadsRestored,
      downloadsSkipped: downloadsSkipped,
    );
  }
}
