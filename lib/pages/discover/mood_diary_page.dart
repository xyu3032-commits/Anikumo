import 'package:flutter/material.dart';

import 'package:anikumo/pages/discover/mood_rating_page.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/stats/mood_diary.dart';
import 'package:anikumo/services/stats/mood_log.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B372 (#25): mood diary — the after-episode mood
/// records as a diary: monthly valence curve (only
/// recorded days, gaps stay gaps), dominant mood,
/// streak, and the entries themselves. Entries can
/// also be added manually here.
class MoodDiaryPage extends StatefulWidget {
  const MoodDiaryPage({super.key});

  @override
  State<MoodDiaryPage> createState() => _MoodDiaryPageState();
}

class _MoodDiaryPageState extends State<MoodDiaryPage> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  void _shiftMonth(int delta) => setState(() {
    _month = DateTime(_month.year, _month.month + delta);
  });

  Future<void> _addEntry() async {
    var moodId = kMoodPresets.first.id;
    final titleController = TextEditingController();
    final noteController = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text(S.t('记一笔心情')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in kMoodPresets)
                    ChoiceChip(
                      label: Text(S.t(preset.label)),
                      selected: moodId == preset.id,
                      onSelected: (_) => setLocal(() => moodId = preset.id),
                    ),
                ],
              ),
              TextField(
                controller: titleController,
                decoration: InputDecoration(labelText: S.t('作品（可空）')),
              ),
              TextField(
                controller: noteController,
                decoration: InputDecoration(labelText: S.t('一句话（可空）')),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(S.t('保存')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await MoodLog.add(
      workKey: 'diary:${DateTime.now().millisecondsSinceEpoch}',
      workTitle: titleController.text.trim(),
      episodeLabel: '',
      moodId: moodId,
      note: noteController.text.trim(),
    );
    if (mounted) setState(() {});
  }

  /// B375: deleting a diary entry is destructive and
  /// was one tap with no undo — confirm first.
  Future<void> _confirmDelete(MoodEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('删除这条心情记录？')),
        content: Text(
          entry.workTitle.isEmpty
              ? S.t('删除后无法恢复。')
              : S.f('将删除「{}」的心情记录，删除后无法恢复。', [entry.workTitle]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('删除')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await MoodLog.remove(entry.id);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // B375: guest mode hides the mood diary.
    if (PrivacyGate.guestMode) {
      return Theme(
        data: immersiveHomeTheme(Theme.of(context)),
        child: Scaffold(
          backgroundColor: ImmersivePalette.background,
          appBar: AppBar(
            backgroundColor: ImmersivePalette.background,
            foregroundColor: ImmersivePalette.ink,
            title: Text(S.t('情绪日记')),
          ),
          body: Center(child: Text(S.t('访客模式下情绪日记已隐藏'))),
        ),
      );
    }
    // B376 (M3): entries tied to a privacy-hidden work
    // stay out of the diary (list, curve and stats).
    // Mood work keys use 'anime:id' or the older
    // 'bangumi:id' spelling for the same work.
    final hidden = PrivacySpace.hiddenChecker();
    // B387 (low): manga mood keys are bare 'source:id'
    // and need the zone prefix to match hidden keys.
    String normalize(String workKey) {
      if (workKey.startsWith('bangumi:')) {
        return 'anime:${workKey.substring(8)}';
      }
      if (workKey.startsWith('anime:') ||
          workKey.startsWith('manga:') ||
          workKey.startsWith('novel:') ||
          workKey.startsWith('film:') ||
          workKey.startsWith('diary:')) {
        return workKey;
      }
      return 'manga:$workKey';
    }

    final all = [
      for (final e in MoodLog.all())
        if (!hidden(normalize(e.workKey))) e,
    ];
    final stats = moodMonthStats(all, year: _month.year, month: _month.month);
    final streak = moodDiaryStreak(all);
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
              title: Text(S.t('情绪日记')),
              actions: [
                IconButton(
                  tooltip: S.t('情绪与评分关联'),
                  icon: const Icon(Icons.insights_rounded),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MoodRatingPage(entries: all),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: S.t('记一笔心情'),
                  icon: const Icon(Icons.add_rounded),
                  onPressed: _addEntry,
                ),
              ],
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: S.t('上个月'),
                        icon: const Icon(Icons.chevron_left_rounded),
                        onPressed: () => _shiftMonth(-1),
                      ),
                      Expanded(
                        child: Text(
                          S.f('{}年{}月', [_month.year, _month.month]),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: S.t('下个月'),
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: () => _shiftMonth(1),
                      ),
                    ],
                  ),
                  Text(
                    stats.entries.isEmpty
                        ? S.t('这个月还没有心情记录。看完一集时记录，或点右上角记一笔。')
                        : S.f('{} 条 · 平均 {} · 最常 {} · 连续记录 {} 天', [
                            stats.entries.length,
                            stats.average!.toStringAsFixed(1),
                            S.t(
                              moodPresetById(stats.dominantMoodId!)?.label ??
                                  '',
                            ),
                            streak,
                          ]),
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 140,
                    child: CustomPaint(
                      painter: _MoodCurvePainter(
                        dailyAverage: stats.dailyAverage,
                        daysInMonth: DateTime(
                          _month.year,
                          _month.month + 1,
                          0,
                        ).day,
                        lineColor: theme.colorScheme.primary,
                        gridColor: theme.dividerColor,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    S.t('曲线只连有记录的日子，空缺不补点。纵轴为心情分 -2 到 2。'),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.insights_rounded),
                    title: Text(S.t('情绪与评分关联')),
                    subtitle: Text(S.t('心情越好评分越高吗？看样本量与相关系数')),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MoodRatingPage(entries: all),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final e in stats.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Chip(
                        label: Text(
                          S.t(moodPresetById(e.moodId)?.label ?? e.moodId),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      title: Text(
                        e.workTitle.isEmpty ? S.t('未命名记录') : e.workTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          '${DateTime.fromMillisecondsSinceEpoch(e.createdMs).month}/${DateTime.fromMillisecondsSinceEpoch(e.createdMs).day}',
                          if (e.episodeLabel.isNotEmpty) e.episodeLabel,
                          if (e.note.isNotEmpty) e.note,
                        ].join(' · '),
                      ),
                      trailing: IconButton(
                        tooltip: S.t('删除'),
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => _confirmDelete(e),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MoodCurvePainter extends CustomPainter {
  _MoodCurvePainter({
    required this.dailyAverage,
    required this.daysInMonth,
    required this.lineColor,
    required this.gridColor,
  });
  final Map<int, double> dailyAverage;
  final int daysInMonth;
  final Color lineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final v in [-2.0, 0.0, 2.0]) {
      final y = _y(size, v);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (dailyAverage.isEmpty) return;
    final days = dailyAverage.keys.toList()..sort();
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    Offset point(int day) => Offset(
      daysInMonth <= 1
          ? size.width / 2
          : (day - 1) / (daysInMonth - 1) * size.width,
      _y(size, dailyAverage[day]!.clamp(-2, 2)),
    );
    // Segments only between consecutive recorded days.
    for (var i = 0; i + 1 < days.length; i++) {
      if (days[i + 1] == days[i] + 1) {
        canvas.drawLine(point(days[i]), point(days[i + 1]), line);
      }
    }
    final dot = Paint()..color = lineColor;
    for (final day in days) {
      canvas.drawCircle(point(day), 3, dot);
    }
  }

  double _y(Size size, double v) => (2 - v) / 4 * size.height;

  @override
  bool shouldRepaint(_MoodCurvePainter old) =>
      old.dailyAverage != dailyAverage || old.daysInMonth != daysInMonth;
}
