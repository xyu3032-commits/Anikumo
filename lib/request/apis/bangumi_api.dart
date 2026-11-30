import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/request/clients/bangumi_client.dart';
import 'package:anikumo/request/core/network_exception.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/bangumi/bangumi_relation.dart';
import 'package:anikumo/modules/comments/comment_response.dart';
import 'package:anikumo/modules/characters/characters_response.dart';
import 'package:anikumo/modules/bangumi/episode_item.dart';
import 'package:anikumo/modules/character/character_full_item.dart';
import 'package:anikumo/modules/person/person_full_item.dart';
import 'package:anikumo/modules/staff/staff_response.dart';
import 'package:anikumo/modules/bangumi/bangumi_collection.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/modules/collect/collect_type_mapper.dart';
import 'package:anikumo/services/sync/bangumi_collection_payload.dart';
import 'package:anikumo/modules/bangumi/bangumi_collection_type.dart';
import 'package:anikumo/modules/comments/comment_item.dart';
import 'package:anikumo/utils/search_parser.dart';
import 'package:anikumo/utils/async_rate_limiter.dart';
import 'package:anikumo/utils/transient_retry.dart';

class BangumiSearchPage {
  const BangumiSearchPage({required this.items, required this.rawCount});

  final List<BangumiItem> items;
  final int rawCount;
}

class BangumiApi {
  static final BangumiClient _client = BangumiClient.instance;
  static final AsyncRateLimiter _writeRateLimiter = AsyncRateLimiter(
    const Duration(milliseconds: 250),
  );

  // Batch 51: short in-memory TTL cache for the public,
  // read-only list/info GETs below. Entering the home,
  // timeline or an info page used to refetch everything on
  // every visit, so perceived speed was pure network RTT.
  // Three minutes is short enough that ranks/calendar data
  // cannot go meaningfully stale; failures (empty results)
  // are never cached. Instances are shared with callers,
  // which matches the existing flow (a grid's item instance
  // is already the one the info page mutates).
  static const _ttl = Duration(minutes: 3);
  static final Map<String, (DateTime, Object)> _ttlCache = {};

