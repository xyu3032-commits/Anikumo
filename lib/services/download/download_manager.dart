import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/request/clients/download_http_client.dart';
import 'package:anikumo/request/core/network_exception.dart';
import 'package:anikumo/utils/m3u8_parser.dart';
import 'package:anikumo/utils/m3u8_ad_filter.dart';
import 'package:anikumo/utils/format.dart' as fmt;
import 'package:anikumo/utils/file_system.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/download/download_directory_service.dart';
import 'package:anikumo/services/download/download_gate.dart';
import 'package:anikumo/services/download/download_organizer.dart';
import 'package:anikumo/services/download/download_queue_order.dart';
import 'package:anikumo/services/download/download_scheduler.dart';
import 'package:anikumo/services/download/download_transcode.dart';
import 'package:anikumo/services/download/rate_limiter.dart';
import 'package:anikumo/services/network/metered_network_service.dart';
import 'package:anikumo/services/notifications/download_notification_service.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:path/path.dart' as path;
import 'package:anikumo/utils/path_guard.dart';

class _NotM3u8Exception implements Exception {
  final String message;
  _NotM3u8Exception(this.message);
  @override
  String toString() => message;
}

class _InsufficientStorageException implements Exception {
  final int availableBytes;
  final int requiredBytes;
  _InsufficientStorageException(this.availableBytes, this.requiredBytes);
  @override
  String toString() => S.t('存储空间不足');
}

class DownloadTask {
  final String recordKey;
  final int episodeNumber;
  CancelToken cancelToken;
  bool isPaused;

  DownloadTask({
    required this.recordKey,
    required this.episodeNumber,
    CancelToken? cancelToken,
    this.isPaused = false,
  }) : cancelToken = cancelToken ?? CancelToken();
}

typedef ProgressCallback = void Function(
    String recordKey, int episodeNumber, DownloadEpisode episode, double speed);

final _m3u8SegmentFileNamePattern = RegExp(r'^seg_\d+\.ts$');

Future<int> calculateM3u8VideoBytes(String episodeDir) async {
  final dir = Directory(episodeDir);
  if (!await dir.exists()) return 0;

  var totalBytes = 0;
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.isNotEmpty
        ? Uri.decodeComponent(entity.uri.pathSegments.last)
        : entity.path.split(Platform.pathSeparator).last;
    if (!_m3u8SegmentFileNamePattern.hasMatch(name)) continue;

    try {
      totalBytes += await entity.length();
    } on FileSystemException {
      // Ignore transient filesystem failures while reporting display size.
    }
  }
  return totalBytes;
}

/// B367: plugin names become a directory segment
/// (`<bangumiId>_<pluginName>`); a name carrying a
/// separator or `..` (e.g. from a restored backup)
/// must not be able to climb out of the download root.
/// Other characters — spaces, dots, CJK — are kept, so
/// existing folders keep matching.
String sanitizePluginName(String pluginName) =>
    sanitizePluginNameSegment(pluginName);

/// B367: whether [dir] may be recursively deleted as a
/// download directory: strictly inside one of the
/// current download [roots] after normalization.
bool isDeletableDownloadDir(String dir, List<String> roots) =>
    isPathWithinAnyRoot(dir, roots);

class DownloadRequest {
  final String recordKey;
  final int bangumiId;
  final String pluginName;
  final int episodeNumber;
  final String m3u8Url;
  final Map<String, String> httpHeaders;
  final bool adBlockerEnabled;
  final DownloadEpisode episode;

  /// Batch 352 (#14): queue priority — higher starts
  /// sooner; manual downloads 0, smart prefetch -1.
  final int priority;

  const DownloadRequest({
    required this.recordKey,
    required this.bangumiId,
    required this.pluginName,
    required this.episodeNumber,
    required this.m3u8Url,
    required this.httpHeaders,
    required this.adBlockerEnabled,
    required this.episode,
    this.priority = 0,
  });
}

abstract class IDownloadManager {
  ProgressCallback? onProgress;

  bool isDownloading(String recordKey, int episodeNumber);
  Future<void> enqueue(DownloadRequest request);
  Future<void> enqueuePriority(DownloadRequest request);
  void pause(String recordKey, int episodeNumber);
  Future<void> resume(DownloadRequest request);
  void cancel(String recordKey, int episodeNumber);
  String? getLocalVideoPath(DownloadEpisode? episode);
  Future<void> deleteEpisodeFiles(
      int bangumiId, String pluginName, int episodeNumber,
      {DownloadEpisode? episode});
  Future<void> deleteRecordFiles(int bangumiId, String pluginName,
      {DownloadRecord? record});
  double getSpeed(String recordKey, int episodeNumber);

  /// Batch 300 (#21): pending queue, front first.
  List<DownloadRequest> get queuedRequests;
  void reorderQueued(int oldIndex, int newIndex);
  bool prioritizeQueued(String recordKey, int episodeNumber);
}

class _SpeedTracker {
  int _lastBytes = 0;
  DateTime _lastTime = DateTime.now();
  double currentSpeed = 0.0; // bytes/sec

  void update(int totalBytes) {
    final now = DateTime.now();
    final elapsed = now.difference(_lastTime).inMilliseconds;
    if (elapsed > 500) {
      final bytesDownloaded = totalBytes - _lastBytes;
      currentSpeed = bytesDownloaded / (elapsed / 1000);
      _lastBytes = totalBytes;
      _lastTime = now;
    }
  }

  void reset() {
    _lastBytes = 0;
    _lastTime = DateTime.now();
    currentSpeed = 0.0;
  }
}

