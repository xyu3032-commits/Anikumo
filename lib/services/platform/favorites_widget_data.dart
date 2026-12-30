/// B392 (#20): favorites home-screen widget lines.
///
/// Pure builder over already-filtered favorite titles
/// (guest / locked-hidden filtering happens in the
/// publisher, like the other widgets). At most
/// [favoritesWidgetMaxLines] lines, de-duplicated,
/// blanks dropped.
const int favoritesWidgetMaxLines = 5;

List<String> favoritesWidgetLines(
  List<({String zoneLabel, String title})> favorites,
) {
  final seen = <String>{};
  final lines = <String>[];
  for (final favorite in favorites) {
    final title = favorite.title.trim();
    if (title.isEmpty) continue;
    if (!seen.add(title.toLowerCase())) continue;
    lines.add(
      favorite.zoneLabel.isEmpty
          ? title
          : '${favorite.zoneLabel} · $title',
    );
    if (lines.length >= favoritesWidgetMaxLines) break;
  }
  return lines;
}
