import 'dart:io';

import 'package:home_widget/home_widget.dart';
import 'package:liuguang_core/liuguang_core.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/cross_zone/cross_zone_library.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/liuguang/tvmaze_calendar.dart';
import 'package:anikumo/services/liuguang/video_engine.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/calendar/broadcast_countdown.dart';
import 'package:anikumo/services/platform/calendar_widget_data.dart';
import 'package:anikumo/services/manga/manga_library.dart';
import 'package:anikumo/services/novel/novel_library.dart';
import 'package:anikumo/services/platform/continue_widget_data.dart';
import 'package:anikumo/services/platform/favorites_widget_data.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/notifications/notification_inbox.dart';
import 'package:anikumo/services/platform/app_shortcuts.dart';
import 'package:anikumo/services/platform/updates_widget_data.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/hidden_titles.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:path_provider/path_provider.dart';

/// Batch 276 (#61): publishes the freshest continue-
/// watching entry to the Android home-screen widget
/// (ContinueWidgetProvider). Runs deferred after
/// startup; Android only, everything failure-silent —
/// a phone without the widget placed simply stores
/// the values.
String _zoneLabel(String zone) => switch (zone) {
  'manga' => '漫画区',
  'novel' => '小说区',
  'film' => '影视区',
  _ => '动漫区',
};

/// Batch 289 (#14): change signature for the player
/// widget's published state — the player syncs its
/// session state about once a second, and the widget
/// is only rewritten when something it shows actually
/// changed. Pure — unit-tested.
String playerWidgetSignature({
  required bool active,
  required String title,
  required String subtitle,
  required bool playing,
  required bool canPrevious,
  required bool canNext,
}) => [active, title, subtitle, playing, canPrevious, canNext].join('|');

abstract final class HomeWidgetPublisher {
  static String? _lastPlayerWidgetSignature;

  /// Batch 289 (#14): publishes the live player state
  /// to the player-control widget (PlayerWidget
  /// Provider). The widget's buttons never talk back
  /// through this channel — they broadcast media key
  /// events to the audio session instead (see the
  /// Kotlin provider) — so this is display state only,
  /// deduplicated by [playerWidgetSignature].
  static Future<void> publishPlayer({
    required bool active,
    required String title,
    required String subtitle,
    required bool playing,
    required bool canPrevious,
    required bool canNext,
  }) async {
    if (!Platform.isAndroid) return;
    final signature = playerWidgetSignature(
      active: active,
      title: title,
      subtitle: subtitle,
      playing: playing,
      canPrevious: canPrevious,
      canNext: canNext,
    );
    if (signature == _lastPlayerWidgetSignature) return;
    _lastPlayerWidgetSignature = signature;
    try {
      await HomeWidget.saveWidgetData<bool>('pw_active', active);
      await HomeWidget.saveWidgetData<String>('pw_title', title);
      await HomeWidget.saveWidgetData<String>('pw_subtitle', subtitle);
      await HomeWidget.saveWidgetData<bool>('pw_playing', playing);
      await HomeWidget.saveWidgetData<bool>('pw_can_prev', canPrevious);
      await HomeWidget.saveWidgetData<bool>('pw_can_next', canNext);
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.PlayerWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: player publish failed', error: e);
    }
  }

  /// The widget's idle face: nothing is loaded in the
  /// player right now.
  static Future<void> publishPlayerCleared() => publishPlayer(
    active: false,
    title: S.t('未在播放'),
    subtitle: S.t('打开 App 开始播放'),
    playing: false,
    canPrevious: false,
    canNext: false,
  );

  static String? _lastContinueSignature;

  /// Batch 298 (#9): the continue widget now carries the
  /// cover image, a progress bar (only when the zone
  /// stores a real total) and a tap deep link that opens
  /// the work itself. Published on startup and on every
  /// app resume; deduplicated by signature so resumes
  /// that changed nothing cost no widget rewrite and no
  /// cover re-download.
  static Future<void> publishContinue() async {
    if (!Platform.isAndroid) return;
    try {
      final entries = await CrossZoneLibrary.continueEntries();
      final top = entries.isEmpty ? null : entries.first;
      final title = top?.title ?? 'Anikumo';
      final subtitle = top == null
          ? S.t('打开 App 继续你的观看')
          : '${S.t(_zoneLabel(top.zone))} · ${top.subtitle}';
      final coverUrl = top?.coverUrl ?? '';
      final progressPercent = continueWidgetProgressPercent(top?.progress);
      final signature = continueWidgetSignature(
        title: title,
        subtitle: subtitle,
        coverUrl: coverUrl,
        progressPercent: progressPercent,
      );
      // B384 (#22): launcher shortcuts follow the
      // recent works even when the widget face is
      // unchanged.
      await AppShortcuts.refreshRecentWorks([
        for (final e in entries.take(2)) e.title,
      ]);
      if (signature == _lastContinueSignature) return;
      _lastContinueSignature = signature;
      await HomeWidget.saveWidgetData<String>('hw_title', title);
      await HomeWidget.saveWidgetData<String>('hw_subtitle', subtitle);
      await HomeWidget.saveWidgetData<int>('hw_progress', progressPercent);
      await HomeWidget.saveWidgetData<String>(
        'hw_deep_link',
        kContinueWidgetDeepLink,
      );
      final coverPath = await _continueCoverPath(coverUrl);
      await HomeWidget.saveWidgetData<String>('hw_cover_path', coverPath);
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.ContinueWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: publish failed', error: e);
    }
  }

