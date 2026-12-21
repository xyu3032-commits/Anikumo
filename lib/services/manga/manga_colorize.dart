import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/ai/ai_text_client.dart';

/// Batch 311 (#13): 漫画 AI 上色. Colorization runs through
/// the user's own configured AI endpoint (B303 self-filled
/// pattern, images/edits); results cache per page on disk.
/// When no endpoint is configured or it fails, the reader
/// offers a clearly-labelled colour *filter* instead —
/// never dressed up as AI colorization.

/// Stable per-page cache key from the work/chapter/page
/// identity plus the source image URL. Pure.
String colorizeCacheKey({
  required String workKey,
  required String chapterKey,
  required int pageIndex,
  required String pageUrl,
}) {
  final raw = '$workKey|$chapterKey|$pageIndex|$pageUrl';
  return sha1.convert(utf8.encode(raw)).toString();
}

enum ColorizeOutcome { ai, cached, unavailable }

class ColorizeResult {
  const ColorizeResult({required this.outcome, this.bytes});

  final ColorizeOutcome outcome;
  final Uint8List? bytes;

  bool get hasImage => bytes != null && bytes!.isNotEmpty;
}

abstract final class MangaColorizeService {
  static Future<Directory> _cacheDir() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/manga_colorize');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<Uint8List?> _readCache(String key) async {
    try {
      final file = File('${(await _cacheDir()).path}/$key.png');
      if (await file.exists()) return await file.readAsBytes();
    } catch (_) {}
    return null;
  }

  static Future<void> _writeCache(String key, Uint8List bytes) async {
    try {
      final file = File('${(await _cacheDir()).path}/$key.png');
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {}
  }

  /// Cache first, then the configured AI endpoint.
  /// [ColorizeOutcome.unavailable] when neither works —
  /// the reader then offers the labelled filter lane.
  static Future<ColorizeResult> colorize({
    required String cacheKey,
    required Uint8List pageBytes,
  }) async {
    final cached = await _readCache(cacheKey);
    if (cached != null && cached.isNotEmpty) {
      return ColorizeResult(outcome: ColorizeOutcome.cached, bytes: cached);
    }
    if (!AiTextClient.configured) {
      return const ColorizeResult(outcome: ColorizeOutcome.unavailable);
    }
    final edited = await AiTextClient.editImage(
      pageBytes,
      prompt:
          'Colorize this black-and-white manga page. '
          'Keep line art, text and layout exactly as-is; '
          'add natural anime-style colours only.',
    );
    if (edited == null || edited.isEmpty) {
      return const ColorizeResult(outcome: ColorizeOutcome.unavailable);
    }
    await _writeCache(cacheKey, edited);
    return ColorizeResult(outcome: ColorizeOutcome.ai, bytes: edited);
  }
}
