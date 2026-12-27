import 'package:hive_ce/hive.dart';
import 'package:anikumo/modules/bangumi/bangumi_tag.dart';
import 'package:anikumo/utils/date_time.dart';
import 'bangumi_interest.dart';
import 'package:anikumo/utils/title_text.dart';

part 'bangumi_item.g.dart';

@HiveType(typeId: 0)
class BangumiItem {
  @HiveField(0)
  int id;
  @HiveField(1)
  int type;
  @HiveField(2)
  String name;
  @HiveField(3)
  String nameCn;
  @HiveField(4)
  String summary;
  @HiveField(5)
  String airDate;
  @HiveField(6)
  int airWeekday;
  @HiveField(7)
  int rank;
  @HiveField(8)
  Map<String, String> images;
  @HiveField(9, defaultValue: [])
  List<BangumiTag> tags;
  @HiveField(10, defaultValue: [])
  List<String> alias;
  @HiveField(11, defaultValue: 0.0)
  double ratingScore;
  @HiveField(12, defaultValue: 0)
  int votes;
  @HiveField(13, defaultValue: [])
  List<int> votesCount;
  @HiveField(14, defaultValue: '')
  String info;

  /// Main-story episode count; zero means unknown (including legacy records).
  @HiveField(15, defaultValue: 0)
  int totalEpisodes;

  // Calendar metadata is separate from counted user tags and is not persisted.
  final List<String> metaTags;
  BangumiInterest? interest;

  BangumiItem({
    required this.id,
    required this.type,
    required this.name,
    required this.nameCn,
    required this.summary,
    required this.airDate,
    required this.airWeekday,
    required this.rank,
    required this.images,
    required this.tags,
    required this.alias,
    required this.ratingScore,
    required this.votes,
    required this.votesCount,
    required this.info,
    this.totalEpisodes = 0,
    this.metaTags = const [],
    this.interest,
  });

  static int parseEpisodeTotal(Map<String, dynamic> json) {
    for (final key in ['eps', 'total_episodes', 'totalEpisodes', 'eps_count']) {
      final raw = json[key];
      final count = raw is num ? raw.toInt() : int.tryParse('$raw');
      if (count != null && count > 0) return count;
    }
    return 0;
  }

  factory BangumiItem.fromJson(Map<String, dynamic> json) {
    List<String> parseBangumiAliases(Map<String, dynamic> jsonData) {
      if (jsonData.containsKey('infobox') && jsonData['infobox'] is List) {
        final List<dynamic> infobox = jsonData['infobox'];
        for (var item in infobox) {
          if (item is Map && item['key'] == '别名') {
            // api.bgm.tv /v0 uses `value`; next.bgm.tv /p1 uses `values`
            final dynamic raw = item['values'] ?? item['value'];
            if (raw == null) {
              return [];
            }
            if (raw is List) {
              return raw
                  .map<String>((element) {
                    if (element is Map && element.containsKey('v')) {
                      return element['v'].toString();
                    }
                    return element.toString().trim();
                  })
                  .where((alias) => alias.isNotEmpty)
                  .toList();
            }
            final text = raw.toString().trim();
            return text.isEmpty ? [] : [text];
          }
        }
      }
      return [];
    }

    List<int> parseBangumiVoteCount(Map<String, dynamic> jsonData) {
      if (!jsonData.containsKey('rating')) {
        return [];
      }
      final json = jsonData['rating']['count'];
      if (json is Map<String, dynamic>) {
        return List<int>.generate(10, (i) => json['${i + 1}'] as int);
      }
      if (json is List<dynamic>) {
        return json.map((e) => e as int).toList();
      }
      return [];
    }

    String resolveAirDateString(Map<String, dynamic> jsonData) {
      String? nonEmpty(dynamic v) {
        if (v == null) return null;
        final s = v.toString().trim();
        return s.isEmpty ? null : s;
      }

      final fromTop = nonEmpty(jsonData['date']);
      if (fromTop != null) return fromTop;
      final airtime = jsonData['airtime'];
      if (airtime is Map) {
        final fromAir = nonEmpty(airtime['date']);
        if (fromAir != null) return fromAir;
      }
      return '';
    }

    final String airDateStr = resolveAirDateString(json);

    // B375: the Bangumi API carries no top-level 'info'
    // text — the infobox is a key/value list. Flatten it
    // into info lines so consumers that parse info text
    // (e.g. the official-site button in 正版观看） have
    // something to parse instead of a dead entry point.
    String resolveInfoText(Map<String, dynamic> jsonData) {
      final raw = (jsonData['info'] ?? '').toString().trim();
      if (raw.isNotEmpty) return raw;
      final infobox = jsonData['infobox'];
      if (infobox is! List) return '';
      final lines = <String>[];
      for (final item in infobox) {
        if (item is! Map) continue;
        final key = (item['key'] ?? '').toString().trim();
        if (key.isEmpty) continue;
        final value = item['values'] ?? item['value'];
        final String text;
        if (value is List) {
          text = value
              .map(
                (e) => e is Map
                    ? (e['v'] ?? '').toString().trim()
                    : e.toString().trim(),
              )
              .where((e) => e.isNotEmpty)
              .join('、');
        } else {
          text = (value ?? '').toString().trim();
        }
        if (text.isNotEmpty) lines.add('$key: $text');
      }
      final joined = lines.join('\n');
      return joined.length > 4000 ? joined.substring(0, 4000) : joined;
    }

    final rawTags = json['tags'] as List? ?? [];
    final tagList = rawTags.map((tag) => BangumiTag.fromJson(tag)).toList();
    final rawMetaTags = json['metaTags'];
    BangumiInterest? interest;
    final interestRaw = json['interest'];
    if (interestRaw is Map<String, dynamic>) {
      interest = BangumiInterest.fromJson(interestRaw);
    } else if (interestRaw is Map) {
      interest = BangumiInterest.fromJson(
        Map<String, dynamic>.from(interestRaw),
      );
    }
    return BangumiItem(
      id: json['id'],
      totalEpisodes: parseEpisodeTotal(json),
      type: json['type'] ?? 2,
      name: cleanTitleText((json['name'] ?? '').toString()),
      nameCn: cleanTitleText(
        ((json['name_cn'] ?? '') == ''
                ? (((json['nameCN'] ?? '') == '')
                      ? json['name']
                      : json['nameCN'])
                : json['name_cn'])
            .toString(),
      ),
      summary: json['summary'] ?? '',
      airDate: airDateStr,
      airWeekday: dateStringToWeekday(
        airDateStr.isEmpty ? '2000-11-11' : airDateStr,
      ),
      rank: json['rating']['rank'] ?? 0,
      images: Map<String, String>.from(
        json['images'] ??
            {
              "large": json['image'],
              "common": "",
              "medium": "",
              "small": "",
              "grid": "",
            },
      ),
      tags: tagList,
      alias: parseBangumiAliases(json),
      ratingScore: double.parse(
        (json['rating']['score'] ?? 0.0).toDouble().toStringAsFixed(1),
      ),
      votes: json['rating']['total'] ?? 0,
      votesCount: parseBangumiVoteCount(json),
      info: resolveInfoText(json),
      metaTags: rawMetaTags is List
          ? rawMetaTags
                .whereType<String>()
                .map((name) => name.trim())
                .where((name) => name.isNotEmpty)
                .toSet()
                .toList()
          : const [],
      interest: interest,
    );
  }
}
