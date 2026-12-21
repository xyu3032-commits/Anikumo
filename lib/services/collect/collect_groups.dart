import 'dart:convert';

import 'package:anikumo/services/storage/settings_keys.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B310 #6 custom collect groups + tags, shared across zones.
/// Assignments keyed 'zone:id'. Stored in the setting box,
/// which rides the existing settings sync/backup partition.
/// Deleting a group never deletes collectibles.
class CollectGroup {
  const CollectGroup(
      {required this.id, required this.name, required this.colorValue});
  final String id;
  final String name;
  final int colorValue;

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'color': colorValue};
  factory CollectGroup.fromJson(Map<String, dynamic> j) => CollectGroup(
      id: '${j['id']}',
      name: '${j['name']}',
      colorValue: (j['color'] as num?)?.toInt() ?? 0xFFDCBFA0);
}

class CollectGroupsState {
  CollectGroupsState(
      {List<CollectGroup>? groups,
      Map<String, List<String>>? groupOf,
      Map<String, List<String>>? tagsOf})
      : groups = groups ?? [],
        groupOf = groupOf ?? {},
        tagsOf = tagsOf ?? {};

  final List<CollectGroup> groups;
  final Map<String, List<String>> groupOf; // itemKey -> groupIds
  final Map<String, List<String>> tagsOf; // itemKey -> tags

  static String itemKey(String zone, Object id) => '$zone:$id';

  CollectGroup addGroup(String name, int colorValue) {
    final g = CollectGroup(
        id: 'g${DateTime.now().millisecondsSinceEpoch}',
        name: name.trim(),
        colorValue: colorValue);
    groups.add(g);
    return g;
  }

  void deleteGroup(String groupId) {
    groups.removeWhere((g) => g.id == groupId);
    for (final list in groupOf.values) {
      list.remove(groupId);
    }
  }

  void assign(String itemKey, String groupId, bool on) {
    final list = groupOf.putIfAbsent(itemKey, () => []);
    if (on && !list.contains(groupId)) list.add(groupId);
    if (!on) list.remove(groupId);
  }

  void setTags(String itemKey, List<String> tags) {
    final clean = tags.map((t) => t.trim()).where((t) => t.isNotEmpty).toSet().toList();
    if (clean.isEmpty) {
      tagsOf.remove(itemKey);
    } else {
      tagsOf[itemKey] = clean;
    }
  }

  List<String> get allTags =>
      tagsOf.values.expand((e) => e).toSet().toList()..sort();

  bool matches(String itemKey, {String? groupId, String? tag}) {
    if (groupId != null && !(groupOf[itemKey]?.contains(groupId) ?? false)) {
      return false;
    }
    if (tag != null && !(tagsOf[itemKey]?.contains(tag) ?? false)) {
      return false;
    }
    return true;
  }

  String encode() => jsonEncode({
        'groups': groups.map((g) => g.toJson()).toList(),
        'groupOf': groupOf,
        'tagsOf': tagsOf,
      });

  factory CollectGroupsState.decode(String raw) {
    if (raw.isEmpty) return CollectGroupsState();
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      Map<String, List<String>> parseMap(Object? v) => {
            for (final e in (v as Map? ?? {}).entries)
              '${e.key}': [for (final x in (e.value as List? ?? [])) '$x']
          };
      return CollectGroupsState(
        groups: [
          for (final g in (j['groups'] as List? ?? []))
            CollectGroup.fromJson((g as Map).cast<String, dynamic>())
        ],
        groupOf: parseMap(j['groupOf']),
        tagsOf: parseMap(j['tagsOf']),
      );
    } catch (_) {
      return CollectGroupsState();
    }
  }

  static CollectGroupsState load() {
    try {
      return CollectGroupsState.decode(
          GStorage.getSetting(SettingsKeys.collectGroupsJson));
    } catch (_) {
      return CollectGroupsState();
    }
  }

  Future<void> save() async {
    try {
      await GStorage.putSetting(SettingsKeys.collectGroupsJson, encode());
    } catch (_) {}
  }
}
