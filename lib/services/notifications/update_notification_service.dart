import 'dart:async';
import 'dart:convert';
import 'notification_groups.dart';
import 'notification_keyword_filter.dart';
import 'notification_quiet_hours.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:liuguang_core/liuguang_core.dart';
import 'package:anikumo/models/novel_item.dart';
import 'package:anikumo/modules/bangumi/episode_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/novel/novel_api.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/deep_links/app_deep_links.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 269: 追番 / 追更 update notifications.
///
/// Scope, stated plainly: checks run when the app launches
/// (throttled to one run per 3 hours) — there is no
/// background executor, so a phone that never opens the app
/// gets no pings. When a check finds that a watching anime
/// has aired more episodes than last time, or a favorite
/// novel has more chapters, a local notification is posted.
/// The first sighting of any work only records the baseline;
/// enabling the feature never spams the back-catalogue.
///
/// Batch 281: a third lane — the film zone's favorited
/// series. Favorite snapshots carry no episode counts, so
/// each series' current total comes from its source detail
/// (the fullest play line); movies are skipped.
class UpdateNotificationService {
  UpdateNotificationService._();

  static const _channelId = 'anikumo_updates';
  static const _maxAnimePerRun = 30;
  static const _maxNovelsPerRun = 15;
  static const _maxFilmPerRun = 15;
  static const _throttle = Duration(hours: 3);

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool? _available;
  static Future<bool>? _initializing;
  static bool _checking = false;

  // ---- pure helpers (unit-tested) ----

  /// Episodes that have aired by [now]. Bangumi lists
  /// announced episodes with air dates; an episode counts
  /// once its air date is today or earlier. When no episode
  /// carries a parseable date at all, fall back to the list
  /// length (some subjects only carry announced counts).
  static int airedCount(List<EpisodeInfo> episodes, DateTime now) {
    var dated = 0;
    var aired = 0;
    final today = DateTime(now.year, now.month, now.day);
    for (final ep in episodes) {
      final parsed = DateTime.tryParse(ep.airDate);
      if (parsed == null) continue;
      dated++;
      final day = DateTime(parsed.year, parsed.month, parsed.day);
      if (!day.isAfter(today)) aired++;
    }
    return dated == 0 ? episodes.length : aired;
  }

  /// The diff core: given the previously known count for a
  /// work (null = never seen) and the current count, decide
  /// whether to notify. Baselines never notify.
  static bool shouldNotify(int? known, int current) =>
      known != null && current > known;

  /// Batch 281: a film series' current episode total from
  /// its detail lines. A detail's seasons are its play
  /// lines, which mirror the same series, so the fullest
  /// line is the total; no lines (or no episodes anywhere)
  /// counts 0 and never notifies.
  static int filmEpisodeTotal(List<Season> seasons) {
    var best = 0;
    for (final season in seasons) {
      if (season.episodes.length > best) best = season.episodes.length;
    }
    return best;
  }

  /// Batch 281: how many episodes a film series gained
  /// since the last check, or null when there is nothing
  /// to announce — a first sighting baselines silently,
  /// and an unchanged or shrunk total stays quiet.
  static int? filmUpdateDelta(int? known, int current) =>
      shouldNotify(known, current) ? current - known! : null;

