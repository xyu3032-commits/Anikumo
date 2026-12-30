import 'package:flutter/material.dart';
import 'package:anikumo/services/sync/token_expiry.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anikumo/bean/settings/back_interceptor.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/state_presentation.dart';
import 'package:anikumo/bean/widget/tonal_card.dart';
import 'package:anikumo/pages/settings/sync/sync_settings_widgets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/anilist_sync_service.dart';

enum _AnilistAction { save, import, export }

/// Batch 288 (#15): AniList 清单同步 page.
///
/// AniList hands out no shared client an app could
/// ship, so the connection is the same bring-your-own
/// token pattern as Bangumi / OpenSubtitles: the user
/// creates their own client on AniList's developer
/// settings page, authorizes it, and pastes the access
/// token here. The token is verified against the
/// Viewer query before it is stored.
class AnilistSyncPage extends StatefulWidget {
  const AnilistSyncPage({super.key});

  @override
  State<AnilistSyncPage> createState() => _AnilistSyncPageState();
}

class _AnilistSyncPageState extends State<AnilistSyncPage> {
  final _service = AnilistSyncService();
  final _tokenController = TextEditingController(
    text: GStorage.getSetting(SettingsKeys.anilistAccessToken),
  );

  _AnilistAction? _action;
  bool _failed = false;
  bool _showToken = false;
  String? _message;
  double? _progress;

  bool get _busy => _action != null || _service.isConnecting;

  @override
  void initState() {
    super.initState();
    _service.ping().catchError((Object _) {
      if (mounted) setState(() {});
      return null;
    });
  }

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _saveToken() async {
    if (_busy) return;
    setState(() {
      _action = _AnilistAction.save;
      _failed = false;
      _progress = null;
      _message = S.t('正在验证 AniList 账号…');
    });
    try {
      await _service.saveToken(_tokenController.text);
      _message = S.f('已连接 AniList：{}', [_service.username]);
    } catch (e) {
      _failed = true;
      _message = AnilistSyncService.describeError(e);
    } finally {
      if (mounted) setState(() => _action = null);
    }
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    await _service.disconnect();
    _tokenController.clear();
    if (mounted) {
      setState(() {
        _failed = false;
        _message = S.t('已断开 AniList 连接');
      });
    }
  }

  Future<void> _runTransfer({required bool importing}) async {
    if (_busy) return;
    if (_tokenController.text.trim() !=
        GStorage.getSetting(SettingsKeys.anilistAccessToken).trim()) {
      setState(() {
        _failed = true;
        _message = S.t('账号信息已修改，请先验证并保存。');
      });
      return;
    }
    setState(() {
      _action = importing ? _AnilistAction.import : _AnilistAction.export;
      _failed = false;
      _progress = null;
      _message = importing ? S.t('正在从 AniList 导入…') : S.t('正在导出到 AniList…');
    });
    void progress(String message, int current, int total) {
      if (!mounted) return;
      setState(() {
        _message = total > 0
            ? S.f('{} · {} / {}', [message, current, total])
            : message;
        _progress = total > 0
            ? (current / total).clamp(0.0, 1.0).toDouble()
            : null;
      });
    }

    try {
      final summary = importing
          ? await _service.importList(onProgress: progress)
          : await _service.exportList(onProgress: progress);
      _message = summary;
    } catch (e) {
      _failed = true;
      _message = AnilistSyncService.describeError(e);
    } finally {
      if (mounted) setState(() => _action = null);
    }
  }

  Future<void> _openDeveloperSettings() async {
    await launchUrl(
      Uri.parse('https://anilist.co/settings/developer'),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_service, TokenExpiry.revision]),
    builder: (context, _) {
      final configured = GStorage.getSetting(
        SettingsKeys.anilistAccessToken,
      ).trim().isNotEmpty;
      final message = _message ?? _service.lastError;
      return PopScope(
        canPop: !_busy,
        child: SettingsDetailScaffold(
          title: Text(S.t('清单同步')),
          // B379 （高3): app-bar / shell back stays while a
          // sync runs (PopScope alone was bypassed by
          // the declarative outlet pop). Marker only.
          actions: [
            BackInterceptor(
              active: _busy,
              onIntercept: () => ScaffoldMessenger.of(context)
                  .showSnackBar(
                    SnackBar(content: Text(S.t('正在同步…'))),
                  ),
            ),
          ],
          body: SyncPageBody(
            maxWidth: 720,
            children: [
              if (TokenExpiry.isExpired('AniList'))
                SyncFeedback(message: S.t('令牌已过期，请重新连接'), error: true),
              SyncPageIntro(
                icon: AnikumoIcons.bookmarks_rounded,
                title: 'AniList',
                description: S.t('把 AniList 的动漫清单导入本地收藏，也可把状态变化导回 AniList。'),
              ),
              TonalCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: Text(
                        S.t('账号'),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(
                        _service.connected
                            ? S.f('已连接：{}', [_service.username])
                            : S.t(
                                'AniList 不提供可随应用分发的公共客户端，请在 AniList 开发者设置里创建你自己的客户端、完成授权后把 Access Token 粘贴到这里。',
                              ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                      child: TextField(
                        controller: _tokenController,
                        obscureText: !_showToken,
                        enabled: !_busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: 'Access Token',
                          border: const OutlineInputBorder(),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: S.t('粘贴'),
                                onPressed: _busy
                                    ? null
                                    : () async {
                                        final data = await Clipboard.getData(
                                          Clipboard.kTextPlain,
                                        );
                                        final text = data?.text?.trim();
                                        if (text != null && text.isNotEmpty) {
                                          _tokenController.text = text;
                                        }
                                      },
                                icon: const Icon(
                                  AnikumoIcons.content_paste_rounded,
                                ),
                              ),
                              IconButton(
                                tooltip: _showToken ? S.t('隐藏') : S.t('显示'),
                                onPressed: () =>
                                    setState(() => _showToken = !_showToken),
                                icon: Icon(
                                  _showToken
                                      ? AnikumoIcons.visibility_off_rounded
                                      : AnikumoIcons.visibility_rounded,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton.icon(
                            onPressed: _busy ? null : _openDeveloperSettings,
                            icon: const Icon(AnikumoIcons.open_in_new_rounded),
                            label: Text(S.t('打开 AniList 开发者设置')),
                          ),
                          if (configured)
                            TextButton(
                              onPressed: _busy ? null : _disconnect,
                              child: Text(S.t('断开连接')),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              StateActionButton(
                onPressed: _busy ? null : _saveToken,
                text: _action == _AnilistAction.save
                    ? S.t('正在验证…')
                    : S.t('验证并保存'),
                icon: AnikumoIcons.key_rounded,
              ),
              StateActionButton(
                onPressed: configured && !_busy
                    ? () => _runTransfer(importing: true)
                    : null,
                text: _action == _AnilistAction.import
                    ? S.t('正在导入…')
                    : S.t('从 AniList 导入清单'),
                icon: AnikumoIcons.sync_rounded,
              ),
              StateActionButton(
                onPressed: configured && !_busy
                    ? () => _runTransfer(importing: false)
                    : null,
                text: _action == _AnilistAction.export
                    ? S.t('正在导出…')
                    : S.t('导出状态到 AniList'),
                icon: AnikumoIcons.sync_rounded,
              ),
              if (message != null)
                SyncFeedback(
                  message: message,
                  error: _failed || _service.lastError != null,
                  busy: _busy,
                  progress: _progress,
                ),
              TonalCard(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    S.t('导入按标题匹配本地条目，匹配不上的不会导入；导出只同步导入过的条目在本机的状态变化。'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
