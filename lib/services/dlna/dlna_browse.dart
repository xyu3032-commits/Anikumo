import 'dart:convert';

import 'package:path/path.dart' as p;

import 'package:anikumo/services/dlna/dlna_content_directory.dart';

/// B320 #2: pure helpers for the DLNA virtual tree. Object IDs are
/// short URL-safe tokens so renderers never see raw file paths:
/// `0` (root), `lib` (local video library), `dl` (downloads),
/// `d:<base64url(path)>` (folder) and `f:<base64url(path)>` (file).

const String kDlnaRootObjectId = '0';
const String kDlnaLibraryObjectId = 'lib';
const String kDlnaDownloadsObjectId = 'dl';
const String _folderPrefix = 'd:';
const String _filePrefix = 'f:';

/// Paths the current DLNA session is allowed to expose. Read-only:
/// only registered library folders, imported files and the existing
/// download directory are reachable.
class DlnaAllowedRoots {
  const DlnaAllowedRoots({
    this.folders = const [],
    this.importedFiles = const [],
    this.downloadsDirectory = '',
  });

  final List<String> folders;
  final List<String> importedFiles;
  final String downloadsDirectory;

  Iterable<String> get directories sync* {
    yield* folders;
    if (downloadsDirectory.isNotEmpty) yield downloadsDirectory;
  }

  bool allowsDirectory(String path) {
    final norm = p.normalize(p.absolute(path));
    for (final root in directories) {
      if (root.isNotEmpty && isPathInsideRoot(root, norm)) return true;
    }
    return false;
  }

  bool allowsFile(String path) {
    final norm = p.normalize(p.absolute(path));
    for (final imported in importedFiles) {
      if (p.equals(p.normalize(p.absolute(imported)), norm)) return true;
    }
    for (final root in directories) {
      if (root.isNotEmpty && isPathInsideRoot(root, norm)) return true;
    }
    return false;
  }
}

String dlnaFolderObjectId(String path) =>
    '$_folderPrefix${base64Url.encode(utf8.encode(path))}';

String dlnaFileObjectId(String path) =>
    '$_filePrefix${base64Url.encode(utf8.encode(path))}';

String _decodePrefixedId(String id, String prefix) {
  if (!id.startsWith(prefix)) return '';
  final encoded = id.substring(prefix.length);
  if (encoded.isEmpty) return '';
  try {
    final bytes = base64Url.decode(base64Url.normalize(encoded));
    final decoded = utf8.decode(bytes);
    if (decoded.isEmpty || decoded.contains('\u0000')) return '';
    return decoded;
  } catch (_) {
    return '';
  }
}

String? dlnaPathFromFolderId(String id) {
  final path = _decodePrefixedId(id, _folderPrefix);
  return path.isEmpty ? null : path;
}

String? dlnaPathFromFileId(String id) {
  final path = _decodePrefixedId(id, _filePrefix);
  return path.isEmpty ? null : path;
}

bool isDlnaFolderObjectId(String id) => id.startsWith(_folderPrefix);

bool isDlnaFileObjectId(String id) => id.startsWith(_filePrefix);

String dlnaMediaUrl(String baseUrl, String path) {
  final base = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  return '$base/media/${Uri.encodeComponent(dlnaFileObjectId(path))}';
}

/// One directory child discovered while browsing a folder.
class DlnaDirEntry {
  const DlnaDirEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    this.size = 0,
  });

  final String path;
  final String name;
  final bool isDirectory;
  final int size;
}

/// Directories first, then case-insensitive name order, so TVs show a
/// stable folder-then-video listing.
List<DlnaDirEntry> sortDlnaEntries(Iterable<DlnaDirEntry> entries) {
  final list = entries.toList()
    ..sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return list;
}

/// Builds DIDL-Lite entries for one folder listing.
List<DlnaDidlEntry> buildDlnaListingDidl({
  required String parentId,
  required String baseUrl,
  required Iterable<DlnaDirEntry> entries,
}) {
  final sorted = sortDlnaEntries(entries);
  return [
    for (final entry in sorted)
      if (entry.isDirectory)
        DlnaDidlEntry(
          id: dlnaFolderObjectId(entry.path),
          parentId: parentId,
          title: entry.name,
          isContainer: true,
        )
      else
        DlnaDidlEntry(
          id: dlnaFileObjectId(entry.path),
          parentId: parentId,
          title: entry.name,
          url: dlnaMediaUrl(baseUrl, entry.path),
          mimeType: dlnaMimeTypeForPath(entry.path),
          size: entry.size,
        ),
  ];
}