  static T? _cacheGet<T>(String key) {
    final hit = _ttlCache[key];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.$1) > _ttl) {
      _ttlCache.remove(key);
      return null;
    }
    return hit.$2 as T;
  }

  static void _cachePut(String key, Object value) {
    if (_ttlCache.length >= 48) _ttlCache.clear();
    _ttlCache[key] = (DateTime.now(), value);
  }

  static Future<List<List<BangumiItem>>> getCalendar() async {
    final cached = _cacheGet<List<List<BangumiItem>>>('calendar');
    if (cached != null) return cached;
    List<List<BangumiItem>> bangumiCalendar = [];
    try {
      final jsonData = await _client.get(
        ApiEndpoints.bangumiAPINextDomain + ApiEndpoints.bangumiCalendar,
      );
      for (int i = 1; i <= 7; i++) {
        List<BangumiItem> bangumiList = [];
        final jsonList = jsonData['$i'];
        for (dynamic jsonItem in jsonList) {
          try {
            BangumiItem bangumiItem = BangumiItem.fromJson(jsonItem['subject']);
            bangumiList.add(bangumiItem);
          } catch (_) {}
        }
        bangumiCalendar.add(bangumiList);
      }
    } catch (e) {
      AnikumoLogger().e('Resolve calendar failed', error: e);
    }
    if (bangumiCalendar.any((day) => day.isNotEmpty)) {
      _cachePut('calendar', bangumiCalendar);
    }
    return bangumiCalendar;
  }

  // Official fallback for season switching. Mirror mode uses the cached
  // mirror season-calendar endpoint instead of Bangumi search.
  static Future<List<List<BangumiItem>>> getCalendarBySearch(
    List<String> dateRange,
    int limit,
    int offset,
  ) async {
    List<BangumiItem> bangumiList = [];
    List<List<BangumiItem>> bangumiCalendar = [];
    var params = <String, dynamic>{
      "keyword": "",
      "sort": "rank",
      "filter": {
        "type": [2],
        "tag": ["日本"],
        "air_date": [">=${dateRange[0]}", "<${dateRange[1]}"],
        "rank": [">0", "<=99999"],
        "nsfw": true,
      },
    };
    try {
      final url = ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiRankSearch,
        [limit, offset],
      );
      final jsonData = await _client.post(url, data: params);
      final jsonList = jsonData['data'];
      for (dynamic jsonItem in jsonList) {
        if (jsonItem is Map<String, dynamic>) {
          bangumiList.add(BangumiItem.fromJson(jsonItem));
        }
      }
    } catch (e) {
      AnikumoLogger().e('Resolve bangumi list failed', error: e);
    }
    try {
      for (int weekday = 1; weekday <= 7; weekday++) {
        List<BangumiItem> bangumiDayList = [];
        for (BangumiItem bangumiItem in bangumiList) {
          if (bangumiItem.airWeekday == weekday) {
            bangumiDayList.add(bangumiItem);
          }
        }
        bangumiCalendar.add(bangumiDayList);
      }
    } catch (e) {
      AnikumoLogger().e(
        'Network: fetch bangumi item to calendar failed',
        error: e,
      );
    }
    return bangumiCalendar;
  }

  static String buildBangumiMirrorSeasonCalendarPath(List<String> dateRange) {
    return Uri(
      path: ApiEndpoints.bangumiMirrorSeasonCalendar,
      queryParameters: {'start': dateRange[0], 'end': dateRange[1]},
    ).toString();
  }

  static Future<List<List<BangumiItem>>> getBangumiMirrorSeasonCalendar(
    List<String> dateRange,
  ) async {
    List<List<BangumiItem>> bangumiCalendar = [];
    try {
      final jsonData = await _client.get(
        ApiEndpoints.bangumiMirrorDomain +
            buildBangumiMirrorSeasonCalendarPath(dateRange),
      );
      for (int i = 1; i <= 7; i++) {
        List<BangumiItem> bangumiList = [];
        final jsonList = jsonData['$i'] ?? [];
        for (dynamic jsonItem in jsonList) {
          try {
            final subject = jsonItem is Map<String, dynamic>
                ? jsonItem['subject']
                : null;
            if (subject is Map<String, dynamic>) {
              bangumiList.add(BangumiItem.fromJson(subject));
            }
          } catch (_) {}
        }
        bangumiCalendar.add(bangumiList);
      }
    } catch (e) {
      AnikumoLogger().e(
        'Network: resolve bangumi mirror season calendar failed',
        error: e,
      );
    }
    return bangumiCalendar;
  }

  static Future<List<BangumiItem>> getBangumiList({
    int rank = 2,
    String tag = '',
  }) async {
    final cacheKey = 'list:$rank:$tag';
    final cached = _cacheGet<List<BangumiItem>>(cacheKey);
    if (cached != null) return cached;
    List<BangumiItem> bangumiList = [];
    late Map<String, dynamic> params;
    if (tag == '') {
      params = <String, dynamic>{
        'keyword': '',
        'sort': 'rank',
        "filter": {
          "type": [2],
          "tag": ["日本"],
          "rank": [">$rank", "<=1050"],
          "nsfw": false,
        },
      };
    } else {
      params = <String, dynamic>{
        'keyword': '',
        'sort': 'rank',
        "filter": {
          "type": [2],
          "tag": [tag],
          "rank": [">$rank", "<=99999"],
          "nsfw": false,
        },
      };
    }
    try {
      final jsonData = await _client.post(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiRankSearch,
          [100, 0],
        ),
        data: params,
      );
      final jsonList = jsonData['data'];
      for (dynamic jsonItem in jsonList) {
        if (jsonItem is Map<String, dynamic>) {
          bangumiList.add(BangumiItem.fromJson(jsonItem));
        }
      }
    } catch (e) {
      AnikumoLogger().e('Network: resolve bangumi list failed', error: e);
    }
    if (bangumiList.isNotEmpty) _cachePut(cacheKey, bangumiList);
    return bangumiList;
  }

  static Future<List<BangumiItem>> getBangumiTrendsList({
    int type = 2,
    int limit = 24,
    int offset = 0,
  }) async {
    final cacheKey = 'trends:$type:$limit:$offset';
    final cached = _cacheGet<List<BangumiItem>>(cacheKey);
    if (cached != null) return cached;
    List<BangumiItem> bangumiList = [];
    var params = <String, dynamic>{
      'type': type,
      'limit': limit,
      'offset': offset,
    };
    try {
      final jsonData = await _client.get(
        ApiEndpoints.bangumiAPINextDomain + ApiEndpoints.bangumiTrendsNext,
        queryParameters: params,
      );
      final jsonList = jsonData['data'];
      for (dynamic jsonItem in jsonList) {
        if (jsonItem is Map<String, dynamic>) {
          bangumiList.add(BangumiItem.fromJson(jsonItem['subject']));
        }
      }
    } catch (e) {
      AnikumoLogger().e(
        'Network: resolve bangumi trends list failed',
        error: e,
      );
    }
    if (bangumiList.isNotEmpty) _cachePut(cacheKey, bangumiList);
    return bangumiList;
  }

  static String buildBangumiMirrorPopularPath({
    String tag = '',
    int limit = 24,
    int offset = 0,
  }) {
    return Uri(
      path: ApiEndpoints.bangumiMirrorPopularSubjects,
      queryParameters: {
        if (tag.isNotEmpty) 'tag': tag,
        'limit': limit.toString(),
        'offset': offset.toString(),
      },
    ).toString();
  }

  static Future<List<BangumiItem>> getBangumiMirrorPopularSubjects({
    String tag = '',
    int limit = 24,
    int offset = 0,
  }) async {
    final cacheKey = 'mirrorPopular:$tag:$limit:$offset';
    final cached = _cacheGet<List<BangumiItem>>(cacheKey);
    if (cached != null) return cached;
    List<BangumiItem> bangumiList = [];
    try {
      final jsonData = await _client.get(
        ApiEndpoints.bangumiMirrorDomain +
            buildBangumiMirrorPopularPath(
              tag: tag,
              limit: limit,
              offset: offset,
            ),
      );
      final jsonList = jsonData is List ? jsonData : jsonData['data'];
      for (dynamic jsonItem in jsonList) {
        if (jsonItem is Map<String, dynamic>) {
          bangumiList.add(BangumiItem.fromJson(jsonItem));
        }
      }
    } catch (e) {
      AnikumoLogger().e(
        'Network: resolve bangumi mirror popular list failed',
        error: e,
      );
    }
    if (bangumiList.isNotEmpty) _cachePut(cacheKey, bangumiList);
    return bangumiList;
  }

  static List<String> _buildNumberFilter<T extends num>(T? min, T? max) {
    return [if (min != null) '>=$min', if (max != null) '<=$max'];
  }

  static Map<String, dynamic> buildBangumiSearchParams(
    String keyword, {
    List<String> tags = const [],
    String sort = 'heat',
    SearchDateRange? dateRange,
    SearchIntRange? rankRange,
    SearchDoubleRange? scoreRange,
    List<int> weekdays = const [],
  }) {
    final rankFilter = rankRange?.isValid == true
        ? _buildNumberFilter<int>(rankRange!.min, rankRange.max)
        : (sort == 'rank')
        ? [">0", "<=99999"]
        : [">=0", "<=99999"];

    final filter = <String, dynamic>{
      "type": [2],
      "tag": tags,
      "rank": rankFilter,
      "nsfw": false,
    };

    if (dateRange?.isValid == true) {
      filter["air_date"] = [">=${dateRange!.start}", "<${dateRange.end}"];
    }
    if (scoreRange?.isValid == true) {
      filter["rating"] = _buildNumberFilter<double>(
        scoreRange!.min,
        scoreRange.max,
      );
    }
    if (weekdays.isNotEmpty) {
      filter["air_weekday"] = weekdays.toSet().toList()..sort();
    }

    return <String, dynamic>{
      'keyword': keyword,
      'sort': sort,
      "filter": filter,
    };
  }

  static Future<BangumiSearchPage?> bangumiSearch(
    String keyword, {
    List<String> tags = const [],
    int limit = 20,
    int offset = 0,
    String sort = 'heat',
    SearchDateRange? dateRange,
    SearchIntRange? rankRange,
    SearchDoubleRange? scoreRange,
    List<int> weekdays = const [],
  }) async {
    final params = buildBangumiSearchParams(
      keyword,
      tags: tags,
      sort: sort,
      dateRange: dateRange,
      rankRange: rankRange,
      scoreRange: scoreRange,
      weekdays: weekdays,
    );

    // Batch 72: search pages join the batch-51 TTL cache.
    // Tweaking a keyword back and forth (or re-entering the
    // search page) used to re-run the heaviest POST this app
    // makes every time; an identical query inside the TTL
    // now answers from memory. Only pages with items are
    // cached, matching the list endpoints' convention.
    final cacheKey = 'search:${_stableEncode(params)}:$limit:$offset';
    final cached = _cacheGet<BangumiSearchPage>(cacheKey);
    if (cached != null) return cached;

    // Batch 69: tag-filtered searches are the heaviest
    // queries this endpoint serves and used to surface
    // EVERY transient failure (timeout, 429, 5xx, a dropped
    // connection) as a failed search — the device report
    // was “标签搜索概率失败”. Retry the retryable ones with
    // backoff; the null-on-failure contract is unchanged.
    try {
      final page = await retryWithBackoff(
        () => _bangumiSearchOnce(params, limit: limit, offset: offset),
        shouldRetry: isRetryableSearchError,
      );
      if (page.items.isNotEmpty) _cachePut(cacheKey, page);
      return page;
    } catch (e) {
      AnikumoLogger().e('Network: unknown search problem', error: e);
      return null;
    }
  }

  /// Batch 72: deterministic encoding of a search params
  /// map (sorted keys, recursive) for use as a cache key.
  static String _stableEncode(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => '$k').toList()..sort();
      return '{${keys.map((k) => '$k:${_stableEncode(value[k])}').join(',')}}';
    }
    if (value is Iterable) {
      return '[${value.map(_stableEncode).join(',')}]';
    }
    return '$value';
  }

  /// Batch 69: which search failures deserve another
  /// attempt. Timeouts, connection flakes and 429/5xx are
  /// transient; other 4xx, bad certificates and cancels
  /// are final. A response body without a `data` list is
  /// Bangumi's error payload shape (rate limiting among
  /// them) and is worth one more try too.
  static bool isRetryableSearchError(Object error) {
    if (error is NetworkException) {
      switch (error.type) {
        case NetworkExceptionType.connectionTimeout:
        case NetworkExceptionType.receiveTimeout:
        case NetworkExceptionType.sendTimeout:
        case NetworkExceptionType.connectionError:
        case NetworkExceptionType.unknown:
          return true;
        case NetworkExceptionType.badResponse:
          final code = error.statusCode ?? 0;
          return code == 429 || code >= 500;
        case NetworkExceptionType.badCertificate:
        case NetworkExceptionType.cancel:
        case NetworkExceptionType.parseError:
          return false;
      }
    }
    if (error is StateError) {
      return error.message.startsWith('Bangumi 搜索返回异常');
    }
    return false;
  }

  static Future<BangumiSearchPage> _bangumiSearchOnce(
    Map<String, dynamic> params, {
    required int limit,
    required int offset,
  }) async {
    List<BangumiItem> bangumiList = [];
    final jsonData = await _client.post(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiRankSearch,
        [limit, offset],
      ),
      data: params,
    );
    final jsonList = jsonData is Map ? jsonData['data'] : null;
    if (jsonList is! List) {
      throw StateError('Bangumi 搜索返回异常：响应缺少 data 列表');
    }
    for (dynamic jsonItem in jsonList) {
      if (jsonItem is Map<String, dynamic>) {
        try {
          BangumiItem bangumiItem = BangumiItem.fromJson(jsonItem);
          if (bangumiItem.nameCn != '') {
            bangumiList.add(bangumiItem);
          }
        } catch (e) {
          AnikumoLogger().e('Network: resolve search results failed', error: e);
        }
      }
    }
    return BangumiSearchPage(items: bangumiList, rawCount: jsonList.length);
  }

  static Future<BangumiItem?> getBangumiInfoByID(int id) async {
    final cached = _cacheGet<BangumiItem>('info:$id');
    if (cached != null) return cached;
    try {
      final jsonData = await _client.get(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAPINextDomain + ApiEndpoints.bangumiInfoByIDNext,
          [id],
        ),
      );
      final item = BangumiItem.fromJson(jsonData);
      _cachePut('info:$id', item);
      return item;
    } catch (e) {
      AnikumoLogger().e('Network: resolve bangumi item failed', error: e);
      return null;
    }
  }

  static Future<List<BangumiRelation>> getBangumiRelationsByID(int id) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiRelationsByID,
        [id],
      ),
    );
    if (jsonData is! List) {
      throw const FormatException('Bangumi relations response must be a list');
    }

    final relations = <BangumiRelation>[];
    for (final jsonItem in jsonData) {
      try {
        if (jsonItem is! Map) {
          throw const FormatException('Bangumi relation must be an object');
        }
        relations.add(
          BangumiRelation.fromJson(Map<String, dynamic>.from(jsonItem)),
        );
      } catch (e, stackTrace) {
        AnikumoLogger().w(
          'BangumiApi: skipped malformed relation item',
          error: e,
          stackTrace: stackTrace,
        );
      }
    }
    return relations;
  }

  static Future<EpisodeInfo> getBangumiEpisodeByID(int id, int episode) async {
    EpisodeInfo episodeInfo = EpisodeInfo.fromTemplate();
    var params = <String, dynamic>{
      'subject_id': id,
      'offset': episode - 1,
      'limit': 1,
    };
    try {
      final jsonData = await _client.get(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiEpisodeByID,
        queryParameters: params,
      );
      episodeInfo = EpisodeInfo.fromJson(jsonData['data'][0]);
    } catch (e) {
      AnikumoLogger().e('Network: resolve bangumi episode failed', error: e);
    }
    return episodeInfo;
  }

  static Future<List<EpisodeInfo>> getBangumiEpisodesByID(int id) async {
    final List<EpisodeInfo> episodeList = [];
    const int limit = 100;
    int offset = 0;
    int? total;
    try {
      do {
        final params = <String, dynamic>{
          'subject_id': id,
          'offset': offset,
          'limit': limit,
        };
        final jsonData = await _client.get(
          ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiEpisodeByID,
          queryParameters: params,
        );
        total ??= jsonData['total'] as int?;
        final data = jsonData['data'] as List<dynamic>? ?? [];
        if (data.isEmpty) {
          break;
        }
        episodeList.addAll(
          data.whereType<Map<String, dynamic>>().map(
            (jsonItem) => EpisodeInfo.fromJson(jsonItem),
          ),
        );
        offset += data.length;
      } while (total == null || offset < total);
    } catch (e) {
      AnikumoLogger().e(
        'Network: resolve bangumi episode list failed',
        error: e,
      );
    }
    return episodeList;
  }

  static Future<CommentResponse> getBangumiCommentsByID(
    int id, {
    int offset = 0,
  }) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPINextDomain +
            ApiEndpoints.bangumiCommentsByIDNext,
        [id, 20, offset],
      ),
    );
    return CommentResponse.fromJson(jsonData);
  }

  /// Batch 288 (#4): episode comments are READ-ONLY in
  /// every public Bangumi API. Verified 2026-11-30
  /// against the official OpenAPI spec (bangumi/api
  /// repository, open-api/v0.yaml): the v0 path list
  /// contains no comments path at all — there is no
  /// POST /v0/episodes/{episode_id}/comments or any
  /// equivalent — and the next/p1 API this reader uses
  /// serves comments GET-only. Posting from a
  /// third-party client is therefore impossible without
  /// the website's captcha-gated internal endpoints,
  /// which are not a public API. Do NOT fake a
  /// local-only "posted" comment anywhere: the episode
  /// comments sheet stays read-only by design.
  static Future<EpisodeCommentResponse> getBangumiCommentsByEpisodeID(
    int id,
  ) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPINextDomain +
            ApiEndpoints.bangumiEpisodeCommentsByIDNext,
        [id],
      ),
    );
    return EpisodeCommentResponse.fromJson(jsonData);
  }

  static Future<CharacterCommentResponse> getCharacterCommentsByCharacterID(
    int id,
  ) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPINextDomain +
            ApiEndpoints.bangumiCharacterCommentsByIDNext,
        [id],
      ),
    );
    return CharacterCommentResponse.fromJson(jsonData);
  }

  static Future<StaffResponse> getBangumiStaffByID(int id) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiStaffByID,
        [id],
      ),
    );
    return StaffResponse.fromJson(jsonData);
  }

  static Future<CharactersResponse> getCharatersByBangumiID(int id) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiCharacterByID,
        [id],
      ),
    );
    return CharactersResponse.fromJson(jsonData);
  }

  static Future<CharacterFullItem> getCharacterByCharacterID(int id) async {
    CharacterFullItem characterFullItem = CharacterFullItem.fromTemplate();
    try {
      final jsonData = await _client.get(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAPINextDomain +
              ApiEndpoints.bangumiCharacterInfoByCharacterIDNext,
          [id],
        ),
      );
      characterFullItem = CharacterFullItem.fromJson(jsonData);
    } catch (e) {
      AnikumoLogger().e('Network: resolve character info failed', error: e);
    }
    return characterFullItem;
  }

  /// Batch 288 (#10): person detail from the official
  /// v0 endpoint (GET /v0/persons/{person_id}). Fails to
  /// the template (id 0) like getCharacterByCharacterID,
  /// so the person page can show its error state.
  static Future<PersonFullItem> getPersonByID(int id) async {
    var person = PersonFullItem.fromTemplate();
    try {
      final jsonData = await _client.get(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiPersonByID,
          [id],
        ),
      );
      person = PersonFullItem.fromJson(jsonData);
    } catch (e) {
      AnikumoLogger().e('Network: resolve person info failed', error: e);
    }
    return person;
  }

  /// Batch 288 (#10): the characters this person
  /// performs (GET /v0/persons/{person_id}/characters).
  static Future<List<PersonCharacterEntry>> getPersonCharactersByID(
    int id,
  ) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain +
            ApiEndpoints.bangumiPersonCharactersByID,
        [id],
      ),
    );
    if (jsonData is! List) {
      throw const FormatException('Bangumi person characters must be a list');
    }
    return PersonCharacterEntry.listFromJson(jsonData);
  }

  /// Batch 288 (#10): the subjects this person worked
  /// on (GET /v0/persons/{person_id}/subjects).
  static Future<List<PersonSubjectEntry>> getPersonSubjectsByID(
    int id,
  ) async {
    final jsonData = await _client.get(
      ApiEndpoints.formatUrl(
        ApiEndpoints.bangumiAPIDomain + ApiEndpoints.bangumiPersonSubjectsByID,
        [id],
      ),
    );
    if (jsonData is! List) {
      throw const FormatException('Bangumi person subjects must be a list');
    }
    return PersonSubjectEntry.listFromJson(jsonData);
  }

  static Future<User?> getCurrentUser({String? accessToken}) async {
    try {
      final jsonData = await _client.get(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAuthAPIMirrorDomain +
              ApiEndpoints.bangumiUsernameByToken,
          [],
        ),
        requiresAuth: true,
        accessToken: accessToken,
      );
      if (jsonData['id'] != null) {
        return User.fromJson(Map<String, dynamic>.from(jsonData));
      }
    } catch (e) {
      AnikumoLogger().e('Network: get current user failed', error: e);
      rethrow;
    }
    return null;
  }

  static Future<List<BangumiCollection>> getBangumiCollectibles({
    List<BangumiCollectionType> includeBangumiTypes = const [
      BangumiCollectionType.planToWatch,
      BangumiCollectionType.watched,
      BangumiCollectionType.watching,
      BangumiCollectionType.onHold,
      BangumiCollectionType.abandoned,
    ],
    required String username,
    int limit = 50,
    void Function(String message, int current, int total)? onProgress,
  }) async {
    final List<BangumiCollection> bangumiCollection = [];
    int failedItemCount = 0;
    int progressCurrent = 0;
    int progressTotal = 0;

    try {
      final rateLimiter = AsyncRateLimiter(const Duration(milliseconds: 200));
      const int concurrency = 3;

      Future<Map> fetchPageData(int offset, int pageLimit) async {
        await rateLimiter.acquire();
        final url = ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAuthAPIMirrorDomain +
              ApiEndpoints.bangumiGetAllCollections,
          [username, pageLimit, offset],
        );
        final jsonData = await _client.get(url, requiresAuth: true);
        if (jsonData is! Map || jsonData['data'] is! List) {
          AnikumoLogger().e(
            'BangumiApi: invalid collection response format at offset=$offset',
          );
          throw const FormatException(
            'BangumiApi: Invalid collection response format',
          );
        }
        return jsonData;
      }

      List<BangumiCollection> parsePageItems(List<dynamic> jsonList) {
        final List<BangumiCollection> items = [];
        for (dynamic jsonItem in jsonList) {
          if (jsonItem is Map) {
            try {
              final collection = BangumiCollection.fromJson(jsonItem);
              if (includeBangumiTypes.contains(collection.type)) {
                items.add(collection);
              }
            } catch (e) {
              AnikumoLogger().e(
                'BangumiApi: parse collection item failed: ${e.toString()}',
                error: e,
              );
              failedItemCount++;
            }
          }
        }
        return items;
      }

      final firstPageJson = await fetchPageData(0, limit);
      final int? rawTotal = firstPageJson['total'] as int?;
      final serverLimit = (firstPageJson['limit'] as int?) ?? limit;
      final effectiveLimit = (serverLimit > 0) ? serverLimit : limit;
      final List<dynamic> firstPageList =
          firstPageJson['data'] as List<dynamic>;

      if (rawTotal == null) {
        AnikumoLogger().e(
          'BangumiApi: missing or invalid total in collection response',
        );
        throw const FormatException(
          'BangumiApi: missing total in collection response',
        );
      }
      final int total = rawTotal;

      final firstPageReceivedCount = firstPageList.length;
      final firstPageItems = parsePageItems(firstPageList);
      bangumiCollection.addAll(firstPageItems);
      progressCurrent += firstPageList.length;

      if (total > 0 && firstPageReceivedCount == 0) {
        AnikumoLogger().e(
          'BangumiApi: received empty data on first page while total > 0 (total=$total)',
        );
        throw const FormatException(
          'BangumiApi: received empty data on first page while total > 0',
        );
      }
      progressTotal = total;
      onProgress?.call(S.t('正在拉取 Bangumi 收藏'), progressCurrent, progressTotal);

      if (total == 0 || firstPageReceivedCount >= total) {
        AnikumoLogger().d(
          'get Bangumi collection count: ${bangumiCollection.length}',
        );
        AnikumoLogger().d('get item failed count: $failedItemCount');
        return bangumiCollection;
      }

      final remainingOffsets = <int>[];
      for (int off = effectiveLimit; off < total; off += effectiveLimit) {
        remainingOffsets.add(off);
      }

      final Map<int, List<BangumiCollection>> pageResults = {};
      final offsetsQueue = List<int>.from(remainingOffsets);

      Future<void> worker() async {
        while (offsetsQueue.isNotEmpty) {
          final offset = offsetsQueue.removeAt(0);
          final pageJson = await fetchPageData(offset, effectiveLimit);
          final List<dynamic> jsonList = pageJson['data'] as List<dynamic>;
          final items = parsePageItems(jsonList);
          pageResults[offset] = items;

          progressCurrent += jsonList.length;
          onProgress?.call(
            S.t('正在拉取 Bangumi 收藏'),
            progressCurrent > progressTotal ? progressTotal : progressCurrent,
            progressTotal,
          );

          if (jsonList.length < serverLimit &&
              offset + jsonList.length >= total) {
            offsetsQueue.clear();
            break;
          }
        }
      }

      final workerCount = remainingOffsets.length < concurrency
          ? remainingOffsets.length
          : concurrency;
      await Future.wait(List.generate(workerCount, (_) => worker()));

      final Set<int> seenBangumiIds = bangumiCollection
          .map((e) => e.bangumiId)
          .toSet();
      for (final offset in remainingOffsets) {
        final items = pageResults[offset];
        if (items != null) {
          for (final item in items) {
            if (seenBangumiIds.add(item.bangumiId)) {
              bangumiCollection.add(item);
            }
          }
        }
      }
    } catch (e) {
      AnikumoLogger().e('Network: get bangumi collection failed', error: e);
      rethrow;
    }
    AnikumoLogger().d(
      'get Bangumi collection count: ${bangumiCollection.length}',
    );
    AnikumoLogger().d('get item failed count: $failedItemCount');
    return bangumiCollection;
  }

  static Future<bool> updateBangumiById(
    int id,
    Map<String, dynamic> data,
  ) async {
    await _writeRateLimiter.acquire();
    try {
      await _client.post(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAuthAPIMirrorDomain +
              ApiEndpoints.bangumiSetCollection,
          [id],
        ),
        data: data,
        requiresAuth: true,
      );
      AnikumoLogger().d('Update to Bangumi: Id: $id');
      return true;
    } on NetworkException catch (e) {
      String str;
      switch (e.statusCode) {
        case 400:
          str = 'Validation Error 验证错误';
          break;
        case 401:
          str = 'Unauthorized 未经授权';
          break;
        case 404:
          str = 'User not found 用户不存在';
          break;
        default:
          str = 'Error $e';
      }
      AnikumoLogger().e('BangumiApi: $str', error: e);
      return false;
    } catch (e) {
      AnikumoLogger().e('Network: update bangumi collection failed', error: e);
      rethrow;
    }
  }

  /// Batch 233: mark one episode of a collected subject
  /// as watched on Bangumi (episode progress — the half
  /// of sync that collection-status updates never covered).
  /// [episodeId] is Bangumi's episode id, not the episode
  /// number. Fails soft: callers treat progress sync as
  /// best-effort.
  static Future<bool> markBangumiEpisodeWatched(
    int subjectId,
    int episodeId,
  ) async {
    await _writeRateLimiter.acquire();
    try {
      await _client.patch(
        ApiEndpoints.formatUrl(
          ApiEndpoints.bangumiAuthAPIMirrorDomain +
              ApiEndpoints.bangumiEpisodeProgress,
          [subjectId],
        ),
        data: {
          'episode_id': [episodeId],
          'type': 2, // watched
        },
        requiresAuth: true,
      );
      AnikumoLogger().d(
        'Update to Bangumi: episode $episodeId of $subjectId watched',
      );
      return true;
    } catch (e) {
      AnikumoLogger().w('Bangumi episode progress failed', error: e);
      return false;
    }
  }

  static Future<bool> updateBangumiByType(int id, int localType) async {
    final type = CollectType.fromValue(localType).toBangumiCollectionType();
    if (type == null) {
      return false;
    }
    return await updateBangumiById(id, {'type': type.value});
  }

  static Future<bool> addOrUpdateBangumiEvaluationBySubjectID(
    int subjectID,
    int localType, {
    String? comment,
    int? rate,
    List<String>? tags,
  }) async {
    // Batch 288 (#19): the payload assembly lives in a
    // pure, unit-tested builder; behavior is unchanged
    // (type always, optional fields only when given).
    final data = buildBangumiCollectionPayload(
      localType,
      comment: comment,
      rate: rate,
      tags: tags,
    );
    if (data == null) {
      return false;
    }
    return updateBangumiById(subjectID, data);
  }
}
