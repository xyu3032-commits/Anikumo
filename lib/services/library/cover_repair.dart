import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/ai/ai_text_client.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B356 (#32): cover repair for works with no cover or a
/// broken/placeholder one. Generation goes through the
/// user's own configured AI endpoint (images/generations);
/// with no endpoint — or a failed call — a locally drawn
/// placeholder cover is produced and labelled as such,
/// never passed off as AI art. Repaired covers are cached
/// as files under documents/cover_repairs and registered
/// in a settings JSON; original data is never overwritten
/// and reverting is one tap (delete the registry entry).
enum CoverRepairSource { ai, local }

class CoverRepairEntry {
  const CoverRepairEntry({
    required this.key,
    required this.fileName,
    required this.source,
    required this.createdAtMs,
  });

  /// Work identity, e.g. `novel:<storageKey>` /
  /// `manga:<source>:<id>`.
  final String key;
  final String fileName;
  final CoverRepairSource source;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'source': source.name,
    'createdAtMs': createdAtMs,
  };

  static CoverRepairEntry? fromJson(String key, Map<dynamic, dynamic> json) {
    final fileName = json['fileName']?.toString() ?? '';
    if (fileName.isEmpty || fileName.contains('/')) return null;
    return CoverRepairEntry(
      key: key,
      fileName: fileName,
      source: json['source'] == 'ai'
          ? CoverRepairSource.ai
          : CoverRepairSource.local,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Whether a cover URL is missing or an obvious
/// placeholder. A real URL is never "repaired" silently —
/// the page still lets the user force it for blurry ones.
bool coverNeedsRepair(String coverUrl) {
  final url = coverUrl.trim().toLowerCase();
  if (url.isEmpty) return true;
  return url.contains('placeholder') ||
      url.contains('no-cover') ||
      url.contains('nocover') ||
      url.contains('default-cover') ||
      url.endsWith('/0.jpg') ||
      url.endsWith('/0.png');
}

String coverRepairPrompt({
  required String title,
  String author = '',
  String kind = '',
}) {
  final parts = [
    'Book cover illustration, portrait orientation, no text, no letters, no watermark.',
    'Title mood: $title.',
    if (author.isNotEmpty) 'Author: $author.',
    if (kind.isNotEmpty) 'Genre: $kind.',
    'Rich detailed anime/light-novel style key visual, single focal character or scene.',
  ];
  return parts.join(' ');
}

/// Deterministic palette seed for the local placeholder,
/// so the same title always draws the same cover.
int coverPlaceholderSeed(String title) {
  var hash = 0x811c9dc5;
  for (final unit in title.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

Map<String, CoverRepairEntry> decodeCoverRepairs(String raw) {
  if (raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    return {
      for (final entry in decoded.entries)
        if (entry.value is Map)
          entry.key.toString(): ?CoverRepairEntry.fromJson(
            entry.key.toString(),
            entry.value as Map,
          ),
    };
  } catch (_) {
    return {};
  }
}

String encodeCoverRepairs(Map<String, CoverRepairEntry> entries) {
  return jsonEncode({
    for (final entry in entries.entries) entry.key: entry.value.toJson(),
  });
}

class CoverRepairStore {
  CoverRepairStore._();

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Map<String, CoverRepairEntry> load() {
    try {
      return decodeCoverRepairs(
        GStorage.getSetting(SettingsKeys.coverRepairsJson),
      );
    } catch (_) {
      return {};
    }
  }

  static CoverRepairEntry? entryOf(String key) => load()[key];

  static Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/cover_repairs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Absolute path of the cached repaired cover, or null
  /// when none is registered. Existence is not checked —
  /// Image.file's errorBuilder covers a vanished file.
  static String? cachedPathSync(String key, String documentsPath) {
    final entry = entryOf(key);
    if (entry == null) return null;
    return '$documentsPath/cover_repairs/${entry.fileName}';
  }

  static Future<void> _save(Map<String, CoverRepairEntry> entries) async {
    await GStorage.putSetting(
      SettingsKeys.coverRepairsJson,
      encodeCoverRepairs(entries),
    );
    revision.value++;
  }

  /// Generates (AI when configured, else local) and caches
  /// a repaired cover. Returns the entry with its source
  /// labelled honestly.
  static Future<CoverRepairEntry> repair({
    required String key,
    required String title,
    String author = '',
    String kind = '',
  }) async {
    Uint8List? bytes;
    var source = CoverRepairSource.local;
    if (AiTextClient.configured) {
      bytes = await AiTextClient.generateImage(
        coverRepairPrompt(title: title, author: author, kind: kind),
      );
      if (bytes != null && bytes.isNotEmpty) {
        source = CoverRepairSource.ai;
      } else {
        bytes = null;
      }
    }
    bytes ??= await drawLocalPlaceholderCover(title);
    final dir = await _dir();
    final digest = sha256.convert(utf8.encode(key)).toString();
    final fileName = '${digest.substring(0, 24)}.png';
    await File('${dir.path}/$fileName').writeAsBytes(bytes, flush: true);
    final entry = CoverRepairEntry(
      key: key,
      fileName: fileName,
      source: source,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _save({...load(), key: entry});
    return entry;
  }

  /// Reverts to the original cover: registry entry and
  /// cached file are removed, original data untouched.
  static Future<void> revert(String key) async {
    final entries = load();
    final entry = entries.remove(key);
    if (entry == null) return;
    await _save(entries);
    try {
      final dir = await _dir();
      final file = File('${dir.path}/${entry.fileName}');
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A leftover file is harmless; the registry rules.
    }
  }
}

/// Locally drawn placeholder cover: seeded gradient,
/// decorative rings and the title. Clearly a placeholder,
/// labelled as such wherever the source is shown.
Future<Uint8List> drawLocalPlaceholderCover(String title) async {
  const width = 512.0;
  const height = 720.0;
  final seed = coverPlaceholderSeed(title);
  final hue = (seed % 360).toDouble();
  final top = HSLColor.fromAHSL(1, hue, 0.55, 0.32).toColor();
  final bottom = HSLColor.fromAHSL(1, (hue + 60) % 360, 0.6, 0.14).toColor();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Rect.fromLTWH(0, 0, width, height);
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        const Offset(0, height),
        [top, bottom],
      ),
  );
  final ringPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..color = const Color(0x33FFFFFF);
  for (var i = 0; i < 5; i++) {
    final radius = 90.0 + i * 70;
    canvas.drawCircle(Offset(width * 0.78, height * 0.24), radius, ringPaint);
  }
  final titlePainter = TextPainter(
    text: TextSpan(
      text: title.isEmpty ? '?' : title,
      style: const TextStyle(
        color: Color(0xFFFFFFFF),
        fontSize: 44,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 5,
    ellipsis: '…',
  )..layout(maxWidth: width - 72);
  titlePainter.paint(canvas, Offset(36, height - 72 - titlePainter.height));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
