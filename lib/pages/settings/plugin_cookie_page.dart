import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/plugin/plugin_cookie_manager.dart';

/// B369 (#13): per-source login-state management. Shows
/// which rule sources hold cookies (domains and cookie
/// names only — values are credentials and are never
/// displayed), clears one source or all, and accepts a
/// manually pasted cookie string for a source. Stored
/// locally only; requests carry cookies automatically.
class PluginCookiePage extends StatefulWidget {
  const PluginCookiePage({super.key});

  @override
  State<PluginCookiePage> createState() => _PluginCookiePageState();
}

class _PluginCookiePageState extends State<PluginCookiePage> {
  List<CookieSourceInfo> _sources = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final sources = await PluginCookieManager.instance.listSources();
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _loading = false;
    });
  }

  Future<bool> _confirm(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('清除')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clearSource(CookieSourceInfo info) async {
    final ok = await _confirm(
      S.t('清除该源登录态？'),
      S.f('将删除「{}」保存的全部 Cookie，下次访问可能需要重新登录或验证。', [info.pluginName]),
    );
    if (!ok) return;
    await PluginCookieManager.instance.clearSource(info.pluginName);
    await _reload();
  }

  Future<void> _clearAll() async {
    final ok = await _confirm(
      S.t('清除全部登录态？'),
      S.t('将删除所有规则源保存的 Cookie，下次访问可能需要重新登录或验证。'),
    );
    if (!ok) return;
    await PluginCookieManager.instance.clearAll();
    await _reload();
  }

  Future<void> _addManual() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    final cookieController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('手动添加 Cookie')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: S.t('规则源名称'),
                  hintText: S.t('与规则名完全一致才会自动带上'),
                ),
              ),
              TextField(
                controller: urlController,
                decoration: InputDecoration(
                  labelText: S.t('站点地址'),
                  hintText: 'https://example.com',
                ),
              ),
              TextField(
                controller: cookieController,
                // B375: cookie values are credentials —
                // never render them in plain sight.
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                maxLines: 1,
                decoration: InputDecoration(
                  labelText: 'Cookie',
                  hintText: 'name=value; name2=value2',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('保存')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameController.text.trim();
    var url = urlController.text.trim();
    if (!url.contains('://')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (name.isEmpty || uri == null || uri.host.isEmpty) {
      AnikumoDialog.showToast(message: S.t('规则源名称或站点地址无效'));
      return;
    }
    await PluginCookieManager.instance.saveFromWebView(
      name,
      url,
      cookieController.text,
    );
    AnikumoDialog.showToast(message: S.t('Cookie 已保存'));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsDetailScaffold(
      title: Text(S.t('源站登录态')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            S.t('每个规则源的 Cookie 独立保存在本机，请求时自动带上，不上传。页面只显示域名与 Cookie 名称，不显示内容。'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: _addManual,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(S.t('手动添加')),
              ),
              const SizedBox(width: 8),
              if (_sources.isNotEmpty)
                OutlinedButton(onPressed: _clearAll, child: Text(S.t('清除全部'))),
            ],
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_sources.isEmpty)
            Text(
              S.t('暂无保存的登录态。规则源完成登录或人机验证后会自动保存到这里。'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            )
          else
            for (final info in _sources)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cookie_outlined),
                  title: Text(info.pluginName),
                  subtitle: Text(
                    [
                      info.domains.join('、'),
                      S.f('{} 个 Cookie', [info.cookieNames.length]),
                      if (info.hasUserAgent) 'UA',
                    ].join(' · '),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: S.t('清除'),
                    onPressed: () => _clearSource(info),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
