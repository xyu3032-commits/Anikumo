import 'package:flutter/material.dart';

import 'package:anikumo/bean/settings/settings_dropdown_tile.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/download/download_transcode.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/format.dart';

/// B391 (#12): post-download transcode settings. The app
/// bundles no transcoder — the copy says so plainly and
/// finished downloads are queued with the chosen target
/// parameters instead of being silently "compressed".
class DownloadTranscodeSection extends StatefulWidget {
  const DownloadTranscodeSection({super.key});

  @override
  State<DownloadTranscodeSection> createState() =>
      _DownloadTranscodeSectionState();
}

class _DownloadTranscodeSectionState
    extends State<DownloadTranscodeSection> {
  @override
  Widget build(BuildContext context) {
    if (PrivacyGate.guestMode) return const SizedBox.shrink();
    final queue = DownloadTranscode.loadQueue();
    return SettingsSection(
      title: Text(S.t('下载后转码压缩')),
      tiles: [
        SettingsTile.switchTile(
          leading: AnikumoIcons.movie_rounded,
          onToggle: (value) async {
            await GStorage.putSetting(
              SettingsKeys.downloadTranscodeEnabled,
              value ?? !DownloadTranscode.enabled,
            );
            if (mounted) setState(() {});
          },
          title: Text(S.t('下载完成自动转码')),
          description: Text(
            S.t('当前版本未内置转码器：开启后下载完成只登记转码队列与目标参数，不会真的压缩，也不会动原文件。'),
          ),
          initialValue: DownloadTranscode.enabled,
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.speed_rounded,
          title: Text(S.t('目标分辨率')),
          description: Text(S.t('转码目标高度')),
          value: DownloadTranscode.clampHeight(DownloadTranscode.height),
          options: {for (final h in DownloadTranscode.heights) h: '${h}p'},
          fallbackLabel: '${DownloadTranscode.height}p',
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.downloadTranscodeHeight,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
        SettingsDropdownTile<int>(
          leading: AnikumoIcons.speed_rounded,
          title: Text(S.t('目标码率')),
          description: Text(S.t('转码目标码率，体积为估算')),
          value: DownloadTranscode.clampBitrate(
            DownloadTranscode.bitrateKbps,
          ),
          options: const {
            800: '800 Kbps',
            1500: '1500 Kbps',
            2500: '2500 Kbps',
            4000: '4000 Kbps',
            8000: '8000 Kbps',
          },
          fallbackLabel: '${DownloadTranscode.bitrateKbps} Kbps',
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.downloadTranscodeBitrateKbps,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
        SettingsDropdownTile<String>(
          leading: AnikumoIcons.movie_rounded,
          title: Text(S.t('目标编码')),
          description: Text(S.t('转码目标视频编码')),
          value: DownloadTranscode.clampCodec(DownloadTranscode.codec),
          options: const {'h264': 'H.264', 'h265': 'H.265', 'av1': 'AV1'},
          fallbackLabel: DownloadTranscode.codec,
          onChanged: (value) async {
            await GStorage.putSetting(
              SettingsKeys.downloadTranscodeCodec,
              value,
            );
            if (mounted) setState(() {});
          },
        ),
        SettingsTile(
          leading: AnikumoIcons.folder_rounded,
          title: Text(S.f('转码队列 {} 条', [queue.length])),
          description: Text(
            queue.isEmpty
                ? S.t('暂无待转码下载')
                : [
                    for (final job in queue.take(5))
                      '${job.title} · ${formatBytes(job.sourceBytes)} → '
                          '${job.height}p/${job.codec} '
                          '${S.t('待转码（无转码器）')}',
                  ].join('\n'),
          ),
          trailing: queue.isEmpty
              ? null
              : IconButton(
                  tooltip: S.t('清空队列'),
                  icon: const Icon(AnikumoIcons.delete_outline_rounded),
                  onPressed: () async {
                    await DownloadTranscode.clearQueue();
                    if (mounted) setState(() {});
                  },
                ),
        ),
      ],
    );
  }
}
