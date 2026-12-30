import 'dart:convert';

import 'package:anikumo/utils/user_url_guard.dart';

/// B394 (#27): collaborative list editing over a
/// user-supplied sync address. The app ships no server:
/// the user points each list at their own http(s) URL
/// that answers GET with the list document and accepts
/// PUT of the same document (any static host / WebDAV-
/// style endpoint the user controls). Credentials in
/// the URL are refused so they never land in settings
/// or logs. Merging is three-way against the last
/// synced base snapshot: additions from both sides are
/// kept, a removal by one side wins unless the other
/// side re-added after the base, and divergent edits
/// are reported as conflicts instead of silently
/// overwriting — push refuses while the remote moved
/// since the base and local also changed.

const int kListCollabMaxBytes = 1024 * 1024;

/// Normalizes a user-typed sync address, or null when
/// it is not a plain http(s) URL without credentials.
String? normalizeCollabUrl(String raw) =>
    // B396 (#10): the shared guard, same credential
    // rule as every subscription surface.
    normalizeUserHttpUrl(raw);

/// The document exchanged with the sync address.
class CollabListDoc {
  const CollabListDoc({
    required this.listId,
    required this.name,
    required this.bangumiIds,
    required this.updatedMs,
  });

  final String listId;
  final String name;
  final List<int> bangumiIds;
  final int updatedMs;

  String encode() => jsonEncode({
    'app': 'anikumo-list-collab',
    'v': 1,
    'listId': listId,
    'name': name,
    'bangumiIds': bangumiIds,
    'updatedMs': updatedMs,
  });

  /// Tolerant decode; null on anything unusable.
  static CollabListDoc? decode(String raw) {
    if (raw.trim().isEmpty || raw.length > kListCollabMaxBytes) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final ids = decoded['bangumiIds'];
      if (ids is! List) return null;
      final seen = <int>{};
      final clean = <int>[];
      for (final value in ids) {
        if (value is num && value > 0 && seen.add(value.toInt())) {
          clean.add(value.toInt());
        }
      }
      final updated = decoded['updatedMs'];
      return CollabListDoc(
        listId: decoded['listId']?.toString() ?? '',
        name: decoded['name']?.toString() ?? '',
        bangumiIds: clean,
        updatedMs: updated is num ? updated.toInt() : 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Outcome of a three-way merge. [conflictIds] are works
/// one side removed while the other side kept/added —
/// they stay in [mergedIds] (keeping is the safe side)
/// and are surfaced to the user, never dropped quietly.
class CollabMergeResult {
  const CollabMergeResult({
    required this.mergedIds,
    required this.addedByRemote,
    required this.removedByRemote,
    required this.conflictIds,
    required this.orderConflict,
  });

  final List<int> mergedIds;
  final List<int> addedByRemote;
  final List<int> removedByRemote;
  final List<int> conflictIds;
  final bool orderConflict;

  bool get hasConflict => conflictIds.isNotEmpty || orderConflict;
}

/// Three-way merge. Pure. Local order is the spine;
/// remote-only additions append in remote order.
CollabMergeResult mergeCollabIds({
  required List<int> base,
  required List<int> local,
  required List<int> remote,
}) {
  final baseSet = base.toSet();
  final localSet = local.toSet();
  final remoteSet = remote.toSet();
  final addedRemote = [
    for (final id in remote)
      if (!baseSet.contains(id) && !localSet.contains(id)) id,
  ];
  final removedRemote = [
    for (final id in base)
      if (!remoteSet.contains(id) && localSet.contains(id)) id,
  ];
  final removedLocal = [
    for (final id in base)
      if (!localSet.contains(id) && remoteSet.contains(id)) id,
  ];
  // A side removing what the other side still holds is
  // only a conflict when the holder also changed the
  // list since base; otherwise the removal is honored.
  final localChanged = !collabSameIds(base, local);
  final remoteChanged = !collabSameIds(base, remote);
  final conflicts = <int>[];
  final drop = <int>{};
  for (final id in removedRemote) {
    if (localChanged && _localTouched(base, local)) {
      conflicts.add(id);
    } else {
      drop.add(id);
    }
  }
  for (final id in removedLocal) {
    if (remoteChanged) conflicts.add(id);
  }
  final merged = [
    for (final id in local)
      if (!drop.contains(id)) id,
    ...addedRemote,
    // Works local removed but remote kept under conflict
    // come back at the end rather than vanishing.
    for (final id in conflicts)
      if (!localSet.contains(id) && !addedRemote.contains(id)) id,
  ];
  final commonLocal = [
    for (final id in local)
      if (remoteSet.contains(id) && baseSet.contains(id)) id,
  ];
  final commonRemote = [
    for (final id in remote)
      if (localSet.contains(id) && baseSet.contains(id)) id,
  ];
  final baseOrder = [
    for (final id in base)
      if (localSet.contains(id) && remoteSet.contains(id)) id,
  ];
  final orderConflict =
      !collabSameIds(commonLocal, baseOrder) &&
      !collabSameIds(commonRemote, baseOrder) &&
      !collabSameIds(commonLocal, commonRemote);
  return CollabMergeResult(
    mergedIds: merged,
    addedByRemote: addedRemote,
    removedByRemote: [
      for (final id in removedRemote)
        if (drop.contains(id)) id,
    ],
    conflictIds: conflicts,
    orderConflict: orderConflict,
  );
}

bool collabSameIds(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _localTouched(List<int> base, List<int> local) =>
    local.any((id) => !base.contains(id)) ||
    base.any((id) => !local.contains(id));

/// Per-list collab state kept locally: address, base
/// snapshot ids and stamps. One settings JSON map.
class CollabListState {
  const CollabListState({
    this.url = '',
    this.baseIds = const [],
    this.lastSyncMs = 0,
    this.remoteUpdatedMs = 0,
  });

  final String url;
  final List<int> baseIds;
  final int lastSyncMs;
  final int remoteUpdatedMs;

  CollabListState copyWith({
    String? url,
    List<int>? baseIds,
    int? lastSyncMs,
    int? remoteUpdatedMs,
  }) => CollabListState(
    url: url ?? this.url,
    baseIds: baseIds ?? this.baseIds,
    lastSyncMs: lastSyncMs ?? this.lastSyncMs,
    remoteUpdatedMs: remoteUpdatedMs ?? this.remoteUpdatedMs,
  );

  Map<String, Object?> toJson() => {
    'url': url,
    'base': baseIds,
    'sync': lastSyncMs,
    'remote': remoteUpdatedMs,
  };

  static CollabListState fromJson(Object? raw) {
    if (raw is! Map) return const CollabListState();
    final base = raw['base'];
    return CollabListState(
      url: raw['url']?.toString() ?? '',
      baseIds: base is List
          ? [
              for (final v in base)
                if (v is num) v.toInt(),
            ]
          : const [],
      lastSyncMs: raw['sync'] is num ? (raw['sync'] as num).toInt() : 0,
      remoteUpdatedMs: raw['remote'] is num
          ? (raw['remote'] as num).toInt()
          : 0,
    );
  }
}

enum CollabSyncStatus { ok, noUrl, badUrl, fetchFailed, badDocument, conflict }

class CollabSyncOutcome {
  const CollabSyncOutcome(this.status, {this.merge, this.doc});
  final CollabSyncStatus status;
  final CollabMergeResult? merge;
  final CollabListDoc? doc;
}
