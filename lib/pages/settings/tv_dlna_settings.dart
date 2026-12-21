import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/pages/settings/dlna_receiver_page.dart';
import 'package:anikumo/services/dlna/dlna_renderer.dart';
import 'package:anikumo/services/dlna/dlna_renderer_server.dart';
import 'package:anikumo/services/dlna/dlna_server.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B320 (#1/#2): TV big-screen mode + read-only DLNA server
/// controls. Both default off and both read settings through
/// [readSettingOrDefault] so a missing storage box never crashes
/// the settings page.
class TvDlnaSettingsSection extends StatefulWidget {
  const TvDlnaSettingsSection({super.key});

  @override
  State<TvDlnaSettingsSection> createState() => _TvDlnaSettingsSectionState();
}

class _TvDlnaSettingsSectionState extends State<TvDlnaSettingsSection> {
  bool _dlnaBusy = false;
  bool _receiverBusy = false;

  /// One app-wide subscription: when a sender pushes a URI while
  /// the receiver is on, open the receiver page (once).
  static bool _receiverHookInstalled = false;
  static bool _receiverPageOpen = false;

  static void _installReceiverHook() {
    if (_receiverHookInstalled) return;
    _receiverHookInstalled = true;
    DlnaRendererServer.instance.commands.listen((command) {
      if (command.action != DlnaRendererAction.setUri) return;
      if (_receiverPageOpen) return;
      final navigator = rootNavigatorKey.currentState;
      if (navigator == null) return;
      _receiverPageOpen = true;
      navigator
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const DlnaReceiverPage(),
            ),
          )
          .whenComplete(() => _receiverPageOpen = false);
    });
  }

  Future<void> _syncReceiver(bool enabled) async {
    if (enabled) {
      _installReceiverHook();
      final ok = await DlnaRendererServer.instance.start();
      if (!ok) {
        await GStorage.putSetting(SettingsKeys.dlnaReceiverEnabled, false);
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('投屏接收启动失败'));
        }
      }
    } else {
      await DlnaRendererServer.instance.stop();
    }
  }

  /// Applies the stored DLNA preference to the live server. Called
  /// from the toggle and once on open so a previously-enabled
  /// server keeps its state in sync with the switch.
  Future<void> _syncDlnaServer(bool enabled) async {
    if (enabled) {
      final ok = await DlnaServer.instance.start();
      if (!ok) {
        await GStorage.putSetting(SettingsKeys.dlnaServerEnabled, false);
        if (mounted) {
          AnikumoDialog.showToast(message: S.t('DLNA 服务器启动失败'));
        }
      }
    } else {
      await DlnaServer.instance.stop();
    }
  }

  @override
  void initState() {
    super.initState();
    // Restore a running server after an app restart when the user
    // had left the switch on.
    if (readSettingOrDefault(SettingsKeys.dlnaReceiverEnabled) &&
        !DlnaRendererServer.instance.isRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncReceiver(true);
      });
    }
    if (readSettingOrDefault(SettingsKeys.dlnaServerEnabled) &&
        !DlnaServer.instance.isRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _dlnaBusy = true;
        _syncDlnaServer(true).whenComplete(() {
          if (mounted) setState(() => _dlnaBusy = false);
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bigScreen = readSettingOrDefault(SettingsKeys.tvBigScreenMode);
    final dlnaEnabled = readSettingOrDefault(SettingsKeys.dlnaServerEnabled);
    final receiverEnabled =
        readSettingOrDefault(SettingsKeys.dlnaReceiverEnabled);
    final receiverRunning = DlnaRendererServer.instance.isRunning;
    final running = DlnaServer.instance.isRunning;
    final address = running
        ? '${DlnaServer.instance.baseUrl}/rootDesc.xml'
        : S.t('未启动');

    return SettingsSection(
      title: Text(S.t('大屏与 DLNA')),
      tiles: [
        SettingsTile.switchTile(
          leading: AnikumoIcons.tv_rounded,
          title: Text(S.t('大屏模式')),
          description: Text(
            S.t('放大字号、按宽度增加海报墙列数，并加强焦点高亮；方向键与手柄导航复用现有焦点逻辑'),
          ),
          initialValue: bigScreen,
          onToggle: (value) async {
            final next = value ?? !bigScreen;
            await GStorage.putSetting(SettingsKeys.tvBigScreenMode, next);
            if (mounted) setState(() {});
          },
        ),
        SettingsTile.switchTile(
          leading: AnikumoIcons.cast_connected,
          title: Text(S.t('DLNA 服务器')),
          description: Text(
            S.t('仅局域网只读共享本地视频、下载目录，电视可搜索到本机；不引入原生插件'),
          ),
          initialValue: dlnaEnabled,
          enabled: !_dlnaBusy,
          onToggle: (value) async {
            if (_dlnaBusy) return;
            final next = value ?? !dlnaEnabled;
            setState(() => _dlnaBusy = true);
            try {
              await GStorage.putSetting(SettingsKeys.dlnaServerEnabled, next);
              await _syncDlnaServer(next);
            } finally {
              if (mounted) setState(() => _dlnaBusy = false);
            }
          },
        ),
        SettingsTile.switchTile(
          leading: AnikumoIcons.live_tv_rounded,
          title: Text(S.t('投屏接收')),
          description: Text(
            S.t('本机作为投屏接收端，同局域网设备可把视频推送到这里播放'),
          ),
          initialValue: receiverEnabled,
          enabled: !_receiverBusy,
          onToggle: (value) async {
            if (_receiverBusy) return;
            final next = value ?? !receiverEnabled;
            setState(() => _receiverBusy = true);
            try {
              await GStorage.putSetting(
                SettingsKeys.dlnaReceiverEnabled,
                next,
              );
              await _syncReceiver(next);
            } finally {
              if (mounted) setState(() => _receiverBusy = false);
            }
          },
        ),
        if (receiverEnabled || receiverRunning)
          SettingsTile(
            leading: AnikumoIcons.cast_connected,
            title: Text(S.t('投屏接收状态')),
            description: Text(
              receiverRunning
                  ? S.f('等待投屏，端口 {}', [
                      DlnaRendererServer.instance.port,
                    ])
                  : S.t('服务未启动'),
            ),
            value: Text(
              receiverRunning
                  ? '${DlnaRendererServer.instance.baseUrl}/rendererDesc.xml'
                  : S.t('未启动'),
            ),
          ),
        if (dlnaEnabled || running)
          SettingsTile(
            leading: AnikumoIcons.router,
            title: Text(S.t('DLNA 地址')),
            description: Text(
              running
                  ? S.f('端口 {}，同局域网电视搜索 Anikumo 即可', [
                      DlnaServer.instance.port,
                    ])
                  : S.t('服务未启动'),
            ),
            value: Text(address),
          ),
      ],
    );
  }
}
