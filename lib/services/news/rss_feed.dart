import 'dart:convert';

/// Batch 326 (#15): 应用内资讯 — user-subscribed RSS/Atom
/// feeds only. No built-in sources, no market: the user
/// pastes feed URLs, we parse tolerantly (regex-based,
/// no XML dependency) and never invent items.

class NewsSource {
  const NewsSource({required this.name, required this.url});

  /// Display name; '' falls back to the feed title / host.
  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  static NewsSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url']?.toString().trim() ?? '';
    if (!isValidFeedUrl(url)) return null;
    return NewsSource(name: raw['name']?.toString().trim() ?? '', url: url);
  }
}

class NewsItem {
  const NewsItem({
    required this.title,
    required this.link,
    required this.summary,
    required this.publishedAt,
    required this.sourceName,
    this.sourceUrl = '',
  });

  final String title;
  final String link;

  /// Plain-text summary (tags stripped), may be ''.
  final String summary;
  final DateTime? publishedAt;
  final String sourceName;

  /// Feed URL this item came from (for source filtering).
  final String sourceUrl;
}

class ParsedFeed {
  const ParsedFeed({required this.title, required this.items});

  final String title;
  final List<NewsItem> items;
}

bool isValidFeedUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

String encodeNewsSources(List<NewsSource> sources) =>
    jsonEncode([for (final s in sources) s.toJson()]);

/// Tolerant decode: bad JSON / bad entries yield []/skips,
/// duplicates by URL collapse to the first.
List<NewsSource> decodeNewsSources(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final seen = <String>{};
    final result = <NewsSource>[];
    for (final entry in decoded) {
      final source = NewsSource.fromJson(entry);
      if (source == null || !seen.add(source.url)) continue;
      result.add(source);
    }
    return result;
  } catch (_) {
    return const [];
  }
}

/// Adds [url] unless invalid or already subscribed.
/// Returns null on rejection so the UI can say so.
List<NewsSource>? addNewsSource(
  List<NewsSource> sources, {
  required String name,
  required String url,
}) {
  final trimmed = url.trim();
  if (!isValidFeedUrl(trimmed)) return null;
  if (sources.any((s) => s.url == trimmed)) return null;
  return [...sources, NewsSource(name: name.trim(), url: trimmed)];
}

String _decodeEntities(String text) {
  var out = text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ');
  out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final code = int.tryParse(m.group(1) ?? '');
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final code = int.tryParse(m.group(1) ?? '', radix: 16);
    return code == null ? m.group(0)! : String.fromCharCode(code);
  });
  return out.replaceAll('&amp;', '&');
}

