import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/stats/mood_log.dart';

/// Batch 329 (#20): record a mood for a work/episode and
/// see its mood trajectory. Opened from the detail page
/// menu; recording is optional and the end-of-episode
/// prompt can be turned off inside the sheet.
Future<void> showMoodSheet(
  BuildContext context, {
  required String workKey,
  required String workTitle,
  String episodeLabel = '',
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _MoodSheet(
      workKey: workKey,
      workTitle: workTitle,
      episodeLabel: episodeLabel,
    ),
  );
}

class _MoodSheet extends StatefulWidget {
  const _MoodSheet({
    required this.workKey,
    required this.workTitle,
    required this.episodeLabel,
  });

  final String workKey;
  final String workTitle;
  final String episodeLabel;

  @override
  State<_MoodSheet> createState() => _MoodSheetState();
}

class _MoodSheetState extends State<_MoodSheet> {
  String? _picked;
  final _noteController = TextEditingController();
  late bool _prompt = MoodLog.promptEnabled();

  List<MoodEntry> get _trajectory =>
      MoodLog.trajectory(MoodLog.all(), widget.workKey);

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final moodId = _picked;
    if (moodId == null) return;
    await MoodLog.add(
      workKey: widget.workKey,
      workTitle: widget.workTitle,
      episodeLabel: widget.episodeLabel,
      moodId: moodId,
      note: _noteController.text,
    );
    if (!mounted) return;
    setState(() {
      _picked = null;
      _noteController.clear();
    });
    AnikumoDialog.showToast(message: S.t('情绪已记录'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trajectory = _trajectory;
    final average = MoodLog.averageScore(trajectory);
    final dominant = MoodLog.dominantMood(trajectory);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.t('观影情绪'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                widget.episodeLabel.isEmpty
                    ? widget.workTitle
                    : '${widget.workTitle} · ${widget.episodeLabel}',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in kMoodPresets)
                    ChoiceChip(
                      label: Text(S.t(preset.label)),
                      selected: _picked == preset.id,
                      onSelected: (_) => setState(() => _picked = preset.id),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                maxLength: 60,
                decoration: InputDecoration(
                  hintText: S.t('一句话记下这一集的感觉（可选）'),
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _picked == null ? null : _save,
                      child: Text(S.t('记录情绪')),
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(S.t('看完后提示记录情绪')),
                value: _prompt,
                onChanged: (value) async {
                  setState(() => _prompt = value);
                  await MoodLog.setPromptEnabled(value);
                },
              ),
              const Divider(),
              Text(
                S.t('情绪轨迹'),
                style: theme.textTheme.titleSmall,
              ),
              if (trajectory.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(S.t('还没有记录，看完一集后来记一笔吧')),
                )
              else ...[
                if (average != null && dominant != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      S.f('共 {} 条 · 平均 {} · 最常是「{}」', [
                        trajectory.length,
                        average.toStringAsFixed(1),
                        S.t(moodPresetById(dominant)?.label ?? ''),
                      ]),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                for (final entry in trajectory.reversed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      entry.score > 0
                          ? Icons.sentiment_satisfied_alt_rounded
                          : entry.score < 0
                              ? Icons.sentiment_dissatisfied_rounded
                              : Icons.sentiment_neutral_rounded,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(
                      [
                        S.t(moodPresetById(entry.moodId)?.label ?? ''),
                        if (entry.episodeLabel.isNotEmpty) entry.episodeLabel,
                      ].join(' · '),
                    ),
                    subtitle: entry.note.isEmpty ? null : Text(entry.note),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      tooltip: S.t('删除这条记录'),
                      onPressed: () async {
                        await MoodLog.remove(entry.id);
                        if (mounted) setState(() {});
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
