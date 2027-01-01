import 'package:anikumo/services/i18n/app_strings.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/dialog/update_available_dialog.dart';
import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/platform/app_exit.dart';
import 'package:anikumo/services/update/update_download_source.dart';
import 'package:anikumo/services/update/update_downloader.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:anikumo/utils/device.dart';
import 'package:anikumo/utils/version.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

enum InstallationType {
  windowsMsix('MSIX'),
  windowsPortable('ZIP'),
  linuxDeb('DEB'),
  linuxTar('TAR'),
  macosDmg('DMG'),
  androidApk('APK'),
  ios('IPA'),
  unknown('未知类型');

  const InstallationType(this.label);

  final String label;

  /// Types without a matching asset are updated from the release page.
  bool get downloadsInApp => getUpdateFilePatterns(this).isNotEmpty;
}

class UpdateInfo {
  final String version;
  final String description;
  final String downloadUrl;
  final String releaseNotes;
  final String publishedAt;
  final InstallationType? installationType;
  final List<InstallationType> availableInstallationTypes;
  final List<dynamic> assets;

  UpdateInfo({
    required this.version,
    required this.description,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.publishedAt,
    this.installationType,
    this.availableInstallationTypes = const [],
    this.assets = const [],
  });
  InstallationType get recommendedInstallationType {
    if (availableInstallationTypes.isNotEmpty) {
      return availableInstallationTypes.first;
    }
    return installationType ?? InstallationType.unknown;
  }
}

/// Batch 298 (#11): asset-name tokens per Android ABI,
/// most specific first. Release splits are named with
/// the ABI in the file name (arm64 / armeabi-v7a /
/// x86_64); a device must get the split it can actually
/// install instead of the previous always-arm64 pick.
const Map<String, List<String>> kApkAbiTokens = {
  'arm64-v8a': ['arm64'],
  'armeabi-v7a': ['armeabi', 'v7a'],
  'x86_64': ['x86_64', 'x86-64'],
  'x86': ['x86'],
};

/// Picks the APK asset for the device's supported ABIs
/// (Build.SUPPORTED_ABIS order = preference order).
/// Falls back to arm64, then to the first APK. Pure —
/// unit-tested.
Map<String, dynamic>? pickApkAsset(
  List<Map<String, dynamic>> apkAssets,
  List<String> supportedAbis,
) {
  if (apkAssets.isEmpty) return null;
  String nameOf(Map<String, dynamic> asset) =>
      (asset['name'] as String?)?.toLowerCase() ?? '';
  for (final abi in supportedAbis) {
    final tokens = kApkAbiTokens[abi.toLowerCase()];
    if (tokens == null) continue;
    for (final asset in apkAssets) {
      final name = nameOf(asset);
      // The x86 token must not swallow an x86_64 split
      // when the device only supports plain x86.
      if (abi.toLowerCase() == 'x86' && name.contains('x86_64')) continue;
      if (tokens.any(name.contains)) return asset;
    }
  }
  for (final asset in apkAssets) {
    if (nameOf(asset).contains('arm64')) return asset;
  }
  return apkAssets.first;
}

Map<String, dynamic>? getUpdateAssetForType(
  List<dynamic> assets,
  InstallationType type, {
  List<String> supportedAbis = const [],
}) {
  final patterns = getUpdateFilePatterns(type).map((p) => p.toLowerCase());

  try {
    final matches = assets.cast<Map<String, dynamic>>().where((asset) {
      final name = (asset['name'] as String?)?.toLowerCase() ?? '';
      return patterns.every((pattern) => name.contains(pattern));
    }).toList();
    if (matches.isEmpty) {
      return null;
    }
    if (type == InstallationType.androidApk) {
      return pickApkAsset(matches, supportedAbis);
    }
    return matches.first;
  } catch (_) {
    return null;
  }
}

/// Batch 298 (#11): what tapping 立即安装 should do on
/// Android — fire the installer, or first guide the
/// user to the unknown-apps grant. Pure — unit-tested.
enum UpdateInstallAction { proceed, guideInstallPermission }

UpdateInstallAction updateInstallAction({
  required bool isAndroid,
  required bool canRequestPackageInstalls,
}) {
  if (isAndroid && !canRequestPackageInstalls) {
    return UpdateInstallAction.guideInstallPermission;
  }
  return UpdateInstallAction.proceed;
}