class DownloadManager implements IDownloadManager {
  DownloadManager() {
    _loadSettings();
    // Batch 282 (#25): when the network turns
    // unmetered, Wi-Fi-gated queue entries may start.
    MeteredNetworkService.listenable.addListener(_onNetworkChanged);
    // B382 (#14): minute tick for the download window.
    Timer.periodic(
      const Duration(seconds: 60),
      (_) => _checkDownloadWindow(),
    );
  }

  void _checkDownloadWindow() {
    try {
      if (!GStorage.getSetting(SettingsKeys.downloadWindowPauseOutside)) {
        return;
      }
      final inside = inDownloadWindow(
        DateTime.now(),
        GStorage.getSetting(SettingsKeys.downloadWindowStartMinute),
        GStorage.getSetting(SettingsKeys.downloadWindowEndMinute),
      );
      if (!inside) {
        for (final task in _activeTasks.values.toList()) {
          if (task.isPaused) continue;
          final key = _taskKey(task.recordKey, task.episodeNumber);
          final record = GStorage.downloads.get(task.recordKey);
          final episode = record?.episodes[task.episodeNumber];
          if (record == null || episode == null) continue;
          _windowPausedKeys.add(key);
          _queue.add(DownloadRequest(
            recordKey: task.recordKey,
            bangumiId: record.bangumiId,
            pluginName: record.pluginName,
            episodeNumber: task.episodeNumber,
            m3u8Url: episode.networkM3u8Url,
            httpHeaders: const {},
            adBlockerEnabled: false,
            episode: episode,
          ));
          episode.status = DownloadStatus.pending;
          pause(task.recordKey, task.episodeNumber);
        }
      } else if (_windowPausedKeys.isNotEmpty) {
        _processQueue();
      }
    } catch (_) {
      // Window enforcement is best-effort.
    }
  }

  void _onNetworkChanged() {
    if (!MeteredNetworkService.isMetered) _processQueue();
  }

  final DownloadHttpClient _http = DownloadHttpClient.instance;
  final DownloadDirectoryService _directoryService = DownloadDirectoryService();

  final Map<String, DownloadTask> _activeTasks = {};
  // B382 (#14): requests paused by the download window,
  // re-queued so they resume when the window opens.
  final Set<String> _windowPausedKeys = {};
  final List<DownloadRequest> _queue = [];
  final Map<String, _SpeedTracker> _speedTrackers = {};

  /// Batch 287 (#9): last episode status seen per task
  /// key, so the terminal transition (completed /
  /// failed) notifies exactly once per download run.
  final Map<String, int> _noticeStatus = {};
  int maxParallelEpisodes = 2;
  int maxParallelSegments = 3;
  int _runningCount = 0;

  @override
  ProgressCallback? onProgress;

  static const _minRequiredSpace = 100 * 1024 * 1024; // 100MB minimum
  static const _storageChannel = MethodChannel('com.anikumo.app/storage');

  void _loadSettings() {
    maxParallelEpisodes =
        GStorage.getSetting(SettingsKeys.downloadParallelEpisodes);
    maxParallelSegments =
        GStorage.getSetting(SettingsKeys.downloadParallelSegments);
  }

  /// Returns available bytes, or -1 if unable to determine
  Future<int> _getAvailableStorage(String path) async {
    try {
      final result = await _storageChannel.invokeMethod<int>(
        'getAvailableStorage',
        {'path': path},
      );
      return result ?? -1;
    } on MissingPluginException {
      return -1;
    } catch (e) {
      AnikumoLogger().w('DownloadManager: failed to get storage info', error: e);
      return -1;
    }
  }

  Future<void> _checkStorageSpace(String downloadDir,
      {int requiredBytes = 0}) async {
    final available = await _getAvailableStorage(downloadDir);
    if (available == -1) return; // Skip check if unable to determine

    final required = requiredBytes > 0 ? requiredBytes : _minRequiredSpace;
    if (available < required) {
      throw _InsufficientStorageException(available, required);
    }
  }

  String _getStorageErrorMessage(FileSystemException e) {
    // POSIX error code 28 = ENOSPC (No space left on device)
    if (e.osError?.errorCode == 28) {
      return S.t('存储空间不足，请清理后重试');
    }
    // POSIX error code 13 = EACCES (Permission denied)
    if (e.osError?.errorCode == 13) {
      return S.t('存储权限被拒绝');
    }
    // POSIX error code 30 = EROFS (Read-only file system)
    if (e.osError?.errorCode == 30) {
      return S.t('存储为只读，无法写入');
    }
    return S.f('存储错误: {}', [e.message]);
  }

  @override
  double getSpeed(String recordKey, int episodeNumber) {
    final key = _taskKey(recordKey, episodeNumber);
    return _speedTrackers[key]?.currentSpeed ?? 0.0;
  }

  String _taskKey(String recordKey, int episodeNumber) =>
      '${recordKey}_$episodeNumber';

  @override
  bool isDownloading(String recordKey, int episodeNumber) =>
      _activeTasks.containsKey(_taskKey(recordKey, episodeNumber));

  String _getEpisodeDir(String downloadBase, int bangumiId, String pluginName,
      int episodeNumber) {
    return path.join(downloadBase,
        '${bangumiId}_${sanitizePluginName(pluginName)}', '$episodeNumber');
  }

