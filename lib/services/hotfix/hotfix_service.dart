import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/build_info.dart';
import 'package:anikumo/services/hotfix/ed25519_verify.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B406: signed hotfix channel. Data-layer only —
/// the MangaKit engine script, config and copy data can
/// be replaced without a store release; Dart/native code
/// bugs still need a new build (stated in settings).
///
/// Manifest (JSON, Ed25519-signed over its canonical
/// payload): {baseVersion, seq, files:[{path,url,sha256}],
/// signature(hex)}. Only whitelisted paths apply, every
/// file's sha256 must match, the previous hotfix stays
/// on disk for rollback, and any failure leaves the
/// bundled assets in charge — a bad hotfix cannot brick
/// the app. Display version: 1.6.1 -> 1.6.1.1f (seq+f).
class HotfixService {
  HotfixService._();

  /// Ed25519 public key (hex). Private key lives only in
  /// the maintainer's offline secrets, never in the repo.
  static const publicKeyHex =
      '1dd07ff3f7afcc9056d4d8092962831bbf8f61ac25dd0a20b2bac62f369e98b8';

  static const defaultManifestUrl =
      'https://raw.githubusercontent.com/xyu3032-commits/'
      'Anikumo/main/hotfix/manifest.json';

  /// Paths a hotfix may replace. Anything else is refused
  /// even with a valid signature (defense in depth).
  static const allowedPaths = {
    'assets/mangakit/mangakit.js',
    'hotfix/config.json',
    'hotfix/copy.json',
    'hotfix/source_adapt.json',
  };

  static int _appliedSeq = 0;
  static int get appliedSeq => _appliedSeq;

  /// e.g. 1.6.1, or 1.6.1.2f after hotfix seq 2.
  static String get displayVersion => _appliedSeq <= 0
      ? kAnikumoBaseVersion
      : '$kAnikumoBaseVersion.${_appliedSeq}f';

