import 'package:flutter/material.dart';
import 'package:anikumo/bean/card/bangumi_card.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/pages/discover/bangumi_picker.dart';
import 'package:anikumo/pages/discover/daily_page.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/browse/similarity.dart';
import 'package:anikumo/services/library/user_library.dart';
import 'package:anikumo/utils/constants.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// 相似推荐： pick a show you like; candidates come from the trend
/// list plus your own library, ranked by shared Bangumi tags.
class SimilarPage extends StatefulWidget {
  const SimilarPage({super.key});

  @override
  State<SimilarPage> createState() => _SimilarPageState();
}

class _SimilarPageState extends State<SimilarPage> {
  BangumiItem? _source;
  List<BangumiItem> _results = const [];
  bool _loading = false;

  /// B376: load failure is its own state with a retry,
  /// not silently the same as "no similar shows".
  bool _failed = false;

  Future<void> _pickSource() async {
    final picked = await showBangumiPicker(context);
    if (picked == null || !mounted) return;
    await _loadFor(picked);
  }

  Future<void> _loadFor(BangumiItem picked) async {
    setState(() {
      _source = picked;
      _loading = true;
      _failed = false;
    });
    try {
      final pool = <int, BangumiItem>{};
      final trends = await BangumiApi.getBangumiTrendsList(
        limit: 50,
        offset: 0,
      );
      for (final item in trends) {
        pool[item.id] = item;
      }
      final candidates = loadBangumiCandidates();
      for (final item in candidates) {
        pool[item.id] = item;
      }
      if (!mounted) return;
      setState(() {
        _results = rankSimilar(picked, pool.values);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(S.t('相似推荐'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          StyleString.pagePadding,
          8,
          StyleString.pagePadding,
          StyleString.sectionSpace,
        ),
        children: [
          OutlinedButton.icon(
            onPressed: _pickSource,
            icon: const Icon(AnikumoIcons.movie_filter_rounded),
            label: Text(
              _source == null
                  ? S.t('选择一部你喜欢的番')
                  : S.f('基于「{}」找相似', [bangumiDisplayTitle(_source!)]),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            S.t('按 Bangumi 标签的重合度排序：共享标签越多越靠前。'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_failed)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      S.t('相似推荐加载失败，请检查网络后重试。'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _source == null
                          ? null
                          : () => _loadFor(_source!),
                      icon: const Icon(AnikumoIcons.refresh_rounded),
                      label: Text(S.t('重试')),
                    ),
                  ],
                ),
              ),
            )
          else if (_source != null && _results.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(S.t('没有找到标签相近的番，换一部试试')),
              ),
            )
          else if (_results.isNotEmpty)
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: bangumiGridDelegate(context),
              itemCount: _results.length,
              itemBuilder: (context, index) =>
                  BangumiCardV(bangumiItem: _results[index]),
            ),
        ],
      ),
    );
  }
}
