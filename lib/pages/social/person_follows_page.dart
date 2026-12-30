import 'package:flutter/material.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/info/person_page.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/social/person_completion.dart';
import 'package:anikumo/services/social/person_follows.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 303 (#8): followed persons list. Opening the
/// page runs the new-work check; new works also land in
/// the notification inbox.
class PersonFollowsPage extends StatefulWidget {
  const PersonFollowsPage({super.key});

  @override
  State<PersonFollowsPage> createState() => _PersonFollowsPageState();
}

class _PersonFollowsPageState extends State<PersonFollowsPage> {
  List<PersonFollow> _follows = const [];
  bool _checking = false;
  // B386 (#36): completion plan, loaded on demand.
  List<PersonCompletion>? _plans;
  bool _loadingPlans = false;

  // B365 (#65): studios and directors first, then voice
  // actors, then other staff.
  static List<PersonFollow> _grouped(List<PersonFollow> follows) {
    int rank(String kind) => switch (kind) {
      personFollowKindStudio => 0,
      personFollowKindDirector => 1,
      personFollowKindVoice => 2,
      _ => 3,
    };
    return [...follows]..sort((a, b) => rank(a.kind).compareTo(rank(b.kind)));
  }

  @override
  void initState() {
    super.initState();
    _follows = _grouped(PersonFollowStore.follows());
    _check();
  }

  /// B390 (#9): [announceEmpty] is set by the explicit
  /// "check all" button so a manual check always reports
  /// back; the automatic on-open check stays silent when
  /// nothing is new.
  Future<void> _check({bool announceEmpty = false}) async {
    // B376 (H1): no new-work check (or inbox writes)
    // behind the guest-hidden page.
    if (_checking || PrivacyGate.guestMode) return;
    setState(() => _checking = true);
    final found = await PersonFollowStore.checkNewWorks(force: true);
    if (!mounted) return;
    setState(() {
      _follows = _grouped(PersonFollowStore.follows());
      _checking = false;
    });
    if (found > 0) {
      AnikumoDialog.showToast(message: S.f('发现 {} 部新作品，已记入通知中心', [found]));
    } else if (announceEmpty) {
      AnikumoDialog.showToast(message: S.t('已检查全部关注人物，暂无新作品'));
    }
  }

  /// B390 (#9): per-kind counts + one-tap check of every
  /// followed person (the app-bar icon alone was easy to
  /// miss and never said what it covered).
  Widget _batchSection(ThemeData theme) {
    const kinds = [
      personFollowKindVoice,
      personFollowKindDirector,
      personFollowKindStudio,
      personFollowKindStaff,
    ];
    final counts = {
      for (final kind in kinds)
        kind: _follows.where((f) => f.kind == kind).length,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final kind in kinds)
                if (counts[kind]! > 0)
                  Chip(
                    label: Text(
                      S.f('{} {} 人', [
                        S.t(personFollowKindLabel(kind)),
                        counts[kind],
                      ]),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: _checking ? null : () => _check(announceEmpty: true),
            icon: _checking
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(AnikumoIcons.refresh_rounded, size: 18),
            label: Text(S.f('一键检查全部新作（{} 人）', [_follows.length])),
          ),
        ],
      ),
    );
  }

  Future<void> _loadPlans() async {
    if (_loadingPlans || PrivacyGate.guestMode) return;
    setState(() => _loadingPlans = true);
    final plans = await PersonCompletionPlan.load();
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _loadingPlans = false;
    });
    if (plans.isEmpty) {
      AnikumoDialog.showToast(message: S.t('补全计划加载失败，请检查网络'));
    }
  }

  Widget _planSection(ThemeData theme) {
    final plans = _plans;
    if (plans == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: OutlinedButton.icon(
          onPressed: _loadingPlans ? null : _loadPlans,
          icon: _loadingPlans
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AnikumoIcons.checklist_rounded, size: 18),
          label: Text(S.t('查看补全计划')),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          S.t('补全计划'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          S.t('按未收藏作品多少排序；只统计，不会自动收藏或标记'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: ImmersivePalette.muted,
          ),
        ),
        for (final plan in plans)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        plan.follow.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    Text(
                      S.f('看过 {}/{} · 待补 {}', [
                        plan.watched,
                        plan.total,
                        plan.pending.length,
                      ]),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ImmersivePalette.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: plan.ratio,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  color: ImmersivePalette.accent,
                  backgroundColor: ImmersivePalette.soft,
                ),
                if (plan.pending.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      [
                        for (final work in plan.pending.take(5))
                          personSubjectDisplayName(work),
                        if (plan.pending.length > 5)
                          S.f('等 {} 部', [plan.pending.length]),
                      ].join('、'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        const Divider(height: 24),
      ],
    );
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) =>
      GuestGuard(title: S.t('关注人物'), builder: _buildGuarded);

  Widget _buildGuarded(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          return Scaffold(
            backgroundColor: ImmersivePalette.background,
            appBar: AppBar(
              backgroundColor: ImmersivePalette.background,
              foregroundColor: ImmersivePalette.ink,
              title: Text(S.t('关注人物')),
              actions: [
                IconButton(
                  tooltip: S.t('检查新作'),
                  onPressed: _checking ? null : _check,
                  icon: _checking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(AnikumoIcons.refresh_rounded),
                ),
              ],
            ),
            body: SafeArea(
              child: _follows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          S.t('还没有关注的人物。在声优或制作人员页面点「关注」，有新作品时会提醒你。'),
                          style: theme.textTheme.bodyLarge,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      itemCount: _follows.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _batchSection(theme),
                              _planSection(theme),
                            ],
                          );
                        }
                        final follow = _follows[index - 1];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: NetworkImgLayer(
                              src: follow.image,
                              width: 45,
                              height: 60,
                              fit: BoxFit.cover,
                            ),
                          ),
                          title: Text(
                            follow.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${S.t(personFollowKindLabel(follow.kind))} · '
                            '${follow.latestSubjectName.isEmpty ? S.f('已记录 {} 部作品', [follow.knownSubjectIds.length]) : S.f('最新作品：{}', [follow.latestSubjectName])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            tooltip: S.t('取消关注'),
                            icon: const Icon(
                              AnikumoIcons.favorite_rounded,
                              color: ImmersivePalette.accent,
                            ),
                            onPressed: () async {
                              await PersonFollowStore.unfollow(follow.personId);
                              if (!mounted) return;
                              setState(
                                () => _follows = _grouped(
                                  PersonFollowStore.follows(),
                                ),
                              );
                            },
                          ),
                          onTap: () => showAdaptiveBottomSheet<void>(
                            immersive: true,
                            context: context,
                            builder: (_) => PersonPage(
                              personId: follow.personId,
                              personName: follow.name,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          );
        },
      ),
    );
  }
}