  /// B367: roots a stored episode directory may live
  /// under. B375 (#8): the recorded roots (current +
  /// previous custom directories, raw) count even while
  /// a root temporarily does not exist — deriving roots
  /// from getDownloadDirectory() dropped the custom root
  /// exactly when it was missing, so old downloads could
  /// neither be deleted nor resumed.
  Future<List<String>> _downloadRoots() async {
    return <String>{
      await getDefaultDownloadDirectory(),
      ..._directoryService.recordedRoots,
    }.toList();
  }

  /// B367: recursive delete with a root check. A stored
  /// directory outside every download root (forged by a
  /// backup, or left under a since-changed custom root)
  /// is refused — the caller still clears the record.
  Future<void> _deleteDownloadDir(String dirPath) async {
    final roots = await _downloadRoots();
    var allowed = isDeletableDownloadDir(dirPath, roots);
    if (allowed) {
      allowed = false;
      for (final root in roots) {
        if (await isPathWithinRootResolved(root, dirPath)) {
          allowed = true;
          break;
        }
      }
    }
    if (!allowed) {
      AnikumoLogger().w(
        'DownloadManager: refusing to delete directory outside '
        'the download roots: $dirPath',
      );
      return;
    }
    final dir = Directory(dirPath);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// Resolves the episode directory (kept from a previous attempt if any),
  /// verifies it is writable, and persists it on the episode.
  Future<String> _prepareEpisodeDir(
    DownloadEpisode episode,
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final storedDir = episode.downloadDirectory.trim();
    // B367: a stored directory outside the download
    // roots (e.g. forged by a restored backup) is not
    // written to either; fall back to the computed one.
    final roots = await _downloadRoots();
    final storedRoot = storedDir.isEmpty
        ? null
        : roots.where((root) => isPathWithinRoot(root, storedDir)).firstOrNull;
    // B375 (#8): a recorded directory whose root is
    // currently missing (SD removed) must not be
    // recreated on the wrong volume or silently swapped
    // for the fallback — fail clearly and keep the
    // recorded path so resume works when it returns.
    if (storedRoot != null &&
        storedRoot != await getDefaultDownloadDirectory() &&
        !await Directory(storedRoot).exists()) {
      throw DownloadDirectoryException(
        S.t('原下载目录当前不可用（可能已移除），恢复该目录后可继续下载'),
      );
    }
    final episodeDir = storedRoot != null
        ? storedDir
        : _getEpisodeDir(await _directoryService.getDownloadDirectory(),
            bangumiId, pluginName, episodeNumber);
    await ensureDirectoryWritable(episodeDir);
    episode.downloadDirectory = episodeDir;
    await _checkStorageSpace(episodeDir);
    return episodeDir;
  }

  /// Directory to remove for an episode: the recorded one, or the default
  /// location for episodes that never started downloading.
  Future<String> _episodeDirForDeletion(
    DownloadEpisode? episode,
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final storedDir = episode?.downloadDirectory.trim() ?? '';
    if (storedDir.isNotEmpty) return storedDir;
    return _getEpisodeDir(await getDefaultDownloadDirectory(), bangumiId,
        pluginName, episodeNumber);
  }

  @override
  Future<void> enqueue(DownloadRequest request) async {
    final key = _taskKey(request.recordKey, request.episodeNumber);
    if (_activeTasks.containsKey(key)) return;

    final task = DownloadTask(
      recordKey: request.recordKey,
      episodeNumber: request.episodeNumber,
    );

    // Batch 282 (#25): the Wi-Fi-only gate queues the
    // request exactly like the parallel limit does.
    if (_runningCount < maxParallelEpisodes &&
        !DownloadGate.blockedNow()) {
      _runningCount++;
      _activeTasks[key] = task;
      _runEpisodeDownload(
        task: task,
        bangumiId: request.bangumiId,
        pluginName: request.pluginName,
        m3u8Url: request.m3u8Url,
        httpHeaders: request.httpHeaders,
        adBlockerEnabled: request.adBlockerEnabled,
        episode: request.episode,
      );
    } else {
      request.episode.status = DownloadStatus.pending;
      _queue.add(request);
      _sortQueueByPriority();
      _activeTasks[key] = task;
    }
  }

  @override
  Future<void> enqueuePriority(DownloadRequest request) async {
    final key = _taskKey(request.recordKey, request.episodeNumber);

    _queue.removeWhere(
      (r) =>
          r.recordKey == request.recordKey &&
          r.episodeNumber == request.episodeNumber,
    );
    _activeTasks.remove(key);

    final task = DownloadTask(
      recordKey: request.recordKey,
      episodeNumber: request.episodeNumber,
    );

    // Batch 282 (#25): even a priority download waits
    // for Wi-Fi when the gate is on — it queues at the
    // front instead of starting.
    if (DownloadGate.blockedNow()) {
      request.episode.status = DownloadStatus.pending;
      _queue.insert(0, request);
      _activeTasks[key] = task;
      return;
    }

    // Start immediately, bypassing the parallel limit (priority download)
    _runningCount++;
    _activeTasks[key] = task;
    _runEpisodeDownload(
      task: task,
      bangumiId: request.bangumiId,
      pluginName: request.pluginName,
      m3u8Url: request.m3u8Url,
      httpHeaders: request.httpHeaders,
      adBlockerEnabled: request.adBlockerEnabled,
      episode: request.episode,
    );
  }

  @override
  void pause(String recordKey, int episodeNumber) {
    final key = _taskKey(recordKey, episodeNumber);
    final task = _activeTasks[key];
    if (task != null) {
      task.isPaused = true;
      task.cancelToken.cancel('paused');
    }
  }

  @override
  Future<void> resume(DownloadRequest request) async {
    final key = _taskKey(request.recordKey, request.episodeNumber);
    _activeTasks.remove(key);

    final task = DownloadTask(
      recordKey: request.recordKey,
      episodeNumber: request.episodeNumber,
    );
    _activeTasks[key] = task;

    if (_runningCount < maxParallelEpisodes &&
        !DownloadGate.blockedNow()) {
      _runningCount++;
      _runEpisodeDownload(
        task: task,
        bangumiId: request.bangumiId,
        pluginName: request.pluginName,
        m3u8Url: request.m3u8Url,
        httpHeaders: request.httpHeaders,
        adBlockerEnabled: request.adBlockerEnabled,
        episode: request.episode,
      );
    } else {
      if (DownloadGate.blockedNow()) {
        request.episode.status = DownloadStatus.pending;
      }
      _queue.add(request);
      _sortQueueByPriority();
    }
  }

  @override
  void cancel(String recordKey, int episodeNumber) {
    final key = _taskKey(recordKey, episodeNumber);
    final task = _activeTasks[key];
    if (task != null) {
      // The unwinding worker then leaves its episode paused, never active.
      task.isPaused = true;
      task.cancelToken.cancel('cancelled');
      _activeTasks.remove(key);
      _queue.removeWhere(
        (r) => r.recordKey == recordKey && r.episodeNumber == episodeNumber,
      );
    }
  }

  // Batch 300 (#21): queue priority. Reordering only
  // affects what starts next; running downloads are
  // never interrupted.
  @override
  List<DownloadRequest> get queuedRequests => List.unmodifiable(_queue);

  @override
  void reorderQueued(int oldIndex, int newIndex) =>
      reorderQueueInPlace(_queue, oldIndex, newIndex);

  @override
  bool prioritizeQueued(String recordKey, int episodeNumber) {
    final request = _queue
        .where((r) =>
            r.recordKey == recordKey && r.episodeNumber == episodeNumber)
        .firstOrNull;
    if (request == null) return false;
    return moveQueueItemToFront(_queue, request);
  }

  void _sortQueueByPriority() {
    final sorted = DownloadScheduler.sortByPriority(
      _queue,
      (r) => r.priority,
    );
    _queue
      ..clear()
      ..addAll(sorted);
  }

  void _processQueue() {
    // Batch 282 (#25): gated starts stay queued.
    if (DownloadGate.blockedNow()) return;
    while (_runningCount < maxParallelEpisodes && _queue.isNotEmpty) {
      final request = _queue.removeAt(0);
      final key = _taskKey(request.recordKey, request.episodeNumber);
      var existingTask = _activeTasks[key];
      if (existingTask != null &&
          (existingTask.isPaused ||
              existingTask.cancelToken.isCancelled) &&
          _windowPausedKeys.remove(key)) {
        // B382 (#14): window-paused work resumes with a
        // fresh task once the window opens.
        existingTask = DownloadTask(
          recordKey: request.recordKey,
          episodeNumber: request.episodeNumber,
        );
        _activeTasks[key] = existingTask;
      }
      if (existingTask == null ||
          existingTask.isPaused ||
          existingTask.cancelToken.isCancelled) {
        _activeTasks.remove(key);
        continue;
      }

      _runningCount++;
      _runEpisodeDownload(
        task: existingTask,
        bangumiId: request.bangumiId,
        pluginName: request.pluginName,
        m3u8Url: request.m3u8Url,
        httpHeaders: request.httpHeaders,
        adBlockerEnabled: request.adBlockerEnabled,
        episode: request.episode,
      );
    }
  }

  Future<void> _runEpisodeDownload({
    required DownloadTask task,
    required int bangumiId,
    required String pluginName,
    required String m3u8Url,
    required Map<String, String> httpHeaders,
    required bool adBlockerEnabled,
    required DownloadEpisode episode,
  }) async {
    final key = _taskKey(task.recordKey, task.episodeNumber);
    try {
      final episodeDir = await _prepareEpisodeDir(
          episode, bangumiId, pluginName, task.episodeNumber);

      episode.status = DownloadStatus.downloading;
      episode.networkM3u8Url = m3u8Url;
      _notifyProgress(task, episode);

      String m3u8Content;
      try {
        m3u8Content = await _fetchM3u8(m3u8Url, httpHeaders, task.cancelToken);
      } on _NotM3u8Exception {
        AnikumoLogger().i(
          'DownloadManager: URL is not M3U8, falling back to direct file download '
          'for episode ${task.episodeNumber}',
        );
        await _runDirectFileDownload(
          task: task,
          bangumiId: bangumiId,
          pluginName: pluginName,
          videoUrl: m3u8Url,
          httpHeaders: httpHeaders,
          episode: episode,
        );
        return;
      }

      final type = M3u8Parser.detectType(m3u8Content);
      String mediaM3u8Content = m3u8Content;
      String mediaM3u8Url = m3u8Url;

      if (type == M3u8Type.master) {
        final master = M3u8Parser.parseMasterPlaylist(m3u8Content, m3u8Url);
        final bestVariant = master.bestVariantOrNull;
        if (bestVariant == null) {
          // B379: master playlist without any variant is a
          // clean failure, not a reduce-on-empty crash.
          episode.status = DownloadStatus.failed;
          episode.errorMessage = S.t('M3U8 中未找到可下载的分片');
          _notifyProgress(task, episode);
          return;
        }
        mediaM3u8Url = bestVariant.uri;
        mediaM3u8Content =
            await _fetchM3u8(mediaM3u8Url, httpHeaders, task.cancelToken);
      }

      final playlist =
          M3u8Parser.parseMediaPlaylist(mediaM3u8Content, mediaM3u8Url);

      // 展开嵌套 m3u8 片段（部分源将实际内容嵌套在 m3u8 引用中）
      final resolvedSegments = await M3u8Parser.resolveNestedSegments(
        playlist.segments,
        (url) => _fetchM3u8(url, httpHeaders, task.cancelToken),
      );
      final resolvedPlaylist = M3u8MediaPlaylist(
        segments: resolvedSegments,
        targetDuration: playlist.targetDuration,
        isVod: playlist.isVod,
      );

      if (!resolvedPlaylist.isVod) {
        episode.status = DownloadStatus.failed;
        episode.errorMessage = S.t('不支持下载直播流 (无有效分片)');
        _notifyProgress(task, episode);
        return;
      }

      if (resolvedPlaylist.segments.isEmpty) {
        episode.status = DownloadStatus.failed;
        episode.errorMessage = S.t('M3U8 中未找到可下载的分片');
        _notifyProgress(task, episode);
        return;
      }

      List<M3u8Segment> segments = resolvedPlaylist.segments;
      if (adBlockerEnabled) {
        segments = M3u8AdFilter.filterAds(segments);
      }

      final keys = M3u8Parser.extractUniqueKeys(
        M3u8MediaPlaylist(
          segments: segments,
          targetDuration: resolvedPlaylist.targetDuration,
          isVod: true,
        ),
      );
      final keyUriToLocal = <String, String>{};
      for (int i = 0; i < keys.length; i++) {
        final keyFile = 'key_$i.key';
        final keyPath = path.join(episodeDir, keyFile);
        await _downloadFile(
            keys[i].uri, keyPath, httpHeaders, task.cancelToken);
        keyUriToLocal[keys[i].uri] = keyFile;
      }

      episode.totalSegments = segments.length;
      episode.downloadedSegments = 0;
      _notifyProgress(task, episode);
      final episodeDirObj = Directory(episodeDir);
      if (await episodeDirObj.exists()) {
        await for (final entity in episodeDirObj.list()) {
          if (entity.path.endsWith('.tmp')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }

      final existingSegments = <int>{};
      var existingBytes = 0;
      for (int i = 0; i < segments.length; i++) {
        final segFile = File(
            path.join(episodeDir, 'seg_${i.toString().padLeft(5, '0')}.ts'));
        if (await segFile.exists()) {
          final segmentBytes = await segFile.length();
          if (segmentBytes <= 0) continue;
          existingSegments.add(i);
          episode.downloadedSegments++;
          existingBytes += segmentBytes;
        }
      }
      episode.totalBytes = existingBytes;
      episode.progressPercent = episode.totalSegments > 0
          ? episode.downloadedSegments / episode.totalSegments
          : 0.0;
      _notifyProgress(task, episode);

      final pendingIndices = <int>[];
      for (int i = 0; i < segments.length; i++) {
        if (!existingSegments.contains(i)) {
          pendingIndices.add(i);
        }
      }

      var sessionBytes = 0;
      final completer = Completer<void>();
      int completedCount = 0;
      int failedCount = 0;
      final semaphore = _Semaphore(maxParallelSegments);

      _speedTrackers[key] = _SpeedTracker();

      if (pendingIndices.isEmpty) {
      } else {
        for (final idx in pendingIndices) {
          if (task.isPaused || task.cancelToken.isCancelled) break;

          await semaphore.acquire();
          if (task.isPaused || task.cancelToken.isCancelled) {
            semaphore.release();
            break;
          }

          _downloadSegmentWithRetry(
            segments[idx].uri,
            path.join(episodeDir, 'seg_${idx.toString().padLeft(5, '0')}.ts'),
            httpHeaders,
            task.cancelToken,
          ).then((bytes) {
            sessionBytes += bytes;
            episode.downloadedSegments++;
            episode.totalBytes = existingBytes + sessionBytes;
            episode.progressPercent =
                episode.downloadedSegments / episode.totalSegments;
            _speedTrackers[key]?.update(sessionBytes);
            _notifyProgress(task, episode);
            completedCount++;
            semaphore.release();
            if (completedCount + failedCount == pendingIndices.length) {
              completer.complete();
            }
          }).catchError((e) {
            failedCount++;
            semaphore.release();
            if (completedCount + failedCount == pendingIndices.length) {
              completer.complete();
            }
          });
        }

        if (!task.isPaused &&
            !task.cancelToken.isCancelled &&
            pendingIndices.isNotEmpty) {
          await completer.future;
        }
      }

      if (task.isPaused || task.cancelToken.isCancelled) {
        if (task.isPaused) {
          episode.status = DownloadStatus.paused;
        }
        _notifyProgress(task, episode);
        return;
      }

      if (failedCount > 0) {
        episode.status = DownloadStatus.failed;
        episode.errorMessage = S.f('{} 个分片下载失败', [failedCount]);
        _notifyProgress(task, episode);
        return;
      }

      final targetDuration = adBlockerEnabled
          ? M3u8AdFilter.calculateTargetDuration(segments)
          : resolvedPlaylist.targetDuration;
      final localM3u8 = M3u8Parser.buildLocalM3u8(
        segments,
        targetDuration: targetDuration,
        keyUriToLocal: keyUriToLocal,
      );
      final m3u8Path = path.join(episodeDir, 'playlist.m3u8');
      await File(m3u8Path).writeAsString(localM3u8);
      final finalVideoBytes = await calculateM3u8VideoBytes(episodeDir);

      episode.status = DownloadStatus.completed;
      episode.localM3u8Path = m3u8Path;
      episode.progressPercent = 1.0;
      episode.completedAt = DateTime.now();
      episode.totalBytes =
          finalVideoBytes > 0 ? finalVideoBytes : existingBytes + sessionBytes;
      _notifyProgress(task, episode);
      // B391 (#12): queue the transcode plan (explicit
      // no-transcoder status; file untouched).
      unawaited(
        DownloadTranscode.onDownloadCompleted(
          title: task.recordKey,
          path: episodeDir,
          sourceBytes: episode.totalBytes,
        ).catchError((_) => false),
      );

      AnikumoLogger().i(
        'DownloadManager: episode ${task.episodeNumber} completed. '
        '${segments.length} segments, ${(episode.totalBytes / 1024 / 1024).toStringAsFixed(1)} MB',
      );
    } on _InsufficientStorageException catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage =
          S.f('存储空间不足 (可用: {})', [fmt.formatBytes(e.availableBytes)]);
      _notifyProgress(task, episode);
      AnikumoLogger().w('DownloadManager: insufficient storage space', error: e);
    } on FileSystemException catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage = _getStorageErrorMessage(e);
      _notifyProgress(task, episode);
      AnikumoLogger().e('DownloadManager: file system error', error: e);
    } on NetworkException catch (e) {
      if (e.type == NetworkExceptionType.cancel) {
        if (task.isPaused) {
          episode.status = DownloadStatus.paused;
        }
      } else {
        episode.status = DownloadStatus.failed;
        episode.errorMessage = e.message;
      }
      _notifyProgress(task, episode);
    } catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage = e.toString();
      _notifyProgress(task, episode);
      AnikumoLogger().e('DownloadManager: episode download failed', error: e);
    } finally {
      _onTaskComplete(task);
    }
  }

