import 'package:anikumo/modules/characters/actor_item.dart';

class CharacterAvator {
  final String small;
  final String medium;
  final String grid;
  final String large;

  CharacterAvator({
    required this.small,
    required this.medium,
    required this.grid,
    required this.large,
  });

  factory CharacterAvator.fromJson(Map<String, dynamic> json) {
    return CharacterAvator(
      small: (json['small'] ?? '').toString(),
      medium: (json['medium'] ?? '').toString(),
      grid: (json['grid'] ?? '').toString(),
      large: (json['large'] ?? '').toString(),
    );
  }

  /// B379: images may be null / not a map at all.
  static CharacterAvator fromRaw(Object? raw) => raw is Map
      ? CharacterAvator.fromJson(Map<String, dynamic>.from(raw))
      : CharacterAvator(small: '', medium: '', grid: '', large: '');

  Map<String, dynamic> toJson() {
    return {
      'small': small,
      'medium': medium,
      'grid': grid,
      'large': large,
    };
  }
}

class CharacterExtraInfo {
  String nameCn;
  String summary;

  CharacterExtraInfo({required this.nameCn, required this.summary});

  factory CharacterExtraInfo.fromJson(Map<String, dynamic> json) {
    // B379: infobox may be missing/empty/not a list —
    // `infobox[0]` used to crash on all three.
    String nameCn = '';
    final infobox = json['infobox'];
    if (infobox is List) {
      for (final field in infobox) {
        if (field is Map && field['key'] == '简体中文名') {
          nameCn = (field['value'] ?? '').toString();
          break;
        }
      }
    }
    return CharacterExtraInfo(
      nameCn: nameCn,
      summary: (json['summary'] ?? '').toString(),
    );
  }
}

class CharacterItem {
  final int id;
  final int type;
  final String name;
  final String relation;
  final CharacterAvator avator;
  final List<ActorItem> actorList;
  CharacterExtraInfo info;

  CharacterItem(
      {required this.id,
      required this.type,
      required this.name,
      required this.relation,
      required this.avator,
      required this.actorList,
      required this.info});

  factory CharacterItem.fromJson(Map<String, dynamic> json) {
    // B379: actors may be missing/null; one bad actor is
    // skipped without losing the character.
    final rawActors = json['actors'];
    final resActorList = <ActorItem>[];
    if (rawActors is List) {
      for (final actor in rawActors) {
        if (actor is! Map) continue;
        try {
          resActorList.add(
            ActorItem.fromJson(Map<String, dynamic>.from(actor)),
          );
        } catch (_) {}
      }
    }
    int asInt(Object? v) =>
        v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    return CharacterItem(
        id: asInt(json['id']),
        type: asInt(json['type']),
        name: (json['name'] ?? '').toString(),
        relation: (json['relation'] ?? '未知').toString(),
        avator: CharacterAvator.fromRaw(json['images']),
        actorList: resActorList,
        info: CharacterExtraInfo(nameCn: '', summary: ''));
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type,
      'name': name,
      'relation': relation,
      'images': avator.toJson(),
      'actors': actorList.map((e) => e.toJson()).toList(),
    };
  }
}
