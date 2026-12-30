import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/appbar/sys_app_bar.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/local_media/nas_credential_vault.dart';
import 'package:anikumo/services/local_media/nas_video_library.dart';
import 'package:anikumo/services/local_media/nas_video_playback.dart';
import 'package:anikumo/services/local_media/nas_video_relay.dart';
import 'package:anikumo/utils/format.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

String _message(NasFailure failure) => switch (failure) {
  NasFailure.auth => S.t('WebDAV 鉴权失败，请检查账号、密码和权限'),
  NasFailure.notFound => S.t('WebDAV 路径不存在'),
  NasFailure.unreachable => S.t('无法连接 WebDAV，请检查地址和网络'),
  NasFailure.invalidResponse => S.t('服务器未返回有效的 WebDAV 响应'),
  NasFailure.credentials => S.t('无法访问系统凭据库，请检查是否可用或已解锁'),
  NasFailure.storage => S.t('无法保存媒体库设置'),
};

class NasVideoPage extends StatefulWidget {
  const NasVideoPage({super.key, this.store});
  final NasVideoServerStore? store;

  @override
  State<NasVideoPage> createState() => _NasVideoPageState();
}

class _NasVideoPageState extends State<NasVideoPage> {
  late final _store =
      widget.store ?? NasVideoServerStore(const SystemNasCredentialVault());
  bool _busy = false;

