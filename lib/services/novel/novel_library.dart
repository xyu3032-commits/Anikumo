import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../models/novel_item.dart';
import '../privacy/guest_temp_favorites.dart';
import '../storage/storage.dart';

/// Favorites + reading progress for the 小说专区, stored as
/// JSON in settings, source-scoped like the manga library.
class NovelLibraryStore {
  NovelLibraryStore._();

  /// Batch 106: change tick for progress mutations — the
  /// manga store has had one since its own staleness fix;
  /// the novel store lacked it, so history displays that
  /// read novel progress never learned about deletions
  /// made on other pages. Mirrors MangaLibraryStore.revision.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static void _bump() => revision.value++;

  /// Batch 274: a WebDAV zone sync replaced the
  /// underlying settings strings wholesale; open pages
  /// re-read through [revision].
  static void bumpRevisionForSync() => _bump();

  // ----------------------------------------------------------
  // Favorites
  // ----------------------------------------------------------

  static List<NovelItem> loadFavorites() {
    final raw = GStorage.getSetting(SettingsKeys.novelFavoritesJson);
    if (raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final e in decoded)
            if (e is Map) ?NovelItem.fromJson(e),
        ];
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveFavorites(List<NovelItem> items) {
    // B387 (#2): wholesale owner-favorite writes are
    // refused in guest mode (toggle/import divert to
    // the temporary list instead).
    if (GuestTempFavorites.guestActive) return Future.value();
    return GStorage.putSetting(
      SettingsKeys.novelFavoritesJson,
      jsonEncode([for (final item in items) item.toJson()]),
    );
  }

  static bool isFavorite(NovelItem item) {
    // B387 (#2): guest heart reflects the temporary list.
    if (GuestTempFavorites.guestActive) {
      return GuestTempFavorites.has('novel:${item.storageKey}');
    }
    return loadFavorites().any((f) => f.storageKey == item.storageKey);
  }

  /// Batch 280 (#13): batch-add for the title-list
  /// import — skips anything already collected and
  /// returns how many were actually added. Mirrors
  /// MangaLibraryStore.addFavorites.
  static Future<int> addFavorites(List<NovelItem> incoming) async {
    if (incoming.isEmpty) return 0;
    // B387 (#2): guest bulk import → temporary list.
    if (GuestTempFavorites.guestActive) {
      var added = 0;
      for (final item in incoming) {
        if (GuestTempFavorites.has('novel:${item.storageKey}')) continue;
        await GuestTempFavorites.addZone(
          zone: 'novel',
          key: item.storageKey,
          title: item.title,
        );
        added++;
      }
      if (added > 0) _bump();
      return added;
    }
    final favorites = loadFavorites();
    final known = {for (final f in favorites) f.storageKey};
    final fresh = [
      for (final item in incoming)
        if (known.add(item.storageKey)) item,
    ];
    if (fresh.isEmpty) return 0;
    await saveFavorites([...fresh, ...favorites]);
    _bump();
    return fresh.length;
  }

  static Future<bool> toggleFavorite(NovelItem item) async {
    // B387 (#2): guest collects divert to the temporary
    // list; the owner's favorites are never written.
    if (GuestTempFavorites.guestActive) {
      final uniqueKey = 'novel:${item.storageKey}';
      if (GuestTempFavorites.has(uniqueKey)) {
        await GuestTempFavorites.deleteKey(uniqueKey);
        _bump();
        return false;
      }
      await GuestTempFavorites.addZone(
        zone: 'novel',
        key: item.storageKey,
        title: item.title,
      );
      _bump();
      return true;
    }
    final favorites = loadFavorites();
    final index = favorites.indexWhere((f) => f.storageKey == item.storageKey);
    if (index >= 0) {
      favorites.removeAt(index);
      await saveFavorites(favorites);
      // Batch 348a: the manga store bumps on toggle; without this
      // the cabinets/history lists kept showing the old state.
      _bump();
      return false;
    }
    favorites.insert(0, item);
    await saveFavorites(favorites);
    _bump();
    return true;
  }

