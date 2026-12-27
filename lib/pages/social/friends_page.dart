import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/social/bangumi_friends.dart';
import 'package:anikumo/services/social/watch_leaderboard.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 303 (#7): friends activity. Needs the Bangumi
/// login (the friend list is per-account); logged out
/// shows the guide instead of invented data.
class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  bool _loading = true;
  bool _loggedOut = false;
  String? _error;
  List<BangumiFriend> _friends = const [];
  List<FriendActivity> _activity = const [];
  // Batch 315 (#32): leaderboard period + profile board.
  LeaderboardPeriod _period = LeaderboardPeriod.week;
  List<LeaderboardRow> _profileRows = const [];

  @override
  void initState() {
    super.initState();
    _load();
    _loadProfileRows();
  }

  Future<void> _loadProfileRows() async {
    final rows =
        await WatchLeaderboardService.profileRows(_period, DateTime.now());
    if (mounted) setState(() => _profileRows = rows);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final token =
        readSettingOrDefault(SettingsKeys.bangumiAccessToken).trim();
    if (token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loggedOut = true;
      });
      return;
    }
    try {
      final user = await BangumiApi.getCurrentUser();
      final username = user?.username ?? '';
      if (username.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loggedOut = true;
        });
        return;
      }
      final friends = await BangumiFriendsService.fetchFriends(username);
      final activity = await BangumiFriendsService.fetchActivity(friends);
      if (!mounted) return;
      setState(() {
        _friends = friends;
        _activity = activity;
        _loading = false;
        _loggedOut = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = S.t('好友动态加载失败，请检查网络后重试。');
      });
    }
  }

  String _typeLabel(int type) => switch (type) {
        1 => S.t('想看'),
        2 => S.t('看过'),
        3 => S.t('在看'),
        4 => S.t('搁置'),
        5 => S.t('抛弃'),
        _ => S.t('收藏'),
      };

  String _dateLabel(DateTime? at) {
    if (at == null) return '';
    final local = at.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  Future<void> _openSubject(int subjectId) async {
    final item = await BangumiApi.getBangumiInfoByID(subjectId);
    if (!mounted || item == null) return;
    context.pushNamed('/info/', arguments: item);
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('好友动态'),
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
              title: Text(S.t('好友动态')),
              actions: [
                IconButton(
                  tooltip: S.t('刷新'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(AnikumoIcons.refresh_rounded),
                ),
              ],
            ),
            body: SafeArea(child: _body(theme)),
          );
        },
      ),
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loggedOut) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
        children: [
          Text(
            S.t('登录后才能看好友动态。'),
            style: theme.textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Center(
            child: FilledButton(
              onPressed: () => context.pushNamed('/settings/sync'),
              child: Text(S.t('去登录')),
            ),
          ),
          const SizedBox(height: 32),
          ..._leaderboardSection(theme, withFriends: false),
        ],
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: theme.textTheme.bodyLarge),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _load,
                child: Text(S.t('重试')),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Text(
          S.f('好友（{}）', [_friends.length]),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        if (_friends.isEmpty)
          Text(S.t('暂无好友。'), style: theme.textTheme.bodyMedium)
        else
          SizedBox(
            height: 84,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _friends.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final friend = _friends[index];
                return SizedBox(
                  width: 60,
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: ImmersivePalette.soft,
                        backgroundImage: friend.avatar.isEmpty
                            ? null
                            : NetworkImage(friend.avatar),
                        child: friend.avatar.isEmpty
                            ? const Icon(AnikumoIcons.people_alt_rounded)
                            : null,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        friend.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 24),
        ..._leaderboardSection(theme, withFriends: true),
        const SizedBox(height: 24),
        Text(
          S.t('最近动态'),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (_activity.isEmpty)
          Text(S.t('暂无好友动态。'), style: theme.textTheme.bodyMedium),
        for (final row in _activity)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: NetworkImgLayer(
                src: row.subjectImage,
                width: 45,
                height: 60,
                fit: BoxFit.cover,
              ),
            ),
            title: Text(
              row.subjectName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              [
                row.friend.displayName,
                _typeLabel(row.collectionType),
                if (row.rate > 0) S.f('评分 {}', [row.rate]),
                _dateLabel(row.updatedAt),
              ].where((s) => s.isNotEmpty).join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(
              AnikumoIcons.chevron_right_rounded,
              size: 18,
            ),
            onTap: () => _openSubject(row.subjectId),
          ),
      ],
    );
  }

  /// Batch 315 (#32): watch leaderboard. Friend minutes
  /// are not exposed by any public endpoint, so friends
  /// rank by works touched and the note says so; my row
  /// and the local-profile board use real local history.
  List<Widget> _leaderboardSection(
    ThemeData theme, {
    required bool withFriends,
  }) {
    final now = DateTime.now();
    final friendBoard = withFriends
        ? sortLeaderboardRows([
            myLeaderboardRow(
              GStorage.histories.values,
              _period,
              now,
              name: S.t('我'),
            ),
            ...friendLeaderboardRows(_friends, _activity, _period, now),
          ])
        : const <LeaderboardRow>[];
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              S.t('观看排行榜'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SegmentedButton<LeaderboardPeriod>(
            segments: [
              ButtonSegment(
                value: LeaderboardPeriod.week,
                label: Text(S.t('本周')),
              ),
              ButtonSegment(
                value: LeaderboardPeriod.month,
                label: Text(S.t('本月')),
              ),
            ],
            selected: {_period},
            onSelectionChanged: (selection) {
              setState(() => _period = selection.first);
              _loadProfileRows();
            },
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (withFriends) ...[
        for (var i = 0; i < friendBoard.length; i++)
          _rankRow(theme, i + 1, friendBoard[i]),
        Text(
          S.t('好友时长不可见，按本期在看/看过作品数排名；你的集数与时长来自本机记录。'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
      ],
      Text(
        S.t('本机档案榜'),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 4),
      if (_profileRows.length <= 1)
        Text(
          S.t('只有一个档案时没有可比对象，可在我的页新建档案。'),
          style: theme.textTheme.bodySmall,
        ),
      for (var i = 0; i < _profileRows.length; i++)
        _rankRow(theme, i + 1, _profileRows[i]),
    ];
  }

  Widget _rankRow(ThemeData theme, int rank, LeaderboardRow row) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: SizedBox(
        width: 28,
        child: Text(
          '$rank',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: rank <= 3 ? ImmersivePalette.accent : null,
          ),
        ),
      ),
      title: Text(
        row.isMe && !row.isProfile ? row.name : row.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: row.isMe
            ? const TextStyle(fontWeight: FontWeight.w700)
            : null,
      ),
      trailing: Text(
        [
          S.f('{} 集', [row.episodes]),
          if (row.minutes != null) S.f('{} 分钟', [row.minutes]),
        ].join(' · '),
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}
