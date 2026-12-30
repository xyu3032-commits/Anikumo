import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/library/list_collab.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B394 (#27): persistence + transport for list collab;
/// the pure document/merge model lives in
/// list_collab.dart.
abstract final class ListCollabStore {
  static Map<String, CollabListState> _loadAll() {
    final raw = readSettingOrDefault(SettingsKeys.listCollabJson);
    if (raw.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          e.key.toString(): CollabListState.fromJson(e.value),
      };
    } catch (_) {
      return {};
    }
  }

  static CollabListState stateFor(String listId) =>
      _loadAll()[listId] ?? const CollabListState();

  static Future<void> saveState(String listId, CollabListState state) async {
    final all = _loadAll();
    // B396 (#8): a different sync address is a
    // different document. The old address's baseline
    // (baseIds / remote stamp) must not carry over —
    // merging against it would invent removals and
    // conflicts on the new document. Reset and let
    // the next pull re-baseline from scratch.
    final previous = all[listId];
    if (previous != null && previous.url != state.url) {
      state = CollabListState(url: state.url);
    }
    all[listId] = state;
    await GStorage.putSetting(
      SettingsKeys.listCollabJson,
      jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
    );
  }

  static Dio _dio() => Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      responseType: ResponseType.plain,
      followRedirects: true,
      maxRedirects: 3,
      validateStatus: (s) => s != null && s < 300,
    ),
  );

  /// GET the remote document and three-way merge it
  /// into [localIds]. Caller persists [merge.mergedIds]
  /// and then calls [markSynced]. [fetch] injectable.
  static Future<CollabSyncOutcome> pull({
    required String listId,
    required List<int> localIds,
    Future<String> Function(String url)? fetch,
  }) async {
    final state = stateFor(listId);
    if (state.url.isEmpty) {
      return const CollabSyncOutcome(CollabSyncStatus.noUrl);
    }
    final url = normalizeCollabUrl(state.url);
    if (url == null) {
      return const CollabSyncOutcome(CollabSyncStatus.badUrl);
    }
    final String body;
    try {
      body =
          await (fetch ??
              (u) async => (await _dio().get<String>(u)).data ?? '')(url);
    } catch (_) {
      return const CollabSyncOutcome(CollabSyncStatus.fetchFailed);
    }
    final doc = CollabListDoc.decode(body);
    if (doc == null) {
      return const CollabSyncOutcome(CollabSyncStatus.badDocument);
    }
    final merge = mergeCollabIds(
      base: state.baseIds,
      local: localIds,
      remote: doc.bangumiIds,
    );
    return CollabSyncOutcome(CollabSyncStatus.ok, merge: merge, doc: doc);
  }

  /// PUT the local document. Refuses (conflict) when
  /// the remote document moved since the base snapshot
  /// and local also changed — pull/merge first.
  /// [fetch]/[send] injectable for tests.
  static Future<CollabSyncOutcome> push({
    required String listId,
    required String name,
    required List<int> localIds,
    Future<String> Function(String url)? fetch,
    Future<void> Function(String url, String body)? send,
    int? nowMs,
  }) async {
    final state = stateFor(listId);
    if (state.url.isEmpty) {
      return const CollabSyncOutcome(CollabSyncStatus.noUrl);
    }
    final url = normalizeCollabUrl(state.url);
    if (url == null) {
      return const CollabSyncOutcome(CollabSyncStatus.badUrl);
    }
    // B396 (#8): the pre-push GET decides whether
    // overwriting is safe. A failed GET (network,
    // HTTP error) or a non-empty body that is not a
    // list document means "unknown remote" — stop
    // and report, never PUT over it blind. Only a
    // successful GET with an empty body counts as a
    // fresh address that may receive a first push.
    CollabListDoc? remote;
    final String body;
    try {
      body =
          await (fetch ??
              (u) async => (await _dio().get<String>(u)).data ?? '')(url);
    } catch (_) {
      return const CollabSyncOutcome(CollabSyncStatus.fetchFailed);
    }
    if (body.trim().isNotEmpty) {
      remote = CollabListDoc.decode(body);
      if (remote == null) {
        return const CollabSyncOutcome(CollabSyncStatus.badDocument);
      }
    }
    if (remote != null &&
        remote.updatedMs > state.remoteUpdatedMs &&
        !collabSameIds(state.baseIds, localIds) &&
        !collabSameIds(remote.bangumiIds, localIds)) {
      return CollabSyncOutcome(CollabSyncStatus.conflict, doc: remote);
    }
    final doc = CollabListDoc(
      listId: listId,
      name: name,
      bangumiIds: localIds,
      updatedMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    try {
      await (send ??
          (u, b) async {
            await _dio().put<String>(
              u,
              data: b,
              options: Options(contentType: 'application/json'),
            );
          })(url, doc.encode());
    } catch (_) {
      return const CollabSyncOutcome(CollabSyncStatus.fetchFailed);
    }
    await markSynced(listId, doc.bangumiIds, doc.updatedMs);
    return CollabSyncOutcome(CollabSyncStatus.ok, doc: doc);
  }

  static Future<void> markSynced(
    String listId,
    List<int> baseIds,
    int remoteUpdatedMs,
  ) async {
    final state = stateFor(listId);
    await saveState(
      listId,
      state.copyWith(
        baseIds: baseIds,
        remoteUpdatedMs: remoteUpdatedMs,
        lastSyncMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}
