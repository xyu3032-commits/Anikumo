import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/pages/social/watch_room_body.dart';
import 'package:anikumo/services/social/watch_room.dart';
import 'package:anikumo/services/social/watch_room_relay.dart';
import 'package:anikumo/services/search/voice_search.dart';
import 'package:anikumo/services/social/watch_room_transport.dart';
import 'package:anikumo/services/social/watch_room_voice.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 335 (#34): 双人同看聊天 — LAN-hosted room,
/// guests poll, no account; the room code is the
/// credential. Disclosed plainly on the page.
class WatchRoomPage extends StatefulWidget {
  const WatchRoomPage({super.key});

  @override
  State<WatchRoomPage> createState() => _WatchRoomPageState();
}

class _WatchRoomPageState extends State<WatchRoomPage> {
  final _nicknameController = TextEditingController();
  final _addressController = TextEditingController();
  final _codeController = TextEditingController();
  final _chatController = TextEditingController();
  final _episodeController = TextEditingController();
  final _relayController = TextEditingController();
  WatchRoomHost? _host;
  WatchRoomClient? _client;
  WatchRoomRelayClient? _relay;
  String _relayCode = '';
  String _hostAddress = '';
  bool _busy = false;
  Timer? _poller;

  // B366 (#69): voice dictation state.
  bool _voiceListening = false;
  String _voiceTranscript = '';
  DateTime? _voiceStartedAt;
  bool get _inRoom => _host != null || _client != null || _relay != null;
  WatchRoomLog? get _log => _host?.log ?? _client?.log ?? _relay?.log;
  String get _nickname {
    final name = _nicknameController.text.trim();
    return name.isEmpty ? S.t('我') : name;
  }

