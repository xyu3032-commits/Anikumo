import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:skeletonizer/skeletonizer.dart';

import 'package:anikumo/modules/manga/manga_item.dart';
import 'package:anikumo/pages/manga/manga_widgets.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/utils/constants.dart';

/// B401: unified loading representation for the manga
/// zone — skeleton grid + stage wording （连接源/解析/
/// 页图） + elapsed timeout hint + cancel, and one shared
/// list footer for every paged grid （更多表示）.
enum MangaLoadStage { connect, parse, pages }

extension MangaLoadStageLabel on MangaLoadStage {
  String get label => switch (this) {
        MangaLoadStage.connect => S.t('正在连接源…'),
        MangaLoadStage.parse => S.t('正在解析列表…'),
        MangaLoadStage.pages => S.t('正在加载页图…'),
      };
}

void _noop() {}

const _skeletonItem = MangaItem(
  id: '',
  title: '加载中的漫画标题样本',
  description: '',
  coverUrl: '',
  author: '',
  status: 'ongoing',
  year: null,
  tags: [],
);

/// Skeleton cover wall with a stage header. After
/// [slowAfter] the header admits it is taking long and
/// offers cancel (when [onCancel] is given) instead of
/// spinning silently forever.
class MangaSkeletonGrid extends StatefulWidget {
  const MangaSkeletonGrid({
    super.key,
    required this.columns,
    this.stage = MangaLoadStage.connect,
    this.sourceName = '',
    this.onCancel,
    this.slowAfter = const Duration(seconds: 8),
  });

  final int columns;
  final MangaLoadStage stage;
  final String sourceName;
  final VoidCallback? onCancel;
  final Duration slowAfter;

  @override
  State<MangaSkeletonGrid> createState() => _MangaSkeletonGridState();
}

class _MangaSkeletonGridState extends State<MangaSkeletonGrid> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.slowAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _slow
                      ? S.t('加载较慢，源可能繁忙或网络不佳')
                      : widget.sourceName.isEmpty
                          ? widget.stage.label
                          : '${widget.stage.label} ${widget.sourceName}',
                  style: theme.textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_slow && widget.onCancel != null)
                TextButton(
                  onPressed: widget.onCancel,
                  child: Text(S.t('取消加载')),
                ),
            ],
          ),
        ),
        Expanded(
          child: Skeletonizer.zone(
            child: GridView.builder(
              scrollCacheExtent: const ScrollCacheExtent.pixels(700),
              padding: const EdgeInsets.fromLTRB(
                StyleString.pagePadding,
                8,
                StyleString.pagePadding,
                StyleString.sectionSpace,
              ),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: widget.columns,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                childAspectRatio: 0.52,
              ),
              itemCount: widget.columns * 4,
              itemBuilder: (context, index) => const MangaRailCard(
                item: _skeletonItem,
                width: double.infinity,
                onTap: _noop,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shared paged-list footer: loading-more spinner with
/// count, failure with retry, end-of-list with total,
/// or the keep-scrolling hint.
class MangaListFooter extends StatelessWidget {
  const MangaListFooter({
    super.key,
    required this.loadingMore,
    required this.loadMoreFailed,
    required this.hasMore,
    required this.count,
    required this.onRetry,
  });

  final bool loadingMore;
  final bool loadMoreFailed;
  final bool hasMore;
  final int count;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    if (loadingMore) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 8),
          Text(S.f('已加载 {} 部，正在加载更多…', [count]), style: style),
        ],
      );
    }
    if (loadMoreFailed) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(S.t('加载更多失败'), style: style),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: onRetry,
            child: Text(S.t('加载失败，点按重试')),
          ),
        ],
      );
    }
    if (!hasMore) {
      return Text(S.f('没有更多了 · 共 {} 部', [count]), style: style);
    }
    // B417: tappable — when the grid is shorter than the
    // viewport the scroll trigger never fires and loading
    // stalled at the first page.
    return OutlinedButton(
      onPressed: onRetry,
      child: Text(S.f('加载更多 · 已加载 {} 部', [count])),
    );
  }
}

/// Linear stage progress for multi-step loads
/// (diagnostics / chapter pages): done/total + label.
class MangaStageProgress extends StatelessWidget {
  const MangaStageProgress({
    super.key,
    required this.stage,
    required this.done,
    required this.total,
    this.onCancel,
  });

  final MangaLoadStage stage;
  final int done;
  final int total;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                total > 0
                    ? S.f('{}（{}/{}）', [stage.label, done, total])
                    : stage.label,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (onCancel != null)
              TextButton(
                onPressed: onCancel,
                child: Text(S.t('取消加载')),
              ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: total > 0 ? (done / total).clamp(0, 1) : null,
        ),
      ],
    );
  }
}
