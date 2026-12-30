import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import '../storage/safe_settings.dart';
import '../storage/storage.dart';
import 'manga_page_translation.dart';

/// B384 (#26): user-supplied manga OCR/translation
/// endpoint. POST {endpoint} {"image_base64": "..."}
/// with an optional Bearer key; expects
/// {"blocks":[{"text","translation"?,"x","y","w","h"}]}
/// where coordinates are either normalized 0–1 or image
/// pixels (auto-detected per block). When the endpoint
/// returns a translation the on-device translator is
/// skipped for that block. Nothing is built in: no
/// endpoint configured keeps the on-device ML Kit OCR.
/// The key lives only in local settings, never logged.
class RemoteOcrConfig {
  const RemoteOcrConfig({
    required this.endpoint,
    required this.apiKey,
    this.allowInsecureHttp = false,
  });

  final String endpoint;
  final String apiKey;

  /// B387 (#15): explicit opt-in for plain-HTTP
  /// endpoints; default false refuses cleartext (the
  /// key and page images would travel unencrypted).
  final bool allowInsecureHttp;

  bool get isInsecureHttp =>
      endpoint.trim().toLowerCase().startsWith('http://');

  bool get configured => endpoint.trim().isNotEmpty;

  static RemoteOcrConfig load() => RemoteOcrConfig(
    endpoint: readSettingOrDefault(SettingsKeys.mangaOcrEndpoint),
    apiKey: readSettingOrDefault(SettingsKeys.mangaOcrApiKey),
    allowInsecureHttp: readSettingOrDefault(SettingsKeys.mangaOcrAllowHttp),
  );
}

/// Pure response parsing, unit-tested. Malformed rows
/// are skipped, never fatal to the whole page.
List<OcrBlock> parseRemoteOcrBlocks(
  Object? decoded, {
  required double imageWidth,
  required double imageHeight,
}) {
  if (decoded is! Map) return const [];
  final raw = decoded['blocks'];
  if (raw is! List) return const [];
  final out = <OcrBlock>[];
  for (final row in raw) {
    if (row is! Map) continue;
    final text = row['text'];
    if (text is! String || text.trim().isEmpty) continue;
    double num_(Object? v) => v is num ? v.toDouble() : 0;
    var x = num_(row['x']);
    var y = num_(row['y']);
    var w = num_(row['w'] ?? row['width']);
    var h = num_(row['h'] ?? row['height']);
    if (w <= 0 || h <= 0) continue;
    // Normalized coordinates scale up to pixels.
    if (x <= 1 && y <= 1 && w <= 1 && h <= 1) {
      x *= imageWidth;
      y *= imageHeight;
      w *= imageWidth;
      h *= imageHeight;
    }
    final translation = row['translation'];
    out.add(
      OcrBlock(
        text: text.trim(),
        rect: ui.Rect.fromLTWH(x, y, w, h),
        translated: translation is String && translation.trim().isNotEmpty
            ? translation.trim()
            : null,
      ),
    );
  }
  return out;
}

class RemoteMangaPageOcr implements MangaPageOcr {
  RemoteMangaPageOcr(this.config);

  final RemoteOcrConfig config;

  @override
  Future<List<OcrBlock>> recognize(File imageFile) async {
    final uri = Uri.tryParse(config.endpoint.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('ocr-endpoint');
    }
    // B387 (#15): refuse cleartext by default; the user
    // must explicitly opt in (settings checkbox).
    if (uri.scheme == 'http' && !config.allowInsecureHttp) {
      throw const FormatException('ocr-insecure-http');
    }
    final bytes = await imageFile.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final width = frame.image.width.toDouble();
    final height = frame.image.height.toDouble();
    frame.image.dispose();
    codec.dispose();

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      if (config.apiKey.trim().isNotEmpty) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${config.apiKey.trim()}',
        );
      }
      request.write(jsonEncode({'image_base64': base64Encode(bytes)}));
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('ocr-http-${response.statusCode}');
      }
      return parseRemoteOcrBlocks(
        jsonDecode(body),
        imageWidth: width,
        imageHeight: height,
      );
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> close() async {}
}
