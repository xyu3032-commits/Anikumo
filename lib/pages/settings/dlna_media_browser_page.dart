import 'dart:async';
import 'dart:io';

import 'package:dlna_dart/dlna.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/settings/back_interceptor.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/pages/settings/dlna_media_player_page.dart';
import 'package:anikumo/services/dlna/dlna_media_client.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/file_system.dart';
import 'package:anikumo/utils/format.dart';

/// B366 (#71): browse LAN DLNA media servers, play/download items.
class DlnaMediaBrowserPage extends StatefulWidget {
  const DlnaMediaBrowserPage({super.key});

  @override
  State<DlnaMediaBrowserPage> createState() => _DlnaMediaBrowserPageState();
}

class _DlnaMediaBrowserPageState extends State<DlnaMediaBrowserPage> {
  final DLNAManager _searcher = DLNAManager();
  StreamSubscription<Map<String, DLNADevice>>? _subscription;
  List<DLNADevice> _servers = const [];
  bool _searching = true;
  bool _searchFailed = false;

  DLNADevice? _server;
  DlnaMediaClient? _client;

  /// Folder stack: (objectId, title), root first.
  final List<(String, String)> _stack = [];
  List<DlnaMediaEntry> _entries = const [];
  bool _browsing = false;
  String _browseError = '';
  final Set<String> _downloading = {};

  @override
  void initState() { super.initState(); _startSearch(); }

  @override
  void dispose() {
    _subscription?.cancel();
    _searcher.stop();
    super.dispose();
  }

  Future<void> _startSearch() async {
    setState(() { _searching = true; _searchFailed = false; });
    try {
      final dlna = await _searcher.start();
      await _subscription?.cancel();
      _subscription = dlna.devices.stream.listen((deviceList) {
        if (!mounted) return;
        setState(() {
          _servers = [
            for (final device in deviceList.values)
              if (hasContentDirectory(
                device.info.serviceList.map((s) => (s as Map)['serviceId']),
              ))
                device,
          ];
        });
      });
      Timer(const Duration(seconds: 6), () {
        if (mounted) setState(() => _searching = false);
      });
    } catch (_) {
      if (mounted) {
        setState(() { _searching = false; _searchFailed = true; });
      }
    }
  }

  Future<void> _openServer(DLNADevice server) async {
    final String controlUrl;
    try {
      controlUrl = server.controlURL('ContentDirectory');
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('该设备没有可浏览的媒体目录'));
      return;
    }
    setState(() {
      _server = server;
      _client = DlnaMediaClient(controlUrl);
      _stack
        ..clear()
        ..add(('0', server.info.friendlyName));
    });
    await _browse('0');
  }

  Future<void> _browse(String objectId) async {
    final client = _client;
    if (client == null) return;
    setState(() { _browsing = true; _browseError = ''; });
    try {
      final entries = await client.browse(objectId);
      if (!mounted) return;
      setState(() { _entries = entries; _browsing = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _browsing = false;
        _browseError = S.t('读取目录失败，服务器可能已离线');
      });
    }
  }

  Future<void> _download(DlnaMediaEntry entry) async {
    if (_downloading.contains(entry.id)) return;
    setState(() => _downloading.add(entry.id));
    try {
      final dir = await getDefaultDownloadDirectory();
      final name = dlnaDownloadFileName(entry.title, entry.url);
      final file = File(p.join(dir, 'dlna', name));
      final bytes = await DlnaMediaClient.download(entry.url, file);
      AnikumoDialog.showToast(
        message: S.f('已下载 {}（{}）', [entry.title, formatBytes(bytes)]),
      );
    } catch (_) {
      AnikumoDialog.showToast(message: S.t('下载失败，服务器可能已离线'));
    } finally {
      if (mounted) setState(() => _downloading.remove(entry.id));
    }
  }

  void _back() {
    if (_stack.length > 1) {
      setState(() => _stack.removeLast());
      _browse(_stack.last.$1);
    } else {
      setState(() {
        _server = null;
        _client = null;
        _stack.clear();
        _entries = const [];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inServer = _server != null;
    return PopScope(
      canPop: !inServer,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inServer) _back();
      },
      child: SettingsDetailScaffold(
        title: Text(
          inServer ? _stack.last.$2 : S.t('局域网媒体服务器'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        // B379 （高3): shell back goes up one DLNA
        // directory first instead of leaving the page.
        actions: [
          BackInterceptor(active: inServer, onIntercept: _back),
        ],
        body: inServer ? _entriesView(context) : _serversView(context),
      ),
    );
  }

  Widget _serversView(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(
            S.t('浏览同一局域网内 DLNA 媒体服务器的文件，可直接播放或下载到本机。'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ),
        if (_servers.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (_searching) ...[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Text(S.t('正在搜索媒体服务器…')),
                    ] else
                      Text(
                        _searchFailed ? S.t('搜索失败') : S.t('没有找到媒体服务器'),
                        style: theme.textTheme.bodyLarge,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  S.t('请确认：服务器已开机并开启 DLNA 媒体共享、与手机连同一 Wi-Fi、路由器未开启 AP 隔离'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
                if (!_searching) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: _startSearch,
                    child: Text(S.t('重新搜索')),
                  ),
                ],
              ],
            ),
          )
        else
          for (final server in _servers)
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: Text(
                server.info.friendlyName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(S.t('DLNA 媒体服务器')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openServer(server),
            ),
      ],
    );
  }

  Widget _entriesView(BuildContext context) {
    final theme = Theme.of(context);
    if (_browsing) return const Center(child: CircularProgressIndicator());
    if (_browseError.isNotEmpty) return Center(child: Text(_browseError));
    if (_entries.isEmpty) return Center(child: Text(S.t('这个目录是空的')));
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _entries.length,
      itemBuilder: (context, index) {
        final entry = _entries[index];
        final subtitle = entry.isContainer
            ? (entry.childCount > 0
                  ? S.f('{} 项', [entry.childCount])
                  : S.t('文件夹'))
            : [
                if (entry.duration.isNotEmpty) entry.duration,
                if (entry.sizeBytes > 0) formatBytes(entry.sizeBytes),
                if (entry.url.isEmpty) S.t('无可播放地址'),
              ].join(' · ');
        return ListTile(
          leading: Icon(
            entry.isContainer ? Icons.folder_outlined : Icons.movie_outlined,
          ),
          title: Text(
            entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, style: theme.textTheme.bodySmall),
          trailing: entry.isContainer
              ? const Icon(Icons.chevron_right)
              : _downloading.contains(entry.id)
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : IconButton(
                  tooltip: S.t('下载到本机'),
                  icon: const Icon(Icons.download_outlined),
                  onPressed: entry.url.isEmpty ? null : () => _download(entry),
                ),
          onTap: entry.isContainer
              ? () {
                  setState(() => _stack.add((entry.id, entry.title)));
                  _browse(entry.id);
                }
              : entry.isPlayable
              ? () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        DlnaMediaPlayerPage(url: entry.url, title: entry.title),
                  ),
                )
              : null,
        );
      },
    );
  }
}
