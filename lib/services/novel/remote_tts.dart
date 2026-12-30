import 'dart:convert';
import 'dart:io';

import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B384 (#24): user-supplied TTS endpoint for novel
/// reading. OpenAI-compatible speech shape:
/// POST {endpoint} {"model","voice","input"} with an
/// optional Bearer key, audio bytes back. Narration and
/// dialogue get separate configured voices, so multi-
/// voice reading works with real distinct voices
/// instead of the system engine's pitch shift. Nothing
/// is built in: no endpoint configured means the system
/// engine, exactly as before. The key lives only in
/// local settings and is never logged.
class RemoteTtsConfig {
  const RemoteTtsConfig({
    required this.endpoint,
    required this.apiKey,
    required this.model,
    required this.narrationVoice,
    required this.dialogueVoice,
    this.allowInsecureHttp = false,
  });

  final String endpoint;
  final String apiKey;
  final String model;
  final String narrationVoice;
  final String dialogueVoice;

  /// B387 (#15): explicit opt-in for plain-HTTP
  /// endpoints; default false refuses cleartext (the
  /// key and the spoken text would travel unencrypted).
  final bool allowInsecureHttp;

  bool get isInsecureHttp =>
      endpoint.trim().toLowerCase().startsWith('http://');

  bool get configured => endpoint.trim().isNotEmpty;

  String voiceFor({required bool dialogue}) {
    final voice = dialogue ? dialogueVoice : narrationVoice;
    return voice.trim().isNotEmpty ? voice.trim() : narrationVoice.trim();
  }

  static RemoteTtsConfig load() => RemoteTtsConfig(
    endpoint: readSettingOrDefault(SettingsKeys.novelTtsEndpoint),
    apiKey: readSettingOrDefault(SettingsKeys.novelTtsApiKey),
    model: readSettingOrDefault(SettingsKeys.novelTtsModel),
    narrationVoice: readSettingOrDefault(SettingsKeys.novelTtsNarrationVoice),
    dialogueVoice: readSettingOrDefault(SettingsKeys.novelTtsDialogueVoice),
    allowInsecureHttp: readSettingOrDefault(SettingsKeys.novelTtsAllowHttp),
  );
}

/// Pure request body, unit-tested.
Map<String, Object?> remoteTtsRequestBody(
  RemoteTtsConfig config, {
  required String text,
  required bool dialogue,
}) => {
  if (config.model.trim().isNotEmpty) 'model': config.model.trim(),
  if (config.voiceFor(dialogue: dialogue).isNotEmpty)
    'voice': config.voiceFor(dialogue: dialogue),
  'input': text,
};

class RemoteTtsException implements Exception {
  const RemoteTtsException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Fetches one utterance's audio bytes. Throws
/// [RemoteTtsException] with a user-readable reason on
/// any failure — the player surfaces it instead of
/// silently falling back mid-chapter.
Future<List<int>> fetchRemoteTtsAudio(
  RemoteTtsConfig config, {
  required String text,
  required bool dialogue,
}) async {
  final uri = Uri.tryParse(config.endpoint.trim());
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    throw const RemoteTtsException('endpoint');
  }
  // B387 (#15): refuse cleartext by default; the user
  // must explicitly opt in (settings checkbox).
  if (uri.scheme == 'http' && !config.allowInsecureHttp) {
    throw const RemoteTtsException('insecure-http');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.postUrl(uri);
    request.headers.contentType = ContentType.json;
    if (config.apiKey.trim().isNotEmpty) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${config.apiKey.trim()}',
      );
    }
    request.write(
      jsonEncode(remoteTtsRequestBody(config, text: text, dialogue: dialogue)),
    );
    final response = await request.close().timeout(const Duration(seconds: 60));
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > 16 * 1024 * 1024) {
        throw const RemoteTtsException('too-large');
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RemoteTtsException('http-${response.statusCode}');
    }
    if (bytes.isEmpty) throw const RemoteTtsException('empty');
    return bytes;
  } on RemoteTtsException {
    rethrow;
  } catch (_) {
    throw const RemoteTtsException('network');
  } finally {
    client.close(force: true);
  }
}