  Future<void> _runDirectFileDownload({
    required DownloadTask task,
    required int bangumiId,
    required String pluginName,
    required String videoUrl,
    required Map<String, String> httpHeaders,
    required DownloadEpisode episode,
  }) async {
    final key = _taskKey(task.recordKey, task.episodeNumber);
    try {
      final episodeDir = await _prepareEpisodeDir(
          episode, bangumiId, pluginName, task.episodeNumber);

      final filePath = path.join(episodeDir, 'video.mp4');
      final tmpPath = '$filePath.tmp';

      int existingBytes = 0;
      final tmpFile = File(tmpPath);
      if (await tmpFile.exists()) {
        existingBytes = await tmpFile.length();
      }

      episode.totalSegments = 1;
      episode.downloadedSegments = 0;
      _notifyProgress(task, episode);

      final requestHeaders = Map<String, String>.from(httpHeaders);
      bool useRange = existingBytes > 0;
      if (useRange) {
        requestHeaders['Range'] = 'bytes=$existingBytes-';
      }

      Response<ResponseBody> response;
      try {
        response = await _http.getStream(
          videoUrl,
          headers: requestHeaders,
          receiveTimeout: const Duration(minutes: 30),
          cancelToken: task.cancelToken,
        );
      } on NetworkException catch (e) {
        if (e.statusCode == 416 && useRange) {
          AnikumoLogger().w(
            'DownloadManager: 416 Range Not Satisfiable, deleting tmp file and retrying',
          );
          await tmpFile.delete();
          existingBytes = 0;
          requestHeaders.remove('Range');
          response = await _http.getStream(
            videoUrl,
            headers: requestHeaders,
            receiveTimeout: const Duration(minutes: 30),
            cancelToken: task.cancelToken,
          );
        } else {
          rethrow;
        }
      }

      final contentRange = response.headers.value('content-range');
      final contentLength = int.tryParse(
              response.headers.value(Headers.contentLengthHeader) ?? '') ??
          0;
      int totalSize;
      if (contentRange != null) {
        final totalMatch = RegExp(r'/(\d+)').firstMatch(contentRange);
        totalSize = totalMatch != null ? int.parse(totalMatch.group(1)!) : 0;
      } else {
        totalSize = existingBytes + contentLength;
      }

      final raf = await tmpFile.open(
          mode: existingBytes > 0 ? FileMode.append : FileMode.write);
      int received = existingBytes;

      _speedTrackers[key] = _SpeedTracker();

      try {
        // Batch 282 (#26): the shared rate limiter
        // paces this stream when a cap is configured.
        await for (final chunk
            in DownloadRateLimiter.throttle(response.data!.stream)) {
          if (task.isPaused || task.cancelToken.isCancelled) break;
          await raf.writeFrom(chunk);
          received += chunk.length;
          episode.totalBytes = received;
          episode.progressPercent = totalSize > 0 ? received / totalSize : 0;
          // Update speed tracker
          _speedTrackers[key]?.update(received);
          _notifyProgress(task, episode);
        }
      } finally {
        await raf.close();
      }

      if (task.isPaused || task.cancelToken.isCancelled) {
        if (task.isPaused) {
          episode.status = DownloadStatus.paused;
        }
        _notifyProgress(task, episode);
        return;
      }

      await File(tmpPath).rename(filePath);

      episode.status = DownloadStatus.completed;
      episode.localM3u8Path = filePath;
      episode.downloadedSegments = 1;
      episode.progressPercent = 1.0;
      episode.completedAt = DateTime.now();
      episode.totalBytes = await File(filePath).length();
      _notifyProgress(task, episode);
      unawaited(
        DownloadTranscode.onDownloadCompleted(
          title: task.recordKey,
          path: filePath,
          sourceBytes: episode.totalBytes,
        ).catchError((_) => false),
      );

      AnikumoLogger().i(
        'DownloadManager: episode ${task.episodeNumber} completed (direct download). '
        '${(episode.totalBytes / 1024 / 1024).toStringAsFixed(1)} MB',
      );
    } on _InsufficientStorageException catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage =
          S.f('存储空间不足 (可用: {})', [fmt.formatBytes(e.availableBytes)]);
      _notifyProgress(task, episode);
      AnikumoLogger().w('DownloadManager: insufficient storage space', error: e);
    } on FileSystemException catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage = _getStorageErrorMessage(e);
      _notifyProgress(task, episode);
      AnikumoLogger().e('DownloadManager: file system error', error: e);
    } on NetworkException catch (e) {
      if (e.type == NetworkExceptionType.cancel) {
        if (task.isPaused) {
          episode.status = DownloadStatus.paused;
        }
      } else {
        episode.status = DownloadStatus.failed;
        episode.errorMessage = e.message;
      }
      _notifyProgress(task, episode);
    } catch (e) {
      episode.status = DownloadStatus.failed;
      episode.errorMessage = e.toString();
      _notifyProgress(task, episode);
      AnikumoLogger()
          .e('DownloadManager: direct file download failed', error: e);
    }
  }

  void _onTaskComplete(DownloadTask task) {
    final key = _taskKey(task.recordKey, task.episodeNumber);
    // A retry may already own this key while the cancelled task is unwinding.
    if (_activeTasks[key] == null || identical(_activeTasks[key], task)) {
      _activeTasks.remove(key);
      _speedTrackers.remove(key);
      _noticeStatus.remove(key);
    }
    _runningCount--;
    _processQueue();
  }

  void _notifyProgress(DownloadTask task, DownloadEpisode episode) {
    final key = _taskKey(task.recordKey, task.episodeNumber);
    // Cancelled or superseded tasks no longer own the episode.
    if (!identical(_activeTasks[key], task)) return;
    // Batch 287 (#9): this is the single choke point
    // every status change flows through (HLS and direct
    // downloads alike) — a terminal transition posts
    // the download-finished notification exactly once.
    final noticeKind = DownloadNotificationService.noticeForTransition(
      _noticeStatus[key],
      episode.status,
    );
    _noticeStatus[key] = episode.status;
    if (noticeKind != null) {
      unawaited(
        DownloadNotificationService.notifyAnimeEpisode(
          bangumiName:
              GStorage.downloads.get(task.recordKey)?.bangumiName ?? '',
          episodeNumber: task.episodeNumber,
          kind: noticeKind,
        ),
      );
    }
    final speed = _speedTrackers[key]?.currentSpeed ?? 0.0;
    onProgress?.call(task.recordKey, task.episodeNumber, episode, speed);
    // Batch 352 (#14): auto-clean a just-finished
    // download the user has already watched (opt-in).
    if (noticeKind != null &&
        episode.status == DownloadStatus.completed) {
      unawaited(_maybeOrganize(task, episode));
      unawaited(_maybeCleanWatched(task, episode));
    }
  }

  /// B382 (#11): rename the finished episode folder by
  /// the user's template (opt-in). Failure keeps the
  /// original path; playback paths are rewritten only
  /// after a successful rename.
  Future<void> _maybeOrganize(
    DownloadTask task,
    DownloadEpisode episode,
  ) async {
    try {
      if (!GStorage.getSetting(SettingsKeys.downloadOrganizeEnabled)) {
        return;
      }
      final record = GStorage.downloads.get(task.recordKey);
      if (record == null || episode.downloadDirectory.isEmpty) return;
      final renamed = await applyOrganize(
        episodeDir: episode.downloadDirectory,
        template:
            GStorage.getSetting(SettingsKeys.downloadOrganizeTemplate),
        title: record.bangumiName,
        episode: task.episodeNumber,
        source: record.pluginName,
      );
      if (renamed == null) return;
      final oldDir = episode.downloadDirectory;
      episode.downloadDirectory = renamed;
      if (episode.localM3u8Path.startsWith(oldDir)) {
        episode.localM3u8Path =
            renamed + episode.localM3u8Path.substring(oldDir.length);
      }
      await GStorage.downloads.put(task.recordKey, record);
    } catch (_) {
      // Organisation is cosmetic; never break downloads.
    }
  }

  Future<void> _maybeCleanWatched(
    DownloadTask task,
    DownloadEpisode episode,
  ) async {
    try {
      if (!GStorage.getSetting(SettingsKeys.downloadAutoCleanWatched)) {
        return;
      }
      final record = GStorage.downloads.get(task.recordKey);
      if (record == null) return;
      var watched = false;
      for (final history in GStorage.histories.values) {
        if (history.bangumiItem.id != record.bangumiId) continue;
        final progress = history.progresses[task.episodeNumber];
        if (DownloadScheduler.isWatched(
          episodeNumber: task.episodeNumber,
          lastWatchEpisode: history.lastWatchEpisode,
          progressSeconds: progress?.progress.inSeconds ?? 0,
        )) {
          watched = true;
          break;
        }
      }
      if (!watched) return;
      await deleteEpisodeFiles(
        record.bangumiId,
        record.pluginName,
        task.episodeNumber,
        episode: episode,
      );
      episode.status = DownloadStatus.paused;
      episode.localM3u8Path = '';
      episode.progressPercent = 0;
      episode.downloadedSegments = 0;
      onProgress?.call(task.recordKey, task.episodeNumber, episode, 0);
    } catch (_) {
      // Cleanup is best-effort; never break downloads.
    }
  }

  Future<String> _fetchM3u8(
      String url, Map<String, String> headers, CancelToken cancelToken) async {
    final fetchToken = CancelToken();

    if (cancelToken.isCancelled) {
      throw NetworkException(
        type: NetworkExceptionType.cancel,
        message: S.t('请求已被取消，请重新请求'),
      );
    }

    try {
      final content = await _http.getPlain(
        url,
        headers: headers,
        receiveTimeout: const Duration(seconds: 15),
        cancelToken: fetchToken,
        onReceiveProgress: (received, total) {
          if (cancelToken.isCancelled) {
            fetchToken.cancel('task cancelled');
            return;
          }
          if (received > 2 * 1024 * 1024) {
            fetchToken.cancel('too large');
          }
        },
      );

      final trimmed = content.trimLeft();
      if (!trimmed.startsWith('#EXTM3U')) {
        throw _NotM3u8Exception(S.t('URL 不是 M3U8 播放列表'));
      }

      return content;
    } on NetworkException catch (e) {
      if (cancelToken.isCancelled) rethrow;
      if (e.type == NetworkExceptionType.cancel) {
        throw _NotM3u8Exception(S.t('响应过大，非 M3U8 播放列表'));
      }
      rethrow;
    }
  }

  /// Batch 282 (#26): streamed file download used by
  /// segments and key files. Dio's `download()` hides
  /// the byte stream, so the shared rate limiter can
  /// only pace transfers that are consumed as a Dart
  /// stream — this helper is that consumption point.
  /// Cancel works exactly like before: cancelling the
  /// token aborts the request and errors the stream.
  Future<void> _downloadToFileStreamed(
    String url,
    String savePath,
    Map<String, String> headers,
    CancelToken cancelToken,
  ) async {
    final response = await _http.getStream(
      url,
      headers: headers,
      cancelToken: cancelToken,
    );
    final sink = File(savePath).openWrite();
    try {
      await for (final chunk
          in DownloadRateLimiter.throttle(response.data!.stream)) {
        sink.add(chunk);
      }
    } finally {
      await sink.close();
    }
  }

  Future<void> _downloadFile(String url, String savePath,
      Map<String, String> headers, CancelToken cancelToken) async {
    await _downloadToFileStreamed(url, savePath, headers, cancelToken);
  }

  Future<int> _downloadSegmentWithRetry(
    String url,
    String savePath,
    Map<String, String> headers,
    CancelToken cancelToken, {
    int maxRetries = 3,
  }) async {
    final tmpPath = '$savePath.tmp';
    int retryCount = 0;
    while (true) {
      try {
        await _downloadToFileStreamed(url, tmpPath, headers, cancelToken);
        await File(tmpPath).rename(savePath);
        return await File(savePath).length();
      } catch (e) {
        try {
          final tmpFile = File(tmpPath);
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
        if (cancelToken.isCancelled) rethrow;
        retryCount++;
        if (retryCount >= maxRetries) rethrow;
        final delay = Duration(seconds: [1, 3, 9][retryCount - 1]);
        await Future.delayed(delay);
      }
    }
  }

  @override
  Future<void> deleteEpisodeFiles(
      int bangumiId, String pluginName, int episodeNumber,
      {DownloadEpisode? episode}) async {
    await _deleteDownloadDir(await _episodeDirForDeletion(
        episode, bangumiId, pluginName, episodeNumber));
  }

  @override
  Future<void> deleteRecordFiles(int bangumiId, String pluginName,
      {DownloadRecord? record}) async {
    if (record == null) {
      await _deleteDownloadDir(path.join(await getDefaultDownloadDirectory(),
          '${bangumiId}_${sanitizePluginName(pluginName)}'));
      return;
    }

    // Episodes may live under different base directories, so delete each
    // episode directory individually.
    final parentDirs = <String>{};
    for (final entry in record.episodes.entries) {
      final episodeDir = await _episodeDirForDeletion(
          entry.value, bangumiId, pluginName, entry.key);
      await _deleteDownloadDir(episodeDir);
      parentDirs.add(path.dirname(episodeDir));
    }

    // B367: the parent cleanup must also stay inside a
    // download root — a forged episode dir directly
    // under a root would otherwise try to delete the
    // root itself once empty.
    final roots = await _downloadRoots();
    for (final parentDir in parentDirs) {
      if (!isDeletableDownloadDir(parentDir, roots)) continue;
      try {
        await Directory(parentDir).delete();
      } on FileSystemException {
        // Parent is missing or still holds other files; leave it.
      }
    }
  }

  @override
  String? getLocalVideoPath(DownloadEpisode? episode) {
    if (episode == null) return null;
    if (episode.status != DownloadStatus.completed) return null;
    if (episode.localM3u8Path.isEmpty) return null;
    final file = File(episode.localM3u8Path);
    if (!file.existsSync()) return null;
    return episode.localM3u8Path;
  }
}

class _Semaphore {
  final int maxCount;
  int _currentCount = 0;
  final _waitQueue = <Completer<void>>[];

  _Semaphore(this.maxCount);

  Future<void> acquire() async {
    if (_currentCount < maxCount) {
      _currentCount++;
      return;
    }
    final completer = Completer<void>();
    _waitQueue.add(completer);
    return completer.future;
  }

  void release() {
    if (_waitQueue.isNotEmpty) {
      final completer = _waitQueue.removeAt(0);
      completer.complete();
    } else {
      _currentCount--;
    }
  }
}
