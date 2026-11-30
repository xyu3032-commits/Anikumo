import 'dart:convert';

/// Batch 289 (#23): customizable home （推荐） sections.
///
/// The home feed is a stack of sections. This registry
/// is the single source of truth for which sections
/// exist; the stored config (SettingsKeys
/// .homeSectionsJson) only carries order + visibility
/// per section id. Resolving a config against the
/// registry drops ids the app no longer ships and
/// appends sections the config predates (visible, in
/// registry order), so an upgrade never loses a new
/// section and a downgrade never strands a dead one.
/// The default (no stored config) is registry order,
/// everything visible — exactly the pre-batch layout.
class HomeSectionDef {
  const HomeSectionDef({required this.id, required this.label});

  final String id;

  /// Chinese source string, rendered through S.t.
  final String label;
}

const String kHomeSectionContinue = 'continue';
const String kHomeSectionHero = 'hero';
const String kHomeSectionRanking = 'ranking';
const String kHomeSectionFeed = 'feed';

const List<HomeSectionDef> kHomeSections = [
  HomeSectionDef(id: kHomeSectionContinue, label: '继续观看'),
  HomeSectionDef(id: kHomeSectionHero, label: '主视觉'),
  HomeSectionDef(id: kHomeSectionRanking, label: '本日榜单'),
  HomeSectionDef(id: kHomeSectionFeed, label: '热门番组'),
];

HomeSectionDef? homeSectionDef(String id) {
  for (final def in kHomeSections) {
    if (def.id == id) return def;
  }
  return null;
}

/// One section's placement: registry id + visibility.
class HomeSectionConfig {
  const HomeSectionConfig({required this.id, required this.visible});

  final String id;
  final bool visible;

  HomeSectionConfig copyWith({bool? visible}) =>
      HomeSectionConfig(id: id, visible: visible ?? this.visible);

  Map<String, Object?> toJson() => {'id': id, 'visible': visible};
}

/// The default layout: registry order, all visible.
List<HomeSectionConfig> defaultHomeSections() => [
      for (final def in kHomeSections)
        HomeSectionConfig(id: def.id, visible: true),
    ];

/// Merges a stored config with the registry. Pure —
/// unit-tested. Unknown ids are dropped, duplicates
/// fold to their first occurrence, missing sections
/// append visible in registry order.
List<HomeSectionConfig> resolveHomeSections(
  List<HomeSectionConfig> stored,
) {
  final resolved = <HomeSectionConfig>[];
  final seen = <String>{};
  for (final entry in stored) {
    if (homeSectionDef(entry.id) == null) continue;
    if (!seen.add(entry.id)) continue;
    resolved.add(entry);
  }
  for (final def in kHomeSections) {
    if (seen.add(def.id)) {
      resolved.add(HomeSectionConfig(id: def.id, visible: true));
    }
  }
  return resolved;
}

/// Parses the stored JSON (a list of {id, visible});
/// anything malformed resolves to the default layout.
List<HomeSectionConfig> decodeHomeSections(String raw) {
  if (raw.trim().isEmpty) return defaultHomeSections();
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return defaultHomeSections();
    final stored = <HomeSectionConfig>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final id = entry['id'];
      if (id is! String || id.isEmpty) continue;
      stored.add(
        HomeSectionConfig(id: id, visible: entry['visible'] != false),
      );
    }
    return resolveHomeSections(stored);
  } catch (_) {
    return defaultHomeSections();
  }
}

String encodeHomeSections(List<HomeSectionConfig> sections) =>
    jsonEncode([for (final section in sections) section.toJson()]);

/// The sections the home page renders, in order.
List<String> visibleHomeSectionIds(String raw) => [
      for (final section in decodeHomeSections(raw))
        if (section.visible) section.id,
    ];

/// Moves the section at [index] one step ([delta] is
/// -1 or +1 in the settings UI); out-of-range moves
/// return the list unchanged. Pure.
List<HomeSectionConfig> moveHomeSection(
  List<HomeSectionConfig> sections,
  int index,
  int delta,
) {
  final target = index + delta;
  if (index < 0 || index >= sections.length) return sections;
  if (target < 0 || target >= sections.length) return sections;
  final next = [...sections];
  final moved = next.removeAt(index);
  next.insert(target, moved);
  return next;
}

/// Sets one section's visibility; unknown ids leave
/// the list unchanged. Pure.
List<HomeSectionConfig> setHomeSectionVisible(
  List<HomeSectionConfig> sections,
  String id,
  bool visible,
) {
  return [
    for (final section in sections)
      section.id == id ? section.copyWith(visible: visible) : section,
  ];
}
