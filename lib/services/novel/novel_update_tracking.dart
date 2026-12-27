/// B361 (#52): 小说更新追踪 — word-count aware update
/// summaries on top of the existing chapter-count check
/// (NovelAutoUpdate). Sources report word counts as free
/// text ('120万字', '85.6万', '300000字'); unparseable
/// values stay unknown and are never invented.
int? parseNovelWordCount(String raw) {
  final text = raw.trim().replaceAll(',', '').replaceAll('，', '');
  if (text.isEmpty) return null;
  final match = RegExp(r'(\d+(?:\.\d+)?)\s*(万|亿)?').firstMatch(text);
  if (match == null) return null;
  final value = double.tryParse(match.group(1) ?? '');
  if (value == null || value <= 0) return null;
  final unit = match.group(2);
  final multiplier = unit == '亿'
      ? 100000000
      : unit == '万'
      ? 10000
      : 1;
  return (value * multiplier).round();
}

String formatNovelWordCount(int words) {
  if (words >= 10000) {
    final wan = words / 10000;
    final label = wan >= 100 ? wan.toStringAsFixed(0) : wan.toStringAsFixed(1);
    return '$label万字';
  }
  return '$words字';
}

/// One update line: chapters always, word growth only
/// when both sides are known and actually grew.
String novelUpdateSummary({
  required String title,
  required int oldChapters,
  required int newChapters,
  int? oldWords,
  int? newWords,
}) {
  final buffer = StringBuffer('《$title》更新到第 $newChapters 章');
  final added = newChapters - oldChapters;
  if (added > 0) buffer.write('（+$added 章');
  if (oldWords != null && newWords != null && newWords > oldWords) {
    buffer.write(added > 0 ? '，' : '（');
    buffer.write('新增约 ${formatNovelWordCount(newWords - oldWords)}');
    buffer.write('）');
  } else if (added > 0) {
    buffer.write('）');
  }
  return buffer.toString();
}
