import 'dart:convert';
import 'dart:math';

/// Batch 335 (#34): 双人同看聊天 — a watch-together room
/// with chat and playback sync commands (play / pause /
/// seek / episode).
///
/// Transport honesty: the app has no realtime relay for
/// this (the AI relay is not a room service, WebDAV is a
/// personal sync account), so the room is hosted on the
/// creator's device over the LAN — same shape as the
/// batch-313 web remote — and guests poll every couple
/// of seconds. The page discloses the polling delay.
/// There is no account: the room code is the credential,
/// so it must not be shared beyond the guest.

enum WatchRoomEventKind {
  chat,
  play,
  pause,
  seek,
  episode,
  join,
  leave,

  /// B366 (#69): voice message transcribed on the sender's
  /// device (no realtime audio channel exists — see
  /// watch_room_voice.dart); text carries the transcript.
  voice,

  /// B366 (#69): one-tap emoji reaction; text is the emoji.
  emoji,
}

class WatchRoomEvent {
  const WatchRoomEvent({
    required this.seq,
    required this.kind,
    required this.sender,
    this.text = '',
    this.positionSeconds,
    this.deltaSeconds,
    this.episode,
    this.voiceSeconds,
    this.atMs = 0,
  });

  /// Host-assigned sequence; 0 before the host stamps it.
  final int seq;
  final WatchRoomEventKind kind;
  final String sender;
  final String text;

  /// Absolute seek target (seconds), when kind == seek.
  final int? positionSeconds;

  /// Relative seek offset (seconds), when kind == seek
  /// and no absolute target is known.
  final int? deltaSeconds;

  /// Target episode (1-based), when kind == episode.
  final int? episode;

  /// Spoken length for voice messages, when kind == voice.
  final int? voiceSeconds;
  final int atMs;

  bool get isControl =>
      kind == WatchRoomEventKind.play ||
      kind == WatchRoomEventKind.pause ||
      kind == WatchRoomEventKind.seek ||
      kind == WatchRoomEventKind.episode;

  WatchRoomEvent withSeq(int value) => WatchRoomEvent(
    seq: value,
    kind: kind,
    sender: sender,
    text: text,
    positionSeconds: positionSeconds,
    deltaSeconds: deltaSeconds,
    episode: episode,
    voiceSeconds: voiceSeconds,
    atMs: atMs,
  );

  Map<String, Object?> toJson() => {
    'seq': seq,
    'kind': kind.name,
    'sender': sender,
    'text': text,
    if (positionSeconds != null) 'position': positionSeconds,
    if (deltaSeconds != null) 'delta': deltaSeconds,
    if (episode != null) 'episode': episode,
    if (voiceSeconds != null) 'voiceSeconds': voiceSeconds,
    'at': atMs,
  };

  /// Tolerant decode: unknown kinds and bad fields drop
  /// to null instead of breaking the room.
  static WatchRoomEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = WatchRoomEventKind.values
        .where((value) => value.name == raw['kind'])
        .firstOrNull;
    if (kind == null) return null;
    int? asInt(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value');
    final sender = '${raw['sender'] ?? ''}'.trim();
    if (sender.isEmpty) return null;
    var text = '${raw['text'] ?? ''}';
    if (text.length > 500) text = text.substring(0, 500);
    final episode = asInt(raw['episode']);
    // B366 (#69): voice/emoji events are meaningless
    // without their payload; drop empty ones.
    if ((kind == WatchRoomEventKind.voice ||
            kind == WatchRoomEventKind.emoji) &&
        text.trim().isEmpty) {
      return null;
    }
    return WatchRoomEvent(
      seq: asInt(raw['seq']) ?? 0,
      kind: kind,
      sender: sender.length > 24 ? sender.substring(0, 24) : sender,
      text: text,
      positionSeconds: asInt(raw['position'])?.clamp(0, 86400),
      deltaSeconds: asInt(raw['delta'])?.clamp(-3600, 3600),
      episode: (episode != null && episode > 0) ? episode : null,
      voiceSeconds: asInt(raw['voiceSeconds'])?.clamp(1, 60),
      atMs: asInt(raw['at']) ?? 0,
    );
  }
}

String encodeWatchRoomEvents(List<WatchRoomEvent> events) =>
    jsonEncode([for (final event in events) event.toJson()]);

List<WatchRoomEvent> decodeWatchRoomEvents(String body) {
  try {
    final raw = jsonDecode(body);
    if (raw is! List) return const [];
    return [for (final item in raw) ?WatchRoomEvent.fromJson(item)];
  } catch (_) {
    return const [];
  }
}

/// Unambiguous alphabet (no 0/O/1/I/L) for spoken codes.
const String kRoomCodeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

String mintRoomCode([Random? random]) {
  final rng = random ?? Random.secure();
  return List.generate(
    6,
    (_) => kRoomCodeAlphabet[rng.nextInt(kRoomCodeAlphabet.length)],
  ).join();
}

bool isValidRoomCode(String code) {
  final normalized = code.trim().toUpperCase();
  return normalized.length == 6 &&
      normalized.split('').every(kRoomCodeAlphabet.contains);
}

String normalizeRoomCode(String code) => code.trim().toUpperCase();

/// Parses a guest-typed host address: `192.168.1.5:8099`
/// or with an `http://` prefix. Returns null when bad.
({String host, int port})? parseRoomAddress(String input) {
  var text = input.trim();
  if (text.startsWith('http://')) text = text.substring(7);
  if (text.startsWith('https://')) text = text.substring(8);
  text = text.split('/').first.trim();
  final colon = text.lastIndexOf(':');
  if (colon <= 0) return null;
  final host = text.substring(0, colon).trim();
  final port = int.tryParse(text.substring(colon + 1).trim());
  if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
  return (host: host, port: port);
}

/// What the live player exposes to the room, registered
/// by the player panel like the web remote controls.
abstract interface class WatchRoomControls {
  Future<void> apply(WatchRoomEvent event);

  /// Title / playing / position / episode for sync sends.
  Map<String, Object?> status();
}

abstract final class WatchRoomPlayer {
  static WatchRoomControls? _controls;

  static bool get hasPlayer => _controls != null;
  static Map<String, Object?>? get status => _controls?.status();

  static void register(WatchRoomControls? controls) => _controls = controls;

  static Future<bool> applyRemote(WatchRoomEvent event) async {
    final controls = _controls;
    if (controls == null || !event.isControl) return false;
    await controls.apply(event);
    return true;
  }
}

/// In-memory room log shared by host and guest views:
/// dedupes by sequence and caps the backlog.
class WatchRoomLog {
  WatchRoomLog({this.cap = 500});

  final int cap;
  final List<WatchRoomEvent> events = [];
  int lastSeq = 0;

  /// Adds unseen events; returns the ones actually new.
  List<WatchRoomEvent> ingest(List<WatchRoomEvent> incoming) {
    final fresh = <WatchRoomEvent>[];
    for (final event in incoming) {
      if (event.seq <= lastSeq) continue;
      lastSeq = event.seq;
      events.add(event);
      fresh.add(event);
    }
    if (events.length > cap) {
      events.removeRange(0, events.length - cap);
    }
    return fresh;
  }
}
