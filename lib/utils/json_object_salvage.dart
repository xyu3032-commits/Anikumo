import 'dart:convert';

/// B379: per-entry salvage for rule/source files.
///
/// A rule file is usually a JSON array of objects. One
/// entry with a syntax error (a stray comma, a truncated
/// paste) makes the whole-file `jsonDecode` throw, and
/// every good entry in the file is lost with it. This
/// scanner splits the text into its top-level balanced
/// `{...}` segments (string- and escape-aware) so callers
/// can decode each entry on its own: the bad one lands in
/// the failures, the rest still import.
///
/// Only used as a fallback after the strict whole-file
/// decode has already failed, so well-formed files keep
/// their exact previous behavior.
class SalvagedJsonObject {
  const SalvagedJsonObject(this.text, this.map);

  /// The raw balanced `{...}` segment.
  final String text;

  /// Strict decode of [text], or null when this entry is
  /// the broken one (callers may still try looser passes
  /// on [text] before giving up on it).
  final Map<String, dynamic>? map;
}

const _wrapperKeys = ['sources', 'bookSources', 'data', 'list', 'items'];

List<SalvagedJsonObject> salvageJsonObjects(String input) {
  final segments = _topLevelObjectSegments(input);
  if (segments.isEmpty) return const [];
  // A lone wrapper object ({"sources": [...one bad entry...]})
  // fails strict decode as a whole; when it carries a known
  // wrapper key, salvage the entries inside it instead of
  // reporting the wrapper as one broken entry. A lone plain
  // entry is NOT recursed into — its nested rule objects are
  // not entries and must not be salvaged as fake ones.
  if (segments.length == 1 && _tryDecodeMap(segments.single) == null) {
    final only = segments.single;
    final head = only.length > 512 ? only.substring(0, 512) : only;
    if (_wrapperKeys.any((key) => head.contains('"$key"'))) {
      final inner = salvageJsonObjects(only.substring(1, only.length - 1));
      if (inner.isNotEmpty) return inner;
    }
  }
  return [
    for (final segment in segments)
      SalvagedJsonObject(segment, _tryDecodeMap(segment)),
  ];
}

Map<String, dynamic>? _tryDecodeMap(String text) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map) return decoded.cast<String, dynamic>();
  } catch (_) {}
  return null;
}

/// Balanced top-level `{...}` substrings, in order. Braces
/// inside string literals do not count; an unterminated
/// tail segment (truncated file) is dropped rather than
/// guessed at.
List<String> _topLevelObjectSegments(String input) {
  final segments = <String>[];
  var depth = 0;
  var start = -1;
  var inString = false;
  var escaped = false;
  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == '\\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == '{') {
      if (depth == 0) start = i;
      depth++;
    } else if (ch == '}') {
      if (depth == 0) continue;
      depth--;
      if (depth == 0 && start >= 0) {
        segments.add(input.substring(start, i + 1));
        start = -1;
      }
    }
  }
  return segments;
}