String _cleanText(String raw) {
  var text = raw.trim();
  final cdata = RegExp(r'^<!\[CDATA\[([\s\S]*)\]\]>$').firstMatch(text);
  if (cdata != null) text = cdata.group(1)!.trim();
  // Tag pattern requires a letter after '<' (or '</') so plain
  // text like 'a < b > c' survives both passes below.
  final tag = RegExp(r'</?[a-zA-Z][^>]*>');
  // Pass 1: literal HTML (e.g. inside CDATA).
  text = text.replaceAll(tag, ' ');
  text = _decodeEntities(text);
  // Pass 2: entity-escaped HTML (&lt;p&gt;...&lt;/p&gt;) only
  // becomes real tags after decoding, so strip once more.
  // Entities are not decoded again: &amp;lt; stays literal.
  text = text.replaceAll(tag, ' ');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? _tagText(String block, String tag) {
  final match = RegExp(
    '<$tag(?:\\s[^>]*)?>([\\s\\S]*?)</$tag>',
    caseSensitive: false,
  ).firstMatch(block);
  if (match == null) return null;
  final text = _cleanText(match.group(1)!);
  return text.isEmpty ? null : text;
}

String? _atomLink(String block) {
  for (final match in RegExp(
    r'<link\b([^>]*?)/?>',
    caseSensitive: false,
  ).allMatches(block)) {
    final attrs = match.group(1) ?? '';
    final href = RegExp(r'href="([^"]+)"').firstMatch(attrs)?.group(1);
    if (href == null || href.isEmpty) continue;
    final rel = RegExp(r'rel="([^"]+)"').firstMatch(attrs)?.group(1);
    if (rel == null || rel == 'alternate') return _decodeEntities(href);
  }
  return null;
}

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// RFC-822 (RSS pubDate) and ISO-8601 (Atom) dates.
/// Unparseable input returns null, never throws.
DateTime? parseFeedDate(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final text = raw.trim();
  final iso = DateTime.tryParse(text);
  if (iso != null) return iso;
  final match = RegExp(
    r'(\d{1,2})\s+([A-Za-z]{3})[A-Za-z]*\s+(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|GMT|UTC|Z)?',
  ).firstMatch(text);
  if (match == null) return null;
  final month = _months[match.group(2)!.toLowerCase()];
  if (month == null) return null;
  var result = DateTime.utc(
    int.parse(match.group(3)!),
    month,
    int.parse(match.group(1)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6) ?? '0'),
  );
  final zone = match.group(7);
  if (zone != null && (zone.startsWith('+') || zone.startsWith('-'))) {
    final sign = zone.startsWith('+') ? 1 : -1;
    final offset = Duration(
      hours: int.parse(zone.substring(1, 3)),
      minutes: int.parse(zone.substring(3, 5)),
    );
    result = result.subtract(offset * sign);
  }
  return result.toLocal();
}

/// Parses RSS 2.0 `<item>` and Atom `<entry>` feeds.
/// Items without a title or link are skipped; a feed with
/// no recognizable items yields an empty list (the UI
/// shows that plainly instead of fake content).
ParsedFeed parseFeed(
  String xml, {
  required String sourceName,
  String sourceUrl = '',
}) {
  final isAtom =
      RegExp(r'<feed[\s>]', caseSensitive: false).hasMatch(xml) &&
      !RegExp(r'<rss[\s>]', caseSensitive: false).hasMatch(xml);
  final head = xml.split(RegExp(r'<(item|entry)[\s>]')).first;
  final feedTitle = _tagText(head, 'title') ?? '';
  final blocks = RegExp(
    isAtom
        ? r'<entry(?:\s[^>]*)?>([\s\S]*?)</entry>'
        : r'<item(?:\s[^>]*)?>([\s\S]*?)</item>',
    caseSensitive: false,
  ).allMatches(xml);
  final displayName = sourceName.isNotEmpty
      ? sourceName
      : (feedTitle.isNotEmpty ? feedTitle : '');
  final items = <NewsItem>[];
  for (final block in blocks) {
    final body = block.group(1)!;
    final title = _tagText(body, 'title');
    final link = isAtom ? _atomLink(body) : _tagText(body, 'link');
    if (title == null || link == null || !isValidFeedUrl(link)) continue;
    final summary =
        _tagText(body, 'description') ??
        _tagText(body, 'summary') ??
        _tagText(body, 'content') ??
        '';
    final date = parseFeedDate(
      _tagText(body, 'pubDate') ??
          _tagText(body, 'published') ??
          _tagText(body, 'updated') ??
          _tagText(body, 'dc:date'),
    );
    items.add(
      NewsItem(
        title: title,
        link: link,
        summary: summary.length > 300
            ? '${summary.substring(0, 300)}…'
            : summary,
        publishedAt: date,
        sourceName: displayName,
        sourceUrl: sourceUrl,
      ),
    );
  }
  items.sort((a, b) {
    final da = a.publishedAt;
    final db = b.publishedAt;
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return ParsedFeed(title: feedTitle, items: items);
}

/// Merges per-source results newest-first, capped.
List<NewsItem> mergeNewsItems(List<List<NewsItem>> groups, {int cap = 200}) {
  final all = [for (final group in groups) ...group];
  all.sort((a, b) {
    final da = a.publishedAt;
    final db = b.publishedAt;
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return all.take(cap).toList();
}
