import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/bangumi/bangumi_interest.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/bangumi/bangumi_relation.dart';
import 'package:anikumo/modules/bangumi/bangumi_review.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/modules/search/plugin_search_module.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:mobx/mobx.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/modules/comments/comment_item.dart';
import 'package:anikumo/modules/characters/character_item.dart';
import 'package:anikumo/modules/staff/staff_item.dart';
import '../../utils/error_message.dart';

part 'info_controller.g.dart';

/// Batch 22: static session cache for anime detail data.
/// Controllers are recreated per page entry, so the cache
/// lives in statics: details for 10 minutes, first comment
/// pages for 3 (comments move faster than metadata).
class _InfoSessionCache {
  _InfoSessionCache._();

  static final _info = <int, (BangumiItem, DateTime)>{};
  static final _comments = <int, (List<CommentItem>, int, DateTime)>{};

  static BangumiItem? info(int id) {
    final entry = _info[id];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.$2) > const Duration(minutes: 10)) {
      _info.remove(id);
      return null;
    }
    return entry.$1;
  }

  static void putInfo(int id, BangumiItem item) {
    _info[id] = (item, DateTime.now());
    if (_info.length > 30) _info.remove(_info.keys.first);
  }

  static (List<CommentItem>, int)? comments(int id) {
    final entry = _comments[id];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.$3) > const Duration(minutes: 3)) {
      _comments.remove(id);
      return null;
    }
    return (entry.$1, entry.$2);
  }

  static void putComments(int id, List<CommentItem> list, int offset) {
    _comments[id] = (list, offset, DateTime.now());
    if (_comments.length > 30) _comments.remove(_comments.keys.first);
  }
}

class InfoController = _InfoController with _$InfoController;

abstract class _InfoController with Store {
  _InfoController(this.collectController);

  final CollectController collectController;
  late BangumiItem bangumiItem;

  @observable
  bool isLoading = false;

  @observable
  var pluginSearchResponseList = ObservableList<PluginSearchResponse>();

  @observable
  var pluginSearchStatus = ObservableMap<String, PluginSearchStatus>();

  @observable
  var commentsList = ObservableList<CommentItem>();

  @observable
  var characterList = ObservableList<CharacterItem>();

  @observable
  var staffList = ObservableList<StaffFullItem>();

  @observable
  var relationList = ObservableList<BangumiRelation>();

  @observable
  bool relationsIsLoading = false;

  @observable
  bool relationsQueryTimeout = false;

  @observable
  bool relationsHasLoaded = false;

  int _relationRequestGeneration = 0;

  bool _isFillingInterestUserProfile = false;

  int _commentsOffset = 0;

  void clearComments() {
    commentsList.clear();
    _commentsOffset = 0;
  }

  Future<bool> fillInterestUserProfileIfNeeded() async {
    final interest = bangumiItem.interest;
    if (interest == null || interest.hasUserProfile) {
      return false;
    }
    if (_isFillingInterestUserProfile) {
      return false;
    }
    _isFillingInterestUserProfile = true;
    try {
      final user = await BangumiApi.getCurrentUser();
      if (user == null) {
        return false;
      }
      bangumiItem.interest = interest.copyWithUser(user: user);
      await collectController.updateLocalCollect(bangumiItem);
      return true;
    } catch (e) {
      AnikumoLogger().e(
        'InfoController: failed to fill interest user profile',
        error: e,
      );
      return false;
    } finally {
      _isFillingInterestUserProfile = false;
    }
  }

  void _removeCurrentUserFromPublicComments() {
    final interest = bangumiItem.interest;
    if (interest == null) return;
    final userId = interest.user?.id;
    if (userId == null) return;
    commentsList.removeWhere((item) => item.user.id == userId);
  }

  Future<void> queryBangumiInfoByID(int id, {String type = "init"}) async {
    isLoading = true;
    try {
      await _updateBangumiInfoByID(id, type: type);
    } finally {
      isLoading = false;
    }
  }

  Future<void> refreshBangumiInfoByID(int id) async {
    await _updateBangumiInfoByID(id, type: "update");
  }

