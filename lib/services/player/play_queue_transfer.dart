import 'dart:convert';

import 'package:anikumo/services/player/play_queue.dart';

/// Batch 285 (#21): play-queue import/export codec.
///
/// Export wraps the queue in a small envelope so a
/// pasted blob can be told apart from random JSON;
/// import accepts the envelope AND the bare list (the
/// persisted [PlayQueue] format), so a queue copied
/// out of either shape round-trips. All functions are
/// pure — the sheet does clipboard/storage around them.
abstract final class PlayQueueTransfer {
  static const String envelopeKind = 'playQueue';
  static const int envelopeVersion = 1;

  static String encodeExport(List<PlayQueueEntry> entries) =>
      const JsonEncoder.withIndent('  ').convert({
        'app': 'anikumo',
        'kind': envelopeKind,
        'version': envelopeVersion,
        'items': [for (final e in entries) e.toJson()],
      });

  /// Why an import failed, mapped to user-facing copy
  /// by the caller.
  static QueueImportResult decodeImport(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const QueueImportResult.failure(QueueImportError.empty);
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const QueueImportResult.failure(QueueImportError.notJson);
    }
    final List<dynamic> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map) {
      if (decoded['kind'] != envelopeKind || decoded['items'] is! List) {
        return const QueueImportResult.failure(QueueImportError.badFormat);
      }
      items = decoded['items'] as List<dynamic>;
    } else {
      return const QueueImportResult.failure(QueueImportError.badFormat);
    }
    final entries = [
      for (final item in items) ?PlayQueueEntry.fromJson(item),
    ];
    if (entries.isEmpty) {
      return const QueueImportResult.failure(
        QueueImportError.noValidEntries,
      );
    }
    return QueueImportResult.success(entries);
  }

  /// Combines [imported] into [existing]. Replace
  /// takes the imported list as-is; append keeps the
  /// existing order, moves re-imported duplicates to
  /// the end (same rule as [PlayQueue.add]) and caps
  /// the result at [PlayQueue.maxEntries], dropping
  /// the oldest.
  static List<PlayQueueEntry> mergeImport({
    required List<PlayQueueEntry> existing,
    required List<PlayQueueEntry> imported,
    required bool replace,
  }) {
    if (replace) {
      return imported.length > PlayQueue.maxEntries
          ? imported.sublist(imported.length - PlayQueue.maxEntries)
          : List.of(imported);
    }
    final merged = [
      for (final e in existing)
        if (!imported.any((i) => i.sameTarget(e))) e,
      ...imported,
    ];
    return merged.length > PlayQueue.maxEntries
        ? merged.sublist(merged.length - PlayQueue.maxEntries)
        : merged;
  }
}

enum QueueImportError { empty, notJson, badFormat, noValidEntries }

class QueueImportResult {
  final List<PlayQueueEntry> entries;
  final QueueImportError? error;

  const QueueImportResult.success(this.entries) : error = null;

  const QueueImportResult.failure(this.error) : entries = const [];

  bool get isSuccess => error == null;
}
