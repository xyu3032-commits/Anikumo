import 'package:anikumo/services/collect/collect_groups.dart';

/// B371 (#20): AI智能分组 — local tag clustering over the
/// anime collection, with optional AI renaming.
///
/// Two proposal kinds, both from real Bangumi tags only:
/// mood buckets (a small fixed lexicon mapping mood names
/// to tag keywords) and frequent genre tags. Nothing is
/// created until the user previews and confirms; applying
/// never touches manually created groups — a proposal
/// whose name already exists is skipped, not merged into.
class SmartGroupItem {
  const SmartGroupItem({
    required this.id,
    required this.title,
    required this.tags,
  });

  final int id;
  final String title;
  final List<String> tags;

  String get itemKey => CollectGroupsState.itemKey('anime', id);
}

class SmartGroupProposal {
  SmartGroupProposal({
    required this.name,
    required this.basis,
    required this.items,
  });

  /// Group name to create; AI renaming may replace it.
  String name;

  /// Why these works cluster together (mood name or tag).
  final String basis;
  final List<SmartGroupItem> items;

  List<String> get itemKeys => [for (final i in items) i.itemKey];
}

/// Mood name → tag keywords that vote for it.
const Map<String, List<String>> smartGroupMoodLexicon = {
  '热血燃向': ['热血', '战斗', '少年', '格斗', '运动', '竞技'],
  '治愈日常': ['治愈', '日常', '温馨', '萌系', '美食', '田园'],
  '催泪感人': ['催泪', '悲剧', '感人', '虐心'],
  '悬疑烧脑': ['悬疑', '推理', '惊悚', '恐怖', '心理', '智斗'],
  '搞笑解压': ['搞笑', '喜剧', '无厘头', '吐槽', '沙雕'],
  '恋爱青春': ['恋爱', '爱情', '青春', '校园恋爱', '纯爱'],
  '科幻未来': ['科幻', '机甲', '太空', '未来', '赛博朋克', '机器人'],
  '奇幻冒险': ['奇幻', '魔法', '异世界', '冒险', '剑与魔法'],
};

/// Tags that describe format/era, not genre — never a
/// cluster basis.
bool _isNoiseTag(String tag) {
  if (tag.length < 2) return true;
  if (RegExp(r'^\d{4}').hasMatch(tag)) return true;
  const noise = {
    'TV', '剧场版', 'OVA', 'WEB', '日本', '漫画改', '小说改',
    '游戏改', '原创', '续作', '完结', '连载', 'B站', '已完结',
  };
  return noise.contains(tag);
}

String? _moodFor(List<String> tags) {
  String? best;
  var bestHits = 0;
  for (final entry in smartGroupMoodLexicon.entries) {
    var hits = 0;
    for (final tag in tags) {
      if (entry.value.any((k) => tag.contains(k))) hits++;
    }
    if (hits > bestHits) {
      bestHits = hits;
      best = entry.key;
    }
  }
  return bestHits > 0 ? best : null;
}

/// Builds proposals: mood buckets first (each work joins
/// at most one mood), then frequent genre tags for works
/// the moods did not claim. Proposals smaller than
/// [minSize] or already named in [existingNames] drop out.
List<SmartGroupProposal> proposeSmartGroups(
  List<SmartGroupItem> items, {
  Set<String> existingNames = const {},
  int minSize = 3,
  int maxGroups = 8,
}) {
  final proposals = <SmartGroupProposal>[];
  final claimed = <int>{};

  final byMood = <String, List<SmartGroupItem>>{};
  for (final item in items) {
    final mood = _moodFor(item.tags);
    if (mood != null) byMood.putIfAbsent(mood, () => []).add(item);
  }
  final moods = byMood.entries.toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  for (final entry in moods) {
    if (entry.value.length < minSize) continue;
    if (existingNames.contains(entry.key)) continue;
    proposals.add(SmartGroupProposal(
      name: entry.key,
      basis: entry.key,
      items: entry.value,
    ));
    claimed.addAll(entry.value.map((i) => i.id));
  }

  final tagCounts = <String, List<SmartGroupItem>>{};
  for (final item in items) {
    if (claimed.contains(item.id)) continue;
    for (final tag in item.tags.toSet()) {
      if (_isNoiseTag(tag)) continue;
      if (smartGroupMoodLexicon.values
          .any((keys) => keys.any((k) => tag.contains(k)))) {
        continue;
      }
      tagCounts.putIfAbsent(tag, () => []).add(item);
    }
  }
  final genres = tagCounts.entries
      .where((e) => e.value.length >= minSize)
      .toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  final genreClaimed = <int>{};
  for (final entry in genres) {
    if (proposals.length >= maxGroups) break;
    final name = '${entry.key}精选';
    if (existingNames.contains(name)) continue;
    final members = entry.value
        .where((i) => !genreClaimed.contains(i.id))
        .toList();
    if (members.length < minSize) continue;
    proposals.add(SmartGroupProposal(
      name: name,
      basis: entry.key,
      items: members,
    ));
    genreClaimed.addAll(members.map((i) => i.id));
  }
  return proposals.take(maxGroups).toList();
}

const List<int> _palette = [
  0xFFDCBFA0, 0xFF8FA8C8, 0xFF9DBE9C, 0xFFC88F8F,
  0xFFB39DDB, 0xFF80CBC4, 0xFFFFCC80, 0xFFF48FB1,
];

/// Creates the confirmed proposals as new groups and
/// assigns their works. Existing group names are skipped
/// (manual groups are never merged into or overwritten).
/// Returns how many groups were created.
int applySmartGroupProposals(
  CollectGroupsState state,
  List<SmartGroupProposal> proposals,
) {
  var created = 0;
  final existing = state.groups.map((g) => g.name).toSet();
  for (final proposal in proposals) {
    final name = proposal.name.trim();
    if (name.isEmpty || existing.contains(name)) continue;
    final group = state.addGroup(
      name,
      _palette[(state.groups.length) % _palette.length],
    );
    for (final key in proposal.itemKeys) {
      state.assign(key, group.id, true);
    }
    existing.add(name);
    created++;
  }
  return created;
}

/// Prompt for the optional AI rename pass. The model only
/// renames; membership is already fixed locally.
String smartGroupRenamePrompt(List<SmartGroupProposal> proposals) {
  final lines = [
    for (final p in proposals)
      '${p.name}：${p.items.take(6).map((i) => i.title).join('、')}',
  ];
  return '下面是按题材自动分好的收藏分组，每行是「组名：代表作品」。'
      '请给每组起一个更有吸引力的中文组名（不超过8个字），'
      '每行严格输出「原组名=>新组名」，不要解释。\n${lines.join('\n')}';
}

/// Applies an AI rename reply in place. Lines that do not
/// match a proposal name are ignored; empty or overlong
/// new names keep the local name.
int applySmartGroupRenames(
  List<SmartGroupProposal> proposals,
  String reply,
) {
  var renamed = 0;
  for (final line in reply.split('\n')) {
    final parts = line.split('=>');
    if (parts.length != 2) continue;
    final from = parts[0].trim();
    final to = parts[1].trim();
    if (to.isEmpty || to.length > 12) continue;
    for (final p in proposals) {
      if (p.name == from && p.name != to) {
        p.name = to;
        renamed++;
      }
    }
  }
  return renamed;
}
