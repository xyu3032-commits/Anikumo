import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/social/watch_room.dart';
import 'package:anikumo/services/social/watch_room_voice.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 335 (#34): in-room view for 双人同看 — sync
/// command chips, episode picker, chat log and input.
/// State and transport live in watch_room_page.dart.

InputDecoration watchRoomField(String label) => InputDecoration(
  labelText: label,
  labelStyle: const TextStyle(color: ImmersivePalette.muted),
  filled: true,
  fillColor: ImmersivePalette.soft,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
  ),
);

String watchRoomEventLabel(WatchRoomEvent event) => switch (event.kind) {
  WatchRoomEventKind.chat => event.text,
  // B366 (#69): voice = on-device transcript + length.
  WatchRoomEventKind.voice => S.f('🎙 {}″ {}', [
    event.voiceSeconds ?? 0,
    event.text,
  ]),
  WatchRoomEventKind.emoji => event.text,
  WatchRoomEventKind.play => S.t('▶ 播放'),
  WatchRoomEventKind.pause => S.t('⏸ 暂停'),
  WatchRoomEventKind.seek =>
    event.positionSeconds != null
        ? S.f('⏩ 跳到 {} 秒', [event.positionSeconds])
        : S.f('⏩ 快进/退 {} 秒', [event.deltaSeconds ?? 0]),
  WatchRoomEventKind.episode => S.f('选集：第 {} 集', [event.episode ?? 0]),
  WatchRoomEventKind.join => S.t('加入了房间'),
  WatchRoomEventKind.leave => S.t('离开了房间'),
};

class WatchRoomBody extends StatelessWidget {
  const WatchRoomBody({
    super.key,
    required this.events,
    required this.nickname,
    required this.hostBanner,
    required this.chatController,
    required this.episodeController,
    required this.onSend,
    required this.onSyncProgress,
    required this.onSendChat,
    required this.onSendEmoji,
    required this.onVoiceTap,
    required this.voiceListening,
  });

  final List<WatchRoomEvent> events;
  final String nickname;

  /// Host address/code tile, null for guests.
  final Widget? hostBanner;
  final TextEditingController chatController;
  final TextEditingController episodeController;
  final void Function(WatchRoomEventKind kind, {int? delta, int? episode})
  onSend;
  final VoidCallback onSyncProgress;
  final VoidCallback onSendChat;