  Future<void> _edit([NasVideoServer? server]) async {
    setState(() => _busy = true);
    try {
      NasCredentials? credentials;
      if (server != null && server.hasCredentials) {
        // Allow re-entry if the OS lost the credential (device restore).
        try {
          credentials = await _store.credentialsFor(server);
        } on NasException {
          /* Re-enter credentials. */
        }
      }
      if (!mounted) return;
      final result = await showDialog<_ServerDraft>(
        context: context,
        // B378: dialog from the State context — immersive.
        builder: (dialogContext) => Theme(
          data: immersiveHomeTheme(Theme.of(dialogContext)),
          child: _ServerDialog(server, credentials),
        ),
      );
      if (result == null) return;
      await _store.save(
        previous: server,
        name: result.name,
        root: result.root,
        credentials: result.credentials,
      );
    } on NasException catch (e) {
      if (mounted) AnikumoDialog.showToast(message: _message(e.failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(NasVideoServer server) async {
    setState(() => _busy = true);
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => Theme(
          data: immersiveHomeTheme(Theme.of(context)),
          child: AlertDialog(
            title: Text(S.f('删除服务器「{}」？', [server.name])),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(S.t('取消')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(S.t('删除')),
              ),
            ],
          ),
        ),
      );
      if (accepted == true) await _store.remove(server.id);
    } on NasException catch (e) {
      if (mounted) AnikumoDialog.showToast(message: _message(e.failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final servers = _store.load();
    // B378: pushed full-screen — immersive shell (B377).
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(S.t('局域网媒体库')),
          backgroundColor: ImmersivePalette.background,
          actions: [
            IconButton(
              onPressed: _busy ? null : _edit,
              tooltip: S.t('添加 WebDAV 服务器'),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        body: SafeArea(
          child: servers.isEmpty
              ? Center(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _edit,
                    icon: const Icon(Icons.add),
                    label: Text(S.t('添加 WebDAV 服务器')),
                  ),
                )
              : ListView.builder(
                  itemCount: servers.length,
                  itemBuilder: (context, index) {
                    final server = servers[index];
                    return ListTile(
                      leading: const Icon(Icons.storage),
                      title: Text(server.name),
                      subtitle: Text(server.root.toString()),
                      onTap: _busy
                          ? null
                          : () => context.pushNamed(
                              '/local-video/nas/browse',
                              arguments: (server, _store),
                            ),
                      trailing: PopupMenuButton<bool>(
                        enabled: !_busy,
                        onSelected: (edit) =>
                            edit ? _edit(server) : _remove(server),
                        itemBuilder: (_) => [
                          PopupMenuItem(value: true, child: Text(S.t('编辑'))),
                          PopupMenuItem(value: false, child: Text(S.t('删除'))),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

typedef _ServerDraft = ({String name, Uri root, NasCredentials credentials});

class _ServerDialog extends StatefulWidget {
  const _ServerDialog(this.server, this.credentials);
  final NasVideoServer? server;
  final NasCredentials? credentials;

  @override
  State<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends State<_ServerDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.server?.name);
  late final _root = TextEditingController(
    text: widget.server?.root.toString(),
  );
  late final _user = TextEditingController(text: widget.credentials?.username);
  late final _password = TextEditingController(
    text: widget.credentials?.password,
  );

  @override
  void dispose() {
    for (final field in [_name, _root, _user, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.server == null ? S.t('添加 WebDAV 服务器') : S.t('编辑 WebDAV 服务器'),
    ),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: S.t('媒体服务器名称')),
            ),
            TextFormField(
              controller: _root,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: S.t('服务器地址'),
                hintText: 'https://nas.example/webdav/',
              ),
              validator: (value) => parseNasAddress(value ?? '') == null
                  ? S.t('请输入不含凭据、查询参数或片段的 HTTP(S) 地址')
                  : null,
            ),
            TextFormField(
              controller: _user,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: S.t('用户名')),
              validator: (value) =>
                  value?.contains(':') == true ? S.t('WebDAV 用户名不能包含冒号') : null,
            ),
            TextFormField(
              controller: _password,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(labelText: S.t('密码')),
            ),
            const SizedBox(height: 10),
            Text(S.t('建议使用 HTTPS；HTTP 不会加密账号和密码')),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(S.t('取消')),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final root = parseNasAddress(_root.text)!;
          Navigator.pop(context, (
            name: _name.text.trim().isEmpty ? root.host : _name.text.trim(),
            root: root,
            credentials: NasCredentials(_user.text.trim(), _password.text),
          ));
        },
        child: Text(S.t('保存')),
      ),
    ],
  );
}

class NasVideoBrowsePage extends StatefulWidget {
  const NasVideoBrowsePage({
    super.key,
    required this.server,
    required this.store,
  });
  final NasVideoServer server;
  final NasVideoServerStore store;

  @override
  State<NasVideoBrowsePage> createState() => _NasVideoBrowsePageState();
}

class _NasVideoBrowsePageState extends State<NasVideoBrowsePage> {
  late Uri _directory = widget.server.lastDirectory ?? widget.server.root;
  NasWebDavClient? _client;
  NasCredentials? _credentials;
  List<NasVideoEntry> _entries = const [];
  NasFailure? _failure;
  bool _loading = true;
  bool _openingPlayer = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open(_directory));
  }

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  Future<void> _open(Uri directory) async {
    setState(() {
      _directory = directory;
      _loading = true;
      _entries = const [];
      _failure = null;
    });
    try {
      final credentials =
          _credentials ?? await widget.store.credentialsFor(widget.server);
      if (!mounted) return;
      _credentials = credentials;
      final client = _client ??= NasWebDavClient(
        widget.server.root,
        credentials,
      );
      final entries = await client.list(directory);
      if (!mounted) return;
      setState(
        () => _entries = entries
            .where((e) => e.isDirectory || e.isVideo)
            .toList(),
      );
      try {
        await widget.store.rememberDirectory(widget.server, directory);
      } on NasException catch (e) {
        if (mounted) AnikumoDialog.showToast(message: _message(e.failure));
      }
    } on NasException catch (e) {
      if (mounted) setState(() => _failure = e.failure);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _play(NasVideoEntry entry) async {
    if (_openingPlayer || _credentials == null) return;
    final videos = _entries.where((e) => e.isVideo).toList();
    final index = videos.indexOf(entry);
    if (index < 0) return;
    setState(() => _openingPlayer = true);
    NasVideoRelay? relay;
    NasFailure? lastFailure;
    var handedOff = false;
    try {
      final activeRelay = relay = await NasVideoRelay.start(
        widget.server,
        _credentials!,
        videos,
        onFailure: (failure) {
          if (failure == lastFailure) return;
          lastFailure = failure;
          AnikumoDialog.showToast(message: _message(failure));
        },
      );
      if (!mounted) return;
      final future = context.pushNamed(
        '/video/',
        arguments: buildNasVideoArgs(
          server: widget.server,
          videos: videos,
          startIndex: index,
          streamUrl: activeRelay.urlFor,
          close: activeRelay.close,
        ),
      );
      handedOff = true;
      await future;
    } catch (_) {
      if (mounted) AnikumoDialog.showToast(message: S.t('无法播放 NAS 视频'));
    } finally {
      if (!handedOff) await relay?.close();
      if (mounted) setState(() => _openingPlayer = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _loading || _openingPlayer;
    final atRoot = _directory == widget.server.root;
    final rootParts = widget.server.root.pathSegments
        .where((s) => s.isNotEmpty)
        .length;
    final path = _directory.pathSegments
        .where((s) => s.isNotEmpty)
        .skip(rootParts)
        .join('/');
    // B378: browse page pushed from the server list —
    // same immersive shell.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: SysAppBar(
          title: Text(widget.server.name),
          backgroundColor: ImmersivePalette.background,
          actions: [
            if (!atRoot)
              IconButton(
                onPressed: busy ? null : () => _open(widget.server.root),
                tooltip: S.t('返回媒体库根目录'),
                icon: const Icon(Icons.home_outlined),
              ),
            IconButton(
              onPressed: busy ? null : () => _open(_directory),
              tooltip: S.t('刷新'),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: Text('/$path'),
                trailing: !atRoot
                    ? IconButton(
                        onPressed: busy
                            ? null
                            : () => _open(_directory.resolve('../')),
                        icon: const Icon(Icons.arrow_upward),
                        tooltip: S.t('返回媒体库上一级'),
                      )
                    : null,
              ),
              if (busy) const LinearProgressIndicator(),
              Expanded(
                child: _failure != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _message(_failure!),
                                textAlign: TextAlign.center,
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => _open(_directory),
                                child: Text(S.t('重试')),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _entries.isEmpty && !_loading
                    ? Center(child: Text(S.t('此目录没有子文件夹或可播放的视频')))
                    : ListView.builder(
                        itemCount: _entries.length,
                        itemBuilder: (context, index) {
                          final entry = _entries[index];
                          return ListTile(
                            enabled: !busy,
                            leading: Icon(
                              entry.isDirectory
                                  ? Icons.folder
                                  : Icons.play_circle_outline,
                            ),
                            title: Text(entry.name),
                            subtitle: entry.isVideo && entry.size > 0
                                ? Text(formatBytes(entry.size))
                                : null,
                            onTap: busy
                                ? null
                                : () => entry.isDirectory
                                      ? _open(entry.uri)
                                      : _play(entry),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
