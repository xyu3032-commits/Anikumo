import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// B406: pure-Dart Ed25519 signature verification
/// (RFC 8032) for hotfix manifests. No signing key ever
/// ships in the app — only the public key — so a
/// compromised manifest host cannot forge a hotfix.
/// Verify-only; signing happens offline at release time.
bool ed25519Verify({
  required List<int> publicKey,
  required List<int> message,
  required List<int> signature,
}) {
  if (publicKey.length != 32 || signature.length != 64) return false;
  try {
    final a = _decodePoint(publicKey);
    final rBytes = signature.sublist(0, 32);
    final r = _decodePoint(rBytes);
    final s = _leToInt(signature.sublist(32));
    if (s >= _l) return false;
    final h = _leToInt(
      sha512.convert([...rBytes, ...publicKey, ...message]).bytes,
    ) % _l;
    // [S]B == R + [H]A
    final left = _scalarMult(_base, s);
    final right = _add(r, _scalarMult(a, h));
    return left.x == right.x && left.y == right.y;
  } catch (_) {
    return false;
  }
}

final BigInt _p = BigInt.two.pow(255) - BigInt.from(19);
final BigInt _l = BigInt.two.pow(252) +
    BigInt.parse('27742317777372353535851937790883648493');
final BigInt _d = (-BigInt.from(121665) *
        BigInt.from(121666).modInverse(_p)) %
    _p;
final BigInt _i = BigInt.two.modPow((_p - BigInt.one) ~/ BigInt.from(4), _p);

class _Point {
  const _Point(this.x, this.y);
  final BigInt x;
  final BigInt y;
}

final _Point _base = () {
  final y = BigInt.from(4) * BigInt.from(5).modInverse(_p) % _p;
  return _Point(_recoverX(y, false), y);
}();

BigInt _recoverX(BigInt y, bool sign) {
  final yy = y * y % _p;
  final xx = (yy - BigInt.one) *
      (_d * yy + BigInt.one).modInverse(_p) %
      _p;
  var x = xx.modPow((_p + BigInt.from(3)) ~/ BigInt.from(8), _p);
  if ((x * x - xx) % _p != BigInt.zero) x = x * _i % _p;
  if ((x * x - xx) % _p != BigInt.zero) {
    throw const FormatException('point not on curve');
  }
  if (x.isOdd != sign) x = _p - x;
  return x;
}

_Point _decodePoint(List<int> bytes) {
  final bits = _leToInt(bytes);
  final sign = bits >> 255 != BigInt.zero;
  final y = bits & (BigInt.two.pow(255) - BigInt.one);
  if (y >= _p) throw const FormatException('y out of range');
  return _Point(_recoverX(y, sign), y);
}

_Point _add(_Point a, _Point b) {
  final t = _d * a.x % _p * b.x % _p * a.y % _p * b.y % _p;
  final x = (a.x * b.y + b.x * a.y) *
      (BigInt.one + t).modInverse(_p) %
      _p;
  final y = (a.y * b.y + a.x * b.x) *
      (BigInt.one - t).modInverse(_p) %
      _p;
  return _Point(x, y);
}

_Point _scalarMult(_Point point, BigInt scalar) {
  var result = _Point(BigInt.zero, BigInt.one);
  var addend = point;
  var k = scalar;
  while (k > BigInt.zero) {
    if (k.isOdd) result = _add(result, addend);
    addend = _add(addend, addend);
    k >>= 1;
  }
  return result;
}

BigInt _leToInt(List<int> bytes) {
  var value = BigInt.zero;
  for (var i = bytes.length - 1; i >= 0; i--) {
    value = (value << 8) | BigInt.from(bytes[i] & 0xff);
  }
  return value;
}

/// Hex helpers for manifest fields.
Uint8List? hexToBytes(String hex) {
  final clean = hex.trim().toLowerCase();
  if (clean.length.isOdd || !RegExp(r'^[0-9a-f]*$').hasMatch(clean)) {
    return null;
  }
  return Uint8List.fromList([
    for (var i = 0; i < clean.length; i += 2)
      int.parse(clean.substring(i, i + 2), radix: 16),
  ]);
}