  static Future<Directory> _root() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/hotfix');
  }

  /// Canonical signed payload: stable field order, no
  /// whitespace, signature field excluded.
  static String canonicalPayload(Map<String, dynamic> manifest) {
    final files = [
      for (final f in (manifest['files'] as List? ?? const []))
        if (f is Map)
          {
            'path': '${f['path']}',
            'url': '${f['url']}',
            'sha256': '${f['sha256']}',
          },
    ]..sort((a, b) => a['path']!.compareTo(b['path']!));
    return jsonEncode({
      'baseVersion': '${manifest['baseVersion']}',
      'seq': manifest['seq'],
      'files': files,
    });
  }

  /// Pure manifest validation (signature + whitelist +
  /// version/seq match). Returns an error string or null.
  static String? validateManifest(
    Map<String, dynamic> manifest, {
    required String baseVersion,
    required int currentSeq,
    String publicKey = publicKeyHex,
  }) {
    if ('${manifest['baseVersion']}' != baseVersion) {
      return 'base version mismatch';
    }
    final seq = manifest['seq'];
    if (seq is! int || seq <= currentSeq) return 'seq not newer';
    final files = manifest['files'];
    if (files is! List || files.isEmpty) return 'no files';
    for (final f in files) {
      if (f is! Map) return 'bad file entry';
      if (!allowedPaths.contains('${f['path']}')) {
        return 'path not allowed: ${f['path']}';
      }
      final url = Uri.tryParse('${f['url']}');
      if (url == null || url.scheme != 'https' || url.userInfo.isNotEmpty) {
        return 'bad file url';
      }
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch('${f['sha256']}')) {
        return 'bad sha256';
      }
    }
    final signature = hexToBytes('${manifest['signature']}');
    final key = hexToBytes(publicKey);
    if (signature == null || key == null) return 'bad signature encoding';
    final ok = ed25519Verify(
      publicKey: key,
      message: utf8.encode(canonicalPayload(manifest)),
      signature: signature,
    );
    return ok ? null : 'signature invalid';
  }

  /// Load the applied-hotfix pointer at startup (cheap,
  /// no network). Sets [appliedSeq] for version display.
  static Future<void> loadApplied() async {
    try {
      final root = await _root();
      final pointer = File('${root.path}/current.json');
      if (!await pointer.exists()) return;
      final decoded = jsonDecode(await pointer.readAsString());
      if (decoded is Map && '${decoded['baseVersion']}' == kAnikumoBaseVersion) {
        _appliedSeq = (decoded['seq'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      _appliedSeq = 0;
    }
  }

  /// Override content for [path] from the applied hotfix,
  /// or null to use the bundled asset. Hash re-checked on
  /// every read; a corrupted file falls back silently.
  static Future<String?> overrideText(String path) async {
    if (_appliedSeq <= 0 || !allowedPaths.contains(path)) return null;
    try {
      final root = await _root();
      final pointer =
          jsonDecode(await File('${root.path}/current.json').readAsString());
      if (pointer is! Map) return null;
      final files = pointer['files'];
      if (files is! List) return null;
      for (final f in files) {
        if (f is Map && '${f['path']}' == path) {
          final file = File('${root.path}/seq$_appliedSeq/${path.split('/').last}');
          if (!await file.exists()) return null;
          final bytes = await file.readAsBytes();
          if (sha256.convert(bytes).toString() != '${f['sha256']}') {
            return null;
          }
          return utf8.decode(bytes);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Startup check (fire-and-forget from main): fetch the
  /// manifest, validate, download + hash-check files into
  /// a new seq directory, then flip the pointer. Any
  /// failure keeps the current state. Returns a status
  /// string for settings/diagnostics.
  static Future<String> checkAndApply({Dio? dio}) async {
    try {
      if (!GStorage.getSetting(SettingsKeys.hotfixAutoCheck)) {
        return 'auto-check off';
      }
      final url = GStorage.getSetting(SettingsKeys.hotfixManifestUrl);
      final manifestUrl = url.trim().isEmpty ? defaultManifestUrl : url.trim();
      final client = dio ?? Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      ));
      final response = await client.get<String>(manifestUrl);
      final manifest = jsonDecode(response.data ?? '');
      if (manifest is! Map<String, dynamic>) return 'bad manifest';
      final error = validateManifest(
        manifest,
        baseVersion: kAnikumoBaseVersion,
        currentSeq: _appliedSeq,
      );
      if (error != null) return error;
      final seq = manifest['seq'] as int;
      final root = await _root();
      final dir = Directory('${root.path}/seq$seq');
      await dir.create(recursive: true);
      for (final f in manifest['files'] as List) {
        final entry = f as Map;
        final bytes = await client.get<List<int>>(
          '${entry['url']}',
          options: Options(responseType: ResponseType.bytes),
        );
        final data = bytes.data ?? const <int>[];
        if (sha256.convert(data).toString() != '${entry['sha256']}') {
          await dir.delete(recursive: true);
          return 'file hash mismatch: ${entry['path']}';
        }
        await File('${dir.path}/${'${entry['path']}'.split('/').last}')
            .writeAsBytes(data, flush: true);
      }
      // Flip pointer last; previous seq dir stays for rollback.
      await File('${root.path}/current.json').writeAsString(
        jsonEncode({
          'baseVersion': kAnikumoBaseVersion,
          'seq': seq,
          'files': manifest['files'],
        }),
        flush: true,
      );
      _appliedSeq = seq;
      return 'applied $displayVersion';
    } catch (e) {
      return 'check failed: $e';
    }
  }

  /// Roll back to bundled assets (seq 0). Files stay on
  /// disk; only the pointer is removed.
  static Future<void> rollback() async {
    try {
      final root = await _root();
      final pointer = File('${root.path}/current.json');
      if (await pointer.exists()) await pointer.delete();
    } catch (_) {}
    _appliedSeq = 0;
  }
}
