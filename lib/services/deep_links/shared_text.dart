import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'anikumo_deep_link.dart';

/// Batch 300 (#16/#17): turn text shared from other apps
/// (or found on the clipboard) into an in-app destination.
///
/// Recognised work links open the title directly; anything
/// else shared on purpose falls back to unified search
/// prefilled with the cleaned text. Clipboard watching is
/// stricter — only real work links prompt, plain text and
/// random URLs never do.

sealed class SharedTextAction {
  const SharedTextAction();
}

final class OpenSharedBangumi extends SharedTextAction {
  const OpenSharedBangumi(this.id);
  final int id;
}

final class OpenSharedSearch extends SharedTextAction {
  const OpenSharedSearch(this.query);
  final String query;
}

final class NoSharedAction extends SharedTextAction {
  const NoSharedAction();
}

final _urlPattern = RegExp(r'https?://[^\s<>"）)]+', caseSensitive: false);
final _anikumoPattern = RegExp(r'anikumo://[^\s<>"）)]+', caseSensitive: false);
final _bangumiSubjectPattern = RegExp(
  r'(?:bgm\.tv|bangumi\.tv|chii\.in)/subject/(\d+)',
  caseSensitive: false,
);

/// A recognised work link inside [text], if any: an
/// anikumo:// link or a Bangumi subject URL.
SharedTextAction? workLinkIn(String text) {
  final anikumo = _anikumoPattern.firstMatch(text)?.group(0);
  if (anikumo != null) {
    final uri = Uri.tryParse(anikumo);
    final link = uri == null ? null : AnikumoDeepLink.parse(uri);
    switch (link) {
      case BangumiDeepLink(:final id):
        return OpenSharedBangumi(id);
      case SearchDeepLink(:final query):
        return OpenSharedSearch(query);
      case ContinueDeepLink() || FollowingDeepLink() || ZoneDeepLink() || null:
        break;
    }
  }
  final subject = _bangumiSubjectPattern.firstMatch(text);
  if (subject != null) {
    final id = int.tryParse(subject.group(1)!);
    if (id != null && id > 0) return OpenSharedBangumi(id);
  }
  return null;
}

/// Share-sheet text (#16): work links open directly,
/// everything else becomes a search. The query is the
/// text with URLs stripped (the title people share
/// alongside a link), or the URL itself when there is
/// no other text.
SharedTextAction parseSharedText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const NoSharedAction();
  final work = workLinkIn(text);
  if (work != null) return work;
  final urls = _urlPattern.allMatches(text).map((m) => m.group(0)!).toList();
  var cleaned = text
      .replaceAll(_urlPattern, ' ')
      .replaceAll(_anikumoPattern, ' ');
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Share templates wrap titles in brackets/quotes.
  const wrappers = '【[「『《"】]」』》';
  while (cleaned.isNotEmpty && wrappers.contains(cleaned[0])) {
    cleaned = cleaned.substring(1).trim();
  }
  while (cleaned.isNotEmpty && wrappers.contains(cleaned[cleaned.length - 1])) {
    cleaned = cleaned.substring(0, cleaned.length - 1).trim();
  }
  final query = cleaned.isNotEmpty
      ? cleaned
      : (urls.isNotEmpty ? urls.first : text);
  if (query.isEmpty) return const NoSharedAction();
  return OpenSharedSearch(query.length > 100 ? query.substring(0, 100) : query);
}

/// Clipboard text (#17): only work links qualify.
SharedTextAction? parseClipboardText(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text.length > 2000) return null;
  return workLinkIn(text);
}

/// Stable fingerprint so the same clipboard content
/// prompts only once.
String sharedTextFingerprint(String text) =>
    sha256.convert(utf8.encode(text.trim())).toString();