  @override
  void initState() {
    super.initState();
    try {
      _nicknameController.text = GStorage.getSetting(
        SettingsKeys.watchRoomNickname,
      );
      _relayController.text = GStorage.getSetting(
        SettingsKeys.watchRoomRelayUrl,
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    VoiceSearchService.instance.cancelListening();
    _poller?.cancel();
    _host?.stop();
    for (final c in [
      _nicknameController,
      _addressController,
      _codeController,
      _chatController,
      _episodeController,
      _relayController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _saveNickname() async {
    try {
      await GStorage.putSetting(
        SettingsKeys.watchRoomNickname,
        _nicknameController.text.trim(),
      );
    } catch (_) {}
  }

  WatchRoomEvent _event(
    WatchRoomEventKind kind, {
    String text = '',
    int? positionSeconds,
    int? deltaSeconds,
    int? episode,
  }) => WatchRoomEvent(
    seq: 0,
    kind: kind,
    sender: _nickname,
    text: text,
    positionSeconds: positionSeconds,
    deltaSeconds: deltaSeconds,
    episode: episode,
    atMs: DateTime.now().millisecondsSinceEpoch,
  );
  Future<void> _createRoom() async {
    setState(() => _busy = true);
    await _saveNickname();
    final host = WatchRoomHost();
    host.onEvent = _onHostEvent;
    final started = await host.start();
    final address = started ? await WatchRoomHost.lanAddress() : null;
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (started) {
        _host = host;
        _hostAddress = '${address ?? '127.0.0.1'}:${host.port}';
      }
    });
    if (!started) {
      AnikumoDialog.showToast(message: S.t('创建房间失败'), context: context);
      return;
    }
    host.publish(_event(WatchRoomEventKind.join));
  }

  void _onHostEvent(WatchRoomEvent event) {
    if (event.sender != _nickname && event.isControl) {
      WatchRoomPlayer.applyRemote(event);
    }
    if (mounted) setState(() {});
  }

  Future<void> _joinRoom() async {
    final parsed = parseRoomAddress(_addressController.text);
    final code = normalizeRoomCode(_codeController.text);
    if (parsed == null || !isValidRoomCode(code)) {
      AnikumoDialog.showToast(message: S.t('地址或房间码不正确'), context: context);
      return;
    }
    setState(() => _busy = true);
    await _saveNickname();
    final client = WatchRoomClient(
      host: parsed.host,
      port: parsed.port,
      code: code,
    );
    try {
      await client.send(_event(WatchRoomEventKind.join));
      final fresh = await client.poll();
      _applyRemote(fresh);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _client = client;
      });
      _poller = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      AnikumoDialog.showToast(
        message: S.t('加入失败：检查地址、房间码与同一局域网'),
        context: context,
      );
    }
  }

  Future<void> _enterRelay({required bool create}) async {
    final base = parseRelayBase(_relayController.text);
    final code = create
        ? mintRoomCode()
        : normalizeRoomCode(_codeController.text);
    if (base == null || !isValidRoomCode(code)) {
      AnikumoDialog.showToast(message: S.t('中转地址或房间码不正确'), context: context);
      return;
    }
    setState(() => _busy = true);
    await _saveNickname();
    try {
      await GStorage.putSetting(
        SettingsKeys.watchRoomRelayUrl,
        _relayController.text.trim(),
      );
    } catch (_) {}
    final relay = WatchRoomRelayClient(base: base, code: code);
    try {
      await relay.send(_event(WatchRoomEventKind.join));
      _applyRemote(await relay.poll());
      if (!mounted) return;
      setState(() {
        _busy = false;
        _relay = relay;
        _relayCode = code;
      });
      _poller = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      AnikumoDialog.showToast(
        message: S.t('连接中转失败：检查地址与中转服务'),
        context: context,
      );
    }
  }

  void _applyRemote(List<WatchRoomEvent> fresh) {
    for (final event in fresh) {
      if (event.sender != _nickname && event.isControl) {
        WatchRoomPlayer.applyRemote(event);
      }
    }
  }

  bool _polling = false;

  Future<void> _poll() async {
    final client = _client;
    final relay = _relay;
    // B348: 2 s timer + a slow host stacked overlapping
    // polls (each re-ingesting the same events).
    if ((client == null && relay == null) || _polling) return;
    _polling = true;
    try {
      final fresh = client != null ? await client.poll() : await relay!.poll();
      if (fresh.isNotEmpty) {
        _applyRemote(fresh);
        if (mounted) setState(() {});
      }
    } catch (_) {
      // Transient LAN hiccup; next poll retries. A dead
      // host surfaces when the user tries to send.
    } finally {
      _polling = false;
    }
  }

  Future<void> _send(WatchRoomEvent event) async {
    final host = _host;
    if (host != null) {
      host.publish(event);
      return;
    }
    final client = _client;
    final relay = _relay;
    if (client == null && relay == null) return;
    try {
      if (client != null) {
        await client.send(event);
      } else {
        await relay!.send(event);
      }
      await _poll();
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('发送失败，房间可能已关闭'), context: context);
      }
    }
  }

  Future<void> _leave() async {
    _poller?.cancel();
    _poller = null;
    if (_client != null) {
      try {
        await _client!.send(_event(WatchRoomEventKind.leave));
      } catch (_) {}
    }
    if (_relay != null) {
      try {
        await _relay!.send(_event(WatchRoomEventKind.leave));
      } catch (_) {}
    }
    await _host?.stop();
    if (mounted) {
      setState(() {
        _host = null;
        _client = null;
        _relay = null;
        _relayCode = '';
        _hostAddress = '';
      });
    }
  }

  void _syncMyProgress() {
    final status = WatchRoomPlayer.status;
    if (status == null) {
      AnikumoDialog.showToast(
        message: S.t('当前没有正在播放的视频，先打开播放页'),
        context: context,
      );
      return;
    }
    _send(
      _event(
        WatchRoomEventKind.seek,
        positionSeconds: status['position'] as int? ?? 0,
        episode: status['episode'] as int?,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: ImmersivePalette.ink,
          title: Text(S.t('双人同看')),
          actions: [
            if (_inRoom)
              TextButton(
                onPressed: _leave,
                child: Text(
                  S.t('离开房间'),
                  style: const TextStyle(color: ImmersivePalette.accent),
                ),
              ),
          ],
        ),
        body: _inRoom
            ? _roomBody()
            : WatchRoomLobby(
                nicknameController: _nicknameController,
                addressController: _addressController,
                codeController: _codeController,
                busy: _busy,
                onCreate: _createRoom,
                onJoin: _joinRoom,
                relayController: _relayController,
                onCreateRelay: () => _enterRelay(create: true),
                onJoinRelay: () => _enterRelay(create: false),
              ),
      ),
    );
  }

  Widget _roomBody() {
    return WatchRoomBody(
      events: _log?.events ?? const [],
      nickname: _nickname,
      chatController: _chatController,
      episodeController: _episodeController,
      onSend: (kind, {delta, episode}) =>
          _send(_event(kind, deltaSeconds: delta, episode: episode)),
      onSyncProgress: _syncMyProgress,
      onSendChat: _sendChat,
      onSendEmoji: _sendEmoji,
      onVoiceTap: _voiceTap,
      voiceListening: _voiceListening,
      hostBanner: _relay != null
          ? ListTile(
              title: Text(
                S.f('中转房间码 {}', [_relayCode]),
                style: const TextStyle(color: ImmersivePalette.ink),
              ),
              subtitle: Text(
                S.t('把中转地址和房间码发给同看的人'),
                style: const TextStyle(color: ImmersivePalette.muted),
              ),
            )
          : _host == null
          ? null
          : ListTile(
              title: Text(
                S.f('地址 {} · 房间码 {}', [_hostAddress, _host!.code]),
                style: const TextStyle(color: ImmersivePalette.ink),
              ),
              subtitle: Text(
                S.t('把地址和房间码发给同看的人；关闭此页房间即关闭'),
                style: const TextStyle(color: ImmersivePalette.muted),
              ),
              trailing: IconButton(
                tooltip: S.t('复制'),
                icon: const Icon(
                  Icons.copy_rounded,
                  color: ImmersivePalette.muted,
                ),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: '$_hostAddress ${_host!.code}'),
                  );
                  if (mounted) {
                    AnikumoDialog.showToast(
                      message: S.t('已复制地址与房间码'),
                      context: context,
                    );
                  }
                },
              ),
            ),
    );
  }

  void _sendEmoji(String emoji) {
    if (!isWatchRoomEmoji(emoji)) return;
    _send(_event(WatchRoomEventKind.emoji, text: emoji));
  }

  /// B366 (#69): tap to dictate, tap again to send. The
  /// transcript is produced on this device; no audio
  /// leaves it (see watch_room_voice.dart).
  Future<void> _voiceTap() async {
    final voice = VoiceSearchService.instance;
    if (_voiceListening) {
      await voice.stopListening();
      _finishVoice();
      return;
    }
    if (!await voice.isAvailable()) {
      if (mounted) {
        AnikumoDialog.showToast(
          message: S.t('此设备没有语音识别，已降级为文字与表情聊天'),
          context: context,
        );
      }
      return;
    }
    if (!await voice.hasPermission()) {
      if (mounted) {
        AnikumoDialog.showToast(
          message: S.t('没有麦克风权限，无法发送语音消息'),
          context: context,
        );
      }
      return;
    }
    _voiceTranscript = '';
    _voiceStartedAt = DateTime.now();
    if (mounted) setState(() => _voiceListening = true);
    voice.onListeningDone = () {
      if (_voiceListening) _finishVoice();
    };
    await voice.startListening(
      onResult: (words, isFinal) {
        _voiceTranscript = words;
        if (isFinal && _voiceListening) _finishVoice();
      },
    );
  }

  void _finishVoice() {
    if (!_voiceListening) return;
    final started = _voiceStartedAt;
    final seconds = started == null
        ? 1
        : DateTime.now().difference(started).inSeconds;
    final transcript = cleanVoiceTranscript(_voiceTranscript);
    if (mounted) setState(() => _voiceListening = false);
    _voiceTranscript = '';
    _voiceStartedAt = null;
    if (!canSendVoiceMessage(transcript, seconds)) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('没有听清，语音消息未发送'), context: context);
      }
      return;
    }
    _send(
      WatchRoomEvent(
        seq: 0,
        kind: WatchRoomEventKind.voice,
        sender: _nickname,
        text: transcript,
        voiceSeconds: clampVoiceSeconds(seconds),
        atMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _sendChat() {
    final text = _chatController.text.trim();
    if (text.isEmpty) return;
    _chatController.clear();
    _send(_event(WatchRoomEventKind.chat, text: text));
  }
}
