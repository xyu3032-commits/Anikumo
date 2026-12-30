import 'package:hive_ce/hive.dart';

part 'bangumi_tag.g.dart';

@HiveType(typeId: 4)
class BangumiTag {
  @HiveField(0)
  final String name;
  @HiveField(1)
  final int count;
  @HiveField(2)
  final int totalCount;

  BangumiTag({
    required this.name,
    required this.count,
    required this.totalCount,
  });

  factory BangumiTag.fromJson(Map<String, dynamic> json) {
    // B379: counts may arrive as double/string; name may
    // be non-string. Coerce instead of cast-crashing.
    int asInt(Object? v) =>
        v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    return BangumiTag(
      name: (json['name'] ?? '').toString(),
      count: asInt(json['count']),
      totalCount: asInt(json['total_cont'] ?? json['total_count']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'count': count,
      'total_cont': totalCount,
    };
  }
}
