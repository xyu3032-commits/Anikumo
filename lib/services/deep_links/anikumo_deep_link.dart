sealed class AnikumoDeepLink {
  const AnikumoDeepLink();

  static AnikumoDeepLink? parse(Uri uri) {
    if (uri.scheme != 'anikumo') return null;
    try {
      if (uri.host == 'bangumi' && uri.pathSegments.length == 1) {
        final raw = uri.pathSegments.single;
        final id = int.tryParse(raw);
        // Plain digits only: no sign, whitespace or leading zeros.
        if (id != null && id > 0 && '$id' == raw) return BangumiDeepLink(id);
      }
      // Batch 298 (#9): the continue-watching widget tap.
      if (uri.host == 'continue') return const ContinueDeepLink();
      // Batch 307 (#27): Siri / Shortcuts "open following".
      if (uri.host == 'following') return const FollowingDeepLink();
      if (uri.host == 'search') {
        final query = uri.queryParameters['query']?.trim() ?? '';
        if (query.isNotEmpty) return SearchDeepLink(query);
      }
      // B348b: the manga / novel / film zones had no deep
      // link at all — anikumo://manga (optionally
      // ?query=title for that zone's search) now lands in
      // the zone like bangumi/search land in the anime zone.
      if (uri.host == 'manga' || uri.host == 'novel' || uri.host == 'film') {
        final query = uri.queryParameters['query']?.trim() ?? '';
        return ZoneDeepLink(uri.host, query: query);
      }
    } on FormatException {
      // Malformed percent-encoding.
    }
    return null;
  }
}

final class BangumiDeepLink extends AnikumoDeepLink {
  const BangumiDeepLink(this.id);
  final int id;
}

final class SearchDeepLink extends AnikumoDeepLink {
  const SearchDeepLink(this.query);
  final String query;
}

/// Opens the freshest continue-watching entry through
/// its own zone route (home-screen widget tap).
final class ContinueDeepLink extends AnikumoDeepLink {
  const ContinueDeepLink();
}

/// Opens the following / collect page (Siri intent).
final class FollowingDeepLink extends AnikumoDeepLink {
  const FollowingDeepLink();
}

/// Opens a non-anime zone ('manga' / 'novel' / 'film'),
/// or its search page when [query] is non-empty.
final class ZoneDeepLink extends AnikumoDeepLink {
  const ZoneDeepLink(this.zone, {this.query = ''});
  final String zone;
  final String query;

  /// The in-app route this link lands on.
  String get route => query.isEmpty ? '/$zone/' : '/$zone/search';
}
