import 'package:anikumo/modules/danmaku/danmaku_ch_convert.dart';
import 'package:anikumo/modules/danmaku/danmaku_episode_response.dart';
import 'package:anikumo/modules/danmaku/danmaku_module.dart';
import 'package:anikumo/modules/danmaku/danmaku_search_response.dart';
import 'package:anikumo/request/clients/danmaku_client.dart';
import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 291: danmaku runs on the single official line
/// (DanDanPlay, signed with the user's own credential
/// pair when stored, otherwise the build-carried pair).
/// The former built-in backup service was retired after
/// its host went permanently offline, so every flow —
/// manual search, episode list, comments, automatic
/// matching — goes through this one line.
class DanmakuApi {
  static final DanmakuClient _client = DanmakuClient.instance;

  static Future<int> getDanDanBangumiIDByBgmBangumiID(int bgmBangumiID) async {
    final path = ApiEndpoints.formatUrl(
      ApiEndpoints.dandanAPIInfoByBgmBangumiId,
      [bgmBangumiID],
    );
    final endPoint = ApiEndpoints.dandanAPIDomain + path;
    final jsonData = await _client.get(endPoint);
    return DanmakuEpisodeResponse.fromJson(jsonData).bangumiId;
  }

  static Future<DanmakuEpisodeResponse> getDanDanEpisodesByDanDanBangumiID(
    int bangumiID,
  ) async {
    final path = ApiEndpoints.dandanAPIInfo + bangumiID.toString();
    final endPoint = ApiEndpoints.dandanAPIDomain + path;
    final jsonData = await _client.get(endPoint);
    return DanmakuEpisodeResponse.fromJson(jsonData);
  }

  // v2 episode search avoids the anime search's 25-result cap.
  // Fetch full episode lists separately; search results can truncate them.
  static Future<DanmakuSearchResponse> searchAnimes(String title) async {
    final endPoint =
        ApiEndpoints.dandanAPIDomain + ApiEndpoints.dandanAPISearchEpisodes;
    final jsonData = await _client.get(
      endPoint,
      queryParameters: {'anime': title, 'v2': 'true'},
    );
    return DanmakuSearchResponse.fromJson(jsonData);
  }

  /// Automatic danmaku for one episode: map the Bangumi
  /// id across and build the episode id by convention.
  /// Returns the entries and the provider-side anime id
  /// they were cached under (0 when nothing resolved).
  /// [title] is kept in the signature for call-site
  /// stability; the official line matches by id alone.
  static Future<(List<DanmakuEntry>, int)> fetchAutoDanmaku({
    required int bgmBangumiId,
    required String title,
    required int episode,
  }) async {
    final id = await getDanDanBangumiIDByBgmBangumiID(bgmBangumiId);
    if (id == 0) return (const <DanmakuEntry>[], 0);
    return (await getDanDanmaku(id, episode), id);
  }

  static Future<List<DanmakuEntry>> getDanDanmaku(
    int bangumiID,
    int episode,
  ) async {
    if (bangumiID == 0) {
      return [];
    }
    // Automatic matching relies on an undocumented episode ID convention.
    return _commentsOfficial('$bangumiID${episode.toString().padLeft(4, '0')}');
  }

  static Future<List<DanmakuEntry>> getDanDanmakuByEpisodeID(int episodeID) {
    return _commentsOfficial(episodeID.toString());
  }

  static Future<List<DanmakuEntry>> _commentsOfficial(String episodeID) async {
    final endPoint =
        '${ApiEndpoints.dandanAPIDomain}${ApiEndpoints.dandanAPIComment}$episodeID';
    final conversion = DanmakuChConvert.fromValue(
      GStorage.getSetting(SettingsKeys.danmakuChConvert),
    );
    AnikumoLogger().i('Danmaku: final request URL $endPoint');
    final jsonData = await _client.get(
      endPoint,
      queryParameters: {
        'withRelated': 'true',
        'chConvert': conversion.value.toString(),
      },
    );
    // B379: missing/non-list comments and malformed
    // entries degrade to fewer danmaku, never a failure
    // of the whole fetch.
    return DanmakuEntry.listFromJson(
      jsonData is Map ? jsonData['comments'] : null,
    );
  }
}
