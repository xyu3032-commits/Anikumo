import 'package:flutter/material.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';

import 'package:anikumo/services/collect/local_ratings.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/recommend/taste_profile.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B310 #7 signals from local collectibles + ratings.
/// All on-device; nothing is uploaded.
List<TasteSignal> tasteSignalsFromLocal() {
  final signals = <TasteSignal>[];
  // B375: hidden works must not shape the taste rail
  // (or its "because you like X" subtitle) while locked.
  final hidden = PrivacySpace.hiddenChecker();
  for (final c in GStorage.collectibles.values) {
    if (hidden('anime:${c.bangumiItem.id}')) continue;
    final item = c.bangumiItem;
    final rate = LocalRatings.rateOf(item.id);
    signals.add(TasteSignal(
      tags: [for (final t in item.tags) t.name],
      year: int.tryParse(item.airDate.split('-').first),
      rating: rate > 0 ? rate.toDouble() : null,
      collected: true,
    ));
  }
  return signals;
}

TasteProfile currentTasteProfile() => buildTasteProfile(
    tasteSignalsFromLocal(),
    adjustments: loadTasteAdjustments());

class TasteProfilePage extends StatefulWidget {
  const TasteProfilePage({super.key});
  @override
  State<TasteProfilePage> createState() => _TasteProfilePageState();
}

class _TasteProfilePageState extends State<TasteProfilePage> {
  late Map<String, double> _adjustments;

  @override
  void initState() {
    super.initState();
    _adjustments = loadTasteAdjustments();
  }

  @override
  // B376 (H1): guest mode hides this personal page whole,
  // direct routes included.
  Widget build(BuildContext context) => GuestGuard(
    title: S.t('口味画像'),
    builder: _buildGuarded,
  );

  Widget _buildGuarded(BuildContext context) {
    final profile = buildTasteProfile(tasteSignalsFromLocal(),
        adjustments: _adjustments);
    final top = profile.topTags.take(20).toList();
    final maxW = top.isEmpty ? 1.0 : top.first.value.abs();
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Scaffold(
        appBar: AppBar(
          title: Text(S.t('口味画像')),
          actions: [
            TextButton(
              onPressed: () async {
                _adjustments = {};
                await saveTasteAdjustments(_adjustments);
                if (mounted) setState(() {});
              },
              child: Text(S.t('重置')),
            ),
          ],
        ),
        body: profile.isCold
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                      S.t('还没有足够数据：收藏或评分几部作品后，这里会生成你的口味画像。推荐暂时用热门兜底。'),
                      textAlign: TextAlign.center),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(S.t('基于你的收藏与评分在本机生成，不上传。拖动滑杆可调整权重。')),
                  const SizedBox(height: 16),
                  for (final e in top)
                    ListTile(
                      title: Text(e.key),
                      subtitle: LinearProgressIndicator(
                        value: maxW == 0 ? 0 : (e.value.abs() / maxW).clamp(0, 1),
                      ),
                      trailing: SizedBox(
                        width: 140,
                        child: Slider(
                          value: (_adjustments[e.key] ?? 1).clamp(0, 2),
                          min: 0,
                          max: 2,
                          divisions: 20,
                          onChanged: (v) async {
                            _adjustments[e.key] = v;
                            await saveTasteAdjustments(_adjustments);
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
