import 'dart:convert';

/// Batch 358 (#38): collect-group share codes.
///
/// A group travels as one self-contained text code
/// (prefix + base64url JSON) — no server, no account.
/// The payload carries the group name/color and its
/// anime items (bangumi id, title, collect type).
/// Import is preview-first and merge-only: existing
/// collectibles keep their local type, missing ones
/// are added, and the group is created fresh (a name
/// clash gets a suffix, never an overwrite).
const String kCollectSharePrefix = 'ANIKUMO-GROUP1.';

class ShareGroupItem {
  const ShareGroupItem({
    required this.bangumiId,
    required this.title,
    required this.type,
  });

  final int bangumiId;
  final String title;

  /// CollectType value 1..5 (clamped on decode).
  final int type;

  Map<String, Object?> toJson() => {'id': bangumiId, 't': title, 'y': type};
}

class ShareGroupPayload {
  const ShareGroupPayload({
    required this.name,
    required this.colorValue,
    required this.items,
  });

  final String name;
  final int colorValue;
  final List<ShareGroupItem> items;
}

String encodeCollectShareCode(ShareGroupPayload payload) {
  final json = jsonEncode({
    'v': 1,
    'name': payload.name,
    'color': payload.colorValue,
    'items': [for (final i in payload.items) i.toJson()],
  });
  return kCollectSharePrefix +
      base64Url.encode(utf8.encode(json)).replaceAll('=', '');
}

/// Null on anything that is not a well-formed code:
/// wrong prefix, bad base64, bad JSON, empty name, or
/// no valid items. Duplicate ids keep the first row;
/// types clamp into 1..5 (default 2 想看）.
ShareGroupPayload? decodeCollectShareCode(String raw) {
  final text = raw.trim();
  if (!text.startsWith(kCollectSharePrefix)) return null;
  var body = text.substring(kCollectSharePrefix.length).trim();
  if (body.isEmpty) return null;
  // Tolerate whitespace/newlines from chat copy-paste.
  body = body.replaceAll(RegExp(r'\s+'), '');
  final padded = body.padRight((body.length + 3) ~/ 4 * 4, '=');
  try {
    final decoded = jsonDecode(utf8.decode(base64Url.decode(padded)));
    if (decoded is! Map) return null;
    final name = decoded['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    final seen = <int>{};
    final items = <ShareGroupItem>[];
    final rawItems = decoded['items'];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final id = entry['id'] is num
            ? (entry['id'] as num).toInt()
            : int.tryParse('${entry['id']}') ?? 0;
        if (id <= 0 || !seen.add(id)) continue;
        final typeRaw = entry['y'] is num ? (entry['y'] as num).toInt() : 2;
        items.add(
          ShareGroupItem(
            bangumiId: id,
            title: entry['t']?.toString().trim() ?? '',
            type: typeRaw.clamp(1, 5),
          ),
        );
      }
    }
    if (items.isEmpty) return null;
    return ShareGroupPayload(
      name: name,
      colorValue: decoded['color'] is num
          ? (decoded['color'] as num).toInt()
          : 0xFFDCBFA0,
      items: items,
    );
  } catch (_) {
    return null;
  }
}

/// Import preview split against the local library:
/// which items already exist (kept as-is) and which
/// would be newly added. Pure.
({List<ShareGroupItem> existing, List<ShareGroupItem> missing})
splitShareImport(ShareGroupPayload payload, Set<int> localBangumiIds) {
  final existing = <ShareGroupItem>[];
  final missing = <ShareGroupItem>[];
  for (final item in payload.items) {
    (localBangumiIds.contains(item.bangumiId) ? existing : missing).add(item);
  }
  return (existing: existing, missing: missing);
}

/// A group name that does not clash locally: the name
/// itself, else 'name (2)', 'name (3)', …
String uniqueGroupName(String name, Iterable<String> taken) {
  final used = taken.toSet();
  if (!used.contains(name)) return name;
  for (var i = 2; ; i++) {
    final candidate = '$name ($i)';
    if (!used.contains(candidate)) return candidate;
  }
}

/// QR codes stay scannable only while short; longer
/// groups travel as copyable text instead.
bool shareCodeFitsQr(String code) => code.length <= 1200;
