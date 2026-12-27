import 'dart:convert';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/file_system.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';
import 'package:path/path.dart' as path;

class DownloadDirectoryException implements Exception {
  const DownloadDirectoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Owns where downloads are stored. Access is settled when the directory is
/// picked and, on macOS, restored once per launch, so downloads, playback and
/// deletion all work with plain filesystem paths.
class DownloadDirectoryService {
  static final DownloadDirectoryService _instance =
      DownloadDirectoryService._internal();
  factory DownloadDirectoryService() => _instance;
  DownloadDirectoryService._internal();

  static const _androidChannel = MethodChannel(
    'com.anikumo.app/download_directory',
  );
  final _bookmarks = SecureBookmarks();
  bool _accessLost = false;

  bool get supportsCustomDirectory =>
      Platform.isAndroid || Platform.isMacOS || Platform.isWindows;

  /// Empty while the default directory is in use.
  String get customDirectory => supportsCustomDirectory
      ? GStorage.getSetting(SettingsKeys.downloadDirectory).trim()
      : '';

  /// Restores sandbox access to the custom directory before anything reads or
  /// writes downloads. Other platforms keep the access granted when picking.
  Future<void> restoreAccess() async {
    final directory = customDirectory;
    if (!Platform.isMacOS || directory.isEmpty) return;
    try {
      final restored = await _bookmarks.resolveBookmark(
        GStorage.getSetting(SettingsKeys.downloadDirectoryBookmark),
        isDirectory: true,
      );
      _accessLost =
          !await _bookmarks.startAccessingSecurityScopedResource(restored);
      // The bookmark follows the directory when the user moves it.
      if (!_accessLost && !path.equals(restored.path, directory)) {
        await GStorage.putSetting(
          SettingsKeys.downloadDirectory,
          restored.path,
        );
      }
    } catch (e) {
      _accessLost = true;
      AnikumoLogger().e(
        'DownloadDirectoryService: failed to restore access to $directory',
        error: e,
      );
    }
  }

  /// B375 (#8): every root downloads may legitimately
  /// live under — the current custom directory (raw,
  /// even while it temporarily does not exist, e.g. an
  /// unmounted SD card) plus previously used custom
  /// directories. Delete/resume validate recorded paths
  /// against these roots; a missing root must not make
  /// old downloads undeletable or orphaned.
  List<String> get recordedRoots {
    final roots = <String>{};
    final custom = customDirectory;
    if (custom.isNotEmpty) roots.add(custom);
    try {
      final decoded = jsonDecode(
        GStorage.getSetting(SettingsKeys.downloadDirectoryHistory),
      );
      if (decoded is List) {
        for (final entry in decoded) {
          final value = entry.toString().trim();
          if (value.isNotEmpty) roots.add(value);
        }
      }
    } catch (_) {
      // A corrupt history only loses old roots.
    }
    return roots.toList();
  }

  Future<void> _rememberRoot(String directory) async {
    final value = directory.trim();
    if (value.isEmpty) return;
    final roots = recordedRoots.where((r) => r != value).toList()
      ..insert(0, value);
    try {
      await GStorage.putSetting(
        SettingsKeys.downloadDirectoryHistory,
        jsonEncode(roots.take(8).toList()),
      );
    } catch (_) {}
  }

  /// B375 (#8): write probe for an existing directory —
  /// existence alone does not prove writability (a
  /// read-only mount or revoked grant still lists).
  /// Never creates the directory: recreating a missing
  /// mount point would split downloads onto the wrong
  /// volume.
  Future<bool> _isWritable(String directory) async {
    final probe = File(path.join(
      directory,
      '.anikumo_write_probe_${DateTime.now().microsecondsSinceEpoch}.tmp',
    ));
    try {
      await probe.writeAsString('ok', flush: true);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (await probe.exists()) await probe.delete();
      } catch (_) {}
    }
  }

  /// Why the custom directory last fell back:
  /// 'missing' / 'readonly' / 'access', null when in use.
  String? lastFallbackReason;

  /// B373 (#32): whether the custom directory is still
  /// usable; the settings page shows the fallback state
  /// instead of leaving the user guessing. B375 (#8):
  /// also probes writability and records the fallback
  /// for disclosure even before any download attempt.
  Future<bool> customDirectoryUsable() async {
    final directory = customDirectory;
    if (directory.isEmpty) {
      lastFallbackDirectory = null;
      lastFallbackReason = null;
      return true;
    }
    String? reason;
    if (_accessLost) {
      reason = 'access';
    } else if (!await Directory(directory).exists()) {
      reason = 'missing';
    } else if (!await _isWritable(directory)) {
      reason = 'readonly';
    }
    lastFallbackDirectory = reason == null ? null : directory;
    lastFallbackReason = reason;
    return reason == null;
  }

