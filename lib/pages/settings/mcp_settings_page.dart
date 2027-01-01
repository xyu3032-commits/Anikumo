import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/mcp/mcp_server.dart';
import 'package:anikumo/services/mcp/mcp_tools.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/wanshu/wanshu_engine.dart';

/// B420: MCP server settings — switch (default off),
/// connection info (LAN address + port + token) for an
/// external AI / Codex client, token regeneration, and
/// the tool list. Token is shown only here, on purpose:
/// the user copies it into their client config.
class McpSettingsPage extends StatefulWidget {
  const McpSettingsPage({super.key});

  @override
  State<McpSettingsPage> createState() => _McpSettingsPageState();
}

class _McpSettingsPageState extends State<McpSettingsPage> {
  bool _enabled = false;
  bool _busy = false;
  List<String> _addresses = const [];

  @override
  void initState() {
    super.initState();
    _enabled = GStorage.getSetting(SettingsKeys.mcpEnabled) &&
        AnikumoMcpServer.isRunning;
    AnikumoMcpServer.lanAddresses().then((v) {
      if (mounted) setState(() => _addresses = v);
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _busy = true);
    await GStorage.putSetting(SettingsKeys.mcpEnabled, value);
    var ok = true;
    if (value) {
      ok = await AnikumoMcpServer.start();
    } else {
      await AnikumoMcpServer.stop();
    }
    if (!mounted) return;
    setState(() {
      _enabled = value && ok;
      _busy = false;
    });
    if (value && !ok) {
      await GStorage.putSetting(SettingsKeys.mcpEnabled, false);
      AnikumoDialog.showToast(
        message: S.f('MCP 服务启动失败：{}', [AnikumoMcpServer.lastError]),
      );
    }
  }

  String get _endpoint {
    final host = _addresses.isEmpty ? '<手机局域网IP>' : _addresses.first;
    return 'http://$host:${AnikumoMcpServer.port}/mcp';
  }

  String get _clientConfig => '{\n'
      '  "mcpServers": {\n'
      '    "anikumo": {\n'
      '      "url": "$_endpoint",\n'
      '      "headers": {"Authorization": "Bearer ${AnikumoMcpServer.token}"}\n'
      '    }\n'
      '  }\n'
      '}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: SysAppBar(title: Text(S.t('MCP 服务'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            title: Text(S.t('万枢引擎')),
            subtitle: Text(S.f(
              '数据归一、弹幕、请求头寻找、诊断与历史合并走万枢闭源 SDK（{}）；关闭或库缺失时回退内置实现。',
              [WanShuEngine.available ? WanShuEngine.version : S.t('未加载')],
            )),
            value: GStorage.getSetting(SettingsKeys.wanshuEnabled),
            onChanged: (v) async {
              await GStorage.putSetting(SettingsKeys.wanshuEnabled, v);
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(S.t('启用 MCP 服务')),
            subtitle: Text(
              S.t('让同一局域网的外部 AI / Codex 连接并操控漫画源（搜索、添加源、适配请求头、诊断、配置）。默认关闭，令牌鉴权，仅局域网可连。'),
            ),
            value: _enabled,
            onChanged: _busy ? null : _toggle,
          ),
          if (_enabled) ...[
            const Divider(),
            if (_addresses.length > 1)
              ListTile(
                title: Text(S.t('连接地址')),
                subtitle: Text([
                  for (final a in _addresses)
                    'http://$a:${AnikumoMcpServer.port}/mcp',
                ].join('\n')),
              ),
            ListTile(
              title: Text(S.t('连接地址')),
              subtitle: Text(_endpoint),
              trailing: IconButton(
                icon: const Icon(Icons.copy_outlined),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: _endpoint)),
              ),
            ),
            ListTile(
              title: Text(S.t('访问令牌')),
              subtitle: Text(
                AnikumoMcpServer.token,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.copy_outlined),
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: AnikumoMcpServer.token),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_outlined),
                    tooltip: S.t('重新生成令牌'),
                    onPressed: () async {
                      await AnikumoMcpServer.regenerateToken();
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                S.t('客户端配置（粘贴到 AI / Codex 的 MCP 配置）'),
                style: theme.textTheme.titleSmall,
              ),
            ),
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                _clientConfig,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
            ListTile(
              title: Text(S.t('复制客户端配置')),
              trailing: const Icon(Icons.copy_outlined),
              onTap: () =>
                  Clipboard.setData(ClipboardData(text: _clientConfig)),
            ),
          ],
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              S.t('可用工具'),
              style: theme.textTheme.titleSmall,
            ),
          ),
          for (final name in AnikumoMcpTools.toolNames)
            ListTile(dense: true, title: Text(name)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              S.t('安全：关闭开关即停止服务；令牌泄露时重新生成；外部 AI 不能删除本地导入漫画，也读不到 Cookie 与密钥。'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