  Future<void> _updateBangumiInfoByID(int id, {required String type}) async {
    // Batch 22: re-entering an anime within 10 minutes reuses
    // the fetched detail instead of a network round-trip.
    if (type == 'init') {
      final cached = _InfoSessionCache.info(id);
      if (cached != null) {
        bangumiItem = cached;
        await collectController.updateLocalCollect(bangumiItem);
        return;
      }
    }
    final value = await BangumiApi.getBangumiInfoByID(id);
    if (value == null) {
      return;
    }
    if (type == "init") {
      bangumiItem = value;
    } else {
      if (value.totalEpisodes > 0) {
        bangumiItem.totalEpisodes = value.totalEpisodes;
      }
      bangumiItem.summary = value.summary;
      bangumiItem.tags = value.tags;
      bangumiItem.rank = value.rank;
      bangumiItem.airDate = value.airDate;
      bangumiItem.airWeekday = value.airWeekday;
      bangumiItem.alias = value.alias;
      bangumiItem.ratingScore = value.ratingScore;
      bangumiItem.votes = value.votes;
      bangumiItem.votesCount = value.votesCount;
      final incomingInterest = value.interest;
      final previousInterest = bangumiItem.interest;
      if (incomingInterest == null) {
        bangumiItem.interest = null;
      } else if (previousInterest == null || !previousInterest.hasUserProfile) {
        bangumiItem.interest = incomingInterest;
      } else {
        bangumiItem.interest = incomingInterest.copyWithUser(
          user: previousInterest.user,
        );
      }
    }
    if (type == 'init') {
      _InfoSessionCache.putInfo(id, bangumiItem);
    }
    await collectController.updateLocalCollect(bangumiItem);
  }

  Future<void> queryBangumiCommentsByID(int id, {bool refresh = true}) async {
    await _updateBangumiCommentsByID(
      id,
      refresh: refresh,
      clearBeforeFetch: true,
    );
  }

  Future<void> _updateBangumiCommentsByID(
    int id, {
    required bool refresh,
    required bool clearBeforeFetch,
  }) async {
    if (refresh) {
      if (clearBeforeFetch) {
        clearComments();
      }
    }
    // Batch 22: on the entry path, serve the first comment
    // page from the session cache (3 min). Silent refreshes
    // bypass the read but still refill the cache below.
    if (refresh && clearBeforeFetch) {
      final cached = _InfoSessionCache.comments(id);
      if (cached != null) {
        commentsList = ObservableList<CommentItem>.of(cached.$1);
        _commentsOffset = cached.$2;
        _removeCurrentUserFromPublicComments();
        return;
      }
    }
    final offset = refresh ? 0 : _commentsOffset;
    await BangumiApi.getBangumiCommentsByID(id, offset: offset).then((value) {
      if (refresh && !clearBeforeFetch) {
        commentsList = ObservableList<CommentItem>.of(value.commentList);
      } else {
        commentsList.addAll(value.commentList);
      }
      _commentsOffset = refresh
          ? value.commentList.length
          : _commentsOffset + value.commentList.length;
      _removeCurrentUserFromPublicComments();
      if (refresh) {
        _InfoSessionCache.putComments(
          id,
          List<CommentItem>.of(commentsList),
          _commentsOffset,
        );
      }
    });
    AnikumoLogger().i(
      'InfoController: loaded comments list length ${commentsList.length}, offset $_commentsOffset',
    );
  }

  Future<void> refreshBangumiCommentsSilently(int id) async {
    if (commentsList.isEmpty) {
      return;
    }
    await _updateBangumiCommentsByID(
      id,
      refresh: true,
      clearBeforeFetch: false,
    );
  }

  Future<void> queryBangumiCharactersByID(int id) async {
    characterList.clear();
    await BangumiApi.getCharatersByBangumiID(id).then((value) {
      characterList.addAll(value.charactersList);
    });
    Map<String, int> relationValue = {'主角': 1, '配角': 2, '客串': 3};

    try {
      characterList.sort((a, b) {
        int valueA = relationValue[a.relation] ?? 4;
        int valueB = relationValue[b.relation] ?? 4;
        return valueA.compareTo(valueB);
      });
    } catch (e) {
      AnikumoDialog.showToast(message: friendlyError(e));
    }
    AnikumoLogger().i(
      'InfoController: loaded character list length ${characterList.length}',
    );
  }

