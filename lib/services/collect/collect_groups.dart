import 'dart:convert';
import 'dart:math';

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
  /// B376: tolerant per-field parse — a bad color or a
  /// non-string name must not throw the whole group
  /// table away (see [CollectGroupsState.decode]).
  factory CollectGroup.fromJson(Map<String, dynamic> j) {
    String strOf(Object? v) =>
        v is String ? v : (v is num ? '$v' : '');
    final color = j['color'];
    return CollectGroup(
      id: strOf(j['id']),
      name: strOf(j['name']),
      colorValue: color is num
          ? color.toInt()
          : (color is String
              ? int.tryParse(color) ?? 0xFFDCBFA0
              : 0xFFDCBFA0),
    );
  }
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

  static int _idSeq = 0;
  static final Random _idRandom = Random();

  /// B375: timestamp alone collided when smart grouping
  /// created several groups within one millisecond (same
  /// id = assignments merged into one group). Microseconds
  /// + process sequence + random, checked against existing
  /// ids, keeps every group distinct.
  String _uniqueGroupId() {
    final existing = groups.map((g) => g.id).toSet();
    var id = '';
    do {
      id = 'g${DateTime.now().microsecondsSinceEpoch}'
          '-${_idSeq++}-${_idRandom.nextInt(1 << 30)}';
    } while (existing.contains(id));
    return id;
  }

  CollectGroup addGroup(String name, int colorValue) {
    final g = CollectGroup(
        id: _uniqueGroupId(), name: name.trim(), colorValue: colorValue);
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

  /// B376: per-field / per-row isolation — one bad
  /// group row, a non-list assignment or a string where
  /// a map belongs drops only itself; the rest of the
  /// groups, assignments and tags survive. Only a
  /// wholly unreadable document reads as empty.
  factory CollectGroupsState.decode(String raw) {
    if (raw.isEmpty) return CollectGroupsState();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return CollectGroupsState();
    }
    return fromDecoded(decoded);
  }

  /// B376 (perf): build a fresh state from an already
  /// decoded document (see GStorage.decodeSettingJson) —
  /// the model objects are new every call, so callers may
  /// mutate the result; only the JSON decode is memoized.
  static CollectGroupsState fromDecoded(Object? decoded) {
    if (decoded is! Map) return CollectGroupsState();
    final j = decoded;
    Map<String, List<String>> parseMap(Object? v) {
      if (v is! Map) return {};
      final out = <String, List<String>>{};
      for (final e in v.entries) {
        final value = e.value;
        if (value is! List) continue;
        out['${e.key}'] = [
          for (final x in value)
            if (x is String || x is num) '$x',
        ];
      }
      return out;
    }

    final groups = <CollectGroup>[];
    final rawGroups = j['groups'];
    if (rawGroups is List) {
      for (final g in rawGroups) {
        if (g is! Map) continue;
        try {
          final group =
              CollectGroup.fromJson(Map<String, dynamic>.from(g));
          if (group.id.isNotEmpty) groups.add(group);
        } catch (_) {
          // One bad row never sinks the table.
        }
      }
    }
    return CollectGroupsState(
      groups: groups,
      groupOf: parseMap(j['groupOf']),
      tagsOf: parseMap(j['tagsOf']),
    );
  }

  static CollectGroupsState load() {
    try {
      // B376 (perf): memoized decode — load() runs on
      // rebuild paths and the raw string rarely changes.
      return CollectGroupsState.fromDecoded(
          GStorage.decodeSettingJson(SettingsKeys.collectGroupsJson));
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
