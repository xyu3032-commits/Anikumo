import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/bean/widget/empty_state_widget.dart';
import 'package:anikumo/services/download/download_manager.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// Batch 300 (#21): pending download queue with drag
/// reorder and pin-to-front. Anime and film share the
/// same DownloadManager queue, so both download pages
/// open this. Running downloads are not listed and are
/// never interrupted by reordering.
class DownloadQueuePage extends StatefulWidget {
  const DownloadQueuePage({super.key});

  @override
  State<DownloadQueuePage> createState() => _DownloadQueuePageState();
}

class _DownloadQueuePageState extends State<DownloadQueuePage> {
  @override
  Widget build(BuildContext context) {
    final manager = context.read<IDownloadManager>();
    final queued = manager.queuedRequests;
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t('下载队列')),
        actions: [
          IconButton(
            icon: const Icon(AnikumoIcons.refresh_rounded),
            tooltip: S.t('刷新'),
            onPressed: () => setState(() {}),
          ),
        ],
      ),
      body: queued.isEmpty
          ? GeneralEmptyState(
              icon: AnikumoIcons.downloading_rounded,
              title: S.t('暂无排队中的下载'),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    S.t('拖动排序，排在前面的先下载；正在下载的不受影响'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: queued.length,
                    onReorderItem: (oldIndex, newIndex) {
                      manager.reorderQueued(oldIndex, newIndex);
                      setState(() {});
                    },
                    itemBuilder: (context, index) {
                      final request = queued[index];
                      final name = request.episode.episodeName.isNotEmpty
                          ? request.episode.episodeName
                          : S.f('第{}集', [request.episodeNumber]);
                      return ListTile(
                        key: ValueKey(
                          '${request.recordKey}_${request.episodeNumber}',
                        ),
                        leading: Text('${index + 1}'),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          request.pluginName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                AnikumoIcons.vertical_align_top_rounded,
                              ),
                              tooltip: S.t('优先下载'),
                              onPressed: index == 0
                                  ? null
                                  : () {
                                      manager.prioritizeQueued(
                                        request.recordKey,
                                        request.episodeNumber,
                                      );
                                      setState(() {});
                                    },
                            ),
                            const Icon(AnikumoIcons.drag_indicator_rounded),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
