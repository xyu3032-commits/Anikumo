import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'package:anikumo/bean/card/user_comments_card.dart';
import 'package:anikumo/bean/dialog/material_bottom_sheet.dart';
import 'package:anikumo/bean/widget/connected_tabs.dart';
import 'package:anikumo/bean/widget/error_widget.dart';
import 'package:anikumo/modules/character/character_full_item.dart';
import 'package:anikumo/modules/characters/actor_item.dart';
import 'package:anikumo/modules/comments/comment_item.dart';
import 'package:anikumo/pages/info/character_chat_sheet.dart';
import 'package:anikumo/pages/info/character_info_view.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/modules/person/person_full_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/social/birthday_reminders.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

class CharacterPage extends StatefulWidget {
  const CharacterPage({
    super.key,
    required this.characterID,
    required this.characterName,
    required this.characterRelation,
    this.actors = const [],
  });

  final int characterID;
  final String characterName;
  final String characterRelation;

  /// The character's voice actors (Batch 288 #10: full
  /// items, so each name can open its person page).
  final List<ActorItem> actors;

  @override
  State<CharacterPage> createState() => _CharacterPageState();
}

class _CharacterPageState extends State<CharacterPage> {
  CharacterFullItem? _character;
  List<CharacterCommentItem> _comments = [];
  bool _loadingComments = true;
  bool _commentsError = false;

  /// B390 (#9): actor ids with a follow toggle in
  /// flight (one-tap voice-actor tracking from here,
  /// without opening the person page first).
  final Set<int> _followBusy = {};

  Future<void> _toggleActorFollow(ActorItem actor) async {
    if (_followBusy.contains(actor.id)) return;
    setState(() => _followBusy.add(actor.id));
    try {
      if (PersonFollowStore.isFollowing(actor.id)) {
        await PersonFollowStore.unfollow(actor.id);
      } else {
        final subjects = await BangumiApi.getPersonSubjectsByID(
          actor.id,
        ).catchError((_) => const <PersonSubjectEntry>[]);
        await PersonFollowStore.follow(
          personId: actor.id,
          name: actor.name,
          image: actor.avator.large,
          subjects: subjects,
          kind: personFollowKindVoice,
        );
      }
    } finally {
      if (mounted) setState(() => _followBusy.remove(actor.id));
    }
  }