String getUpdateFileHashFromAsset(Map<String, dynamic> asset) {
  final digest = asset['digest'] as String? ?? '';
  if (digest.startsWith('sha256:')) {
    return digest.substring(7);
  }
  return '';
}

List<String> getUpdateFilePatterns(InstallationType installationType) {
  switch (installationType) {
    case InstallationType.windowsMsix:
      return ['windows', '.msix'];
    case InstallationType.windowsPortable:
      return ['windows', '.zip'];
    case InstallationType.macosDmg:
      return ['macos', '.dmg'];
    case InstallationType.androidApk:
      // Batch 85: our release assets are named
      // anikumo_v<NN>_<abi>.apk — they carry no 'android'
      // token, so match on the extension alone (the arm64
      // split is preferred in getUpdateAssetForType).
      return ['.apk'];
    case InstallationType.linuxTar:
      // Batch 298 (#11): releases ship a Linux tar.gz;
      // download it in-app and reveal it for extraction.
      return ['linux', '.tar'];
    case InstallationType.linuxDeb:
    case InstallationType.ios:
    case InstallationType.unknown:
      return [];
  }
}

class AutoUpdater {
  static final AutoUpdater _instance = AutoUpdater._internal();
  bool _checking = false;

  factory AutoUpdater() => _instance;

  AutoUpdater._internal();

  List<InstallationType> _detectAvailableInstallationTypes() {
    if (Platform.isWindows) {
      return [InstallationType.windowsMsix, InstallationType.windowsPortable];
    }
    if (Platform.isLinux) {
      return [InstallationType.linuxDeb, InstallationType.linuxTar];
    }
    if (Platform.isMacOS) return [InstallationType.macosDmg];
    if (Platform.isIOS) return [InstallationType.ios];
    if (Platform.isAndroid) return [InstallationType.androidApk];
    return [InstallationType.unknown];
  }

  /// Batch 85: updates come from Anikumo's OWN GitHub
  /// repository — never the upstream project this app was
  /// forked from. (Batch 53 stubbed checks to a local
  /// "no update" because the inherited feed pointed at
  /// upstream; the feed is ours now, so real checks are
  /// back.)
  static const String releasesApiUrl =
      'https://api.github.com/repos/xyu3032-commits/Anikumo/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/xyu3032-commits/Anikumo/releases';

  /// Parses a GitHub "latest release" payload into an
  /// [UpdateInfo] when its tag names a version newer than
  /// [localVersion]; null otherwise (including tags that
  /// are not plain dotted versions). Pure — unit-tested.
  static UpdateInfo? parseGithubRelease(
    Map<String, dynamic> json, {
    required String localVersion,
    required List<InstallationType> types,
  }) {
    // Test/prerelease builds are never pushed in-app:
    // releases/latest already excludes them, this guard
    // keeps it true even if the feed ever changes.
    if (json['prerelease'] == true || json['draft'] == true) {
      return null;
    }
    var tag = (json['tag_name'] as String? ?? '').trim();
    if (tag.startsWith('v') || tag.startsWith('V')) {
      tag = tag.substring(1);
    }
    if (tag.isEmpty) {
      return null;
    }
    try {
      if (!needUpdate(localVersion, tag)) {
        return null;
      }
    } catch (_) {
      return null;
    }
    final assets = json['assets'];
    return UpdateInfo(
      version: tag,
      description: (json['name'] as String?) ?? '',
      downloadUrl: (json['html_url'] as String?) ?? releasesPageUrl,
      releaseNotes: (json['body'] as String?) ?? '',
      publishedAt: (json['published_at'] as String?) ?? '',
      installationType: types.isEmpty ? InstallationType.unknown : types.first,
      availableInstallationTypes: types,
      assets: assets is List ? assets : const [],
    );
  }

