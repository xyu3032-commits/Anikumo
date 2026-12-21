import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/manga/manga_page_translation.dart';
import 'package:anikumo/services/player/screenshot_candidate.dart';

/// Batch 332 (#28): screenshot quote card.
///
/// From a player screenshot: OCR the frame with the
/// existing ML Kit seam (batch 299, Android/iOS only),
/// clean the recognized text into a quotable line, and
/// compose a card image (frame + quote + work/episode/
/// time) that can be saved through the same export path
/// as screenshots. OCR failure or an unsupported
/// platform is stated plainly and the line can be typed
/// by hand — the card never invents a quote.

class QuoteCardData {
  const QuoteCardData({
    required this.quote,
    required this.title,
    required this.episode,
    required this.timeLabel,
  });

  final String quote;
  final String title;
  final String episode;
  final String timeLabel;

  String get caption =>
      '「$quote」\n$title $episode $timeLabel'.trim();

  QuoteCardData copyWith({String? quote}) => QuoteCardData(
        quote: quote ?? this.quote,
        title: title,
        episode: episode,
        timeLabel: timeLabel,
      );
}

QuoteCardData quoteCardFromCandidate(
  ScreenshotCandidate item, {
  String quote = '',
}) =>
    QuoteCardData(
      quote: quote,
      title: item.title,
      episode: item.episode,
      timeLabel: item.timeLabel,
    );

/// Cleans raw OCR blocks into one quotable line: drops
/// empty/symbol-only blocks, joins lines, collapses
/// whitespace, and strips common OCR noise at the edges.
/// Blocks in the lower third of the frame (subtitle
/// area) win when present — that is where the line is.
String cleanOcrQuote(List<OcrBlock> blocks, {double? imageHeight}) {
  final usable = [
    for (final block in blocks)
      if (_hasLetters(block.text)) block,
  ];
  if (usable.isEmpty) return '';
  var picked = usable;
  if (imageHeight != null && imageHeight > 0) {
    final lower = [
      for (final block in usable)
        if (block.rect.top >= imageHeight * 0.6) block,
    ];
    if (lower.isNotEmpty) picked = lower;
  }
  picked.sort((a, b) {
    final byTop = a.rect.top.compareTo(b.rect.top);
    return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
  });
  final joined = picked.map((block) => block.text.trim()).join(' ');
  return joined
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s|_~\-–—·•]+|[\s|_~\-–—·•]+$'), '')
      .trim();
}

bool _hasLetters(String text) =>
    RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text);

/// Whether OCR can run here at all (ML Kit mobile only).
bool get quoteOcrSupported => mangaPageTranslationSupported;

/// OCRs screenshot bytes via a temp file (the ML Kit
/// seam takes a File). Throws on failure so the caller
/// can state it and offer manual entry.
Future<String> ocrQuoteFromBytes(
  Uint8List bytes, {
  MangaPageOcr? ocr,
}) async {
  final engine = ocr ?? MlKitMangaPageOcr();
  final dir = await getTemporaryDirectory();
  final file = File(
      '${dir.path}/anikumo_quote_${DateTime.now().millisecondsSinceEpoch}.png');
  try {
    await file.writeAsBytes(bytes, flush: true);
    final blocks = await engine.recognize(file);
    final image = await decodeImageFromList(bytes);
    final height = image.height.toDouble();
    image.dispose();
    return cleanOcrQuote(blocks, imageHeight: height);
  } finally {
    if (ocr == null) await engine.close();
    try {
      await file.delete();
    } catch (_) {}
  }
}

/// Renders the card PNG: frame on top, dark quote band
/// below with the line and work/episode/time caption.
Future<Uint8List> renderQuoteCardPng(
  Uint8List frameBytes,
  QuoteCardData data,
) async {
  final frame = await decodeImageFromList(frameBytes);
  const width = 1080.0;
  final frameHeight = width * frame.height / frame.width;
  const bandHeight = 300.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    frame,
    Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
    Rect.fromLTWH(0, 0, width, frameHeight),
    Paint(),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, frameHeight, width, bandHeight),
    Paint()..color = const Color(0xFF14161C),
  );
  _paintText(
    canvas,
    data.quote.isEmpty ? '' : '「${data.quote}」',
    offset: Offset(56, frameHeight + 44),
    maxWidth: width - 112,
    fontSize: 44,
    color: Colors.white,
    maxLines: 3,
  );
  _paintText(
    canvas,
    '${data.title} ${data.episode} · ${data.timeLabel}',
    offset: Offset(56, frameHeight + bandHeight - 72),
    maxWidth: width - 112,
    fontSize: 30,
    color: const Color(0xFFB8BDC9),
    maxLines: 1,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width.round(), (frameHeight + bandHeight).round());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  frame.dispose();
  image.dispose();
  picture.dispose();
  if (png == null) throw StateError('quote card render failed');
  return png.buffer.asUint8List();
}

void _paintText(
  Canvas canvas,
  String text, {
  required Offset offset,
  required double maxWidth,
  required double fontSize,
  required Color color,
  required int maxLines,
}) {
  if (text.trim().isEmpty) return;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(color: color, fontSize: fontSize, height: 1.35),
    ),
    textDirection: TextDirection.ltr,
    maxLines: maxLines,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth);
  painter.paint(canvas, offset);
}
