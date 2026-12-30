import 'package:flutter/material.dart';
import 'package:anikumo/utils/danmaku.dart';

class DanmakuEntry {
  // 弹幕内容
  String message;
  // 弹幕时间
  double time;
  // 弹幕类型 (1-普通弹幕，4-底部弹幕，5-顶部弹幕)
  int type;
  // 弹幕颜色
  Color color;
  // 弹幕来源 ([BiliBili], [Gamer])
  String source;

  DanmakuEntry(
      {required this.message,
      required this.time,
      required this.type,
      required this.color,
      required this.source});

  factory DanmakuEntry.fromJson(Map<String, dynamic> json) {
    final entry = tryFromJson(json);
    if (entry == null) {
      throw const FormatException('DanmakuEntry: malformed entry');
    }
    return entry;
  }

  /// B379: one bad comment must not sink the whole batch.
  /// Returns null for entries that cannot be shown at all
  /// (no message, no/invalid timestamp); recoverable fields
  /// (type/color/source) fall back to defaults. Source may
  /// itself contain commas — everything after the third
  /// field is the source.
  static DanmakuEntry? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final message = raw['m'];
    final params = raw['p'];
    if (message is! String || message.isEmpty) return null;
    if (params is! String) return null;
    final parts = params.split(',');
    if (parts.length < 3) return null;
    final time = double.tryParse(parts[0].trim());
    if (time == null || !time.isFinite || time < 0) return null;
    final type = int.tryParse(parts[1].trim()) ?? 1;
    final colorValue = int.tryParse(parts[2].trim()) ?? 0xFFFFFF;
    return DanmakuEntry(
      time: time,
      message: message,
      type: type,
      color: generateDanmakuColor(colorValue),
      source: parts.length > 3 ? parts.sublist(3).join(',') : '',
    );
  }

  /// Parses a raw comment list, skipping malformed entries.
  static List<DanmakuEntry> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw) ?tryFromJson(item),
    ];
  }

  /// 序列化为 JSON 格式 (与 fromJson 格式一致)
  Map<String, dynamic> toJson() {
    // 只存储 RGB 部分 (与 DanDanPlay API 格式一致)
    final colorValue = ((color.r * 255).toInt() << 16) |
        ((color.g * 255).toInt() << 8) |
        (color.b * 255).toInt();
    return {
      'm': message,
      'p': '$time,$type,$colorValue,$source',
    };
  }
}
