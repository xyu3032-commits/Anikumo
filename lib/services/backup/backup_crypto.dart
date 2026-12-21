import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:liuguang_download/liuguang_download.dart';

/// Password encryption for local backup files (B274, hardened
/// B327 #16). Text envelope so it survives the same pickers and
/// shares as the plain backup:
///
///   ANIKUMO-ENC2
///   <base64 of: 16-byte salt || 16-byte IV ||
///               AES-128-CBC ciphertext || 32-byte HMAC-SHA256>
///
/// Keys come from PBKDF2-HMAC-SHA256 (60k iterations, random
/// salt): 16 bytes encrypt, 32 bytes authenticate. The HMAC
/// covers salt || IV || ciphertext and is verified BEFORE any
/// decryption, so a wrong password or a tampered file is
/// rejected explicitly and never reaches the restore path.
///
/// Legacy `ANIKUMO-ENC1` files (SHA-256(password) key, no MAC)
/// still decrypt for backward compatibility; new exports always
/// write ENC2. Unencrypted backups are untouched by this class.
abstract final class BackupCrypto {
  static const String header = 'ANIKUMO-ENC2';
  static const String legacyHeader = 'ANIKUMO-ENC1';
  static const int kdfIterations = 60000;

  static bool isEncrypted(String text) {
    final trimmed = text.trimLeft();
    return trimmed.startsWith(header) || trimmed.startsWith(legacyHeader);
  }

  static Uint8List _legacyKey(String password) {
    final digest = sha256.convert(utf8.encode(password)).bytes;
    return Uint8List.fromList(digest.sublist(0, 16));
  }

  /// PBKDF2-HMAC-SHA256 deriving [length] bytes. Pure Dart via
  /// the existing `crypto` dependency; no new packages.
  static Uint8List deriveKey(
    String password,
    List<int> salt, {
    int iterations = kdfIterations,
    int length = 48,
  }) {
    final hmac = Hmac(sha256, utf8.encode(password));
    final out = BytesBuilder();
    var block = 1;
    while (out.length < length) {
      var u = hmac
          .convert([
            ...salt,
            (block >> 24) & 0xff,
            (block >> 16) & 0xff,
            (block >> 8) & 0xff,
            block & 0xff,
          ])
          .bytes;
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
      block++;
    }
    return Uint8List.fromList(out.toBytes().sublist(0, length));
  }

  static String encrypt(String plainText, String password) =>
      encryptBytes(utf8.encode(plainText), password);

  /// Byte form (cloud backup zip payloads). Same envelope.
  static String encryptBytes(List<int> plainBytes, String password) {
    final random = Random.secure();
    Uint8List rand(int n) =>
        Uint8List.fromList(List<int>.generate(n, (_) => random.nextInt(256)));
    final salt = rand(16);
    final iv = rand(16);
    final keys = deriveKey(password, salt);
    final cipher = Aes128(Uint8List.fromList(keys.sublist(0, 16))).encryptCbc(
      plainBytes is Uint8List ? plainBytes : Uint8List.fromList(plainBytes),
      iv,
    );
    final mac = Hmac(sha256, keys.sublist(16))
        .convert([...salt, ...iv, ...cipher])
        .bytes;
    final packed = Uint8List(salt.length + iv.length + cipher.length + 32)
      ..setRange(0, 16, salt)
      ..setRange(16, 32, iv)
      ..setRange(32, 32 + cipher.length, cipher)
      ..setRange(32 + cipher.length, 32 + cipher.length + 32, mac);
    return '$header\n${base64Encode(packed)}';
  }

  /// Throws [FormatException] on a wrong password, tampering,
  /// or a malformed file. The password itself is never logged.
  static String decrypt(String text, String password) =>
      utf8.decode(decryptToBytes(text, password));

  static Uint8List decryptToBytes(String text, String password) {
    final trimmed = text.trim();
    if (trimmed.startsWith(header)) {
      return _decryptV2(trimmed.substring(header.length).trim(), password);
    }
    if (trimmed.startsWith(legacyHeader)) {
      return _decryptV1(
        trimmed.substring(legacyHeader.length).trim(),
        password,
      );
    }
    throw const FormatException('not an encrypted backup');
  }

  static Uint8List _decryptV2(String body, String password) {
    final packed = base64Decode(body);
    // salt16 + iv16 + at least one cipher block + mac32.
    if (packed.length < 16 + 16 + 16 + 32 ||
        (packed.length - 64) % 16 != 0) {
      throw const FormatException('encrypted backup is truncated');
    }
    final salt = packed.sublist(0, 16);
    final iv = packed.sublist(16, 32);
    final cipher = packed.sublist(32, packed.length - 32);
    final mac = packed.sublist(packed.length - 32);
    final keys = deriveKey(password, salt);
    final expected = Hmac(sha256, keys.sublist(16))
        .convert([...salt, ...iv, ...cipher])
        .bytes;
    var diff = 0;
    for (var i = 0; i < 32; i++) {
      diff |= expected[i] ^ mac[i];
    }
    if (diff != 0) {
      throw const FormatException('wrong password or corrupted backup');
    }
    return Uint8List.fromList(
      Aes128(Uint8List.fromList(keys.sublist(0, 16))).decryptCbc(cipher, iv),
    );
  }

  static Uint8List _decryptV1(String body, String password) {
    final packed = base64Decode(body);
    if (packed.length <= 16 || (packed.length - 16) % 16 != 0) {
      throw const FormatException('encrypted backup is truncated');
    }
    return Uint8List.fromList(
      Aes128(_legacyKey(password)).decryptCbc(
        packed.sublist(16),
        packed.sublist(0, 16),
      ),
    );
  }
}
