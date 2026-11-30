import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_module.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/request/core/dio_factory.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/sync/anilist_list_sync.dart';
import 'package:anikumo/utils/async_serial_queue.dart';

/// Batch 288 (#15): AniList 清单同步 — the IO half.
///
/// Connection model: AniList issues no shared/public
/// client id an app could ship, so — like the Bangumi
/// token and the OpenSubtitles key — the user brings
/// their own access token (created via their own
/// AniList developer client) and pastes it in the sync
/// settings; the token is verified against the Viewer
/// query before it is stored. An OAuth redirect flow
/// would still need that same per-user client, so the
/// paste flow is the whole connection story, not a
/// degraded one.
///
/// Import resolves each AniList entry to a Bangumi
/// subject by title search (the local collectibles box
/// is keyed by Bangumi id; an entry that matches
/// nothing is counted and skipped, never stored under
/// a fabricated id). Export only pushes entries the
/// import recorded in the link table.
///
/// NOT verified against a real AniList account: this
/// environment has no AniList credentials, so the
/// GraphQL calls follow AniList's public API schema
/// and the pure logic is unit-tested, but the live
/// round-trip awaits a real-account check.
class AnilistSyncService extends ChangeNotifier {
  AnilistSyncService._internal();
  static final AnilistSyncService _instance = AnilistSyncService._internal();
  factory AnilistSyncService() => _instance;

  static const String _endpoint = 'https://graphql.anilist.co';

  /// Import processes at most this many list entries —
  /// each unresolved entry costs Bangumi searches, and
  /// the minimal loop stays bounded; the report says
  /// when a list was truncated.
  static const int importEntryCap = 300;

  final _operations = AsyncSerialQueue();

  String _username = '';
  String get username => _username;
  int _userId = 0;

  String? _verifiedToken;
  bool get connected =>
      _verifiedToken != null && _verifiedToken == _configuredToken;

  bool _isConnecting = false;
  bool get isConnecting => _isConnecting;

  String? _lastError;
  String? get lastError => _lastError;

  String get _configuredToken =>
      GStorage.getSetting(SettingsKeys.anilistAccessToken).trim();

  static String describeError(Object error) {
    if (error is AnilistApiException) return error.message;
    if (error is StateError) return error.message;
    return S.t('AniList 操作失败，请稍后重试');
  }

  Future<void> ping() => _operations.run(_connectConfiguredToken);

  Future<void> _connectConfiguredToken() async {
    final token = _configuredToken;
    if (token.isEmpty) {
      _verifiedToken = null;
      _username = '';
      _userId = 0;
      notifyListeners();
      return;
    }
    _isConnecting = true;
    _lastError = null;
    notifyListeners();
    try {
      final viewer = await _fetchViewer(token);
      _verifiedToken = token;
      _username = viewer.$2;
      _userId = viewer.$1;
    } catch (e) {
      _verifiedToken = null;
      _username = '';
      _userId = 0;
      _lastError = describeError(e);
      AnikumoLogger().w('AniList: connection failed', error: e);
      rethrow;
    } finally {
      _isConnecting = false;
      notifyListeners();
    }
  }

  /// Validates a draft token before storing it (the
  /// Bangumi page's save semantics).
  Future<void> saveToken(String value) {
    return _operations.run(() async {
      final token = value.trim();
      if (token.isEmpty) {
        throw StateError(S.t('请填写 Access Token'));
      }
      _isConnecting = true;
      notifyListeners();
      try {
        final viewer = await _fetchViewer(token);
        await GStorage.putSetting(SettingsKeys.anilistAccessToken, token);
        _verifiedToken = token;
        _username = viewer.$2;
        _userId = viewer.$1;
        _lastError = null;
      } catch (e) {
        if (token == _configuredToken) {
          _verifiedToken = null;
          _username = '';
          _userId = 0;
          _lastError = describeError(e);
        }
        rethrow;
      } finally {
        _isConnecting = false;
        notifyListeners();
      }
    });
  }

  Future<void> disconnect() {
    return _operations.run(() async {
      await GStorage.putSetting(SettingsKeys.anilistAccessToken, '');
      _verifiedToken = null;
      _username = '';
      _userId = 0;
      _lastError = null;
      notifyListeners();
    });
  }