  static Map<String, int> decodeKnown(String raw) {
    if (raw.isEmpty) return <String, int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry('$key', (value as num?)?.toInt() ?? 0),
        );
      }
    } catch (_) {
      // A corrupt baseline just re-baselines everything.
    }
    return <String, int>{};
  }

  static String encodeKnown(Map<String, int> known) => jsonEncode(known);

  // ---- plugin plumbing ----

  static Future<bool> _ensurePlugin() {
    if (_available == true) return Future.value(true);
    // B348: concurrent first callers share one initialize;
    // a failed init is NOT cached for the whole session —
    // the next call retries instead of notifications being
    // dead until the app restarts.
    return _initializing ??= _initPlugin().whenComplete(() {
      _initializing = null;
    });
  }

  static Future<bool> _initPlugin() async {
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwin = DarwinInitializationSettings();
      const linux = LinuxInitializationSettings(defaultActionName: 'Open');
      const windows = WindowsInitializationSettings(
        appName: 'Anikumo',
        appUserModelId: 'com.anikumo.app',
        guid: 'a4f1c2e0-3b5d-4e6f-8a9b-0c1d2e3f4a5b',
      );
      await _plugin.initialize(
        const InitializationSettings(
          android: android,
          iOS: darwin,
          macOS: darwin,
          linux: linux,
          windows: windows,
        ),
        // Batch 307 (#28): the wear-mirrored action lands
        // on the following page through the deep-link path.
        onDidReceiveNotificationResponse: (response) {
          if (response.actionId == 'open_following') {
            AppDeepLinks().receiveExternal(Uri.parse('anikumo://following'));
          }
        },
      );
      _available = true;
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: plugin init failed', error: e);
      _available = null;
    }
    return _available ?? false;
  }

  /// Ask for the notification permission. Called when the
  /// user turns a toggle on. Returns false only when the
  /// platform reports an explicit denial, so the caller can
  /// guide the user to system settings instead of leaving
  /// a toggle that looks on but never pings (B348).
  /// Platforms without a runtime permission return true.
  static Future<bool> requestPermission() async {
    if (!await _ensurePlugin()) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? true;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      if (ios != null) {
        return await ios.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            true;
      }
      final macos = _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >();
      if (macos != null) {
        return await macos.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            true;
      }
      return true;
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: permission request failed', error: e);
      return false;
    }
  }

  /// Batch 287 (#9): posts a one-off notification from
  /// outside the update checks (download completions).
  /// Same channel, same inbox recording — the inbox
  /// category is the key's prefix, as in [_show].
  /// Posts an external notification (and records it in
  /// the inbox). Returns true only when the external
  /// notification was actually shown. With
  /// [requireExternal] (B375, daily digest) a failure —
  /// plugin unavailable, quiet hours, show error —
  /// records nothing and returns false so the caller
  /// can retry later instead of stamping the day done.
  /// Without it, the inbox record still applies as the
  /// fallback, as before.
  static Future<bool> showExternal({
    required String key,
    required String title,
    required String body,
    bool requireExternal = false,
  }) async {
    if (!await _ensurePlugin()) {
      if (!requireExternal) {
        // The inbox record still applies when the plugin
        // is unavailable.
        await NotificationInbox.record(
          title: title,
          body: body,
          category: key.split(':').first,
        );
      }
      return false;
    }
    return _show(
      key: key,
      title: title,
      body: body,
      requireExternal: requireExternal,
    );
  }

  static Future<bool> _show({
    required String key,
    required String title,
    required String body,
    bool requireExternal = false,
  }) async {
    // Batch 282 (#20): every posted notification is
    // also recorded in the in-app inbox; the lane is
    // the key's prefix ('anime' / 'novel' / 'film').
    // With requireExternal the record waits until the
    // external show succeeds, so a retry does not
    // duplicate the inbox row.
    final category = key.split(':').first;
    if (!requireExternal) {
      await NotificationInbox.record(
        title: title,
        body: body,
        category: category,
      );
    }
    // B392 (#19): keyword filter — update pings only
    // post when title/body contains a keyword; the
    // inbox record stands, other groups unfiltered.
    if (NotificationGroups.groupOf(category) ==
            NotificationGroups.updates &&
        !NotificationKeywordFilter.allowsUpdate(title, body)) {
      if (requireExternal) {
        await NotificationInbox.record(
          title: title,
          body: body,
          category: category,
        );
      }
      return requireExternal;
    }
    // B383 (#20): group switch off — inbox record stands,
    // system ping suppressed. requireExternal callers get
    // true: the user opted out, retrying would never help.
    if (!NotificationGroups.categoryEnabled(category)) {
      if (requireExternal) {
        await NotificationInbox.record(
          title: title,
          body: body,
          category: category,
        );
      }
      return requireExternal;
    }
    // B383 (#20): quiet hours queue instead of dropping;
    // the queue flushes on the next attempt outside them.
    if (NotificationQuietHours.active) {
      if (requireExternal) {
        await NotificationInbox.record(
          title: title,
          body: body,
          category: category,
        );
      }
      await NotificationGroups.queuePing(key: key, title: title, body: body);
      return requireExternal;
    }
    await flushQueuedPings();
    try {
      await _plugin.show(
        key.hashCode & 0x7fffffff,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            '更新提醒',
            channelDescription: '追番、追剧与追更的新内容提醒',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            // Batch 307 (#28): with the wear companion on,
            // the reminder carries an action that Wear OS
            // mirrors to the watch; playback control rides
            // the media session the watch already sees.
            actions: readSettingOrDefault(SettingsKeys.wearCompanionEnabled)
                ? [
                    AndroidNotificationAction(
                      'open_following',
                      S.t('打开'),
                      showsUserInterface: true,
                    ),
                  ]
                : null,
          ),
          iOS: const DarwinNotificationDetails(),
          macOS: const DarwinNotificationDetails(),
        ),
      );
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: show failed', error: e);
      return false;
    }
    if (requireExternal) {
      await NotificationInbox.record(
        title: title,
        body: body,
        category: key.split(':').first,
      );
    }
    return true;
  }

  /// B383 (#20): posts pings queued during quiet hours.
  /// Entries were inbox-recorded when queued, so this only
  /// posts. Safe to call anytime; no-op in quiet hours.
  static Future<void> flushQueuedPings() async {
    if (NotificationQuietHours.active) return;
    if (NotificationGroups.queued().isEmpty) return;
    if (!await _ensurePlugin()) return;
    final queue = await NotificationGroups.drainQueue();
    for (final entry in queue) {
      if (!NotificationGroups.categoryEnabled(
        entry['k']!.split(':').first,
      )) {
        continue;
      }
      // B392 (#19): queued update pings obey the
      // keyword filter too.
      if (NotificationGroups.groupOf(entry['k']!.split(':').first) ==
              NotificationGroups.updates &&
          !NotificationKeywordFilter.allowsUpdate(
            entry['t'] ?? '',
            entry['b'] ?? '',
          )) {
        continue;
      }
      try {
        await _plugin.show(
          entry['k'].hashCode & 0x7fffffff,
          entry['t'],
          entry['b'],
          const NotificationDetails(
            android: AndroidNotificationDetails(
              _channelId,
              '更新提醒',
              channelDescription: '追番、追剧与追更的新内容提醒',
              importance: Importance.defaultImportance,
              priority: Priority.defaultPriority,
            ),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails(),
          ),
        );
      } catch (e) {
        AnikumoLogger().w('UpdateNotify: queued show failed', error: e);
      }
    }
  }

  // ---- checks ----

  /// Launch entry point: honors both toggles and the
  /// throttle. [force] skips the throttle (toggle-on path).
  static Future<void> runChecksIfEnabled({bool force = false}) async {
    // B348: launch check + toggle-on force check can race;
    // two runs would read the same baseline and double-post.
    if (_checking) return;
    _checking = true;
    try {
      await _runChecks(force: force);
    } finally {
      _checking = false;
    }
  }

  static Future<void> _runChecks({required bool force}) async {
    final animeOn = GStorage.getSetting(SettingsKeys.notifyAnimeUpdates);
    final novelOn = GStorage.getSetting(SettingsKeys.notifyNovelUpdates);
    final filmOn = GStorage.getSetting(SettingsKeys.notifyFilmUpdates);
    if (!animeOn && !novelOn && !filmOn) return;
    if (!force) {
      final last = GStorage.getSetting(SettingsKeys.notifyLastCheckMs);
      final elapsed = DateTime.now().millisecondsSinceEpoch - last;
      if (last > 0 && elapsed < _throttle.inMilliseconds) return;
    }
    if (!await _ensurePlugin()) return;
    var anySuccess = false;
    if (animeOn) anySuccess = await _checkAnime() || anySuccess;
    if (novelOn) anySuccess = await _checkNovels() || anySuccess;
    if (filmOn) anySuccess = await _checkFilm() || anySuccess;
    // B348: the 3 h throttle is stamped only when at least
    // one lane actually reached its source (or had nothing
    // to check). Stamping before the checks meant a launch
    // while offline suppressed update checks for 3 hours.
    if (anySuccess) {
      await GStorage.putSetting(
        SettingsKeys.notifyLastCheckMs,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  static Future<bool> _checkAnime() async {
    try {
      final watching = GStorage.collectibles.values
          .where((c) => c.type == 1)
          .take(_maxAnimePerRun)
          .toList();
      if (watching.isEmpty) return true;
      final known = decodeKnown(
        GStorage.getSetting(SettingsKeys.notifyKnownAnimeJson),
      );
      var changed = false;
      var anySuccess = false;
      final now = DateTime.now();
      for (final entry in watching) {
        final item = entry.bangumiItem;
        List<EpisodeInfo> episodes;
        try {
          episodes = await BangumiApi.getBangumiEpisodesByID(item.id);
        } catch (_) {
          continue; // one bad subject never blocks the rest
        }
        if (episodes.isEmpty) continue;
        anySuccess = true;
        final aired = airedCount(episodes, now);
        final key = '${item.id}';
        final prev = known[key];
        if (prev == null) {
          known[key] = aired;
          changed = true;
          continue;
        }
        if (shouldNotify(prev, aired)) {
          known[key] = aired;
          changed = true;
          final name = item.nameCn.isNotEmpty ? item.nameCn : item.name;
          await _show(
            key: 'anime:${item.id}',
            title: S.t('追番更新'),
            body: S.f('《{}》更新至第 {} 集', [name, aired]),
          );
        }
      }
      if (changed) {
        await GStorage.putSetting(
          SettingsKeys.notifyKnownAnimeJson,
          encodeKnown(known),
        );
      }
      return anySuccess;
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: anime check failed', error: e);
      return false;
    }
  }

  static Future<bool> _checkNovels() async {
    try {
      final favorites = NovelLibraryStore.loadFavorites()
          .take(_maxNovelsPerRun)
          .toList();
      if (favorites.isEmpty) return true;
      final known = decodeKnown(
        GStorage.getSetting(SettingsKeys.notifyKnownNovelJson),
      );
      var changed = false;
      var anySuccess = false;
      for (final book in favorites) {
        List<NovelChapter> chapters;
        try {
          chapters = await NovelApi.chapters(book);
        } catch (_) {
          continue;
        }
        if (chapters.isEmpty) continue;
        anySuccess = true;
        final key = book.storageKey;
        final prev = known[key];
        if (prev == null) {
          known[key] = chapters.length;
          changed = true;
          continue;
        }
        if (shouldNotify(prev, chapters.length)) {
          known[key] = chapters.length;
          changed = true;
          await _show(
            key: 'novel:$key',
            title: S.t('小说更新'),
            body: S.f('《{}》更新至第 {} 章', [book.title, chapters.length]),
          );
        }
      }
      if (changed) {
        await GStorage.putSetting(
          SettingsKeys.notifyKnownNovelJson,
          encodeKnown(known),
        );
      }
      return anySuccess;
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: novel check failed', error: e);
      return false;
    }
  }

  /// Batch 281: the film lane. Favorites store only a
  /// metadata snapshot (no episode counts), so each
  /// favorited series' total is read from its source
  /// detail — one call per series, capped like the novel
  /// lane, and every failure just skips that series.
  static Future<bool> _checkFilm() async {
    try {
      final engine = await VideoEngineService.instance.engine();
      final favorites = await engine.favorites.list();
      final series = <MediaItem>[];
      for (final favorite in favorites) {
        if (favorite.mediaSnapshot.isEmpty) continue;
        try {
          final item = TVSeries.mediaFromJson(favorite.mediaSnapshot);
          if (item.mediaType == MediaType.series) series.add(item);
        } catch (_) {
          // A snapshot that no longer parses is skipped.
        }
        if (series.length >= _maxFilmPerRun) break;
      }
      if (series.isEmpty) return true;
      final known = decodeKnown(
        GStorage.getSetting(SettingsKeys.notifyKnownFilmJson),
      );
      var changed = false;
      var anySuccess = false;
      for (final item in series) {
        MediaDetail? detail;
        try {
          detail = await engine.getDetail(item.id);
        } catch (_) {
          continue; // one bad source never blocks the rest
        }
        if (detail == null) continue;
        final total = filmEpisodeTotal(detail.seasons);
        if (total <= 0) continue;
        anySuccess = true;
        final prev = known[item.id];
        if (prev == null) {
          known[item.id] = total;
          changed = true;
          continue;
        }
        final delta = filmUpdateDelta(prev, total);
        if (delta != null) {
          known[item.id] = total;
          changed = true;
          await _show(
            key: 'film:${item.id}',
            title: S.t('追剧更新'),
            body: S.f('《{}》更新了 {} 集', [item.title, delta]),
          );
        }
      }
      if (changed) {
        await GStorage.putSetting(
          SettingsKeys.notifyKnownFilmJson,
          encodeKnown(known),
        );
      }
      return anySuccess;
    } catch (e) {
      AnikumoLogger().w('UpdateNotify: film check failed', error: e);
      return false;
    }
  }
}
