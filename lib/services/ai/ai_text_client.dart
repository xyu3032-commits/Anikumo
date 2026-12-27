import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:anikumo/services/anime/episode_recap.dart'
    show parseRecapAiResponse;
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 311: shared client for the user-configured
/// OpenAI-compatible endpoint (the B303 self-filled
/// pattern — address / key / model in settings, key stays
/// on-device, never logged or exported). The app ships no
/// built-in AI channel; every caller must degrade honestly
/// when [configured] is false or a call fails.
abstract final class AiTextClient {
  static bool get configured =>
      readSettingOrDefault(SettingsKeys.aiRecapEndpoint).trim().isNotEmpty &&
      readSettingOrDefault(SettingsKeys.aiRecapModel).trim().isNotEmpty;

  static String get _base {
    final endpoint = readSettingOrDefault(SettingsKeys.aiRecapEndpoint).trim();
    return endpoint.endsWith('/')
        ? endpoint.substring(0, endpoint.length - 1)
        : endpoint;
  }

  static Map<String, String> get _headers {
    final apiKey = readSettingOrDefault(SettingsKeys.aiRecapApiKey).trim();
    return {if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey'};
  }

  /// One chat completion; null when unconfigured or on any
  /// failure (callers show their labelled fallback).
  static Future<String?> generateText(String prompt) async {
    if (!configured) return null;
    try {
      final response = await Dio().post<dynamic>(
        '$_base/chat/completions',
        data: {
          'model': readSettingOrDefault(SettingsKeys.aiRecapModel).trim(),
          'messages': [
            {'role': 'user', 'content': prompt},
          ],
        },
        options: Options(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 90),
          headers: _headers,
        ),
      );
      return parseRecapAiResponse(response.data);
    } catch (_) {
      return null;
    }
  }

  /// B356 (#32): image generation through the same
  /// endpoint's images/generations route (cover repair).
  /// Null when unconfigured / unsupported / failed — the
  /// caller falls back to a labelled local placeholder.
  static Future<Uint8List?> generateImage(String prompt) async {
    if (!configured) return null;
    try {
      final response = await Dio().post<dynamic>(
        '$_base/images/generations',
        data: {
          'model': readSettingOrDefault(SettingsKeys.aiRecapModel).trim(),
          'prompt': prompt,
          'size': '1024x1536',
          'response_format': 'b64_json',
        },
        options: Options(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 180),
          headers: _headers,
        ),
      );
      return parseEditedImageBytes(response.data);
    } catch (_) {
      return null;
    }
  }

  /// Image edit (colorize) through the same endpoint's
  /// images/edits route. Returns the edited image bytes,
  /// or null when unconfigured / unsupported / failed —
  /// never a locally faked result.
  static Future<Uint8List?> editImage(
    Uint8List imageBytes, {
    required String prompt,
  }) async {
    if (!configured) return null;
    try {
      final form = FormData.fromMap({
        'model': readSettingOrDefault(SettingsKeys.aiRecapModel).trim(),
        'prompt': prompt,
        'image': MultipartFile.fromBytes(imageBytes, filename: 'page.png'),
      });
      final response = await Dio().post<dynamic>(
        '$_base/images/edits',
        data: form,
        options: Options(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 180),
          headers: _headers,
        ),
      );
      return parseEditedImageBytes(response.data);
    } catch (_) {
      return null;
    }
  }
}

/// Extracts image bytes from an images/edits payload
/// (`data[0].b64_json`); URL-only payloads return null so
/// the caller can say the endpoint shape is unsupported.
/// Pure.
Uint8List? parseEditedImageBytes(dynamic data) {
  if (data is! Map) return null;
  final list = data['data'];
  if (list is! List || list.isEmpty) return null;
  final first = list.first;
  if (first is! Map) return null;
  final b64 = first['b64_json'];
  if (b64 is! String || b64.isEmpty) return null;
  try {
    return base64Decode(b64);
  } catch (_) {
    return null;
  }
}
