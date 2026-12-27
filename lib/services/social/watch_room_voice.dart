/// B366 (#69): watch-room voice messages + emoji.
///
/// Honest capability note: the app bundles no audio
/// capture/streaming plugin (no record/WebRTC), and the
/// room transport is 2-second polling over LAN or a
/// user-filled relay — realtime voice chat cannot ride
/// it. So a "voice message" is dictated on the sender's
/// device with the platform recognizer (the same
/// speech_to_text service as voice search) and sent as a
/// transcript with its spoken length; the room page
/// discloses this. Where no recognizer exists the room
/// degrades to text chat + one-tap emoji, also disclosed.
library;

/// One-tap reactions shown above the chat input.
const List<String> kWatchRoomEmojis = [
  '😂',
  '😭',
  '😱',
  '🔥',
  '❤️',
  '👍',
  '🎉',
  '🤔',
];

/// Longest dictation accepted as one voice message.
const int kWatchRoomVoiceMaxSeconds = 60;

/// Cleans a recognizer transcript for sending: collapses
/// whitespace and caps the length like chat text. Pure.
String cleanVoiceTranscript(String raw) {
  var text = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > 500) text = text.substring(0, 500);
  return text;
}

/// Whether a finished dictation is worth sending. Pure.
bool canSendVoiceMessage(String transcript, int seconds) =>
    cleanVoiceTranscript(transcript).isNotEmpty && seconds >= 1;

/// Spoken length to stamp on the event, clamped to the
/// dictation cap. Pure.
int clampVoiceSeconds(int seconds) =>
    seconds.clamp(1, kWatchRoomVoiceMaxSeconds);

/// True when [text] is exactly one of the quick emojis
/// (the only payload an emoji event may carry). Pure.
bool isWatchRoomEmoji(String text) => kWatchRoomEmojis.contains(text.trim());
