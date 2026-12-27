import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B356 (#31): novel shelf grouping + custom tags.
/// Genre comes from the source's own `kind` field, status
/// is derived honestly from local state (progress /
/// favorite / a 完结 marker in the latest-chapter label —
/// never invented), and custom tags are the user's own,
/// stored per book storage key with batch apply/remove.
enum NovelShelfStatus { reading, wantToRead, finished, serializing }

/// Splits a source `kind` string (`玄幻,热血|东方`) into
/// genre labels, deduped, order kept.
List<String> novelGenresOf(NovelItem book) {
  final seen = <String>{};
  return [
    for (final part in book.kind.split(RegExp(r'[,，、/|·\s]+')))
      if (part.trim().isNotEmpty && seen.add(part.trim())) part.trim(),
  ];
}

NovelShelfStatus novelShelfStatusOf(
  NovelItem book, {
  required bool hasProgress,
  required bool isFavorite,
}) {
  final last = book.lastChapter;
  if (last.contains('完结') ||
      last.contains('完本') ||
      last.contains('全本') ||
      last.toLowerCase().contains('completed')) {
    return NovelShelfStatus.finished;
  }
  if (hasProgress) return NovelShelfStatus.reading;
  if (isFavorite) return NovelShelfStatus.wantToRead;
  return NovelShelfStatus.serializing;
}

/// All genres present in [books], most common first.
List<String> shelfGenres(List<NovelItem> books) {
  final counts = <String, int>{};
  for (final book in books) {
    for (final genre in novelGenresOf(book)) {
      counts[genre] = (counts[genre] ?? 0) + 1;
    }
  }
  final genres = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return genres;
}

/// Pure tag-map codecs. Corrupt payloads read as empty;
/// blank/duplicate tags are dropped, per-book tag count
/// is capped so a bad import cannot bloat the setting.
const int novelShelfMaxTagsPerBook = 12;
const int novelShelfMaxTagLength = 16;

List<String> normalizeShelfTags(Iterable<String> tags) {
  final seen = <String>{};
  final out = <String>[];
  for (final raw in tags) {
    var tag = raw.trim();
    if (tag.isEmpty) continue;
    if (tag.length > novelShelfMaxTagLength) {
      tag = tag.substring(0, novelShelfMaxTagLength);
    }
    if (seen.add(tag)) out.add(tag);
    if (out.length >= novelShelfMaxTagsPerBook) break;
  }
  return out;
}

Map<String, List<String>> decodeShelfTags(String raw) {
  if (raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    return {
      for (final entry in decoded.entries)
        if (entry.value is List)
          entry.key.toString(): normalizeShelfTags([
            for (final tag in entry.value as List) tag.toString(),
          ]),
    }..removeWhere((_, tags) => tags.isEmpty);
  } catch (_) {
    return {};
  }
}

String encodeShelfTags(Map<String, List<String>> tags) {
  return jsonEncode({
    for (final entry in tags.entries)
      if (entry.value.isNotEmpty) entry.key: entry.value,
  });
}

/// Applies [tag] to every book key in [bookKeys]
/// (batch tagging); returns the new map, input untouched.
Map<String, List<String>> applyShelfTag(
  Map<String, List<String>> tags,
  Iterable<String> bookKeys,
  String tag,
) {
  final next = {
    for (final entry in tags.entries) entry.key: [...entry.value],
  };
  for (final key in bookKeys) {
    next[key] = normalizeShelfTags([...?next[key], tag]);
  }
  return next;
}

Map<String, List<String>> removeShelfTag(
  Map<String, List<String>> tags,
  Iterable<String> bookKeys,
  String tag,
) {
  final next = {
    for (final entry in tags.entries) entry.key: [...entry.value],
  };
  for (final key in bookKeys) {
    final list = next[key];
    if (list == null) continue;
    list.remove(tag.trim());
    if (list.isEmpty) next.remove(key);
  }
  return next;
}

/// Filter predicate for the shelf chips: genre, status
/// and tag filters combine (AND); null = no filter.
bool shelfBookMatches(
  NovelItem book, {
  String? genre,
  NovelShelfStatus? status,
  String? tag,
  required bool hasProgress,
  required bool isFavorite,
  required List<String> bookTags,
}) {
  if (genre != null && !novelGenresOf(book).contains(genre)) {
    return false;
  }
  if (status != null &&
      novelShelfStatusOf(
            book,
            hasProgress: hasProgress,
            isFavorite: isFavorite,
          ) !=
          status) {
    return false;
  }
  if (tag != null && !bookTags.contains(tag)) return false;
  return true;
}

class NovelShelfTags {
  NovelShelfTags._();

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Map<String, List<String>> load() {
    try {
      return decodeShelfTags(
        GStorage.getSetting(SettingsKeys.novelShelfTagsJson),
      );
    } catch (_) {
      return {};
    }
  }

  static List<String> tagsOf(String bookKey) => load()[bookKey] ?? const [];

  static List<String> allTags() {
    final seen = <String>{};
    for (final tags in load().values) {
      seen.addAll(tags);
    }
    return seen.toList()..sort();
  }

  static Future<void> _save(Map<String, List<String>> tags) async {
    await GStorage.putSetting(
      SettingsKeys.novelShelfTagsJson,
      encodeShelfTags(tags),
    );
    revision.value++;
  }

  static Future<void> applyTo(Iterable<String> bookKeys, String tag) =>
      _save(applyShelfTag(load(), bookKeys, tag));

  static Future<void> removeFrom(Iterable<String> bookKeys, String tag) =>
      _save(removeShelfTag(load(), bookKeys, tag));
}