  /// B390 (#9): one-tap follow rows for this character's
  /// voice actors. Hidden in guest mode (following is
  /// personal data); the person page keeps the same
  /// toggle for directors / studios / other staff.
  Widget _actorFollowSection() {
    final actors = [
      for (final actor in widget.actors)
        if (actor.id > 0 && actor.name.isNotEmpty) actor,
    ];
    if (actors.isEmpty || PrivacyGate.guestMode) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            S.t('追踪声优新作'),
            style: const TextStyle(
              color: ImmersivePalette.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          for (final actor in actors)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                actor.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ImmersivePalette.ink),
              ),
              trailing: Builder(
                builder: (context) {
                  final following = PersonFollowStore.isFollowing(actor.id);
                  return FilledButton.tonalIcon(
                    onPressed: _followBusy.contains(actor.id)
                        ? null
                        : () => _toggleActorFollow(actor),
                    icon: Icon(
                      following
                          ? AnikumoIcons.favorite_rounded
                          : AnikumoIcons.favorite_border_rounded,
                      size: 16,
                    ),
                    label: Text(following ? S.t('已关注') : S.t('关注')),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _loadCharacter() async {
    setState(() {
      _character = null;
    });
    final character = await BangumiApi.getCharacterByCharacterID(
      widget.characterID,
    );
    if (mounted) {
      setState(() {
        _character = character;
      });
    }
  }

  Future<void> _loadComments() async {
    setState(() {
      _loadingComments = true;
      _commentsError = false;
    });
    try {
      final response = await BangumiApi.getCharacterCommentsByCharacterID(
        widget.characterID,
      );
      if (!mounted) return;
      setState(() {
        _comments = response.commentList;
        _loadingComments = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _commentsError = true;
        _loadingComments = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadCharacter();
      _loadComments();
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.characterName.trim();
    // B377: this page is pushed full-screen from the
    // relation graph (and shown as a sheet elsewhere);
    // either way it must carry the immersive dark theme
    // itself — transparent + inherited light theme left
    // pale cards and dark-grey text on black, with the
    // title under the status bar.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          backgroundColor: ImmersivePalette.background,
          body: SafeArea(
            child: Column(
              children: [
                MaterialBottomSheetHeader(
                  title: name.isEmpty ? S.t('人物') : name,
                  onClose: () => Navigator.of(context).pop(),
                ),
                // B355 (#27): follow this character for the
                // birthday reminder (cache refreshes at launch).
                SwitchListTile(
                  dense: true,
                  title: Text(
                    S.t('收藏角色'),
                    style: const TextStyle(color: ImmersivePalette.ink),
                  ),
                  subtitle: Text(
                    S.t('生日当天在首页提醒'),
                    style: const TextStyle(color: ImmersivePalette.muted),
                  ),
                  value: BirthdayReminderStore.isFollowingCharacter(
                    widget.characterID,
                  ),
                  onChanged: (value) async {
                    if (value) {
                      await BirthdayReminderStore.followCharacter(
                        CharacterFollow(
                          characterId: widget.characterID,
                          name: name,
                          image: _character?.image ?? '',
                        ),
                      );
                    } else {
                      await BirthdayReminderStore.unfollowCharacter(
                        widget.characterID,
                      );
                    }
                    if (mounted) setState(() {});
                  },
                ),
                // B362 (#56): AI character chat entry, grounded
                // in the evidence this page already loaded.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FilledButton.tonalIcon(
                    onPressed: () => CharacterChatSheet.show(
                      context,
                      name: name.isEmpty ? S.t('人物') : name,
                      relation: widget.characterRelation,
                      summary: _character?.summary ?? '',
                      infoFields: [
                        for (final field in _character?.infobox ?? const [])
                          '${field.key}：${field.value}',
                      ],
                      actors: [for (final actor in widget.actors) actor.name],
                    ),
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    label: Text(S.t('和角色聊天')),
                  ),
                ),
                _actorFollowSection(),
                ConnectedTabs(
                  padding: materialBottomSheetTabsPadding,
                  labels: [S.t('资料'), S.t('吐槽')],
                ),
                Expanded(
                  child: TabBarView(
                    children: [_characterInfoBody, _characterCommentsBody],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget get _characterInfoBody {
    final character = _character;
    if (character != null && character.id == 0) {
      return GeneralErrorWidget(
        title: S.t('人物资料加载失败'),
        errMsg: S.t('请检查网络连接后重试。'),
        onRetry: _loadCharacter,
      );
    }

    if (character == null) {
      return const SingleChildScrollView(
        padding: materialBottomSheetContentPadding,
        child: Skeletonizer.zone(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Bone(height: 300, width: double.infinity, uniRadius: 28),
              SizedBox(height: 24),
              Bone.multiText(lines: 5),
            ],
          ),
        ),
      );
    }
    return CharacterInfoView(
      character: character,
      characterName: widget.characterName,
      characterRelation: widget.characterRelation,
      actors: widget.actors,
    );
  }

  Widget get _characterCommentsBody {
    return CustomScrollView(
      scrollBehavior: const ScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: {PointerDeviceKind.mouse, PointerDeviceKind.touch},
      ),
      slivers: [
        SliverPadding(
          padding: materialBottomSheetContentPadding,
          sliver: _commentsSliver,
        ),
      ],
    );
  }

  Widget get _commentsSliver {
    if (_loadingComments) {
      return SliverList.builder(
        itemCount: 3,
        itemBuilder: (context, _) => const UserCommentsCardBone(),
      );
    }
    if (_commentsError) {
      return SliverFillRemaining(
        child: GeneralErrorWidget(
          title: S.t('人物吐槽加载失败'),
          errMsg: S.t('请检查网络连接后重试。'),
          onRetry: _loadComments,
        ),
      );
    }
    if (_comments.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: GeneralEmptyState(
          icon: AnikumoIcons.chat_bubble_outline_rounded,
          title: S.t('还没有评论'),
        ),
      );
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          // Keep loaded images alive to prevent scroll jumps.
          return KeepAlive(
            keepAlive: true,
            child: IndexedSemantics(
              index: index,
              child: UserCommentsCard.character(_comments[index]),
            ),
          );
        },
        childCount: _comments.length,
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: false,
        addSemanticIndexes: false,
      ),
    );
  }
}
