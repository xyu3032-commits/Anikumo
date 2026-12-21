import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/player/web_remote.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 313 (#26): web remote control page. The server
/// is off until the user starts it here, mints a fresh
/// pairing code per start, and stops on demand. LAN
/// only — the copy says so, and nothing is persisted.
class WebRemotePage extends StatefulWidget {
  const WebRemotePage({super.key});

  @override
  State<WebRemotePage> createState() => _WebRemotePageState();
}

class _WebRemotePageState extends State<WebRemotePage> {
  String? _address;
  bool _busy = false;

  String get _url => _address == null
      ? ''
      : 'http://$_address:${WebRemote.port}/?code=${WebRemote.pairingCode}';

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() => _busy = true);
    if (WebRemote.running) {
      await WebRemote.stop();
      _address = null;
    } else {
      final ok = await WebRemote.start();
      _address = ok ? await WebRemote.lanAddress() : null;
      if (!ok && mounted) {
        AnikumoDialog.showToast(message: S.t('遥控服务启动失败'));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final running = WebRemote.running;
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            appBar: AppBar(title: Text(S.t('网页遥控器'))),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              children: [
                Text(
                  S.t('同一局域网的浏览器打开下面的地址，输入配对码即可控制播放。仅局域网可用，关闭后立即停止。'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _busy ? null : _toggle,
                  icon: Icon(
                    running
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline_rounded,
                  ),
                  label: Text(
                    running ? S.t('停止遥控服务') : S.t('开启遥控服务'),
                  ),
                ),
                if (running) ...[
                  const SizedBox(height: 24),
                  if (_address != null) ...[
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: QrImageView(data: _url, size: 200),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SelectableText(
                      _url,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ] else
                    Text(
                      S.t('未找到局域网地址，请确认已连接 Wi-Fi'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      S.f('配对码 {}', [WebRemote.pairingCode]),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