  /// Null means "checked, nothing newer" (including a 404
  /// when no release exists yet). Network/parse failures
  /// THROW (B348): they used to collapse into the same null,
  /// so a manual check while offline told the user they
  /// were already on the latest version.
  Future<UpdateInfo?> checkForUpdates({Dio? dio}) async {
    try {
      final response =
          await (dio ??
                  Dio(
                    BaseOptions(
                      connectTimeout: const Duration(seconds: 10),
                      receiveTimeout: const Duration(seconds: 15),
                    ),
                  ))
              .get<dynamic>(
                releasesApiUrl,
                options: Options(
                  headers: const {'Accept': 'application/vnd.github+json'},
                ),
              );
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw const FormatException('update check: bad payload');
      }
      return parseGithubRelease(
        data,
        localVersion: ApiEndpoints.version,
        types: _detectAvailableInstallationTypes(),
      );
    } on DioException catch (e) {
      // No release published yet (404) is a real "nothing
      // to update"; offline / rate-limited / 5xx are not.
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<void> autoCheckForUpdates() async {
    final autoUpdate = GStorage.getSetting(SettingsKeys.autoUpdate);
    if (!autoUpdate) return;
    // B348: startup auto-check + a manual tap racing used
    // to stack two update dialogs.
    if (_checking) return;
    _checking = true;
    try {
      final updateInfo = await checkForUpdates();
      if (updateInfo != null) {
        await _showUpdateDialog(updateInfo, isAutoCheck: true);
      }
    } catch (e) {
      AnikumoLogger().w('Update: auto check for updates failed', error: e);
    } finally {
      _checking = false;
    }
  }

  Future<void> manualCheckForUpdates() async {
    if (_checking) return;
    _checking = true;
    try {
      final updateInfo = await checkForUpdates();
      if (updateInfo != null) {
        await _showUpdateDialog(updateInfo, isAutoCheck: false);
      } else {
        AnikumoDialog.showToast(message: S.t('当前已经是最新版本！'));
      }
    } catch (e) {
      AnikumoDialog.showToast(message: S.t('检查更新失败，请检查网络后重试'));
    } finally {
      _checking = false;
    }
  }

  Future<void> _showUpdateDialog(
    UpdateInfo updateInfo, {
    bool isAutoCheck = false,
  }) async {
    var disableAutoUpdate = false;
    final choice = await AnikumoDialog.show<UpdateDialogChoice>(
      builder: (context) => UpdateAvailableDialog(
        updateInfo: updateInfo,
        onDisableAutoUpdateChanged: isAutoCheck
            ? (value) => disableAutoUpdate = value
            : null,
      ),
    );
    if (disableAutoUpdate) {
      GStorage.putSetting(SettingsKeys.autoUpdate, false);
      AnikumoDialog.showToast(message: S.t('已关闭自动更新'));
    }
    if (choice != null) {
      _downloadUpdateWithType(updateInfo, choice.type, choice.source);
    }
  }

  Future<void> _downloadUpdateWithType(
    UpdateInfo updateInfo,
    InstallationType selectedType,
    UpdateDownloadSource source,
  ) async {
    try {
      if (!selectedType.downloadsInApp) {
        // Batch 85: open the release PAGE. (The inherited
        // code launched releaseNotes — the notes text —
        // as if it were the URL.)
        final releaseUrl = updateInfo.downloadUrl.isNotEmpty
            ? updateInfo.downloadUrl
            : updateInfo.releaseNotes;
        if (releaseUrl.isEmpty) {
          return;
        }
        launchUrl(Uri.parse(releaseUrl), mode: LaunchMode.externalApplication);
        return;
      }

      final supportedAbis = selectedType == InstallationType.androidApk
          ? await _supportedAbis()
          : const <String>[];
      final asset = getUpdateAssetForType(
        updateInfo.assets,
        selectedType,
        supportedAbis: supportedAbis,
      );
      final downloadUrl = getUpdateDownloadUrlFromAsset(asset, source);
      if (asset == null || downloadUrl.isEmpty) {
        AnikumoDialog.showToast(
          message: S.f('没有找到 {} 的下载链接', [S.t(selectedType.label)]),
        );
        return;
      }

      final expectedHash = getUpdateFileHashFromAsset(asset);
      final downloadInfo = UpdateInfo(
        version: updateInfo.version,
        description: updateInfo.description,
        downloadUrl: downloadUrl,
        releaseNotes: updateInfo.releaseNotes,
        publishedAt: updateInfo.publishedAt,
        installationType: selectedType,
        availableInstallationTypes: [selectedType],
        assets: updateInfo.assets,
      );

      final expectedSize = (asset['size'] as num?)?.toInt() ?? 0;
      _downloadUpdate(downloadInfo, expectedHash, expectedSize);
    } catch (e) {
      AnikumoDialog.showToast(message: S.f('下载失败: {}', [e.toString()]));
      AnikumoLogger().e('Update: download update failed', error: e);
    }
  }

  Future<void> _downloadUpdate(
    UpdateInfo updateInfo,
    String expectedHash,
    int expectedSize,
  ) async {
    if (_downloadDialogs.isRunning) return;
    await _downloadDialogs.run(
      (task) async {
        _downloadProgress.value = 0;
        final cancelToken = CancelToken();
        final downloadPath = await task.loading(
          action: () => _downloadFile(
            updateInfo.downloadUrl,
            updateInfo.version,
            expectedHash,
            expectedSize,
            cancelToken,
          ),
          onCancel: cancelToken.cancel,
          builder: (context) {
            return AlertDialog(
              title: Text(S.t('正在下载更新')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder<double>(
                    valueListenable: _downloadProgress,
                    builder: (context, value, child) {
                      return Column(
                        children: [
                          LinearProgressIndicator(value: value),
                          const SizedBox(height: 8),
                          Text('${(value * 100).toStringAsFixed(1)}%'),
                        ],
                      );
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => AnikumoDialog.dismiss(context: context),
                  child: Text(S.t('取消')),
                ),
              ],
            );
          },
        );

        _showDownloadCompleteDialog(downloadPath, updateInfo);
      },
      onError: (e, stackTrace) {
        final errorMessage = getUpdateDownloadErrorMessage(e);

        AnikumoDialog.show(
          builder: (context) {
            return AlertDialog(
              title: Text(S.t('下载失败')),
              content: Text(errorMessage),
              actions: [
                TextButton(
                  onPressed: () => AnikumoDialog.dismiss(context: context),
                  child: Text(S.t('确定')),
                ),
              ],
            );
          },
        );

        AnikumoLogger().e(
          'Update: download failed | source=${updateInfo.downloadUrl} | '
          '${describeUpdateDownloadError(e, stackTrace)}',
          error: e,
        );
      },
    );
  }

  final ValueNotifier<double> _downloadProgress = ValueNotifier(0.0);
  final _downloadDialogs = AnikumoDialogController();

  void _showDownloadCompleteDialog(String filePath, UpdateInfo updateInfo) {
    AnikumoDialog.show(
      builder: (context) {
        return AlertDialog(
          title: Text(S.t('下载完成')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    AnikumoIcons.check_circle,
                    color: Theme.of(context).colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(S.f('新版本 {} 已下载完成', [updateInfo.version])),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                S.t('安装过程中应用将会退出'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.t('文件位置:'),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      filePath,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => AnikumoDialog.dismiss(),
              child: Text(
                S.t('稍后安装'),
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            if (isDesktop())
              TextButton(
                onPressed: () {
                  AnikumoDialog.dismiss(context: context);
                  _revealInFileManager(filePath);
                },
                child: Text(S.t('打开文件夹')),
              ),
            TextButton(
              onPressed: () {
                AnikumoDialog.dismiss();
                _installUpdate(
                  filePath,
                  updateInfo.recommendedInstallationType,
                );
              },
              child: Text(S.t('立即安装')),
            ),
          ],
        );
      },
    );
  }

  Future<String> _downloadFile(
    String url,
    String version,
    String expectedHash,
    int expectedSize,
    CancelToken cancelToken,
  ) async {
    final tempDir = await getTemporaryDirectory();
    return downloadUpdateFile(
      url: url,
      filePath: '${tempDir.path}/${_getFileNameFromUrl(url, version)}',
      expectedHash: expectedHash,
      expectedSize: expectedSize,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        _downloadProgress.value = total > 0 ? received / total : 0;
      },
    );
  }

  void _installUpdate(
    String filePath,
    InstallationType installationType,
  ) async {
    try {
      AnikumoDialog.showToast(message: S.t('准备安装更新，应用即将退出...'));

      await Future.delayed(const Duration(seconds: 2));

      if (Platform.isWindows) {
        if (installationType == InstallationType.windowsMsix) {
          final Uri fileUri = Uri.file(filePath);
          if (await canLaunchUrl(fileUri)) {
            await launchUrl(fileUri);
          } else {
            throw 'Could not launch $fileUri';
          }
        } else {
          await Process.start('explorer.exe', [filePath], runInShell: true);
        }
        await Future.delayed(const Duration(seconds: 1));
        await AppExit.quit();
      } else if (Platform.isMacOS) {
        if (filePath.endsWith('.dmg')) {
          await Process.start('open', [filePath]);
          await AppExit.quit();
        }
      } else if (Platform.isLinux) {
        // Batch 298 (#11): no installer to launch for a
        // tar.gz — reveal it and let the user extract.
        _revealInFileManager(filePath);
        AnikumoDialog.showToast(message: S.t('更新包已下载，请解压后替换程序文件'));
      } else if (Platform.isAndroid) {
        // Batch 298 (#11): without the unknown-apps grant
        // the installer intent dead-ends; guide first.
        final canInstall = await _canRequestPackageInstalls();
        if (updateInstallAction(
              isAndroid: true,
              canRequestPackageInstalls: canInstall,
            ) ==
            UpdateInstallAction.guideInstallPermission) {
          AnikumoDialog.showToast(message: S.t('请先允许 Anikumo 安装未知应用，再点立即安装'));
          await _openInstallPermissionSettings();
          return;
        }
        final result = await OpenFilex.open(filePath);
        if (result.type != ResultType.done) {
          AnikumoDialog.showToast(
            message: S.f('无法打开安装文件: {}', [result.message]),
          );
          return;
        }
      }
    } catch (e) {
      AnikumoDialog.showToast(message: S.f('启动安装程序失败: {}', [e.toString()]));
      AnikumoLogger().e('Update: launch installer failed', error: e);
    }
  }

  static const MethodChannel _updateChannel = MethodChannel(
    'com.anikumo.app/update',
  );

  Future<List<String>> _supportedAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final abis = await _updateChannel.invokeListMethod<String>(
        'getSupportedAbis',
      );
      return abis ?? const [];
    } catch (e) {
      AnikumoLogger().w('Update: ABI query failed', error: e);
      return const [];
    }
  }

  Future<bool> _canRequestPackageInstalls() async {
    try {
      return await _updateChannel.invokeMethod<bool>(
            'canRequestPackageInstalls',
          ) ??
          true;
    } catch (_) {
      // Older builds without the channel: let the system
      // installer surface its own prompt.
      return true;
    }
  }

  Future<void> _openInstallPermissionSettings() async {
    try {
      await _updateChannel.invokeMethod<void>('openInstallPermissionSettings');
    } catch (e) {
      AnikumoLogger().w('Update: install settings open failed', error: e);
    }
  }

  void _revealInFileManager(String filePath) async {
    try {
      final type = await FileSystemEntity.type(filePath);
      String targetDirOrFile;
      if (type == FileSystemEntityType.notFound) {
        AnikumoDialog.showToast(message: S.t('文件或目录不存在'));
        return;
      } else if (type == FileSystemEntityType.directory) {
        targetDirOrFile = filePath;
      } else {
        targetDirOrFile = File(filePath).parent.path;
      }

      if (Platform.isWindows) {
        if (type == FileSystemEntityType.file) {
          final arg = '/select,${filePath.replaceAll('/', r'\')}';
          await Process.start('explorer.exe', [arg], runInShell: true);
        } else {
          await Process.start('explorer.exe', [
            targetDirOrFile.replaceAll('/', r'\'),
          ], runInShell: true);
        }
      } else if (Platform.isMacOS) {
        if (type == FileSystemEntityType.file) {
          await Process.start('open', ['-R', filePath]);
        } else {
          await Process.start('open', [targetDirOrFile]);
        }
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [targetDirOrFile]);
      } else {
        AnikumoDialog.showToast(message: S.t('此平台不支持通过此方法打开文件管理器'));
      }
    } catch (e) {
      AnikumoDialog.showToast(message: S.t('无法打开文件管理器'));
      AnikumoLogger().w('Update: reveal in file manager failed', error: e);
    }
  }

  String _getFileNameFromUrl(String url, String version) {
    final uri = Uri.parse(url);
    final fileName = uri.pathSegments.last;

    if (fileName.isNotEmpty) {
      return fileName;
    }
    String extension = '';
    if (Platform.isWindows) {
      extension = '.msix';
    } else if (Platform.isMacOS) {
      extension = '.dmg';
    } else if (Platform.isLinux) {
      extension = '.deb';
    } else if (Platform.isAndroid) {
      extension = '.apk';
    }
    return 'Anikumo-$version$extension';
  }
}
