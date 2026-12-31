import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/gap29/gap29_wiring.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';
import 'package:anikumo/services/subtitle/subtitle_translator.dart';

/// Batch 299 (#16): manga page image translation.
///
/// One tap on a page: OCR finds the text blocks, the
/// existing on-device translator (batch 278, ML Kit,
/// target Chinese) translates each block, and the
/// reader paints the translations back over the page
/// at the recognized positions. Results cache on disk
/// under the page bytes' SHA-256, so reopening a page
/// (or the same page in another chapter) never
/// re-recognizes or re-translates.
///
/// OCR and translation sit behind seams ([MangaPageOcr],
/// [SubtitleTranslator]) so the pipeline is testable
/// with fakes; the ML Kit bindings live in one place.

/// One recognized text block before translation:
/// [rect] in image pixels.
class OcrBlock {
  const OcrBlock({required this.text, required this.rect, this.translated});

  final String text;
  final ui.Rect rect;

  /// B384 (#26): translation supplied by a user OCR
  /// endpoint; when present the on-device translator
  /// is skipped for this block.
  final String? translated;
}

/// The OCR seam: image file in, text blocks out.
abstract interface class MangaPageOcr {
  Future<List<OcrBlock>> recognize(File imageFile);
  Future<void> close();
}

/// Whether page translation can run at all here: both
/// ML Kit OCR and ML Kit translation ship Android/iOS
/// only, so other platforms hide the entry.
bool get mangaPageTranslationSupported => subtitleTranslationSupported;

/// ML Kit OCR across the scripts manga actually uses.
/// Japanese/Korean/Chinese recognizers also read Latin,
/// so three passes cover the field; blocks from later
/// passes that overlap an earlier pass's block are
/// dropped (script priority japanese > korean >
/// chinese keeps the most plausible reading).
class MlKitMangaPageOcr implements MangaPageOcr {
  final List<TextRecognizer> _recognizers = [
    TextRecognizer(script: TextRecognitionScript.japanese),
    TextRecognizer(script: TextRecognitionScript.korean),
    TextRecognizer(script: TextRecognitionScript.chinese),
  ];

  @override
  Future<List<OcrBlock>> recognize(File imageFile) async {
    final input = InputImage.fromFilePath(imageFile.path);
    final passes = <List<OcrBlock>>[];
    Object? lastError;
    for (final recognizer in _recognizers) {
      try {
        final result = await recognizer.processImage(input);
        passes.add([
          for (final block in result.blocks)
            if (block.text.trim().isNotEmpty)
              OcrBlock(text: block.text.trim(), rect: block.boundingBox),
        ]);
      } catch (e) {
        lastError = e;
        AnikumoLogger().w('MangaTranslate: OCR pass failed', error: e);
      }
    }
    final merged = mergeOcrPasses(passes);
    if (merged.isEmpty && lastError != null) {
      throw lastError;
    }
    return merged;
  }

  @override
  Future<void> close() async {
    for (final recognizer in _recognizers) {
      try {
        await recognizer.close();
      } catch (_) {}
    }
  }
}

/// Merges OCR passes in priority order: a block from a
/// later pass is kept only when it does not overlap
/// (IoU > 0.4) any block already kept.
List<OcrBlock> mergeOcrPasses(List<List<OcrBlock>> passes) {
  final kept = <OcrBlock>[];
  for (final pass in passes) {
    for (final block in pass) {
      final duplicate = kept.any(
        (other) => rectIou(other.rect, block.rect) > 0.4,
      );
      if (!duplicate) kept.add(block);
    }
  }
  return kept;
}

/// Intersection-over-union of two rects, 0 when either
/// is degenerate.
double rectIou(ui.Rect a, ui.Rect b) {
  final overlap = a.intersect(b);
  if (overlap.width <= 0 || overlap.height <= 0) return 0;
  final union =
      a.width * a.height + b.width * b.height - overlap.width * overlap.height;
  if (union <= 0) return 0;
  return overlap.width * overlap.height / union;
}

