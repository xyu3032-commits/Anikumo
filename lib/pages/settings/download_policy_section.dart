import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/download/download_organizer.dart';
import 'package:anikumo/services/download/storage_cleanup.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
class DownloadPolicySection extends StatefulWidget {
  const DownloadPolicySection({super.key});
  @override
  State<DownloadPolicySection> createState() => _DownloadPolicySectionState();
}
class _DownloadPolicySectionState extends State<DownloadPolicySection> {
  late bool _organize;
  late String _template;
  late bool _cleanup;
  late int _thresholdGb;
  late int _retentionDays;
  late bool _pauseOutside;
  late int _startHour;
  late int _endHour;
  @override
  void initState() {
    super.initState();
    _organize = GStorage.getSetting(SettingsKeys.downloadOrganizeEnabled);
    _template = GStorage.getSetting(SettingsKeys.downloadOrganizeTemplate);
    _cleanup = GStorage.getSetting(SettingsKeys.storageCleanupEnabled);
    _thresholdGb = GStorage.getSetting(SettingsKeys.storageCleanupThresholdGb);
    _retentionDays = GStorage.getSetting(
      SettingsKeys.storageCleanupRetentionDays,
    );
    _pauseOutside = GStorage.getSetting(
      SettingsKeys.downloadWindowPauseOutside,
    );
    _startHour =
        GStorage.getSetting(SettingsKeys.downloadWindowStartMinute) ~/ 60;
    _endHour = GStorage.getSetting(SettingsKeys.downloadWindowEndMinute) ~/ 60;
  }
  /// B387 (#4): manual lane of the shared cleanup
  /// service — the dialog lists every full path, items
  /// outside the download roots are marked skipped and
  /// never deleted, and deletion re-checks the guard.
  Future<void> _previewCleanup() async {
    final items = await StorageCleanup.plan();
    if (!mounted) return;
    if (items.isEmpty) {
      AnikumoDialog.showToast(message: S.t('没有符合清理条件的已看下载'));
      return;
    }
    final deletable = [for (final i in items) if (i.deletable) i];
    final bytes = deletable.fold<int>(0, (sum, i) => sum + i.sizeBytes);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('清理已看下载')),
        content: SingleChildScrollView(
          child: Text(
            [
              S.f('将删除 {} 集已看下载，释放约 {} MB，删除后不可恢复：', [
                deletable.length,
                (bytes / 1024 / 1024).toStringAsFixed(0),
              ]),
              for (final item in items.take(20))
                '· ${item.record.bangumiName} '
                    'EP${item.episode.episodeNumber}'
                    '${item.deletable ? '' : ' (${S.t('已跳过')})'}\n'
                    '  ${item.dir}',
              if (items.length > 20) '…',
            ].join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: deletable.isEmpty
                ? null
                : () => Navigator.pop(context, true),
            child: Text(S.t('确认删除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final result = await StorageCleanup.execute(items);
    if (mounted) {
      AnikumoDialog.showToast(
        message: S.f('已清理 {} 集已看下载', [result.deleted]),
      );
    }
  }
  Future<void> _editTemplate() async {
    final controller = TextEditingController(text: _template);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(S.t('整理命名模板')),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            helperText: S.t('可用 {title} {ep} {episode} {source}'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (value == null || value.trim().isEmpty) return;
    setState(() => _template = value.trim());
    GStorage.putSetting(SettingsKeys.downloadOrganizeTemplate, _template);
  }
  @override
  Widget build(BuildContext context) {
    final preview = renderOrganizeName(
      _template,
      title: S.t('示例作品'),
      episode: 3,
      source: 'source',
    );
    return SettingsSection(
      title: Text(S.t('整理与清理')),
      tiles: [
        SettingsTile.switchTile(
          leading: AnikumoIcons.folder_rounded,
          onToggle: (value) {
            setState(() => _organize = value ?? !_organize);
            GStorage.putSetting(
              SettingsKeys.downloadOrganizeEnabled,
              _organize,
            );
          },
          title: Text(S.t('下载完成自动整理命名')),
          description: Text(S.f('按模板重命名完成的集文件夹，预览：{}', [preview])),
          initialValue: _organize,
        ),
        SettingsTile(
          leading: AnikumoIcons.folder_rounded,
          title: Text(S.t('整理命名模板')),
          description: Text(_template),
          onPressed: (_) => _editTemplate(),
        ),
        SettingsTile.switchTile(
          leading: AnikumoIcons.folder_rounded,
          onToggle: (value) {
            setState(() => _cleanup = value ?? !_cleanup);
            GStorage.putSetting(SettingsKeys.storageCleanupEnabled, _cleanup);
            // B387 (#11): turning it on runs the policy
            // now instead of waiting for a restart.
            if (_cleanup) {
              StorageCleanup.runAutoIfEnabled(force: true);
            }
          },
          title: Text(S.t('存储自动清理策略')),
          description: Text(S.t('超过阈值或保留天数时，已看下载进入清理清单，删除前会先明示确认')),
          initialValue: _cleanup,
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.folder_rounded,
          title: Text(S.t('清理阈值')),
          description: Text(S.t('下载总量超过此值时从最旧已看开始清理')),
          value: _thresholdGb,
          options: {5: '5 GB', 10: '10 GB', 20: '20 GB', 50: '50 GB'},
          fallbackLabel: '$_thresholdGb GB',
          onChanged: (value) {
            setState(() => _thresholdGb = value);
            GStorage.putSetting(SettingsKeys.storageCleanupThresholdGb, value);
          },
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.folder_rounded,
          title: Text(S.t('已看保留天数')),
          description: Text(S.t('看完超过此天数的下载进入清理清单')),
          value: _retentionDays,
          options: {
            0: S.t('不按天数'),
            7: S.f('{} 天', [7]),
            30: S.f('{} 天', [30]),
            90: S.f('{} 天', [90]),
          },
          fallbackLabel: S.f('{} 天', [_retentionDays]),
          onChanged: (value) {
            setState(() => _retentionDays = value);
            GStorage.putSetting(
              SettingsKeys.storageCleanupRetentionDays,
              value,
            );
          },
        ),
        SettingsTile(
          leading: AnikumoIcons.folder_rounded,
          title: Text(S.t('预览并清理已看下载')),
          description: Text(S.t('先列出将删除的集与释放空间，确认后才删除')),
          onPressed: (_) => _previewCleanup(),
        ),
        SettingsTile.switchTile(
          leading: AnikumoIcons.speed_rounded,
          onToggle: (value) {
            setState(() => _pauseOutside = value ?? !_pauseOutside);
            GStorage.putSetting(
              SettingsKeys.downloadWindowPauseOutside,
              _pauseOutside,
            );
          },
          title: Text(S.t('下载时段外暂停')),
          description: Text(S.t('时段外暂停正在下载的任务并排队，时段内自动继续；限速在上方网络区设置')),
          initialValue: _pauseOutside,
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.speed_rounded,
          title: Text(S.t('下载时段开始')),
          description: Text(S.t('允许下载的起始小时')),
          value: _startHour,
          options: {
            for (var h in [0, 6, 12, 18, 21, 22, 23]) h: '$h:00',
          },
          fallbackLabel: '$_startHour:00',
          onChanged: (value) {
            setState(() => _startHour = value);
            GStorage.putSetting(
              SettingsKeys.downloadWindowStartMinute,
              value * 60,
            );
          },
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.speed_rounded,
          title: Text(S.t('下载时段结束')),
          description: Text(S.t('允许下载的结束小时')),
          value: _endHour,
          options: {
            for (var h in [0, 5, 6, 7, 8, 12, 23]) h: '$h:00',
          },
          fallbackLabel: '$_endHour:00',
          onChanged: (value) {
            setState(() => _endHour = value);
            GStorage.putSetting(
              SettingsKeys.downloadWindowEndMinute,
              value * 60,
            );
          },
        ),
      ],
    );
  }
}
