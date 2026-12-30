import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/history_playback_service.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/lan_handoff.dart';
import 'package:anikumo/services/sync/lan_transfer.dart';

/// Batch 289 (#7): UI flows for the LAN playback
/// handoff — the dialogs around
/// services/sync/lan_handoff.dart, mirroring the
/// batch-284 backup transfer's dialogs so both LAN
/// features feel (and fail) the same way.

String _formatPosition(int seconds) {
  final duration = Duration(seconds: seconds);
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final secs = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return duration.inHours > 0
      ? '${duration.inHours}:$minutes:$secs'
      : '$minutes:$secs';
}

/// Serves [payload] on the LAN behind a one-time
/// token and shows the address as a QR code +
/// selectable text until the dialog closes or the
/// server retires itself (one fetch, or five
/// minutes — see LanHandoffServer).
Future<void> showLanHandoffSendDialog(
  BuildContext context,
  LanHandoffPayload payload,
) async {
  LanHandoffServer? server;
  try {
    server = await LanHandoffServer.start(payload: payload);
    if (!context.mounted) return;
    if (server.endpoint.host == '127.0.0.1') {
      await server.close();
      if (!context.mounted) return;
      AnikumoDialog.showToast(
        context: context,
        message: S.t('未找到可用的局域网地址，请确认已连接 Wi-Fi'),
      );
      return;
    }
    final address = server.endpoint.payload;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('通过局域网发送接力')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(
              data: address,
              version: QrVersions.auto,
              size: 220,
              backgroundColor: Colors.white,
            ),
            const SizedBox(height: 12),
            SelectableText(
              address,
              textAlign: TextAlign.center,
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              S.t('在另一台设备上打开「接收接力」，扫码或输入上面的地址，把播放进度接过去。'),
              textAlign: TextAlign.center,
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                    color: Theme.of(dialogContext).colorScheme.outline,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              S.t('接力地址 5 分钟内有效，且只能取用一次。'),
              textAlign: TextAlign.center,
              style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                    color: Theme.of(dialogContext).colorScheme.outline,
                  ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('完成')),
          ),
        ],
      ),
    );
    await server.close();
  } catch (_) {
    if (server != null) await server.close();
    if (context.mounted) {
      AnikumoDialog.showToast(
        context: context,
        message: S.t('发送失败，请确认已连接 Wi-Fi 后重试'),
      );
    }
  }
}

/// The receive form — paste the sender's address (and
/// token, when the address does not carry one), or
/// scan the sender's QR code; then fetch, confirm and
/// play. Mirrors the backup receive form.
Future<void> promptLanHandoffReceive(BuildContext context) async {
  final address = TextEditingController();
  final token = TextEditingController();
  final endpoint = await showDialog<LanHandoffEndpoint>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(S.t('接收接力')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: address,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(labelText: S.t('传输地址')),
          ),
          TextField(
            controller: token,
            decoration: InputDecoration(
              labelText: S.t('传输令牌（地址不含令牌时填写）'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            S.t('也可以点下方「扫码」，对准发送方显示的二维码。'),
            style: Theme.of(dialogContext).textTheme.bodySmall?.copyWith(
                  color: Theme.of(dialogContext).colorScheme.outline,
                ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            final raw = await context.pushNamed<Object?>(
              '/search/scan/',
              arguments: 'raw',
            );
            if (raw is! String) return;
            final parsed = parseLanHandoffEndpoint(raw);
            if (parsed != null) {
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(parsed);
              }
            } else if (context.mounted) {
              AnikumoDialog.showToast(
                context: context,
                message: S.t('这不是接力播放二维码'),
              );
            }
          },
          child: Text(S.t('扫码')),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(S.t('取消')),
        ),
        FilledButton(
          onPressed: () {
            final parsed =
                parseLanHandoffAddressInput(address.text, token.text);
            if (parsed == null) {
              AnikumoDialog.showToast(
                context: dialogContext,
                message: S.t('地址或令牌不正确'),
              );
              return;
            }
            Navigator.of(dialogContext).pop(parsed);
          },
          child: Text(S.t('开始接收')),
        ),
      ],
    ),
  );
  address.dispose();
  token.dispose();
  if (endpoint == null || !context.mounted) return;
  await _fetchAndPlay(context, endpoint);
}

Future<void> _fetchAndPlay(
  BuildContext context,
  LanHandoffEndpoint endpoint,
) async {
  LanHandoffPayload payload;
  try {
    payload = await LanHandoffClient.fetch(endpoint);
  } on LanTransferException {
    if (context.mounted) {
      AnikumoDialog.showToast(
        context: context,
        message: S.t('获取接力内容失败，请确认两台设备在同一局域网且发送方仍在等待'),
      );
    }
    return;
  } catch (e) {
    AnikumoLogger().w('LanHandoff: fetch failed', error: e);
    if (context.mounted) {
      AnikumoDialog.showToast(
        context: context,
        message: S.t('获取接力内容失败，请确认两台设备在同一局域网且发送方仍在等待'),
      );
    }
    return;
  }
  if (!context.mounted) return;

  final confirmed = await AnikumoDialog.show<bool>(
      immersive: true,
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(S.t('接力播放')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.t('对方发来一段播放进度')),
          const SizedBox(height: 8),
          Text(
            S.f('《{}》第 {} 集 · 已看到 {}', [
              payload.title,
              payload.episode,
              _formatPosition(payload.positionSeconds),
            ]),
            style: Theme.of(dialogContext).textTheme.titleMedium,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => AnikumoDialog.dismiss(popWith: false),
          child: Text(
            S.t('忽略'),
            style: TextStyle(color: Theme.of(dialogContext).colorScheme.outline),
          ),
        ),
        FilledButton(
          onPressed: () => AnikumoDialog.dismiss(popWith: true),
          child: Text(S.t('在本机继续观看')),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  final navContext = rootNavigatorKey.currentContext;
  if (navContext == null || !navContext.mounted) return;
  try {
    final history = resolveHandoffHistory(
      payload,
      GStorage.histories.values,
    );
    final result = await inject<HistoryPlaybackService>().open(history);
    if (!navContext.mounted) return;
    switch (result) {
      case HistoryPlaybackReady(:final args):
        await navContext.pushNamed(
          '/video/',
          arguments: applyHandoffStart(args, payload),
        );
      case HistoryPlaybackUnavailable(:final reason):
        AnikumoDialog.showToast(message: reason);
    }
  } catch (e) {
    AnikumoLogger().w('LanHandoff: open failed', error: e);
    if (navContext.mounted) {
      AnikumoDialog.showToast(
        context: navContext,
        message: S.t('这部作品的播放源在本机不可用'),
      );
    }
  }
}
