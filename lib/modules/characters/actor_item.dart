class ActorAvator {
  final String small;
  final String medium;
  final String grid;
  final String large;

  ActorAvator({
    required this.small,
    required this.medium,
    required this.grid,
    required this.large,
  });

  factory ActorAvator.fromJson(Map<String, dynamic> json) {
    return ActorAvator(
      small: (json['small'] ?? '').toString(),
      medium: (json['medium'] ?? '').toString(),
      grid: (json['grid'] ?? '').toString(),
      large: (json['large'] ?? '').toString(),
    );
  }

  /// B379: images may be null / not a map at all.
  static ActorAvator fromRaw(Object? raw) => raw is Map
      ? ActorAvator.fromJson(Map<String, dynamic>.from(raw))
      : ActorAvator(small: '', medium: '', grid: '', large: '');

  Map<String, dynamic> toJson() {
    return {
      'small': small,
      'medium': medium,
      'grid': grid,
      'large': large,
    };
  }
}

class ActorItem {
  final int id;
  final int type;
  final String name;
  final ActorAvator avator;

  ActorItem({
    required this.id,
    required this.type,
    required this.name,
    required this.avator,
  });

  factory ActorItem.fromJson(Map<String, dynamic> json) {
    int asInt(Object? v) =>
        v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    return ActorItem(
      id: asInt(json['id']),
      type: asInt(json['type']),
      name: (json['name'] ?? '').toString(),
      avator: ActorAvator.fromRaw(json['images']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type,
      'name': name,
      'images': avator.toJson(),
    };
  }
}