  // ----------------------------------------------------------
  // Progress
  // ----------------------------------------------------------

  static Map<String, NovelProgress> loadProgressMap() {
    final raw = GStorage.getSetting(SettingsKeys.novelProgressJson);
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          for (final e in decoded.entries)
            if (e.value is Map)
              e.key.toString(): NovelProgress.fromJson(
                (e.value as Map).cast<String, dynamic>(),
              ),
        };
      }
    } catch (_) {}
    return {};
  }

  /// Most recently read first.
  static List<NovelProgress> loadProgressList() {
    final list = loadProgressMap().values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  static Future<void> recordProgress(NovelProgress progress) async {
    final map = loadProgressMap();
    map[progress.item.storageKey] = progress;
    await GStorage.putSetting(
      SettingsKeys.novelProgressJson,
      jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
    );
    _bump();
  }

  /// Batch 98: remove ONE reading-history record (the
  /// history lists' per-row delete).
  static Future<void> removeProgress(String key) async {
    final map = loadProgressMap();
    if (map.remove(key) == null) return;
    await GStorage.putSetting(
      SettingsKeys.novelProgressJson,
      jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
    );
    _bump();
  }

  /// B425: cascade-delete one book's favorite + progress
  /// (local-book deletion promised records go too).
  static Future<void> removeBookRecords(String storageKey) async {
    final favorites = loadFavorites()
      ..removeWhere((f) => f.storageKey == storageKey);
    await saveFavorites(favorites);
    await removeProgress(storageKey);
    _bump();
  }

  /// Batch 98: clear the whole reading history — the
  /// manga store has had this for its settings page; the
  /// novel store was missing the counterpart.
  static Future<void> clearProgress() async {
    await GStorage.putSetting(SettingsKeys.novelProgressJson, '');
    _bump();
  }

  /// Batch 83: backup restore merge — local-only records are
  /// kept. Batch 348a: progress is newer-wins per key, and a
  /// favorites-only merge bumps the revision too.
  static Future<void> mergeBackup({
    required List<NovelItem> favorites,
    required List<NovelProgress> progress,
  }) async {
    // B387 (#2): backup/sync merges never write the
    // owner's library in guest mode.
    if (GuestTempFavorites.guestActive) return;
    if (favorites.isNotEmpty) {
      final merged = <String, NovelItem>{
        for (final f in loadFavorites()) f.storageKey: f,
      };
      for (final f in favorites) {
        merged[f.storageKey] = f;
      }
      await saveFavorites(merged.values.toList());
      _bump();
    }
    if (progress.isNotEmpty) {
      final map = loadProgressMap();
      for (final p in progress) {
        final local = map[p.item.storageKey];
        if (local == null || p.updatedAt >= local.updatedAt) {
          map[p.item.storageKey] = p;
        }
      }
      await GStorage.putSetting(
        SettingsKeys.novelProgressJson,
        jsonEncode({for (final e in map.entries) e.key: e.value.toJson()}),
      );
      _bump();
    }
  }
}

/// Where the user stopped in one book.
class NovelProgress {
  const NovelProgress({
    required this.item,
    required this.chapterIndex,
    required this.chapterTitle,
    required this.updatedAt,
  });

  final NovelItem item;
  final int chapterIndex;
  final String chapterTitle;
  final int updatedAt; // epoch millis

  Map<String, dynamic> toJson() => {
    'item': item.toJson(),
    'chapterIndex': chapterIndex,
    'chapterTitle': chapterTitle,
    'updatedAt': updatedAt,
  };

  static NovelProgress fromJson(Map<String, dynamic> json) {
    return NovelProgress(
      item:
          NovelItem.fromJson(
            (json['item'] as Map?)?.cast<dynamic, dynamic>() ?? const {},
          ) ??
          const NovelItem(bookUrl: '', title: ''),
      chapterIndex: int.tryParse(json['chapterIndex']?.toString() ?? '') ?? 0,
      chapterTitle: json['chapterTitle']?.toString() ?? '',
      updatedAt: int.tryParse(json['updatedAt']?.toString() ?? '') ?? 0,
    );
  }
}