  /// Downloads the cover into the app documents dir for
  /// the widget provider to decode. Reuses the cached
  /// file while the source URL is unchanged; any failure
  /// yields '' and the widget keeps its text-only face.
  static Future<String> _continueCoverPath(String coverUrl) async {
    if (coverUrl.isEmpty) return '';
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File('${docs.path}/continue_widget_cover.img');
      final cachedUrl =
          await HomeWidget.getWidgetData<String>('hw_cover_url') ?? '';
      if (continueWidgetCoverReusable(
        coverUrl: coverUrl,
        cachedCoverUrl: cachedUrl,
        cachedFileExists: await file.exists(),
      )) {
        return file.path;
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      try {
        final request = await client.getUrl(Uri.parse(coverUrl));
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Anikumo widget cover fetcher',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 12),
        );
        if (response.statusCode != 200) return '';
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
          if (bytes.length > 2 * 1024 * 1024) return '';
        }
        if (bytes.isEmpty) return '';
        await file.writeAsBytes(bytes, flush: true);
      } finally {
        client.close(force: true);
      }
      await HomeWidget.saveWidgetData<String>('hw_cover_url', coverUrl);
      return file.path;
    } catch (e) {
      AnikumoLogger().w('HomeWidget: cover fetch failed', error: e);
      return '';
    }
  }

  /// Batch 284 (#32): publishes today's schedule to the
  /// calendar widget (CalendarWidgetProvider) — the anime
  /// zone's 今日放送 slice plus today's TVmaze episodes
  /// for favorited series, merged by
  /// [calendarWidgetLines] into at most four lines. Each
  /// source fails silently on its own; the widget keeps
  /// whatever could be gathered.
  static Future<void> publishCalendar() async {
    if (!Platform.isAndroid) return;
    try {
      final entries = <CalendarWidgetEntry>[];
      try {
        final calendar = await BangumiApi.getCalendar();
        final todayIndex = DateTime.now().weekday - 1;
        if (todayIndex < calendar.length) {
          for (final item in calendar[todayIndex]) {
            entries.add(
              CalendarWidgetEntry(
                item.nameCn.isNotEmpty ? item.nameCn : item.name,
                '',
              ),
            );
          }
        }
      } catch (_) {}
      try {
        // B387 (#7): favorited-series episodes are
        // personal — none in guest mode, and locked-hidden
        // series stay off the calendar widget.
        final engine = await VideoEngineService.instance.engine();
        final favorites = PrivacyGate.guestMode
            ? const []
            : await engine.favorites.list();
        final hidden = PrivacySpace.hiddenChecker();
        final titles = <String>[];
        for (final favorite in favorites) {
          if (hidden('film:${favorite.mediaId}')) continue;
          if (favorite.mediaSnapshot.isEmpty) continue;
          final item = TVSeries.mediaFromJson(favorite.mediaSnapshot);
          if (item.mediaType == MediaType.series) titles.add(item.title);
        }
        if (titles.isNotEmpty) {
          final episodes = await TvmazeCalendar.upcoming(
            titles: titles,
            days: 0,
          );
          for (final episode in episodes) {
            entries.add(
              CalendarWidgetEntry(episode.showTitle, episode.airTime),
            );
          }
        }
      } catch (_) {}
      final lines = calendarWidgetLines(entries: entries);
      final now = DateTime.now();
      await HomeWidget.saveWidgetData<String>(
        'cw_title',
        S.f('今日放送 · {}月{}日', [now.month, now.day]),
      );
      await HomeWidget.saveWidgetData<String>(
        'cw_lines',
        lines.isEmpty ? S.t('今天暂无放送安排') : lines.join('\n'),
      );
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.CalendarWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: calendar publish failed', error: e);
    }
  }

  /// B384 (#21): publishes the last 24 hours of
  /// update reminders to the 今日更新 widget
  /// (UpdatesWidgetProvider). Android only,
  /// failure-silent like the rest.
  static Future<void> publishUpdates() async {
    if (!Platform.isAndroid) return;
    try {
      // B387 (#7): guest mode publishes no personal
      // updates; locked-hidden titles are filtered out
      // even if recorded before the work was hidden.
      final lines = updatesWidgetLines(
        visibleNotificationEntries(NotificationInbox.entries()),
        DateTime.now(),
      );
      await HomeWidget.saveWidgetData<String>('uw_title', S.t('今日更新'));
      await HomeWidget.saveWidgetData<String>(
        'uw_lines',
        lines.isEmpty ? S.t('今天暂无更新') : lines.join('\n'),
      );
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.UpdatesWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: updates publish failed', error: e);
    }
  }

  /// B350 (#7): writes the broadcast countdown (next
  /// followed shows + days) into the same calendar
  /// widget under 今日放送. Android only; other platforms
  /// have no home widget here and the countdown page
  /// says so. Failure-silent like the rest.
  static Future<void> publishCountdown(List<CountdownEntry> entries) async {
    if (!Platform.isAndroid) return;
    try {
      // B387 (#14): followed-show countdown is personal —
      // cleared in guest mode, hidden shows filtered.
      final hidden = PrivacySpace.hiddenChecker();
      final visible = PrivacyGate.guestMode
          ? const <CountdownEntry>[]
          : [
              for (final e in entries)
                if (!hidden('anime:${e.bangumiId}')) e,
            ];
      final lines = countdownWidgetLines(visible, DateTime.now());
      final text = lines.isEmpty
          ? ''
          : [
              S.t('放送倒计时'),
              for (final (title, days) in lines)
                days == 0
                    ? S.f('{} · 今天放送', [title])
                    : days == 1
                    ? S.f('{} · 明天放送', [title])
                    : S.f('{} · 还有 {} 天', [title, days]),
            ].join('\n');
      await HomeWidget.saveWidgetData<String>('cw_countdown', text);
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.CalendarWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: countdown publish failed', error: e);
    }
  }

  /// B392 (#20): publishes favorite titles across the
  /// four zones to the 收藏快捷入口 widget
  /// (FavoritesWidgetProvider). Guest mode publishes
  /// none; locked-hidden works are filtered per zone,
  /// like every other personal widget. Tapping opens
  /// the app (the widget is a shortcut face, not a
  /// second favorites page).
  static Future<void> publishFavorites() async {
    if (!Platform.isAndroid) return;
    try {
      final favorites = <({String zoneLabel, String title})>[];
      if (!PrivacyGate.guestMode) {
        final hidden = PrivacySpace.hiddenChecker();
        try {
          final collectibles = [...GStorage.collectibles.values]
            ..sort((a, b) => a.type.compareTo(b.type));
          for (final c in collectibles) {
            if (hidden('anime:${c.bangumiItem.id}')) continue;
            final item = c.bangumiItem;
            favorites.add((
              zoneLabel: S.t('动漫区'),
              title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
            ));
          }
        } catch (_) {}
        try {
          for (final m in MangaLibraryStore.loadFavorites()) {
            if (hidden('manga:${m.key}')) continue;
            favorites.add((zoneLabel: S.t('漫画区'), title: m.title));
          }
        } catch (_) {}
        try {
          for (final n in NovelLibraryStore.loadFavorites()) {
            if (hidden('novel:${n.storageKey}')) continue;
            favorites.add((zoneLabel: S.t('小说区'), title: n.title));
          }
        } catch (_) {}
        try {
          final engine = await VideoEngineService.instance.engine();
          for (final f in await engine.favorites.list()) {
            if (hidden('film:${f.mediaId}')) continue;
            if (f.mediaSnapshot.isEmpty) continue;
            favorites.add((
              zoneLabel: S.t('影视区'),
              title: TVSeries.mediaFromJson(f.mediaSnapshot).title,
            ));
          }
        } catch (_) {}
      }
      final lines = favoritesWidgetLines(favorites);
      await HomeWidget.saveWidgetData<String>('fw_title', S.t('我的收藏'));
      await HomeWidget.saveWidgetData<String>(
        'fw_lines',
        lines.isEmpty ? S.t('暂无收藏，打开 App 添加') : lines.join('\n'),
      );
      await HomeWidget.updateWidget(
        qualifiedAndroidName: 'com.anikumo.app.FavoritesWidgetProvider',
      );
    } catch (e) {
      AnikumoLogger().w('HomeWidget: favorites publish failed', error: e);
    }
  }

  /// B387 (#7/#14): guest / privacy-lock / app-lock
  /// switch — republish every personal surface at once
  /// so no title from before the switch lingers on the
  /// home screen or in launcher shortcuts. Continue and
  /// updates re-derive from the filtered sources (guest
  /// yields the generic face / empty lines), the player
  /// widget and countdown are cleared outright while
  /// personal data is hidden, and dynamic shortcuts are
  /// rebuilt without recent works.
  static Future<void> refreshForPrivacyChange() async {
    final personalHidden =
        PrivacyGate.guestMode || !PrivacySpace.unlocked;
    await publishContinue();
    await publishUpdates();
    await publishCalendar();
    await publishFavorites();
    if (personalHidden) {
      await publishPlayerCleared();
      await publishCountdown(const []);
      if (PrivacyGate.guestMode) {
        await AppShortcuts.refreshRecentWorks(const []);
      }
    }
  }
}
