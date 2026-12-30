import 'dart:convert';

/// B382 (#15): WebDAV incremental sync planning.
/// A small manifest (path -> hash/size) lives beside
/// the synced bundles; unchanged entries skip transfer
/// entirely. A missing or corrupt manifest means
/// "unknown" — callers fall back to the full flow and
/// say so, never guess.

typedef ManifestEntry = ({String hash, int size});

Map<String, ManifestEntry>? decodeManifest(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return null;
    final entries = decoded['entries'];
    if (entries is! Map) return null;
    final result = <String, ManifestEntry>{};
    for (final entry in entries.entries) {
      final value = entry.value;
      if (value is! Map || value['hash'] is! String) return null;
      result[entry.key.toString()] = (
        hash: value['hash'] as String,
        size: value['size'] is int ? value['size'] as int : 0,
      );
    }
    return result;
  } catch (_) {
    return null;
  }
}

String encodeManifest(Map<String, ManifestEntry> entries) => jsonEncode({
  'version': 1,
  'entries': {
    for (final e in entries.entries)
      e.key: {'hash': e.value.hash, 'size': e.value.size},
  },
});

typedef ManifestDiff = ({
  List<String> upload,
  List<String> unchanged,
  List<String> remoteOnly,
  bool fallbackFull,
});

/// Diffs local entries against the remote manifest.
/// [remote] null (missing/corrupt) => everything is
/// planned for upload with [ManifestDiff.fallbackFull]
/// set so the UI can disclose the full-sync fallback.
ManifestDiff diffManifest(
  Map<String, ManifestEntry> local,
  Map<String, ManifestEntry>? remote,
) {
  if (remote == null) {
    return (
      upload: local.keys.toList()..sort(),
      unchanged: const [],
      remoteOnly: const [],
      fallbackFull: true,
    );
  }
  final upload = <String>[];
  final unchanged = <String>[];
  for (final entry in local.entries) {
    final other = remote[entry.key];
    if (other != null && other.hash == entry.value.hash) {
      unchanged.add(entry.key);
    } else {
      upload.add(entry.key);
    }
  }
  return (
    upload: upload..sort(),
    unchanged: unchanged..sort(),
    remoteOnly: [
      for (final key in remote.keys)
        if (!local.containsKey(key)) key,
    ]..sort(),
    fallbackFull: false,
  );
}
