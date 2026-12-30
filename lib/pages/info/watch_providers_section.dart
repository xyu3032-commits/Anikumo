import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/tmdb/watch_providers.dart';

/// B371 (#23): 正版观看 — legal platforms for this work
/// (TMDB watch/providers by region) plus the official
/// site from the Bangumi infobox. Empty data is stated,
/// never filled with guesses; tapping a platform opens
/// the TMDB/JustWatch page for the title.
class WatchProvidersSection extends StatefulWidget {
  const WatchProvidersSection({super.key, required this.item});

  final BangumiItem item;

  @override
  State<WatchProvidersSection> createState() => _WatchProvidersSectionState();
}

class _WatchProvidersSectionState extends State<WatchProvidersSection> {
  static const _regions = ['JP', 'CN', 'TW', 'HK', 'US'];
  String _region = readSettingOrDefault(SettingsKeys.watchProvidersRegion);
  WatchProvidersResult? _result;
  bool _loading = true;
  // B375: region switches race; only the newest load
  // may publish its result.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() => _loading = true);
    final query = widget.item.name.isNotEmpty
        ? widget.item.name
        : widget.item.nameCn;
    final airDate = widget.item.airDate;
    final year = airDate.length >= 4
        ? int.tryParse(airDate.substring(0, 4))
        : null;
    final result = await WatchProvidersService.fetch(
      query: query,
      region: _region,
      year: year,
    );
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _result = result;
      _loading = false;
    });
  }

  String _kindLabel(String kind) => switch (kind) {
    'flatrate' => S.t('订阅'),
    'free' => S.t('免费'),
    'ads' => S.t('含广告'),
    'rent' => S.t('租赁'),
    'buy' => S.t('购买'),
    _ => kind,
  };

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      AnikumoDialog.showToast(message: S.t('链接无效，无法打开'));
      return;
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      AnikumoDialog.showToast(message: S.t('无法打开链接'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final official = officialSiteFromInfo(widget.item.info);
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(S.t('正版观看'), style: const TextStyle(fontSize: 18)),
            for (final region in _regions)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ChoiceChip(
                  label: Text(region),
                  selected: _region == region,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    if (_region == region) return;
                    setState(() => _region = region);
                    GStorage.putSetting(
                      SettingsKeys.watchProvidersRegion,
                      region,
                    );
                    _load();
                  },
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (result == null || result.isEmpty)
          Row(
            children: [
              Flexible(
                child: Text(
                  !WatchProvidersService.hasKey
                      ? S.t('未配置影视数据密钥，无法查询正版平台')
                      : result?.failed == true
                      ? S.t('正版平台查询失败，请检查网络后重试')
                      : S.f('{} 地区暂无正版平台数据', [_region]),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ),
              if (result?.failed == true)
                TextButton(onPressed: _load, child: Text(S.t('重试'))),
            ],
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final provider in result.providers)
                ActionChip(
                  avatar: provider.logoUrl.isEmpty
                      ? null
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: CachedNetworkImage(
                            imageUrl: provider.logoUrl,
                            width: 20,
                            height: 20,
                            errorWidget: (_, _, _) =>
                                const SizedBox(width: 20, height: 20),
                          ),
                        ),
                  label: Text(
                    '${provider.name} · ${_kindLabel(provider.kind)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: result.link.isEmpty
                      ? null
                      : () => _open(result.link),
                ),
            ],
          ),
        if (official.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => _open(official),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: Text(S.t('官方网站')),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          S.t('平台数据来自 TMDB / JustWatch，仅供参考'),
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}