  Future<(int, String)> _fetchViewer(String token) async {
    final json = await _graphql(
      token,
      r'''query { Viewer { id name } }''',
      const {},
    );
    final viewer = json['data'] is Map ? (json['data'] as Map)['Viewer'] : null;
    final id = viewer is Map && viewer['id'] is num
        ? (viewer['id'] as num).toInt()
        : 0;
    final name = viewer is Map ? (viewer['name']?.toString() ?? '') : '';
    if (id == 0 || name.isEmpty) {
      throw const AnilistApiException('AniList 用户信息不完整');
    }
    return (id, name);
  }

  Future<Map<String, dynamic>> _graphql(
    String token,
    String query,
    Map<String, dynamic> variables,
  ) async {
    try {
      final response = await DioFactory.apiDio.post(
        _endpoint,
        data: {'query': query, 'variables': variables},
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
        ),
      );
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw const AnilistApiException('AniList 返回格式异常');
      }
      final errors = data['errors'];
      if (errors is List && errors.isNotEmpty) {
        final first = errors.first;
        final message = first is Map
            ? (first['message']?.toString() ?? '')
            : '';
        throw AnilistApiException(
          message.isEmpty ? 'AniList 请求被拒绝' : 'AniList：$message',
        );
      }
      return data;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401) {
        throw const AnilistApiException(
          'AniList 令牌无效或已过期，请重新获取后粘贴',
        );
      }
      if (code == 429) {
        throw const AnilistApiException('AniList 请求过于频繁，请稍后重试');
      }
      throw AnilistApiException(
        code != null ? 'AniList 请求失败（HTTP $code）' : 'AniList 网络请求失败',
      );
    }
  }

  Future<void> _ensureConnected() async {
    if (!connected) await _connectConfiguredToken();
    if (!connected) {
      throw StateError(S.t('请先连接 AniList 账号'));
    }
  }

  /// Imports the AniList anime list into the local
  /// collectibles. Returns a human-readable summary.
  Future<String> importList({
    void Function(String message, int current, int total)? onProgress,
  }) {
    return _operations.run(() async {
      await _ensureConnected();
      final token = _configuredToken;
      onProgress?.call(S.t('正在拉取 AniList 清单'), 0, 0);
      final json = await _graphql(
        token,
        r'''query ($userId: Int) {
          MediaListCollection(userId: $userId, type: ANIME) {
            lists {
              entries {
                id
                status
                media {
                  id
                  title { romaji english native }
                }
              }
            }
          }
        }''',
        {'userId': _userId},
      );
      final allEntries = parseAnilistCollection(json);
      final truncated = allEntries.length > importEntryCap;
      final entries = allEntries.take(importEntryCap).toList();

      // Resolve media ids to Bangumi subjects by title.
      final bangumiIdByMediaId = <int, int>{};
      final itemByBangumiId = <int, BangumiItem>{};
      var processed = 0;
      for (final entry in entries) {
        processed++;
        onProgress?.call(
          S.t('正在匹配条目'),
          processed,
          entries.length,
        );
        if (anilistStatusToLocalType(entry.status) ==
            CollectType.none.value) {
          continue;
        }
        final match = await _matchBangumi(entry);
        if (match != null) {
          bangumiIdByMediaId[entry.mediaId] = match.id;
          itemByBangumiId[match.id] = match;
        }
      }

      final localTypes = {
        for (final c in GStorage.collectibles.values)
          c.bangumiItem.id: c.type,
      };
      final actions = planAnilistImport(
        entries: entries,
        bangumiIdByMediaId: bangumiIdByMediaId,
        localTypeByBangumiId: localTypes,
      );

      final links = decodeAnilistLinks(
        GStorage.getSetting(SettingsKeys.anilistLinksJson),
      );
      var upserts = 0;
      for (final action in actions) {
        if (action.kind == AnilistImportActionKind.upsert) {
          final item = itemByBangumiId[action.bangumiId]!;
          await GStorage.putCollectible(
            CollectedBangumi(item, DateTime.now(), action.localType),
          );
          await GStorage.appendCollectChange(
            bangumiId: action.bangumiId,
            action: localTypes.containsKey(action.bangumiId) ? 2 : 1,
            type: action.localType,
          );
          upserts++;
        }
        links[action.bangumiId] = AnilistLink(
          mediaId: action.entry.mediaId,
          entryId: action.entry.entryId,
          status: localTypeToAnilistStatus(action.localType) ?? '',
        );
      }
      await GStorage.putSetting(
        SettingsKeys.anilistLinksJson,
        encodeAnilistLinks(links),
      );

      final matched = bangumiIdByMediaId.length;
      final unmatched = entries
          .where(
            (e) =>
                anilistStatusToLocalType(e.status) !=
                    CollectType.none.value &&
                !bangumiIdByMediaId.containsKey(e.mediaId),
          )
          .length;
      final summary = StringBuffer(
        S.f('导入完成：更新 {} 条，新增链接 {} 条，未能匹配 {} 条', [
          upserts,
          actions.length - upserts,
          unmatched,
        ]),
      );
      if (truncated) {
        summary.write(S.f('；清单超过 {} 条，本次只处理前 {} 条', [
          importEntryCap,
          importEntryCap,
        ]));
      }
      if (matched == 0 && entries.isNotEmpty) {
        summary.write(S.t('（标题与 Bangumi 条目对不上时不会导入）'));
      }
      return summary.toString();
    });
  }

  /// Title-matches one AniList entry against Bangumi
  /// search: the first candidate title (native →
  /// romaji → english) with a result whose normalized
  /// name or Chinese name equals the normalized
  /// candidate wins. Strict equality on purpose — a
  /// loose match would shelve the wrong show.
  Future<BangumiItem?> _matchBangumi(AnilistListEntry entry) async {
    for (final candidate in entry.titleCandidates) {
      try {
        final page = await BangumiApi.bangumiSearch(candidate, limit: 10);
        if (page == null) continue;
        final wanted = normalizeAnilistTitle(candidate);
        for (final item in page.items) {
          if (normalizeAnilistTitle(item.name) == wanted ||
              normalizeAnilistTitle(item.nameCn) == wanted) {
            return item;
          }
        }
      } catch (e) {
        AnikumoLogger().w('AniList import: title search failed', error: e);
      }
    }
    return null;
  }

  /// Pushes local status changes for linked entries
  /// back to AniList. Returns a summary.
  Future<String> exportList({
    void Function(String message, int current, int total)? onProgress,
  }) {
    return _operations.run(() async {
      await _ensureConnected();
      final token = _configuredToken;
      final links = decodeAnilistLinks(
        GStorage.getSetting(SettingsKeys.anilistLinksJson),
      );
      if (links.isEmpty) {
        return S.t('还没有可导出的条目：先从 AniList 导入一次，导出只会同步导入过的条目');
      }
      final localTypes = {
        for (final c in GStorage.collectibles.values)
          c.bangumiItem.id: c.type,
      };
      final pushes = planAnilistExport(
        links: links,
        localTypeByBangumiId: localTypes,
      );
      var done = 0;
      for (final push in pushes) {
        done++;
        onProgress?.call(S.t('正在同步到 AniList'), done, pushes.length);
        if (push.isDelete) {
          await _graphql(
            token,
            r'''mutation ($id: Int) {
              DeleteMediaListEntry(id: $id) { deleted }
            }''',
            {'id': push.entryId},
          );
          links.remove(push.bangumiId);
        } else {
          final json = await _graphql(
            token,
            r'''mutation ($mediaId: Int, $status: MediaListStatus) {
              SaveMediaListEntry(mediaId: $mediaId, status: $status) {
                id
                status
              }
            }''',
            {'mediaId': push.mediaId, 'status': push.status},
          );
          final saved = json['data'] is Map
              ? (json['data'] as Map)['SaveMediaListEntry']
              : null;
          final newEntryId = saved is Map && saved['id'] is num
              ? (saved['id'] as num).toInt()
              : push.entryId;
          links[push.bangumiId] = AnilistLink(
            mediaId: push.mediaId,
            entryId: newEntryId,
            status: push.status,
          );
        }
      }
      await GStorage.putSetting(
        SettingsKeys.anilistLinksJson,
        encodeAnilistLinks(links),
      );
      return pushes.isEmpty
          ? S.t('没有需要同步的变化')
          : S.f('导出完成：已同步 {} 条', [pushes.length]);
    });
  }
}

class AnilistApiException implements Exception {
  const AnilistApiException(this.message);

  final String message;

  @override
  String toString() => message;
}
