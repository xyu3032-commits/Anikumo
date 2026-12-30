/// B386 (#37): cross-zone search de-duplication. The
/// same work often appears in several zones under the
/// same title; the grouped （全部） view merges those
/// into one row that names every zone it was found in,
/// instead of making the user spot the duplicates
/// across four sections. Matching is title-only and
/// conservative: normalized exact equality, never fuzzy.
class SearchDedupeEntry {
const SearchDedupeEntry({required this.title, required this.zone});

final String title;

/// Zone source label （动漫/漫画/小说/影视）.
final String zone;
}

class SearchDedupeGroup {
const SearchDedupeGroup({required this.title, required this.zones});

/// Display title from the first zone that had it.
final String title;

/// Zones containing this title, in first-seen order.
final List<String> zones;
}

/// Normalizes a title for equality: lower-case, drop
/// whitespace and common punctuation/brackets. Season
/// markers stay, so 第2季 never merges into 第1季.
String normalizeSearchTitle(String title) {
final buffer = StringBuffer();
for (final rune in title.toLowerCase().runes) {
final char = String.fromCharCode(rune);
if (' \t\r\n·・:：-—_~～!！?？.,，。、\'"“”‘’()（）[]「」『』/\\|'.contains(
char,
)) {
continue;
}
buffer.write(char);
}
return buffer.toString();
}

/// Groups [entries] by normalized title and returns
/// only the groups present in at least two zones —
/// single-zone titles keep living in their section.
/// Order follows first appearance.
List<SearchDedupeGroup> mergeCrossZoneTitles(
List<SearchDedupeEntry> entries,
) {
final byKey = <String, SearchDedupeGroup>{};
final order = <String>[];
for (final entry in entries) {
final key = normalizeSearchTitle(entry.title);
if (key.isEmpty) continue;
final existing = byKey[key];
if (existing == null) {
byKey[key] = SearchDedupeGroup(
title: entry.title.trim(),
zones: [entry.zone],
);
order.add(key);
} else if (!existing.zones.contains(entry.zone)) {
byKey[key] = SearchDedupeGroup(
title: existing.title,
zones: [...existing.zones, entry.zone],
);
}
}
return [
for (final key in order)
if (byKey[key]!.zones.length >= 2) byKey[key]!,
];
}