  /// B366 (#69): one-tap emoji + voice dictation.
  final void Function(String emoji) onSendEmoji;
  final VoidCallback onVoiceTap;
  final bool voiceListening;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ?hostBanner,
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              label: Text(S.t('播放')),
              onPressed: () => onSend(WatchRoomEventKind.play),
            ),
            ActionChip(
              label: Text(S.t('暂停')),
              onPressed: () => onSend(WatchRoomEventKind.pause),
            ),
            ActionChip(
              label: Text(S.t('快退 10 秒')),
              onPressed: () => onSend(WatchRoomEventKind.seek, delta: -10),
            ),
            ActionChip(
              label: Text(S.t('快进 10 秒')),
              onPressed: () => onSend(WatchRoomEventKind.seek, delta: 10),
            ),
            ActionChip(label: Text(S.t('同步我的进度')), onPressed: onSyncProgress),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: episodeController,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: ImmersivePalette.ink),
                  decoration: watchRoomField(S.t('选集（集数）')),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () {
                  final episode = int.tryParse(episodeController.text);
                  if (episode != null && episode > 0) {
                    onSend(WatchRoomEventKind.episode, episode: episode);
                  }
                },
                child: Text(S.t('发送选集')),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: events.length,
            itemBuilder: (context, index) {
              final event = events[index];
              final mine = event.sender == nickname;
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: mine
                        ? ImmersivePalette.accent
                        : ImmersivePalette.soft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${event.sender}：${watchRoomEventLabel(event)}',
                    style: TextStyle(
                      color: mine
                          ? ImmersivePalette.onAccent
                          : ImmersivePalette.ink,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            S.t('没有实时语音通道：语音消息在本机转成文字发送；无识别器时用文字与表情。'),
            style: const TextStyle(color: ImmersivePalette.muted, fontSize: 11),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final emoji in kWatchRoomEmojis)
                IconButton(
                  tooltip: S.f('发送表情 {}', [emoji]),
                  onPressed: () => onSendEmoji(emoji),
                  icon: Text(emoji, style: const TextStyle(fontSize: 20)),
                ),
            ],
          ),
        ),
        // B347: SafeArea — the fixed 16px bottom padding
        // left the chat row under the gesture bar.
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: chatController,
                    style: const TextStyle(color: ImmersivePalette.ink),
                    decoration: watchRoomField(S.t('发条消息')),
                    onSubmitted: (_) => onSendChat(),
                  ),
                ),
                IconButton(
                  tooltip: voiceListening ? S.t('停止并发送语音') : S.t('语音消息'),
                  onPressed: onVoiceTap,
                  icon: Icon(
                    voiceListening ? Icons.stop_circle : Icons.mic,
                    color: voiceListening
                        ? ImmersivePalette.accent
                        : ImmersivePalette.muted,
                  ),
                ),
                FilledButton(
                  onPressed: onSendChat,
                  style: FilledButton.styleFrom(
                    backgroundColor: ImmersivePalette.accent,
                    foregroundColor: ImmersivePalette.onAccent,
                  ),
                  child: Text(S.t('发送')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Lobby: nickname, create a room, or join with the
/// host's LAN address + room code.
class WatchRoomLobby extends StatelessWidget {
  const WatchRoomLobby({
    super.key,
    required this.nicknameController,
    required this.addressController,
    required this.codeController,
    required this.busy,
    required this.onCreate,
    required this.onJoin,
    required this.relayController,
    required this.onCreateRelay,
    required this.onJoinRelay,
  });

  final TextEditingController nicknameController;
  final TextEditingController addressController;
  final TextEditingController codeController;
  final bool busy;
  final VoidCallback onCreate;
  final VoidCallback onJoin;
  final TextEditingController relayController;
  final VoidCallback onCreateRelay;
  final VoidCallback onJoinRelay;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Text(
          S.t('房间开在创建者的设备上，双方需在同一局域网；同步靠约 2 秒轮询，会有几秒延迟。没有账号，房间码就是凭证，不要发给无关的人。'),
          style: const TextStyle(color: ImmersivePalette.muted, fontSize: 12),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: nicknameController,
          style: const TextStyle(color: ImmersivePalette.ink),
          decoration: watchRoomField(S.t('昵称')),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: busy ? null : onCreate,
          style: FilledButton.styleFrom(
            backgroundColor: ImmersivePalette.accent,
            foregroundColor: ImmersivePalette.onAccent,
          ),
          child: Text(S.t('创建房间')),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: addressController,
          style: const TextStyle(color: ImmersivePalette.ink),
          decoration: watchRoomField(S.t('房间地址（如 192.168.1.5:8099）')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: codeController,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(color: ImmersivePalette.ink),
          decoration: watchRoomField(S.t('房间码')),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: busy ? null : onJoin,
          child: Text(S.t('加入房间')),
        ),
        const SizedBox(height: 32),
        Text(
          S.t('互联网中转（可选）：填你自己部署的中转地址后可异地同看；应用不内置中转服务器，中转只存房间状态，房间码仍是唯一凭证。'),
          style: const TextStyle(color: ImmersivePalette.muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: relayController,
          keyboardType: TextInputType.url,
          style: const TextStyle(color: ImmersivePalette.ink),
          decoration: watchRoomField(S.t('中转地址（如 https://relay.example.com）')),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: busy ? null : onCreateRelay,
                style: FilledButton.styleFrom(
                  backgroundColor: ImmersivePalette.accent,
                  foregroundColor: ImmersivePalette.onAccent,
                ),
                child: Text(S.t('经中转创建')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: busy ? null : onJoinRelay,
                child: Text(S.t('经中转加入（用上方房间码）')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