  /// Root for new downloads. A custom directory whose access could not be
  /// restored fails instead of silently redirecting downloads elsewhere.
  /// B373 (#32): a custom directory that no longer exists (SD card
  /// removed, folder deleted) falls back to the default directory and
  /// records it in [lastFallbackDirectory] so the UI can disclose it;
  /// old files are never moved automatically. B375 (#8): a read-only
  /// custom directory falls back the same way instead of failing
  /// every download with a storage error.
  String? lastFallbackDirectory;

  Future<String> getDownloadDirectory() async {
    final directory = customDirectory;
    if (directory.isEmpty) return getDefaultDownloadDirectory();
    if (_accessLost) {
      lastFallbackDirectory = directory;
      lastFallbackReason = 'access';
      throw DownloadDirectoryException(S.t('下载目录访问权限已失效，请在下载设置中重新选择该目录'));
    }
    if (!await Directory(directory).exists()) {
      lastFallbackDirectory = directory;
      lastFallbackReason = 'missing';
      return getDefaultDownloadDirectory();
    }
    if (!await _isWritable(directory)) {
      lastFallbackDirectory = directory;
      lastFallbackReason = 'readonly';
      return getDefaultDownloadDirectory();
    }
    lastFallbackDirectory = null;
    lastFallbackReason = null;
    return directory;
  }

  /// Returns null when the user cancels. The directory is saved only after
  /// it proves writable and its access is persisted.
  Future<String?> selectDirectory() async {
    if (!supportsCustomDirectory) {
      throw DownloadDirectoryException(S.t('当前平台不支持手动选择目录'));
    }
    final current = customDirectory.isEmpty
        ? await getDefaultDownloadDirectory()
        : customDirectory;
    final selected = await _pickDirectory(
      await Directory(current).exists() ? current : null,
    );
    if (selected == null || selected.isEmpty) return null;
    await ensureDirectoryWritable(selected);
    // B375 (#8): keep the outgoing root on record so
    // downloads under it stay deletable/resumable.
    await _rememberRoot(customDirectory);
    await _rememberRoot(selected);
    await _persistAccess(selected);
    await GStorage.putSetting(SettingsKeys.downloadDirectory, selected);
    // The picker grant covers the rest of this session.
    _accessLost = false;
    lastFallbackDirectory = null;
    lastFallbackReason = null;
    return selected;
  }

  Future<void> resetDirectory() async {
    await _rememberRoot(customDirectory);
    await GStorage.putSetting(SettingsKeys.downloadDirectoryBookmark, '');
    await GStorage.putSetting(SettingsKeys.downloadDirectory, '');
    _accessLost = false;
    lastFallbackDirectory = null;
    lastFallbackReason = null;
  }

  Future<String?> _pickDirectory(String? initialDirectory) async {
    if (!Platform.isAndroid) {
      return FilePicker.platform.getDirectoryPath(
        dialogTitle: S.t('选择下载位置'),
        initialDirectory: initialDirectory,
      );
    }
    try {
      // A document tree grant alone does not allow direct file paths.
      final granted =
          await _androidChannel.invokeMethod<bool>('requestStorageAccess') ??
          false;
      if (!granted) {
        throw DownloadDirectoryException(S.t('未授予存储访问权限，下载位置未修改'));
      }
      return await _androidChannel.invokeMethod<String>('pickDirectory', {
        'initialDirectory': initialDirectory,
      });
    } on PlatformException catch (e) {
      throw DownloadDirectoryException(
        e.code == 'UNSUPPORTED_DIRECTORY'
            ? S.t('请选择内部存储或 SD 卡中的本地文件夹')
            : S.t('选择下载位置失败，请重试'),
      );
    }
  }

  Future<void> _persistAccess(String directory) async {
    if (!Platform.isMacOS) return;
    final String bookmark;
    try {
      bookmark = await _bookmarks.bookmark(Directory(directory));
    } catch (e) {
      AnikumoLogger().e(
        'DownloadDirectoryService: failed to bookmark $directory',
        error: e,
      );
      throw DownloadDirectoryException(S.t('无法获得该目录的持久访问权限，请更换目录'));
    }
    await GStorage.putSetting(SettingsKeys.downloadDirectoryBookmark, bookmark);
  }
}