/// One translated block; [rect] is normalized to the
/// page (0..1 on both axes) so the overlay aligns at
/// any display size.
class MangaTranslatedBlock {
  const MangaTranslatedBlock({
    required this.rect,
    required this.original,
    required this.translated,
  });

  final ui.Rect rect;
  final String original;
  final String translated;

  Map<String, dynamic> toJson() => {
    'x': rect.left,
    'y': rect.top,
    'w': rect.width,
    'h': rect.height,
    'o': original,
    't': translated,
  };

  static MangaTranslatedBlock? fromJson(dynamic value) {
    if (value is! Map) return null;
    double? num_(String key) =>
        value[key] is num ? (value[key] as num).toDouble() : null;
    final x = num_('x');
    final y = num_('y');
    final w = num_('w');
    final h = num_('h');
    final original = value['o'];
    final translated = value['t'];
    if (x == null ||
        y == null ||
        w == null ||
        h == null ||
        original is! String ||
        translated is! String) {
      return null;
    }
    return MangaTranslatedBlock(
      rect: ui.Rect.fromLTWH(x, y, w, h),
      original: original,
      translated: translated,
    );
  }
}

/// A page's full translation result.
class MangaPageTranslation {
  const MangaPageTranslation({
    required this.imageWidth,
    required this.imageHeight,
    required this.sourceLanguage,
    required this.blocks,
  });

  final int imageWidth;
  final int imageHeight;
  final String sourceLanguage;
  final List<MangaTranslatedBlock> blocks;

  double get aspect => imageHeight <= 0 ? 0.7 : imageWidth / imageHeight;

  String encode() => jsonEncode({
    'v': 1,
    'w': imageWidth,
    'h': imageHeight,
    'lang': sourceLanguage,
    'blocks': [for (final block in blocks) block.toJson()],
  });

  static MangaPageTranslation? decode(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final width = json['w'];
      final height = json['h'];
      final lang = json['lang'];
      final rawBlocks = json['blocks'];
      if (width is! num || height is! num || rawBlocks is! List) {
        return null;
      }
      final blocks = <MangaTranslatedBlock>[
        for (final raw in rawBlocks) ?MangaTranslatedBlock.fromJson(raw),
      ];
      if (blocks.isEmpty) return null;
      return MangaPageTranslation(
        imageWidth: width.toInt(),
        imageHeight: height.toInt(),
        sourceLanguage: lang is String ? lang : '',
        blocks: blocks,
      );
    } catch (_) {
      return null;
    }
  }
}

enum MangaTranslationFailure {
  /// OCR found no text worth translating.
  noText,

  /// The page already reads as Chinese.
  alreadyChinese,

  /// OCR itself failed (platform/model).
  ocrFailed,

  /// The translator failed (model download etc.).
  translatorFailed,
}

class MangaTranslationException implements Exception {
  const MangaTranslationException(this.failure, [this.cause]);

  final MangaTranslationFailure failure;
  final Object? cause;

  @override
  String toString() => 'MangaTranslationException($failure, $cause)';
}

class MangaPageTranslationService {
  MangaPageTranslationService({
    required this.ocr,
    required this.translator,
    Future<Directory> Function()? cacheDirectory,
  }) : _cacheDirectory = cacheDirectory ?? _defaultCacheDirectory;

  final MangaPageOcr ocr;
  final SubtitleTranslator translator;
  final Future<Directory> Function() _cacheDirectory;

  static Future<Directory> _defaultCacheDirectory() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'manga_page_translations'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// The cache key a page's bytes map to.
  static String cacheKeyForBytes(List<int> bytes) =>
      sha256.convert(bytes).toString();

  static File cacheFileFor(Directory cacheDir, List<int> bytes) =>
      File(p.join(cacheDir.path, '${cacheKeyForBytes(bytes)}.json'));

