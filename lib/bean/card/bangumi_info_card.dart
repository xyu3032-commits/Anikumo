import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:anikumo/bean/widget/collect_button.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

// 视频卡片 - 水平布局
class BangumiInfoCardV extends StatefulWidget {
  const BangumiInfoCardV({
    super.key,
    required this.bangumiItem,
    required this.isLoading,
    required this.showRating,
    this.onRate,
  });

  final BangumiItem bangumiItem;
  final bool isLoading;
  final bool showRating;

  /// Batch 292: when set, a 评分 button sits beside the
  /// collect button in the card's action row (the same
  /// review editor the 吐槽 tab opens).
  final VoidCallback? onRate;

  @override
  State<BangumiInfoCardV> createState() => _BangumiInfoCardVState();
}

class _BangumiInfoCardVState extends State<BangumiInfoCardV> {
  int touchedIndex = -1;

  Widget get voteBarChart {
    return Flexible(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.t('  评分透视:')),
          SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 2,
            child: BarChart(
              duration: Duration(milliseconds: 80),
              BarChartData(
                // alignment: BarChartAlignment.spaceEvenly,
                borderData: FlBorderData(show: false),
                gridData: FlGridData(show: false),
                barTouchData: BarTouchData(
                  touchCallback: (FlTouchEvent event, barTouchResponse) {
                    setState(() {
                      if (!event.isInterestedForInteractions ||
                          barTouchResponse == null ||
                          barTouchResponse.spot == null) {
                        touchedIndex = -1;
                        return;
                      }
                      touchedIndex =
                          barTouchResponse.spot!.touchedBarGroupIndex;
                    });
                  },
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) =>
                        Theme.of(context).colorScheme.inverseSurface,
                    getTooltipItem: (group, groupIndex, rod, rodIndex) {
                      var percentage =
                          widget.bangumiItem.votesCount[groupIndex] /
                          widget.bangumiItem.votes *
                          100;
                      return BarTooltipItem(
                        S.f('{}% ({}人)', [
                          percentage.toStringAsFixed(2),
                          widget.bangumiItem.votesCount[groupIndex],
                        ]),
                        TextStyle(
                          color: Theme.of(context).colorScheme.onInverseSurface,
                        ),
                      );
                    },
                  ),
                ),
                barGroups: List<BarChartGroupData>.generate(
                  10,
                  (i) => BarChartGroupData(
                    x: i + 1,
                    barRods: [
                      BarChartRodData(
                        toY: widget.bangumiItem.votesCount[i].toDouble(),
                        color: touchedIndex == i
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).disabledColor,
                        width: 20,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(5),
                        ),
                      ),
                    ],
                    // showingTooltipIndicators: [0],
                  ),
                ),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 30,
                      getTitlesWidget: (value, meta) => SideTitleWidget(
                        meta: meta,
                        space: 10,
                        child: Text(value.toInt().toString()),
                      ),
                    ),
                  ),
                  topTitles: const AxisTitles(),
                  leftTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 300,
      constraints: BoxConstraints(maxWidth: 950),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.bangumiItem.nameCn == ''
                ? widget.bangumiItem.name
                : (widget.bangumiItem.nameCn),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: ImmersivePalette.ink,
              shadows: kImmersiveTextShadows,
            ),
          ),
          SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 0.65,
                    child: LayoutBuilder(
                      builder: (context, boxConstraints) {
                        final double maxWidth = boxConstraints.maxWidth;
                        final double maxHeight = boxConstraints.maxHeight;
                        return Hero(
                          transitionOnUserGestures: true,
                          flightShuttleBuilder:
                              NetworkImgLayer.heroFlightShuttleBuilder,
                          tag: widget.bangumiItem.id,
                          child: NetworkImgLayer(
                            src: widget.bangumiItem.images['large'] ?? '',
                            fallbackSrc: widget.bangumiItem.images['common'],
                            width: maxWidth,
                            height: maxHeight,
                            fadeInDuration: const Duration(milliseconds: 0),
                            fadeOutDuration: const Duration(milliseconds: 0),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SizedBox(width: 16),
                Flexible(
                  child: Skeletonizer(
                    enabled: widget.isLoading,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Shrink under large system font so the collect button
                        // stays inside the fixed-height card.
                        Flexible(
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.topLeft,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    S.t('放送开始:'),
                                    style: const TextStyle(
                                      color: ImmersivePalette.ink,
                                      shadows: kImmersiveTextShadows,
                                    ),
                                  ),
                                  Text(
                                    widget.bangumiItem.airDate == ''
                                        ? '2000-11-11' // Skeleton Loader 占位符
                                        : widget.bangumiItem.airDate,
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: ImmersivePalette.accent,
                                      shadows: kImmersiveTextShadows,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  Text(
                                    widget.showRating
                                        ? S.f('{} 人评分:', [
                                            widget.bangumiItem.votes,
                                          ])
                                        : S.t('*** 人评分:'),
                                    style: const TextStyle(
                                      color: ImmersivePalette.ink,
                                      shadows: kImmersiveTextShadows,
                                    ),
                                  ),
                                  if (widget.isLoading)
                                    // Skeleton Loader 占位符
                                    Text(
                                      '10.0 ********',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                      ),
                                    ),
                                  if (!widget.isLoading)
                                    Row(
                                      children: [
                                        Text(
                                          widget.showRating
                                              ? '${widget.bangumiItem.ratingScore}'
                                              : '***',
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.bold,
                                            color: ImmersivePalette.accent,
                                            shadows: kImmersiveTextShadows,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        RatingBarIndicator(
                                          itemCount: 5,
                                          rating: widget.showRating
                                              ? widget.bangumiItem.ratingScore
                                                        .toDouble() /
                                                    2
                                              : 0,
                                          itemBuilder: (context, index) => Icon(
                                            AnikumoIcons.star_rounded,
                                            color: ImmersivePalette.accent,
                                            shadows: kImmersiveTextShadows,
                                          ),
                                          itemSize: 20.0,
                                        ),
                                      ],
                                    ),
                                  SizedBox(height: 8),
                                  Text(
                                    'Bangumi Ranked:',
                                    style: const TextStyle(
                                      color: ImmersivePalette.ink,
                                      shadows: kImmersiveTextShadows,
                                    ),
                                  ),
                                  Text(
                                    widget.showRating
                                        ? '#${widget.bangumiItem.rank}'
                                        : '***',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: ImmersivePalette.accent,
                                      shadows: kImmersiveTextShadows,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 40,
                                  child: CollectButton.extend(
                                    bangumiItem: widget.bangumiItem,
                                  ),
                                ),
                              ),
                              if (widget.onRate != null) ...[
                                const SizedBox(width: 8),
                                SizedBox(
                                  height: 40,
                                  child: OutlinedButton.icon(
                                    onPressed: widget.onRate,
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      foregroundColor: ImmersivePalette.ink,
                                      side: const BorderSide(
                                        color: Color(0x66FFFFFF),
                                      ),
                                      backgroundColor: const Color(0x660B0B10),
                                    ),
                                    icon: const Icon(
                                      AnikumoIcons.star_rounded,
                                      size: 18,
                                    ),
                                    label: Text(S.t('评分')),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.showRating &&
                    MediaQuery.sizeOf(context).width >=
                        LayoutBreakpoint.compact['width']! &&
                    !widget.isLoading)
                  voteBarChart,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
