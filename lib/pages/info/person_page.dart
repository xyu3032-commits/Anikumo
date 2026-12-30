import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/material_bottom_sheet.dart';
import 'package:anikumo/bean/widget/bangumi_avatar.dart';
import 'package:anikumo/bean/widget/content_section.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/bean/widget/error_widget.dart';
import 'package:anikumo/bean/widget/tonal_card.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/characters/actor_item.dart';
import 'package:anikumo/modules/person/person_full_item.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/pages/info/character_page.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 288 (#10): 声优页 — a person's （人物） page,
/// reached by tapping a voice actor on a character's
/// page. Everything shown comes from Bangumi's public
/// person endpoints (detail / characters / subjects);
/// a section whose endpoint fails or returns nothing
/// shows its own empty/error state instead of invented
/// content.
class PersonPage extends StatefulWidget {
  const PersonPage({
    super.key,
    required this.personId,
    required this.personName,
  });

  final int personId;
  final String personName;

  static void show(BuildContext context, {required ActorItem actor}) {
    showAdaptiveBottomSheet<void>(
      immersive: true,
      context: context,
      builder: (context) =>
          PersonPage(personId: actor.id, personName: actor.name),
    );
  }

  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  PersonFullItem? _person;
  List<PersonCharacterEntry>? _characters;
  List<PersonSubjectEntry>? _subjects;
  bool _charactersError = false;
  bool _subjectsError = false;
  bool _followBusy = false; // B347 in-flight guard

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadAll();
    });
  }

  Future<void> _loadAll() async {
    setState(() {
      _person = null;
      _characters = null;
      _subjects = null;
      _charactersError = false;
      _subjectsError = false;
    });
    final personFuture = BangumiApi.getPersonByID(widget.personId);
    final charactersFuture = BangumiApi.getPersonCharactersByID(widget.personId)
        .then((list) {
          if (mounted) setState(() => _characters = list);
        })
        .catchError((_) {
          if (mounted) setState(() => _charactersError = true);
        });
    final subjectsFuture = BangumiApi.getPersonSubjectsByID(widget.personId)
        .then((list) {
          if (mounted) setState(() => _subjects = list);
        })
        .catchError((_) {
          if (mounted) setState(() => _subjectsError = true);
        });
    final person = await personFuture;
    if (mounted) setState(() => _person = person);
    await Future.wait([charactersFuture, subjectsFuture]);
  }

  String get _displayName {
    final person = _person;
    if (person != null && person.nameCn.isNotEmpty) return person.nameCn;
    if (person != null && person.name.isNotEmpty) return person.name;
    return widget.personName;
  }

  @override
  Widget build(BuildContext context) {
    // B377: same theme leak as CharacterPage — pushed
    // full-screen from the graph/follows, so carry the
    // immersive dark theme, opaque background and top
    // safe area instead of transparent + light theme.
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: ImmersivePalette.background,
        body: SafeArea(
          child: Column(
            children: [
              MaterialBottomSheetHeader(
                title: _displayName.isEmpty ? S.t('人物') : _displayName,
                onClose: () => Navigator.of(context).pop(),
              ),
              Expanded(child: _body),
            ],
          ),
        ),
      ),
    );
  }

  Widget get _body {
    final person = _person;
    if (person == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (person.id == 0) {
      return GeneralErrorWidget(
        title: S.t('人物资料加载失败'),
        errMsg: S.t('请检查网络连接后重试。'),
        onRetry: _loadAll,
      );
    }
    return SingleChildScrollView(
      key: const PageStorageKey('person-info'),
      padding: materialBottomSheetContentPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _profileCard(person),
          if (person.summary.isNotEmpty) ...[
            const SizedBox(height: 24),
            ContentSection(
              title: S.t('人物简介'),
              // B378: inner context (immersive descendant).
              child: Builder(
                builder: (context) => SelectableText(
                  person.summary,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyLarge?.copyWith(height: 1.65),
                ),
              ),
            ),
          ],
          _charactersSection(person),
          _subjectsSection(),
          if (person.infobox.isNotEmpty) ...[
            const SizedBox(height: 24),
            ContentSection.group(
              title: S.t('更多资料'),
              children: [
                for (final field in person.infobox)
                  if (field.key != '简体中文名')
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: _infoField(field.key, field.value),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _toggleFollow(bool following, PersonFullItem person) async {
    if (following) {
      await PersonFollowStore.unfollow(widget.personId);
    } else {
      var subjects = _subjects;
      subjects ??= await BangumiApi.getPersonSubjectsByID(
        widget.personId,
      ).catchError((_) => const <PersonSubjectEntry>[]);
      await PersonFollowStore.follow(
        personId: widget.personId,
        name: _displayName,
        image: person.image,
        subjects: subjects,
        // B365 (#65): classify studio / director / voice
        // so the follow list can group them.
        kind: classifyPersonFollowKind(
          careers: person.careers,
          subjects: subjects,
        ),
      );
    }
    if (mounted) setState(() {});
  }

  Widget _profileCard(PersonFullItem person) {
    final originalName = person.name;
    // B378: inner Builder context — State context is above
    // the immersive Theme (light ink on the dark card).
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return TonalCard(
          padding: const EdgeInsets.all(20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (person.image.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: NetworkImgLayer(
                    src: person.image,
                    width: 84,
                    height: 112,
                    fit: BoxFit.cover,
                  ),
                ),
              if (person.image.isNotEmpty) const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      _displayName.isEmpty ? S.t('人物') : _displayName,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (originalName.isNotEmpty &&
                        originalName != _displayName) ...[
                      const SizedBox(height: 6),
                      SelectableText(
                        originalName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (person.careers.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final career in person.careers)
                            Chip(
                              label: Text(personCareerLabel(career)),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ],
                    // Batch 303 (#8): follow for new-work
                    // alerts; the loaded subjects become the
                    // baseline snapshot.
                    const SizedBox(height: 12),
                    Builder(
                      builder: (context) {
                        final following = PersonFollowStore.isFollowing(
                          widget.personId,
                        );
                        return FilledButton.tonalIcon(
                          onPressed: _followBusy
                              ? null
                              : () async {
                                  if (_followBusy) return;
                                  setState(() => _followBusy = true);
                                  try {
                                    await _toggleFollow(following, person);
                                  } finally {
                                    if (mounted) {
                                      setState(() => _followBusy = false);
                                    }
                                  }
                                },
                          icon: Icon(
                            following
                                ? AnikumoIcons.favorite_rounded
                                : AnikumoIcons.favorite_border_rounded,
                            size: 18,
                          ),
                          label: Text(following ? S.t('已关注') : S.t('关注')),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _charactersSection(PersonFullItem person) {
    final characters = _characters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        ContentSection(
          title: S.t('出演角色'),
          child: _sectionBody(
            loading: characters == null && !_charactersError,
            error: _charactersError,
            empty: characters != null && characters.isEmpty,
            emptyText: S.t('暂无出演记录'),
            child: Column(
              children: [
                for (final entry in characters ?? const [])
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: BangumiAvatar(imageUrl: entry.characterImage),
                    title: Text(
                      entry.characterName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        if (entry.subjectNameCn.isNotEmpty)
                          entry.subjectNameCn
                        else if (entry.subjectName.isNotEmpty)
                          entry.subjectName,
                        if (entry.role.isNotEmpty) entry.role,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: _collectedIds.contains(entry.id)
                        ? const Icon(
                            Icons.favorite_rounded,
                            size: 18,
                            color: Colors.pinkAccent,
                          )
                        : IconButton(
                            tooltip: S.t('收藏到想看'),
                            icon: const Icon(
                              Icons.favorite_border_rounded,
                              size: 20,
                            ),
                            onPressed: entry.id == 0 || _collectBusy
                                ? null
                                : () => _collectWorks([entry]),
                          ),
                    onTap: entry.characterId == 0
                        ? null
                        : () => showAdaptiveBottomSheet<void>(
                            immersive: true,
                            context: context,
                            builder: (context) => CharacterPage(
                              characterID: entry.characterId,
                              characterName: entry.characterName,
                              characterRelation: entry.role,
                              actors: [
                                ActorItem(
                                  id: widget.personId,
                                  type: 1,
                                  name: _displayName,
                                  avator: ActorAvator(
                                    small: person.image,
                                    medium: person.image,
                                    grid: person.image,
                                    large: person.image,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool _collectBusy = false;

  BangumiItem _itemFor(PersonSubjectEntry entry) => BangumiItem.fromJson({
    'id': entry.id,
    'type': entry.type == 0 ? 2 : entry.type,
    'name': entry.name,
    'name_cn': entry.nameCn,
    'image': entry.image,
    'rating': {
      'rank': 0,
      'score': 0.0,
      'total': 0,
      'count': <String, dynamic>{},
    },
  });

  Set<int> get _collectedIds => {
    for (final item in GStorage.collectibles.values) item.bangumiItem.id,
  };

  /// B364 (#64): one-tap collect as 想看 (type 2);
  /// already-collected works keep their existing type.
  Future<void> _collectWorks(List<PersonSubjectEntry> works) async {
    if (_collectBusy) return;
    if (works.isEmpty) {
      AnikumoDialog.showToast(message: S.t('参与作品已全部收藏'));
      return;
    }
    setState(() => _collectBusy = true);
    var added = 0;
    try {
      final controller = inject<CollectController>();
      // B379 （高1): isolate per work — one bad entry (or a
      // single failed write) must not abort the rest of a
      // one-tap collect.
      for (final entry in works) {
        try {
          await controller.addCollect(_itemFor(entry), type: 2);
          added++;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _collectBusy = false);
    }
    if (!mounted) return;
    AnikumoDialog.showToast(
      message: added > 0 ? S.f('已收藏 {} 部到「想看」', [added]) : S.t('收藏失败，请稍后再试'),
    );
  }

  Widget _subjectsSection() {
    final subjects = _subjects;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        if (subjects != null && subjects.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _collectBusy
                  ? null
                  : () => _collectWorks(
                      collectablePersonWorks(subjects, _collectedIds),
                    ),
              icon: const Icon(Icons.favorite_border_rounded, size: 18),
              label: Text(S.t('一键收藏全部到想看')),
            ),
          ),
        ContentSection(
          title: S.t('参与作品'),
          child: _sectionBody(
            loading: subjects == null && !_subjectsError,
            error: _subjectsError,
            empty: subjects != null && subjects.isEmpty,
            emptyText: S.t('暂无参与作品'),
            child: Column(
              children: [
                for (final entry in subjects ?? const [])
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: NetworkImgLayer(
                        src: entry.image,
                        width: 45,
                        height: 60,
                        fit: BoxFit.cover,
                      ),
                    ),
                    title: Text(
                      entry.nameCn.isNotEmpty ? entry.nameCn : entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: entry.staff.isEmpty
                        ? null
                        : Text(
                            entry.staff,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: const Icon(
                      AnikumoIcons.chevron_right_rounded,
                      size: 18,
                    ),
                    onTap: entry.id == 0
                        ? null
                        : () => context.pushNamed(
                            '/info/',
                            arguments: _itemFor(entry),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionBody({
    required bool loading,
    required bool error,
    required bool empty,
    required String emptyText,
    required Widget child,
  }) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (error) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        // B378: inner context for the immersive error colour.
        child: Builder(
          builder: (context) => Text(
            S.t('加载失败，请检查网络连接后重试。'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      );
    }
    if (empty) {
      return GeneralEmptyState(
        icon: AnikumoIcons.person_outline_rounded,
        title: emptyText,
        compact: true,
      );
    }
    return child;
  }

  Widget _infoField(String label, String value) {
    // B378: inner Builder context (immersive descendant).
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            SelectableText(
              value,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
            ),
          ],
        );
      },
    );
  }
}

/// Bangumi's person career enum → display label. Values
/// outside the known enum are shown as-is.
String personCareerLabel(String career) {
  switch (career) {
    case 'seiyu':
      return S.t('声优');
    case 'mangaka':
      return S.t('漫画家');
    case 'artist':
      return S.t('画师');
    case 'illustrator':
      return S.t('插画师');
    case 'writer':
      return S.t('作家');
    case 'actor':
      return S.t('演员');
    case 'producer':
      return S.t('制作人');
    case 'director':
      return S.t('导演');
    case 'music':
      return S.t('音乐');
    default:
      return career;
  }
}