  /// Translates one page image end to end. A cache hit
  /// returns without touching OCR or the translator.
  Future<MangaPageTranslation> translatePage(List<int> bytes) async {
    final cacheDir = await _cacheDirectory();
    final cached = cacheFileFor(cacheDir, bytes);
    if (await cached.exists()) {
      final hit = MangaPageTranslation.decode(await cached.readAsString());
      if (hit != null) return hit;
    }

    final size = await _imageSize(bytes);
    final tempFile = File(
      p.join(cacheDir.path, 'ocr_${cacheKeyForBytes(bytes)}.img'),
    );
    final List<OcrBlock> recognized;
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      recognized = await ocr.recognize(tempFile);
    } catch (e) {
      throw MangaTranslationException(MangaTranslationFailure.ocrFailed, e);
    } finally {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
    }

    final blocks = [
      for (final block in recognized)
        if (hasTranslatableText(block.text) ||
            (block.translated?.isNotEmpty ?? false))
          block,
    ];
    if (blocks.isEmpty) {
      throw const MangaTranslationException(MangaTranslationFailure.noText);
    }
    // B414: reading-order sort before translation so the
    // language sample and overlay follow page order.
    final ordered = gapOcrOrdered([
      for (final b in blocks)
        {'x': b.rect.left, 'y': b.rect.top, 'b': b},
    ]);
    final blocks2 = [for (final m in ordered) m['b'] as OcrBlock];
    final sample = blocks2
        .where((b) => b.translated == null)
        .map((b) => b.text)
        .join('\n');
    final detected = sample.isEmpty
        ? null
        : detectSubtitleLanguage(sample, minLetters: 4);
    if (detected == 'zh' && blocks2.every((b) => b.translated == null)) {
      throw const MangaTranslationException(
        MangaTranslationFailure.alreadyChinese,
      );
    }
    final sourceLanguage = detected ?? 'ja';

    final translatedByText = <String, String>{};
    final out = <MangaTranslatedBlock>[];
    try {
      for (final block in blocks2) {
        var translated = block.translated ?? translatedByText[block.text];
        if (translated == null) {
          translated = (await translator.translate(
            block.text,
            sourceLanguage: sourceLanguage,
          )).trim();
          translatedByText[block.text] = translated;
        }
        out.add(
          MangaTranslatedBlock(
            rect: normalizeRect(block.rect, size.width, size.height),
            original: block.text,
            translated: translated.isEmpty ? block.text : translated,
          ),
        );
      }
    } catch (e) {
      throw MangaTranslationException(
        MangaTranslationFailure.translatorFailed,
        e,
      );
    }

    final result = MangaPageTranslation(
      imageWidth: size.width,
      imageHeight: size.height,
      sourceLanguage: sourceLanguage,
      blocks: out,
    );
    try {
      await cached.writeAsString(result.encode());
    } catch (e) {
      // A cache write failure must not lose the result.
      AnikumoLogger().w('MangaTranslate: cache write failed', error: e);
    }
    return result;
  }

  Future<({int width, int height})> _imageSize(List<int> bytes) async {
    final codec = await ui.instantiateImageCodec(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
    );
    try {
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final size = (width: image.width, height: image.height);
      image.dispose();
      return size;
    } finally {
      codec.dispose();
    }
  }
}

/// Pixel rect → page-normalized rect, clamped inside
/// the page so a sloppy OCR box cannot paint outside.
ui.Rect normalizeRect(ui.Rect rect, int imageWidth, int imageHeight) {
  if (imageWidth <= 0 || imageHeight <= 0) return ui.Rect.zero;
  final left = (rect.left / imageWidth).clamp(0.0, 1.0);
  final top = (rect.top / imageHeight).clamp(0.0, 1.0);
  final right = (rect.right / imageWidth).clamp(left, 1.0);
  final bottom = (rect.bottom / imageHeight).clamp(top, 1.0);
  return ui.Rect.fromLTRB(
    left,
    top,
    math.max(right, left),
    math.max(bottom, top),
  );
}
