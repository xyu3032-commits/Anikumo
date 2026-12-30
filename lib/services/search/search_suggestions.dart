import 'dart:convert';

import 'package:anikumo/services/search/search_suggestion_data.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B362 (#53): unified search suggestions — as the user
/// types, candidates from every zone's local library
/// (anime collectibles, manga/novel/film titles the caller
/// passes in), search history and hot terms are matched
/// locally: exact/prefix/substring, pinyin initials and
/// full pinyin for common hanzi, kana→romaji, and a
/// subsequence fuzzy fallback. No network: suggestions
/// only ever come from data already on the device, so
/// nothing is invented for titles the user has never seen.

enum SuggestionZone { anime, manga, novel, film, history, hot }

class SearchSuggestion {
  const SearchSuggestion({
    required this.text,
    required this.zone,
    required this.score,
    this.completion = '',
  });

  final String text;
  final SuggestionZone zone;

  final int score;

  /// B395 (#35): the part after what the user typed,
  /// for inline completion rendering ('' when the
  /// match is not a plain prefix).
  final String completion;
}

class SuggestionCandidate {
  const SuggestionCandidate(this.text, this.zone, {this.weight = 0});

  final String text;
  final SuggestionZone zone;

  final int weight;
}

/// Lowercase, fullwidth→halfwidth, katakana→hiragana,
/// punctuation/space stripped — the comparison form.
String normalizeForSuggestion(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.trim().toLowerCase().runes) {
    var r = rune;
    if (r >= 0xFF01 && r <= 0xFF5E) r -= 0xFEE0;
    if (r >= 0x30A1 && r <= 0x30F6) r -= 0x60;
    final ch = String.fromCharCode(r);
    if (' \t\n-_·・:：/\\|()（）[]【】「」『』《》<>,，。！？!?\'"'.contains(ch)) {
      continue;
    }
    buffer.write(ch);
  }
  return buffer.toString();
}

/// Kana (either script) → romaji; other characters pass
/// through normalized. Small-tsu doubles the next consonant.
String kanaToRomaji(String raw) {
  final normalized = normalizeForSuggestion(raw);
  final buffer = StringBuffer();
  final chars = normalized.split('');
  for (var i = 0; i < chars.length; i++) {
    final ch = chars[i];
    if (ch == 'っ' && i + 1 < chars.length) {
      final next = kanaRomajiTable[chars[i + 1]] ?? '';
      if (next.isNotEmpty) buffer.write(next[0]);
      continue;
    }
    // Yoon combos: きょ=kyo, しょ=sho, ちゅ=chu, じょ=jo.
    if ('ゃゅょ'.contains(ch) && buffer.isNotEmpty) {
      final tail = buffer.toString();
      final merged = switch (tail) {
        _ when tail.endsWith('shi') =>
          '${tail.substring(0, tail.length - 3)}sh${kanaRomajiTable[ch]}',
        _ when tail.endsWith('chi') =>
          '${tail.substring(0, tail.length - 3)}ch${kanaRomajiTable[ch]}',
        _ when tail.endsWith('ji') =>
          '${tail.substring(0, tail.length - 2)}j${kanaRomajiTable[ch]}',
        _ when tail.endsWith('i') =>
          '${tail.substring(0, tail.length - 1)}${kanaRomajiTable[ch]}',
        _ => '$tail${kanaRomajiTable[ch]}',
      };
      buffer
        ..clear()
        ..write(merged);
      continue;
    }
    buffer.write(kanaRomajiTable[ch] ?? ch);
  }
  return buffer.toString();
}

/// Full pinyin when every hanzi is covered, else ''.
String pinyinOf(String raw) {
  final buffer = StringBuffer();
  for (final ch in normalizeForSuggestion(raw).split('')) {
    final py = hanziPinyinTable[ch];
    if (py != null) {
      buffer.write(py);
    } else if (RegExp(r'^[a-z0-9]$').hasMatch(ch)) {
      buffer.write(ch);
    } else {
      return '';
    }
  }
  return buffer.toString();
}

/// Pinyin initials (jjdjr for 进击的巨人）, '' when uncovered.
String pinyinInitialsOf(String raw) {
  final buffer = StringBuffer();
  for (final ch in normalizeForSuggestion(raw).split('')) {
    final py = hanziPinyinTable[ch];
    if (py != null) {
      buffer.write(py[0]);
    } else if (RegExp(r'^[a-z0-9]$').hasMatch(ch)) {
      buffer.write(ch);
    } else {
      return '';
    }
  }
  return buffer.toString();
}

bool _isSubsequence(String needle, String haystack) {
  var i = 0;
  for (final ch in haystack.split('')) {
    if (i < needle.length && needle[i] == ch) i++;
  }
  return i == needle.length;
}

