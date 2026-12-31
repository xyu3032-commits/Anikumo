import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:anikumo/services/ai/local_model.dart';

/// B399-A: resumable model file download.
///
/// Bytes land in `<file>.part`; cancel/failure keeps the
/// partial file and the next attempt resumes with a Range
/// request (restarting from zero when the server ignores
/// Range). Completion is verified against Content-Length /
/// Content-Range total and, when the user supplied one,
/// the expected SHA-256 before the partial file is
/// promoted to the final name.
class LocalModelDownloadProgress {
  const LocalModelDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    this.verifying = false,
  });

  final int receivedBytes;

  /// -1 when the server sent no length.
  final int totalBytes;
  final bool verifying;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// Failure with a Chinese source-string key for the UI;
/// [detail] carries raw HTTP/socket text.
class LocalModelDownloadException implements Exception {
  const LocalModelDownloadException(
    this.messageKey, {
    this.args = const [],
    this.detail = '',
  });

  final String messageKey;
  final List<Object?> args;
  final String detail;

  @override
  String toString() => detail.isEmpty ? messageKey : '$messageKey: $detail';
}

class LocalModelDownloadCancelled implements Exception {
  const LocalModelDownloadCancelled();
}

class _ActiveDownload {
  HttpClient? client;
  bool cancelled = false;
}

abstract final class LocalModelDownloader {
  static final Map<String, _ActiveDownload> _active = {};

  static bool isActive(String modelId) => _active.containsKey(modelId);

  /// Cancels [modelId]; the partial file stays for resume.
  static void cancel(String modelId) {
    final active = _active[modelId];
    if (active == null) return;
    active.cancelled = true;
    active.client?.close(force: true);
  }

  /// Downloads (or resumes) [model], updating the registry
  /// status. Returns the ready model. Throws
  /// [LocalModelDownloadCancelled] on cancel and
  /// [LocalModelDownloadException] on failure; both keep
  /// the partial file unless verification proved it wrong.
  static Future<LocalModel> download(
    LocalModel model, {
    void Function(LocalModelDownloadProgress progress)? onProgress,
  }) async {
    if (LocalModelStore.guestBlocked) {
      throw const LocalModelDownloadException('访客模式下不能下载或修改本地模型');
    }
    if (_active.containsKey(model.id)) {
      throw const LocalModelDownloadException('下载中');
    }
    final active = _ActiveDownload();
    _active[model.id] = active;
    try {
      final ready = await _run(model, active, onProgress);
      await _persist(ready);
      return ready;
    } on LocalModelDownloadCancelled {
      await _persist(
        model.copyWith(status: LocalModelStatus.notDownloaded, errorDetail: ''),
      );
      rethrow;
    } on LocalModelDownloadException catch (e) {
      await _persist(
        model.copyWith(status: LocalModelStatus.failed, errorDetail: e.detail),
      );
      rethrow;
    } finally {
      _active.remove(model.id);
      active.client?.close(force: true);
    }
  }

  static Future<void> _persist(LocalModel updated) async {
    final models = LocalModelStore.load();
    final index = models.indexWhere((m) => m.id == updated.id);
    if (index < 0) return;
    models[index] = updated;
    await LocalModelStore.saveAll(models);
  }

  static Future<LocalModel> _run(
    LocalModel model,
    _ActiveDownload active,
    void Function(LocalModelDownloadProgress)? onProgress,
  ) async {
    final part = await LocalModelStore.partFileFor(model);
    var existing = await part.exists() ? await part.length() : 0;
    // Raw bytes: auto-decompression would break the
    // Content-Length / SHA-256 checks below.
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 30);
    active.client = client;
    final request = await client.getUrl(Uri.parse(model.url));
    if (existing > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
    }
    final response = await request.close();
    var total = -1;
    if (response.statusCode == HttpStatus.partialContent) {
      total = _totalFromContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      if (total < 0 && response.contentLength >= 0) {
        total = existing + response.contentLength;
      }
    } else if (response.statusCode == HttpStatus.ok) {
      // Server ignored Range: restart from zero.
      existing = 0;
      total = response.contentLength;
    } else if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
        existing > 0) {
      // Partial file already holds the whole body; verify
      // it below instead of downloading again.
      await response.drain<void>();
      total = existing;
      return _verifyAndPromote(model, part, total, onProgress);
    } else {
      await response.drain<void>();
      throw LocalModelDownloadException(
        '下载失败，可重试断点续传',
        detail: 'HTTP ${response.statusCode}',
      );
    }

    final sink = part.openWrite(
      mode: existing > 0 ? FileMode.append : FileMode.write,
    );
    var received = existing;
    var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
    void report({bool force = false}) {
      final now = DateTime.now();
      if (!force && now.difference(lastReport).inMilliseconds < 200) {
        return;
      }
      lastReport = now;
      onProgress?.call(
        LocalModelDownloadProgress(receivedBytes: received, totalBytes: total),
      );
    }

    report(force: true);
    try {
      await for (final chunk in response) {
        if (active.cancelled) {
          throw const LocalModelDownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        report();
      }
    } on LocalModelDownloadCancelled {
      await sink.flush();
      await sink.close();
      rethrow;
    } catch (e) {
      await sink.flush();
      await sink.close();
      if (active.cancelled) {
        throw const LocalModelDownloadCancelled();
      }
      throw LocalModelDownloadException('下载失败，可重试断点续传', detail: '$e');
    }
    await sink.flush();
    await sink.close();
    report(force: true);
    return _verifyAndPromote(model, part, total, onProgress);
  }

  static int _totalFromContentRange(String? header) {
    if (header == null) return -1;
    final slash = header.lastIndexOf('/');
    if (slash < 0) return -1;
    return int.tryParse(header.substring(slash + 1).trim()) ?? -1;
  }

  static Future<LocalModel> _verifyAndPromote(
    LocalModel model,
    File part,
    int expectedTotal,
    void Function(LocalModelDownloadProgress)? onProgress,
  ) async {
    final actual = await part.exists() ? await part.length() : 0;
    if (actual == 0) {
      throw const LocalModelDownloadException(
        '下载失败，可重试断点续传',
        detail: 'empty body',
      );
    }
    if (expectedTotal > 0 && actual != expectedTotal) {
      // Keep the partial file: a retry resumes/completes it.
      throw LocalModelDownloadException(
        '大小校验失败：期望 {}，实际 {}',
        args: [expectedTotal, actual],
      );
    }
    if (model.expectedSha256.isNotEmpty) {
      onProgress?.call(
        LocalModelDownloadProgress(
          receivedBytes: actual,
          totalBytes: actual,
          verifying: true,
        ),
      );
      final digest = await sha256.bind(part.openRead()).first;
      if (digest.toString() != model.expectedSha256) {
        // Wrong bytes cannot be fixed by resuming.
        await part.delete();
        throw const LocalModelDownloadException('SHA256 校验失败，文件已删除，请重新下载');
      }
    }
    final target = await LocalModelStore.fileFor(model);
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    return model.copyWith(
      sizeBytes: actual,
      status: LocalModelStatus.ready,
      errorDetail: '',
    );
  }
}
