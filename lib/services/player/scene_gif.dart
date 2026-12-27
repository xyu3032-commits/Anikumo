import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// B369 (#9): real GIF scene moments. The player samples
/// frames through the screenshot path while playing
/// (batch 273 recording), encodes them here, and the
/// result is filed into the scene-moment collection —
/// upgrading B361's screenshot+timestamp moments.
/// Caps keep files phone-friendly; failure returns null
/// and the caller falls back to a screenshot moment,
/// saying so.
abstract final class SceneGif {
  static const maxFrames = 15;
  static const maxWidth = 480;
  static const frameIntervalMs = 300;

  /// Total capture window the caps imply (seconds).
  static int get maxDurationSeconds =>
      (maxFrames * frameIntervalMs / 1000).ceil();

  /// Encodes PNG frames into one looping GIF. Frames are
  /// downscaled to [maxWidth]; undecodable frames are
  /// skipped. Returns null with fewer than 2 usable
  /// frames (a one-frame "GIF" is just a screenshot).
  static const _pngMagic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  static Uint8List? encodePngFrames(List<Uint8List> pngFrames) {
    final frames = <img.Image>[];
    for (final png in pngFrames.take(maxFrames)) {
      // Inputs are screenshot PNGs. Gate on the PNG magic
      // instead of trusting decodeImage's format sniffing:
      // its TGA probe has no magic bytes and reads an
      // 18-byte header, so short garbage either throws
      // out of decodeImage or decodes as a bogus frame —
      // both break the "broken frames refuse" contract.
      if (png.length < _pngMagic.length) continue;
      var isPng = true;
      for (var i = 0; i < _pngMagic.length; i++) {
        if (png[i] != _pngMagic[i]) {
          isPng = false;
          break;
        }
      }
      if (!isPng) continue;
      img.Image? decoded;
      try {
        decoded = img.decodeImage(png);
      } catch (_) {
        continue;
      }
      if (decoded == null) continue;
      final frame = decoded.width > maxWidth
          ? img.copyResize(decoded, width: maxWidth)
          : decoded;
      frame.frameDuration = frameIntervalMs;
      frames.add(frame);
    }
    if (frames.length < 2) return null;
    final first = frames.first;
    for (final frame in frames.skip(1)) {
      first.addFrame(frame);
    }
    return img.encodeGif(first);
  }

  /// App-private GIF store (documents/scene_gifs).
  static Future<Directory> storeDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/scene_gifs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<File> save(String id, Uint8List bytes) async {
    final dir = await storeDir();
    final safeId = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final file = File('${dir.path}/$safeId.gif');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Best-effort removal when a moment is deleted; only
  /// files inside our own store are touched.
  static Future<void> deleteIfOurs(String path) async {
    if (path.isEmpty) return;
    try {
      final dir = await storeDir();
      final file = File(path);
      if (!await file.exists()) return;
      // B375: normalize + resolve symlinks before the
      // prefix check so scene_gifs/../ cannot escape.
      String norm(String v) {
        final abs = v.startsWith('/');
        final parts = <String>[];
        for (final seg in v.split('/')) {
          if (seg.isEmpty || seg == '.') continue;
          if (seg == '..') {
            if (parts.isNotEmpty) parts.removeLast();
          } else {
            parts.add(seg);
          }
        }
        return '${abs ? '/' : ''}${parts.join('/')}';
      }

      final storePath = norm(await dir.resolveSymbolicLinks());
      final filePath = norm(await file.resolveSymbolicLinks());
      if (!filePath.startsWith('$storePath/')) return;
      await file.delete();
    } catch (_) {}
  }
}