int suggestionScore(String query, String candidate) {
  final q = normalizeForSuggestion(query);
  if (q.isEmpty) return 0;
  final c = normalizeForSuggestion(candidate);
  if (c.isEmpty || c == q) return c == q ? 100 : 0;
  if (c.startsWith(q)) return 90;
  if (c.contains(q)) return 75;
  final latin = RegExp(r'^[a-z0-9]+$').hasMatch(q);
  if (latin) {
    final initials = pinyinInitialsOf(candidate);
    if (initials.startsWith(q)) return 70;
    final pinyin = pinyinOf(candidate);
    if (pinyin.startsWith(q)) return 65;
    if (pinyin.contains(q)) return 55;
    final romaji = kanaToRomaji(candidate);
    if (romaji.startsWith(q)) return 65;
    if (romaji.contains(q)) return 55;
  }
  if (q.length >= 2 && _isSubsequence(q, c)) return 40;
  // B395 (#35): typo-tolerant completion from local terms.
  return typoScore(query, candidate);
}

/// B395 (#35): bounded Levenshtein distance; returns
/// [limit]+1 early once exceeded. Pure.
int editDistance(String a, String b, {int limit = 2}) {
  if ((a.length - b.length).abs() > limit) return limit + 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = <int>[i];
    var rowMin = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var best = prev[j] + 1;
      if (cur[j - 1] + 1 < best) best = cur[j - 1] + 1;
      if (prev[j - 1] + cost < best) best = prev[j - 1] + cost;
      cur.add(best);
      if (best < rowMin) rowMin = best;
    }
    if (rowMin > limit) return limit + 1;
    prev = cur;
  }
  return prev[b.length];
}

/// B395 (#35): typo score — one wrong character in a
/// history/library term still completes. Compares the
/// query with the candidate and its same-length prefix.
int typoScore(String query, String candidate) {
  final q = normalizeForSuggestion(query);
  final c = normalizeForSuggestion(candidate);
  if (q.length < 3 || c.isEmpty) return 0;
  var best = editDistance(q, c);
  if (c.length > q.length) {
    final prefix = editDistance(q, c.substring(0, q.length));
    if (prefix < best) best = prefix;
  }
  if (best == 1) return 35;
  if (best == 2 && q.length >= 5) return 25;
  return 0;
}

/// B395 (#35): completion suffix when [candidate]
/// plainly continues [query] (case-insensitive).
String completionSuffix(String query, String candidate) {
  final q = query.trim();
  final c = candidate.trim();
  if (q.isEmpty || c.length <= q.length) return '';
  if (!c.toLowerCase().startsWith(q.toLowerCase())) return '';
  return c.substring(q.length);
}

/// Ranked, de-duplicated suggestions for [query].
/// Empty query returns hot/history candidates by weight
/// (the dropdown's resting state). Pure.
List<SearchSuggestion> rankSuggestions(
  String query,
  List<SuggestionCandidate> candidates, {
  int limit = 8,
}) {
  final seen = <String>{};
  final out = <SearchSuggestion>[];
  final resting = normalizeForSuggestion(query).isEmpty;
  for (final candidate in candidates) {
    final text = candidate.text.trim();
    if (text.isEmpty) continue;
    final key = normalizeForSuggestion(text);
    if (!seen.add(key)) continue;
    final base = resting
        ? (candidate.zone == SuggestionZone.hot ||
                  candidate.zone == SuggestionZone.history
              ? 50
              : 0)
        : suggestionScore(query, text);
    if (base <= 0) continue;
    out.add(
      SearchSuggestion(
        text: text,
        zone: candidate.zone,
        score: base + candidate.weight.clamp(0, 20),
        completion: resting ? '' : completionSuffix(query, text),
      ),
    );
  }
  out.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.text.length.compareTo(b.text.length);
  });
  return out.take(limit).toList(growable: false);
}

/// Hot-term counts persisted across launches: every
/// submitted search bumps its term; the dropdown shows
/// the most-searched terms first at rest.
abstract final class SearchHotTerms {
  static Map<String, int> decodeCounts(String raw) {
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final e in decoded.entries)
          if (e.key.toString().trim().isNotEmpty && e.value is num)
            e.key.toString().trim(): (e.value as num).toInt(),
      };
    } catch (_) {
      return const {};
    }
  }

  static Map<String, int> bumped(Map<String, int> counts, String term) {
    final key = term.trim();
    if (key.isEmpty) return counts;
    final next = {...counts, key: (counts[key] ?? 0) + 1};
    if (next.length <= 60) return next;
    final sorted = next.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in sorted.take(60)) e.key: e.value};
  }

  static List<SuggestionCandidate> candidates(Map<String, int> counts) {
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final e in entries.take(12))
        SuggestionCandidate(
          e.key,
          SuggestionZone.hot,
          weight: e.value.clamp(0, 20),
        ),
    ];
  }

  static Map<String, int> load() {
    try {
      return decodeCounts(
        GStorage.getSetting(SettingsKeys.searchTermCountsJson),
      );
    } catch (_) {
      return const {};
    }
  }

  static Future<void> record(String term) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.searchTermCountsJson,
        jsonEncode(bumped(load(), term)),
      );
    } catch (_) {}
  }
}
