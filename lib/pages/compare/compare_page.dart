import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/compare/work_compare.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 305 (#23): side-by-side work comparison.
/// Immersive dark like the detail pages it is reached
/// from; the best score / largest count cells carry
/// the warm-sand highlight, missing fields show '—'.
class ComparePage extends StatefulWidget {
  const ComparePage({super.key});

  @override
  State<ComparePage> createState() => _ComparePageState();
}

class _ComparePageState extends State<ComparePage> {
  @override
  Widget build(BuildContext context) {
    final entries = CompareTray.entries;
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
              title: Text(S.t('条目对比')),
              actions: [
                if (entries.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(CompareTray.clear),
                    child: Text(S.t('清空')),
                  ),
              ],
            ),
            body: entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        S.t('还没有加入对比的作品。在详情页点对比图标，或在搜索结果上长按加入，最多 3 个。'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      _headerRow(theme, entries),
                      const SizedBox(height: 16),
                      _row(
                        theme,
                        entries,
                        S.t('评分'),
                        (e) => e.score?.toStringAsFixed(1) ?? '—',
                        highlight: bestScoreIndex(entries),
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('集数'),
                        (e) => e.count == null
                            ? '—'
                            : '${e.count} ${S.t(e.countUnit)}',
                        highlight: largestCountIndex(entries),
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('放送'),
                        (e) => e.date.isEmpty ? '—' : e.date,
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('收藏状态'),
                        (e) =>
                            e.collectLabel.isEmpty ? '—' : S.t(e.collectLabel),
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('已看进度'),
                        (e) => e.progressLabel.isEmpty ? '—' : e.progressLabel,
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('标签'),
                        (e) => e.tags.isEmpty ? '—' : e.tags.join(' · '),
                      ),
                      _row(
                        theme,
                        entries,
                        S.t('简介'),
                        (e) => e.summary.isEmpty ? '—' : e.summary,
                        maxLines: 8,
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }

  Widget _headerRow(ThemeData theme, List<CompareEntry> entries) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in entries)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: entry.coverUrl.isEmpty
                            ? Container(
                                height: 150,
                                color: ImmersivePalette.soft,
                                child: const Center(
                                  child: Icon(
                                    AnikumoIcons.movie_rounded,
                                    color: ImmersivePalette.muted,
                                  ),
                                ),
                              )
                            : CachedNetworkImage(
                                imageUrl: entry.coverUrl,
                                height: 150,
                                width: double.infinity,
                                // B348b: 150dp-tall cover decode cap.
                                memCacheHeight:
                                    (150 *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                        .round(),
                                fit: BoxFit.cover,
                                errorWidget: (_, _, _) => Container(
                                  height: 150,
                                  color: ImmersivePalette.soft,
                                ),
                              ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: IconButton(
                          tooltip: S.t('移除'),
                          visualDensity: VisualDensity.compact,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.black.withValues(
                              alpha: 0.45,
                            ),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(
                            AnikumoIcons.close_rounded,
                            size: 16,
                          ),
                          onPressed: () =>
                              setState(() => CompareTray.remove(entry.key)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    S.t(entry.zone),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: ImmersivePalette.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(
    ThemeData theme,
    List<CompareEntry> entries,
    String label,
    String Function(CompareEntry) value, {
    int highlight = -1,
    int maxLines = 3,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < entries.length; i++)
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: i == highlight
                          ? ImmersivePalette.accent.withValues(alpha: 0.16)
                          : ImmersivePalette.soft,
                      borderRadius: BorderRadius.circular(10),
                      border: i == highlight
                          ? Border.all(color: ImmersivePalette.accent)
                          : null,
                    ),
                    child: Text(
                      value(entries[i]),
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: i == highlight ? ImmersivePalette.accent : null,
                        fontWeight: i == highlight
                            ? FontWeight.w800
                            : FontWeight.w500,
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
