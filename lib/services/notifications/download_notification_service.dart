import 'dart:async';

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/notifications/update_notification_service.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 287 (#9): "download finished" system
/// notifications.
///
/// Both download engines report here exactly once per
/// finished unit — one anime episode, one manga chapter
/// (never per page or per segment) — on success AND on
/// failure, with distinct copy for each. Posting goes
/// through [UpdateNotificationService.showExternal], so
/// every ping is also recorded in the notification
/// inbox under the 'download' category. The
/// `notifyDownloadFinished` setting (default on) gates
/// everything.
enum DownloadNoticeKind { completed, failed }

abstract final class DownloadNotificationService {
  /// The pure trigger decision: a unit notifies when it
  /// ENTERS a terminal status (completed / failed) from
  /// a non-terminal one. Sitting in a terminal status
  /// (progress callbacks keep firing), or falling back
  /// out of one (a retry resets to pending), never
  /// notifies — the next entry does.
  static DownloadNoticeKind? noticeForTransition(
    int? previousStatus,
    int nextStatus,
  ) {
    final wasTerminal = previousStatus == DownloadStatus.completed ||
        previousStatus == DownloadStatus.failed;
    if (wasTerminal) return null;
    if (nextStatus == DownloadStatus.completed) {
      return DownloadNoticeKind.completed;
    }
    if (nextStatus == DownloadStatus.failed) {
      return DownloadNoticeKind.failed;
    }
    return null;
  }

  static bool get _enabled =>
      GStorage.getSetting(SettingsKeys.notifyDownloadFinished);

  static Future<void> notifyAnimeEpisode({
    required String bangumiName,
    required int episodeNumber,
    required DownloadNoticeKind kind,
  }) async {
    if (!_enabled) return;
    final name = bangumiName.isEmpty ? S.t('动漫下载') : bangumiName;
    await UpdateNotificationService.showExternal(
      key: 'download:anime:$name:$episodeNumber',
      title: kind == DownloadNoticeKind.completed
          ? S.t('下载完成')
          : S.t('下载失败'),
      body: kind == DownloadNoticeKind.completed
          ? S.f('《{}》第 {} 集下载完成', [name, episodeNumber])
          : S.f('《{}》第 {} 集下载失败', [name, episodeNumber]),
    );
  }

  static Future<void> notifyMangaChapter({
    required String mangaTitle,
    required String chapterLabel,
    required DownloadNoticeKind kind,
  }) async {
    if (!_enabled) return;
    final name = mangaTitle.isEmpty ? S.t('漫画下载') : mangaTitle;
    await UpdateNotificationService.showExternal(
      key: 'download:manga:$name:$chapterLabel',
      title: kind == DownloadNoticeKind.completed
          ? S.t('下载完成')
          : S.t('下载失败'),
      body: kind == DownloadNoticeKind.completed
          ? S.f('《{}》{} 下载完成', [name, chapterLabel])
          : S.f('《{}》{} 下载失败', [name, chapterLabel]),
    );
  }
}
