import 'dart:io';

import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/bean/glass/glass_surface.dart';
import 'package:anikumo/services/backup/auto_backup.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/utils/date_time.dart';

/// B354 (#22): scheduled-backup settings + version list.
class AutoBackupSection extends StatefulWidget {
  const AutoBackupSection({
    super.key,
    required this.onRestoreBytes,
    this.externalBusy = false,
    this.onBusyChanged,
  });

  final Future<void> Function(List<int> bytes) onRestoreBytes;

  /// B376: backup-page-wide busy mutual exclusion.
  final bool externalBusy;
  final void Function(bool busy)? onBusyChanged;

  @override
  State<AutoBackupSection> createState() => _AutoBackupSectionState();
}
class _AutoBackupSectionState extends State<AutoBackupSection> {
  bool _busy = false;
  bool get _effectiveBusy => _busy || widget.externalBusy;

  void _setBusy(bool busy) {
    if (mounted) setState(() => _busy = busy);
    widget.onBusyChanged?.call(busy);
  }
  List<File> _versions = const [];
  List<File> _manualVersions = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }
  Future<void> _reload() async {
    final versions = await AutoBackupService.listBackups();
    final manual = await AutoBackupService.listManualBackups();
    if (mounted) {
      setState(() {
        _versions = versions;
        _manualVersions = manual;
      });
    }
  }

  Future<void> _saveManual() async {
    if (_effectiveBusy) return;
    _setBusy(true);
    final done = await AutoBackupService.saveManualBackup();
    await _reload();
    _setBusy(false);
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: done ? S.t('备份已保存') : S.t('导出失败，请稍后重试'),
    );
  }
  Future<void> _setPassword() async {
    final first = TextEditingController();
    final second = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('设置自动备份密码')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: first,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(labelText: S.t('密码')),
            ),
            TextField(
              controller: second,
              obscureText: true,
              decoration: InputDecoration(labelText: S.t('再输入一次')),
            ),
            const SizedBox(height: 8),
            Text(
              S.t('定时备份无法每次询问密码，密码会保存在本机；恢复加密备份时需要输入它。'),
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () {
              if (first.text.length < 4) {
                AnikumoDialog.showToast(
                  context: dialogContext,
                  message: S.t('密码至少 4 位'),
                );
                return;
              }
              if (second.text != first.text) {
                AnikumoDialog.showToast(
                  context: dialogContext,
                  message: S.t('两次输入的密码不一致'),
                );
                return;
              }
              Navigator.of(dialogContext).pop(first.text);
            },
            child: Text(S.t('确定')),
          ),
        ],
      ),
    );
    first.dispose();
    second.dispose();
    if (result == null || !mounted) return;
    await GStorage.putSetting(SettingsKeys.autoBackupPassword, result);
    if (mounted) setState(() {});
  }
  Future<void> _runNow() async {
    if (_effectiveBusy) return;
    _setBusy(true);
    final done = await AutoBackupService.runNow();
    await _reload();
    _setBusy(false);
    if (!mounted) return;
    AnikumoDialog.showToast(
      context: context,
      message: done ? S.t('备份已保存') : S.t('导出失败，请稍后重试'),
    );
  }
  String _versionLabel(File file) {
    final name = file.uri.pathSegments.last;
    final stamp = name
        .replaceFirst('auto-backup-', '')
        .replaceFirst('manual-backup-', '')
        .replaceAll('.json.enc', '')
        .replaceAll('.json', '');
    final encrypted = name.endsWith('.enc');
    return encrypted ? '$stamp · ${S.t('加密')}' : stamp;
  }
  Widget _boolSwitch(SettingKey<bool> key, bool value) {
    return Switch(
      value: value,
      onChanged: _effectiveBusy
          ? null
          : (v) async {
              await GStorage.putSetting(key, v);
              if (mounted) setState(() {});
            },
    );
  }

  Widget _intDropdown(
    String label,
    int value,
    Map<int, String> options,
    SettingKey<int> key,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label),
        const SizedBox(width: 8),
        DropdownButton<int>(
          value: options.containsKey(value) ? value : options.keys.first,
          items: [
            for (final e in options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: _effectiveBusy
              ? null
              : (v) async {
                  if (v == null) return;
                  await GStorage.putSetting(key, v);
                  if (mounted) setState(() {});
                },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final enabled = readSettingOrDefault(SettingsKeys.autoBackupEnabled);
    final encrypted = readSettingOrDefault(SettingsKeys.autoBackupEncrypted);
    final hasPassword = readSettingOrDefault(
      SettingsKeys.autoBackupPassword,
    ).isNotEmpty;
    return GlassSurface(
      padding: const EdgeInsets.all(StyleString.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  S.t('自动备份'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _boolSwitch(SettingsKeys.autoBackupEnabled, enabled),
            ],
          ),
          Text(S.t('按计划把备份存到应用私有目录，只保留最近几份，旧的自动删除；手动导出的备份不受影响。'), style: small),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _intDropdown(
                S.t('间隔'),
                readSettingOrDefault(SettingsKeys.autoBackupIntervalDays),
                {
                  1: S.t('每日'),
                  3: S.f('{} 天', [3]),
                  7: S.t('每周'),
                  14: S.f('{} 天', [14]),
                  30: S.f('{} 天', [30]),
                },
                SettingsKeys.autoBackupIntervalDays,
              ),
              _intDropdown(
                S.t('保留份数'),
                AutoBackupService.effectiveKeepCount(
                  readSettingOrDefault(SettingsKeys.autoBackupKeepCount),
                ),
                {
                  for (final n in [1, 3, 5, 10, 20]) n: S.f('{} 份', [n]),
                },
                SettingsKeys.autoBackupKeepCount,
              ),
              TextButton(
                onPressed: _effectiveBusy ? null : _runNow,
                child: Text(S.t('立即备份一次')),
              ),
              _intDropdown(
                S.t('手动备份保留'),
                AutoBackupService.effectiveKeepCount(
                  readSettingOrDefault(SettingsKeys.backupRotationKeepCount),
                ),
                {
                  for (final n in [1, 3, 5, 10, 20]) n: S.f('{} 份', [n]),
                },
                SettingsKeys.backupRotationKeepCount,
              ),
              TextButton(
                onPressed: _effectiveBusy ? null : _saveManual,
                child: Text(S.t('保存手动备份（自动轮换）')),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(child: Text(S.t('加密自动备份'))),
              _boolSwitch(SettingsKeys.autoBackupEncrypted, encrypted),
            ],
          ),
          if (encrypted)
            Row(
              children: [
                Text(S.t('自动备份密码')),
                const SizedBox(width: 12),
                Text(hasPassword ? S.t('已设置') : S.t('未设置'), style: small),
                const Spacer(),
                TextButton(
                  onPressed: _effectiveBusy ? null : _setPassword,
                  child: Text(S.t('设置密码')),
                ),
              ],
            ),
          if (encrypted && !hasPassword)
            Text(S.t('未设置密码时自动备份会跳过，不会存明文。'), style: small),
          if (formatLastSyncMs(
                readSettingOrDefault(SettingsKeys.lastAutoBackupMs),
              ) !=
              null)
            Text(
              S.f('上次自动备份：{}', [
                formatLastSyncMs(
                  readSettingOrDefault(SettingsKeys.lastAutoBackupMs),
                ),
              ]),
              style: theme.textTheme.bodySmall,
            ),
          if (_versions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(S.t('备份版本'), style: theme.textTheme.titleSmall),
            for (final file in _versions)
              Row(
                children: [
                  Expanded(child: Text(_versionLabel(file), style: small)),
                  TextButton(
                    onPressed: _effectiveBusy
                        ? null
                        : () async {
                            final ctx = context;
                            _setBusy(true);
                            try {
                              await widget.onRestoreBytes(
                                await file.readAsBytes(),
                              );
                            } catch (_) {
                              if (ctx.mounted) {
                                AnikumoDialog.showToast(
                                  context: ctx,
                                  message: S.t('导入失败，请稍后重试'),
                                );
                              }
                            } finally {
                              _setBusy(false);
                            }
                          },
                    child: Text(S.t('恢复')),
                  ),
                  TextButton(
                    onPressed: _effectiveBusy
                        ? null
                        : () async {
                            _setBusy(true);
                            try {
                              await file.delete();
                            } catch (_) {}
                            await _reload();
                            _setBusy(false);
                          },
                    child: Text(S.t('删除')),
                  ),
                ],
              ),
          ],
          if (_manualVersions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(S.t('手动备份（轮换）'), style: theme.textTheme.titleSmall),
            for (final file in _manualVersions)
              Row(
                children: [
                  Expanded(child: Text(_versionLabel(file), style: small)),
                  TextButton(
                    onPressed: _effectiveBusy
                        ? null
                        : () async {
                            final ctx = context;
                            _setBusy(true);
                            try {
                              await widget.onRestoreBytes(
                                await file.readAsBytes(),
                              );
                            } catch (_) {
                              if (ctx.mounted) {
                                AnikumoDialog.showToast(
                                  context: ctx,
                                  message: S.t('导入失败，请稍后重试'),
                                );
                              }
                            } finally {
                              _setBusy(false);
                            }
                          },
                    child: Text(S.t('恢复')),
                  ),
                  TextButton(
                    onPressed: _effectiveBusy
                        ? null
                        : () async {
                            _setBusy(true);
                            try {
                              await file.delete();
                            } catch (_) {}
                            await _reload();
                            _setBusy(false);
                          },
                    child: Text(S.t('删除')),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
