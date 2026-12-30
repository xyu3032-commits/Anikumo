import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// B367: shared filesystem-safety helpers for paths that
/// come from files the user imports (offline packs,
/// backups) or from stored records a backup can forge.
/// Pure string checks first (unit-testable), then an
/// async variant that also resolves symlinks.

final RegExp _driveLetter = RegExp(r'^[A-Za-z]:');

/// Whether [segment] is acceptable as ONE path segment
/// identity: non-empty, not `.`/`..`, no `/` or `\`
/// (so never absolute or traversing), no control
/// characters, not a bare Windows drive (`C:`).
///
/// A colon inside the segment (`a:b`, the manga
/// storageKey shape) is fine: ids are never used
/// verbatim on disk — callers pass them through
/// [sanitizePathSegment] first, which maps `:` and
/// other Windows-illegal characters to `_`. Rejecting
/// them here would refuse legitimate ids; sanitizing
/// at the filesystem boundary is the guard. Likewise
/// `...x` / `a..b` are ordinary names, only the exact
/// `..` segment traverses.
bool isSafePathSegment(String segment) {
  if (segment.isEmpty || segment == '.' || segment == '..') {
    return false;
  }
  if (segment.contains('/') || segment.contains(r'\')) return false;
  if (segment.codeUnits.any((c) => c < 0x20 || c == 0x7F)) {
    return false;
  }
  if (RegExp(r'^[A-Za-z]:$').hasMatch(segment)) return false;
  return true;
}

/// Maps an arbitrary id to ONE safe path segment: every
/// character outside `[A-Za-z0-9_.-]` becomes `_`, then
/// any `..` run is flattened so the result can never be
/// a parent reference. Empty input becomes `_`.
String sanitizePathSegment(String segment) {
  var safe = segment.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
  while (safe.contains('..')) {
    safe = safe.replaceAll('..', '__');
  }
  if (safe.isEmpty || safe == '.') return '_';
  return safe;
}

/// B387 (#3): plugin names become one directory segment
/// (`<bangumiId>_<pluginName>`). Separators, NUL and any
/// `..` run are flattened so a forged name (restored
/// backup, offline-pack manifest) can never climb out
/// of the download root; other characters — spaces,
/// dots, CJK — are kept so existing folders keep
/// matching. Shared by the download manager and the
/// offline pack so both derive the same folder.
String sanitizePluginNameSegment(String pluginName) {
  var safe = pluginName
      .replaceAll('/', '_')
      .replaceAll(r'\', '_')
      .replaceAll('\x00', '_');
  while (safe.contains('..')) {
    safe = safe.replaceAll('..', '__');
  }
  safe = safe.trim();
  return safe.isEmpty || safe == '.' ? '_' : safe;
}

String _normalized(String path) => p.normalize(path.replaceAll(r'\', '/'));

bool _looksAbsolute(String path) {
  final slashed = path.replaceAll(r'\', '/');
  return slashed.startsWith('/') || _driveLetter.hasMatch(slashed);
}

/// Whether [target] lies strictly inside [root] after
/// normalization (so `root/../etc` is refused). The root
/// itself only counts when [allowRoot] is true. Relative
/// paths never count as inside an absolute root.
bool isPathWithinRoot(String root, String target, {bool allowRoot = false}) {
  if (root.isEmpty || target.isEmpty) return false;
  if (!_looksAbsolute(root) || !_looksAbsolute(target)) return false;
  final normalizedRoot = _normalized(root);
  final normalizedTarget = _normalized(target);
  if (normalizedTarget == normalizedRoot) return allowRoot;
  return p.isWithin(normalizedRoot, normalizedTarget);
}

/// Whether [target] lies strictly inside any of [roots].
bool isPathWithinAnyRoot(String target, List<String> roots) =>
    roots.any((root) => isPathWithinRoot(root, target));

/// [isPathWithinRoot] plus symlink resolution: the
/// deepest existing ancestor of [target] is resolved and
/// must also land inside the resolved [root], so a
/// planted symlink inside the root cannot redirect a
/// recursive delete or a commit outside it. Falls back
/// to the normalized check when resolution fails.
Future<bool> isPathWithinRootResolved(
  String root,
  String target, {
  bool allowRoot = false,
}) async {
  if (!isPathWithinRoot(root, target, allowRoot: allowRoot)) {
    return false;
  }
  try {
    final resolvedRoot = await Directory(root).resolveSymbolicLinks();
    var probe = _normalized(target);
    while (true) {
      final type = await FileSystemEntity.type(probe, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        final resolved = type == FileSystemEntityType.directory
            ? await Directory(probe).resolveSymbolicLinks()
            : await File(probe).resolveSymbolicLinks();
        // The resolved existing part must stay inside;
        // the not-yet-existing tail was already checked
        // by normalization and contains no links. An
        // existing target that resolves to the root
        // itself (a symlink to the root) is refused
        // unless the caller named the root directly.
        final isTargetItself = probe == _normalized(target);
        return isPathWithinRoot(
          resolvedRoot,
          resolved,
          allowRoot:
              !isTargetItself || _normalized(target) == _normalized(root),
        );
      }
      final parent = p.dirname(probe);
      if (parent == probe) return false;
      probe = parent;
    }
  } catch (_) {
    return isPathWithinRoot(root, target, allowRoot: allowRoot);
  }
}

int _atomicCounter = 0;

/// Writes [bytes] to [file] via a sibling temp file and
/// rename, so a kill mid-write never leaves a truncated
/// file under the final name. The temp name carries a
/// `.tmp-` marker callers can recognize and clean up.
Future<void> atomicWriteBytes(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final tmp = File(
    '${file.path}.tmp-$pid-${_atomicCounter++}-'
    '${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await _renameOver(tmp, file);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}

/// String variant of [atomicWriteBytes].
Future<void> atomicWriteString(File file, String contents) =>
    atomicWriteBytes(file, utf8.encode(contents));

/// Renames [tmp] over [target]; on platforms where
/// rename refuses to replace an existing file
/// (Windows), falls back to delete-then-rename.
Future<void> renameFileOver(File tmp, File target) => _renameOver(tmp, target);

Future<void> _renameOver(File tmp, File target) async {
  try {
    await tmp.rename(target.path);
  } on FileSystemException {
    if (!await target.exists()) rethrow;
    await target.delete();
    await tmp.rename(target.path);
  }
}
