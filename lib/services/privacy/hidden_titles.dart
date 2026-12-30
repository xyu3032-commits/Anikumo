import '../manga/manga_library.dart';
import '../notifications/notification_inbox.dart';
import '../novel/novel_library.dart';
import '../storage/storage.dart';
import 'guest_temp_favorites.dart';
import 'privacy_space.dart';

/// B387 (#6/#7): title-level privacy filtering for
/// surfaces that only carry text — notification-inbox
/// lines feeding the 今日更新 widget and the car voice
/// broadcast. Inbox entries store no work key, and an
/// entry recorded before a work was hidden would keep
/// leaking its title, so locked-hidden works are matched
/// by title (exact, or the 《title》/「title」 shapes the
/// update checkers emit). Guest mode drops every
/// personal update line outright.
Set<String> hiddenWorkTitles() {
  final hidden = PrivacySpace.hiddenChecker();
  final titles = <String>{};
  void add(String title) {
    final trimmed = title.trim();
    if (trimmed.isNotEmpty) titles.add(trimmed);
  }

  try {
    for (final c in GStorage.collectibles.values) {
      if (!hidden('anime:${c.bangumiItem.id}')) continue;
      add(c.bangumiItem.nameCn);
      add(c.bangumiItem.name);
    }
    for (final h in GStorage.histories.values) {
      if (!hidden('anime:${h.bangumiItem.id}')) continue;
      add(h.bangumiItem.nameCn);
      add(h.bangumiItem.name);
    }
  } catch (_) {}
  try {
    for (final f in MangaLibraryStore.loadFavorites()) {
      if (hidden('manga:${f.key}')) add(f.title);
    }
    for (final p in MangaLibraryStore.loadProgressList()) {
      if (hidden('manga:${p.key}')) add(p.mangaTitle);
    }
  } catch (_) {}
  try {
    for (final f in NovelLibraryStore.loadFavorites()) {
      if (hidden('novel:${f.storageKey}')) add(f.title);
    }
    for (final p in NovelLibraryStore.loadProgressList()) {
      if (hidden('novel:${p.item.storageKey}')) add(p.item.title);
    }
  } catch (_) {}
  return titles;
}

/// True when [text] names one of [hiddenTitles].
bool mentionsHiddenTitle(String text, Set<String> hiddenTitles) {
  if (text.isEmpty || hiddenTitles.isEmpty) return false;
  for (final title in hiddenTitles) {
    if (text == title ||
        text.contains('《$title》') ||
        text.contains('「$title」')) {
      return true;
    }
  }
  return false;
}

/// Drops inbox entries that must not surface now: all of
/// them in guest mode, hidden-title ones while the
/// privacy space is locked. [extraHiddenTitles] lets
/// async callers add film-favorite titles.
List<NotificationInboxEntry> visibleNotificationEntries(
  List<NotificationInboxEntry> entries, {
  Set<String> extraHiddenTitles = const {},
}) {
  if (GuestTempFavorites.guestActive) return const [];
  final hiddenTitles = {...hiddenWorkTitles(), ...extraHiddenTitles};
  if (hiddenTitles.isEmpty) return entries;
  return [
    for (final e in entries)
      if (!mentionsHiddenTitle(e.title, hiddenTitles) &&
          !mentionsHiddenTitle(e.body, hiddenTitles))
        e,
  ];
}
