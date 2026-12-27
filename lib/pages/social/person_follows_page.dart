import 'package:flutter/material.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/info/person_page.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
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

  // B365 (#65): studios and directors first, then voice
  // actors, then other staff.
  static List<PersonFollow> _grouped(List<PersonFollow> follows) {
    int rank(String kind) => switch (kind) {
      personFollowKindStudio => 0,
      personFollowKindDirector => 1,
      personFollowKindVoice => 2,
      _ => 3,
    };
    return [...follows]
      ..sort((a, b) => rank(a.kind).compareTo(rank(b.kind)));
  }

  @override
  void initState() {
    super.initState();
    _follows = _grouped(PersonFollowStore.follows());
    _check();
  }

  Future<void> _check() async {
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
      AnikumoDialog.showToast(
        message: S.f('发现 {} 部新作品，已记入通知中心', [found]),
      );
    }
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('关注人物'),
    builder: _buildGuarded,
  );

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
                      itemCount: _follows.length,
                      itemBuilder: (context, index) {
                        final follow = _follows[index];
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
                              await PersonFollowStore.unfollow(
                                follow.personId,
                              );
                              if (!mounted) return;
                              setState(
                                () => _follows = _grouped(PersonFollowStore.follows()),
                              );
                            },
                          ),
                          onTap: () => showAdaptiveBottomSheet<void>(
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