  Future<void> queryBangumiStaffsByID(int id) async {
    staffList.clear();
    await BangumiApi.getBangumiStaffByID(id).then((value) {
      staffList.addAll(value.data);
    });
    AnikumoLogger().i(
      'InfoController: loaded staff list length ${staffList.length}',
    );
  }

  @action
  void clearRelations() {
    _relationRequestGeneration++;
    relationList = ObservableList<BangumiRelation>();
    relationsIsLoading = false;
    relationsQueryTimeout = false;
    relationsHasLoaded = false;
  }

  bool get canLoadRelations =>
      !relationsHasLoaded && !relationsIsLoading && !relationsQueryTimeout;

  @action
  Future<void> queryBangumiRelationsByID(int id) async {
    if (relationsIsLoading) return;

    final requestGeneration = ++_relationRequestGeneration;
    relationsIsLoading = true;
    relationsQueryTimeout = false;
    relationsHasLoaded = false;
    try {
      final relations = await resolveRelatedAnimeChain(
        currentSubjectId: id,
        fetchRelations: BangumiApi.getBangumiRelationsByID,
      );
      if (!_isCurrentRelationRequest(requestGeneration, id)) {
        return;
      }
      relationList = ObservableList<BangumiRelation>.of(relations);
      relationsHasLoaded = true;
      AnikumoLogger().i(
        'InfoController: loaded related anime list length ${relationList.length}',
      );
    } catch (_) {
      if (_isCurrentRelationRequest(requestGeneration, id)) {
        relationsQueryTimeout = true;
        rethrow;
      }
    } finally {
      if (_isCurrentRelationRequest(requestGeneration, id)) {
        relationsIsLoading = false;
      }
    }
  }

  bool _isCurrentRelationRequest(int requestGeneration, int subjectId) =>
      requestGeneration == _relationRequestGeneration &&
      bangumiItem.id == subjectId;

  Future<bool> rateBangumi(
    BangumiReview review, {
    required int localType,
  }) async {
    final updated = await BangumiApi.addOrUpdateBangumiEvaluationBySubjectID(
      bangumiItem.id,
      localType,
      comment: review.comment,
      rate: review.score,
      tags: review.tags,
    );
    if (!updated) return false;

    bangumiItem.interest = BangumiInterest.mergeLocalSubmission(
      previous: bangumiItem.interest,
      rate: review.score,
      comment: review.comment,
      tags: review.tags,
    );
    // Batch 288 (#19): mirror the score into the local
    // ratings store — interest is not persisted by Hive,
    // so this is what makes the rating reappear (and
    // re-seed the editor) after a restart.
    await LocalRatings.setRate(bangumiItem.id, review.score);
    await collectController.updateLocalCollect(bangumiItem);
    await fillInterestUserProfileIfNeeded();
    _removeCurrentUserFromPublicComments();
    await refreshBangumiCommentsSilently(bangumiItem.id);
    await refreshBangumiInfoByID(bangumiItem.id);
    return true;
  }

  /// Batch 288 (#19): rating submission when no Bangumi
  /// token is connected. Nothing is sent anywhere: the
  /// review merges into the item's interest, the score
  /// is mirrored to the local ratings store, and an
  /// uncollected item is first collected locally with
  /// [localType] (the caller passes the same default
  /// the connected flow uses) so the rating has a
  /// collectible to live on. The caller is responsible
  /// for labelling the result as not synced.
  Future<bool> rateBangumiLocalOnly(
    BangumiReview review, {
    required int localType,
  }) async {
    bangumiItem.interest = BangumiInterest.mergeLocalSubmission(
      previous: bangumiItem.interest,
      rate: review.score,
      comment: review.comment,
      tags: review.tags,
    );
    await LocalRatings.setRate(bangumiItem.id, review.score);
    if (collectController.getCollectType(bangumiItem) == 0) {
      await collectController.addCollectLocalOnly(bangumiItem, localType);
    }
    await collectController.updateLocalCollect(bangumiItem);
    return true;
  }
}
