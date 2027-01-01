import 'package:anikumo/services/player/syncplay_endpoint.dart';
import 'package:anikumo/utils/device.dart';

enum SettingGroup {
  player,
  danmaku,
  theme,
  interface,
  proxy,
  webdav,
  download,
  bangumi,
  collect,
  sync,
  update,
  misc,
}

class SettingContext {
  const SettingContext({this.compactLayout = false});

  final bool compactLayout;
}

class SettingKey<T> {
  const SettingKey(
    this.name,
    this.defaultValue, {
    required this.group,
    this.defaultResolver,
  });

  final String name;
  final T defaultValue;
  final SettingGroup group;
  final T Function(SettingContext context)? defaultResolver;

  T resolveDefault(SettingContext context) {
    return defaultResolver?.call(context) ?? defaultValue;
  }
}

// Add new settings here. SettingsKeys is the public typed registry used by
// callers; new keys can use literal string names directly.
class SettingsKeys {
  static const hAenable = SettingKey<bool>(
    _SettingBoxKey.hAenable,
    true,
    group: SettingGroup.player,
  );
  static const hardwareDecoder = SettingKey<String>(
    _SettingBoxKey.hardwareDecoder,
    'auto-safe',
    group: SettingGroup.player,
  );
  static const searchEnhanceEnable = SettingKey<bool>(
    _SettingBoxKey.searchEnhanceEnable,
    true,
    group: SettingGroup.misc,
  );
  static const autoUpdate = SettingKey<bool>(
    _SettingBoxKey.autoUpdate,
    true,
    group: SettingGroup.update,
  );
  static const alwaysOntop = SettingKey<bool>(
    _SettingBoxKey.alwaysOntop,
    false,
    group: SettingGroup.misc,
  );
  static const defaultPlaySpeed = SettingKey<double>(
    _SettingBoxKey.defaultPlaySpeed,
    1.0,
    group: SettingGroup.player,
  );
  static const defaultShortcutForwardPlaySpeed = SettingKey<double>(
    _SettingBoxKey.defaultShortcutForwardPlaySpeed,
    2.0,
    group: SettingGroup.player,
  );
  static const defaultAspectRatioType = SettingKey<int>(
    _SettingBoxKey.defaultAspectRatioType,
    1,
    group: SettingGroup.player,
  );
  static const buttonSkipTime = SettingKey<int>(
    _SettingBoxKey.buttonSkipTime,
    80,
    group: SettingGroup.player,
  );
  static const arrowKeySkipTime = SettingKey<int>(
    _SettingBoxKey.arrowKeySkipTime,
    10,
    group: SettingGroup.player,
  );
  static const danmakuEnhance = SettingKey<bool>(
    _SettingBoxKey.danmakuEnhance,
    true,
    group: SettingGroup.danmaku,
  );

  /// Off on desktop and on on mobile, like the B 站 client.
  static final pauseOnDanmakuEdit = SettingKey<bool>(
    'pauseOnDanmakuEdit',
    true,
    group: SettingGroup.danmaku,
    defaultResolver: (_) => !isDesktop(),
  );
  static const danmakuBorder = SettingKey<bool>(
    _SettingBoxKey.danmakuBorder,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuBorderSize = SettingKey<double>(
    _SettingBoxKey.danmakuBorderSize,
    1.5,
    group: SettingGroup.danmaku,
  );
  static const danmakuOpacity = SettingKey<double>(
    _SettingBoxKey.danmakuOpacity,
    1.0,
    group: SettingGroup.danmaku,
  );
  static final danmakuFontSize = SettingKey<double>(
    _SettingBoxKey.danmakuFontSize,
    25.0,
    group: SettingGroup.danmaku,
    defaultResolver: (context) => context.compactLayout ? 16.0 : 25.0,
  );
  static const danmakuTop = SettingKey<bool>(
    _SettingBoxKey.danmakuTop,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuScroll = SettingKey<bool>(
    _SettingBoxKey.danmakuScroll,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuBottom = SettingKey<bool>(
    _SettingBoxKey.danmakuBottom,
    false,
    group: SettingGroup.danmaku,
  );
  static const danmakuMassive = SettingKey<bool>(
    _SettingBoxKey.danmakuMassive,
    false,
    group: SettingGroup.danmaku,
  );
  static const danmakuDeduplication = SettingKey<bool>(
    _SettingBoxKey.danmakuDeduplication,
    false,
    group: SettingGroup.danmaku,
  );
  static const danmakuChConvert = SettingKey<int>(
    'danmakuChConvert',
    0,
    group: SettingGroup.danmaku,
  );
  static const danmakuArea = SettingKey<double>(
    _SettingBoxKey.danmakuArea,
    1.0,
    group: SettingGroup.danmaku,
  );

  // Batch 18: user-supplied DanDanPlay API credentials.
  // Batch 193: the settings entry for them is gone and the
  // build carries its own pair (obfuscated injection, see
  // dandan_key.dart). These keys remain only so a pair a
  // user stored with an earlier version keeps working —
  // and keeps priority over the built-in pair.
  static const danmakuAppId = SettingKey<String>(
    'danmakuAppId',
    '',
    group: SettingGroup.danmaku,
  );
  static const danmakuAppKey = SettingKey<String>(
    'danmakuAppKey',
    '',
    group: SettingGroup.danmaku,
  );

  /// Batch 182: danmaku the user sent to the video, kept
  /// locally (the danmaku providers have no send API, so a
  /// sent item used to vanish after its on-screen echo).
  /// JSON object: episode key -> list of DanmakuEntry JSON.
  static const danmakuLocalSentJson = SettingKey<String>(
    'danmakuLocalSentJson',
    '',
    group: SettingGroup.danmaku,
  );

  // Batch 129: the user's own TMDB API key (v3), used only to
  // fetch per-episode stills/metadata for the episode picker.
  // Empty = the feature stays off and the picker keeps using
  // the series cover. Bring-your-own, like the DanDanPlay
  // credentials above: the app ships no shared key.
  static const tmdbApiKey = SettingKey<String>(
    'tmdbApiKey',
    '',
    group: SettingGroup.player,
  );

  /// Batch 129: resolved TMDB matches, JSON by Bangumi id —
  /// {bangumiId: {"tmdbId": n, "season": n, "stills":
  /// {"1": {"img": url, "name": s, "air": s, "run": mins}}}}.
  /// Stills barely change, so matches persist indefinitely;
  /// a wrong match can be flushed from the TMDB settings page.
  static const tmdbMatchCache = SettingKey<String>(
    'tmdbMatchCache',
    '',
    group: SettingGroup.player,
  );

  /// Batch 278: the user's own API key for the online
  /// subtitle search. Bring-your-own like the TMDB key:
  /// empty means the online subtitle entry explains
  /// itself in the subtitle sheet and stays inert. The
  /// key lives only in settings storage — never in code.
  static const onlineSubtitleApiKey = SettingKey<String>(
    'onlineSubtitleApiKey',
    '',
    group: SettingGroup.player,
  );
  static const danmakuColor = SettingKey<bool>(
    _SettingBoxKey.danmakuColor,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuDuration = SettingKey<double>(
    _SettingBoxKey.danmakuDuration,
    8.0,
    group: SettingGroup.danmaku,
  );
  static const danmakuLineHeight = SettingKey<double>(
    _SettingBoxKey.danmakuLineHeight,
    1.6,
    group: SettingGroup.danmaku,
  );
  static const danmakuTimeOffset = SettingKey<double>(
    _SettingBoxKey.danmakuTimeOffset,
    0.0,
    group: SettingGroup.danmaku,
  );
  static const danmakuEnabledByDefault = SettingKey<bool>(
    _SettingBoxKey.danmakuEnabledByDefault,
    false,
    group: SettingGroup.danmaku,
  );
  static const danmakuBiliBiliSource = SettingKey<bool>(
    _SettingBoxKey.danmakuBiliBiliSource,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuGamerSource = SettingKey<bool>(
    _SettingBoxKey.danmakuGamerSource,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuDanDanSource = SettingKey<bool>(
    _SettingBoxKey.danmakuDanDanSource,
    true,
    group: SettingGroup.danmaku,
  );
  static const danmakuFontWeight = SettingKey<int>(
    _SettingBoxKey.danmakuFontWeight,
    4,
    group: SettingGroup.danmaku,
  );
  static const danmakuFollowSpeed = SettingKey<bool>(
    _SettingBoxKey.danmakuFollowSpeed,
    true,
    group: SettingGroup.danmaku,
  );
  static const themeMode = SettingKey<String>(
    _SettingBoxKey.themeMode,
    'system',
    group: SettingGroup.theme,
  );
  static const themeColor = SettingKey<String>(
    _SettingBoxKey.themeColor,
    'default',
    group: SettingGroup.theme,
  );

  /// Glass (frosted) surface intensity: 0 = off, 1 = light, 2 = strong.
  static const glassEffectLevel = SettingKey<int>(
    'glassEffectLevel',
    1,
    group: SettingGroup.theme,
  );

  /// User-created custom lists （我的榜单）, stored as one JSON string.
  static const userListsJson = SettingKey<String>(
    'userListsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Per-bangumi local notes （番剧笔记）, stored as one JSON string.
  static const bangumiNotesJson = SettingKey<String>(
    'bangumiNotesJson',
    '',
    group: SettingGroup.misc,
  );

  /// What happens when an episode finishes: 'next' (follow the
  /// auto-play-next switch), 'loop' (replay the same episode),
  /// 'stop' (stay on the ended episode).
  static const playbackMode = SettingKey<String>(
    'playbackMode',
    'next',
    group: SettingGroup.player,
  );

  /// Buffer strategy: 'auto' (follow low-memory/metered logic),
  /// 'smooth' (always the large buffer), 'saver' (capped small buffer).
  static const bufferProfile = SettingKey<String>(
    'bufferProfile',
    'auto',
    group: SettingGroup.player,
  );

  /// Global default intro skip length in seconds (0 = off).
  static const defaultOpSkipSeconds = SettingKey<int>(
    'defaultOpSkipSeconds',
    0,
    group: SettingGroup.player,
  );

  /// Global default outro skip length in seconds (0 = off).
  static const defaultEdSkipSeconds = SettingKey<int>(
    'defaultEdSkipSeconds',
    0,
    group: SettingGroup.player,
  );

  /// When a source fails to resolve, try the plugin's other roads
  /// automatically before reporting the failure.
  static const autoSwitchRoad = SettingKey<bool>(
    'autoSwitchRoad',
    true,
    group: SettingGroup.player,
  );

  /// Per-bangumi OP/ED skip overrides, stored as one JSON string.
  static const skipMemoryJson = SettingKey<String>(
    'skipMemoryJson',
    '',
    group: SettingGroup.player,
  );

  /// OP/ED skip library title sidecar (B330 #23): bangumiId ->
  /// {title, updatedAt} JSON; lengths live in [skipMemoryJson].
  static const skipLibraryTitlesJson = SettingKey<String>(
    'skipLibraryTitlesJson',
    '',
    group: SettingGroup.player,
  );

  /// B386 (#35): user-supplied OP/ED skip-mark
  /// subscription URL ('' = none; no built-in source).
  static const skipSubscriptionUrl = SettingKey<String>(
    'skipSubscriptionUrl',
    '',
    group: SettingGroup.player,
  );
  static const skipSubscriptionLastSyncMs = SettingKey<int>(
    'skipSubscriptionLastSyncMs',
    0,
    group: SettingGroup.player,
  );

  /// B386 (#40): edge-swipe episode switching in the
  /// player (off by default; starts inside a band clear
  /// of the system back gesture).
  static const edgeSwipeEpisodeEnabled = SettingKey<bool>(
    'edgeSwipeEpisodeEnabled',
    false,
    group: SettingGroup.player,
  );

  /// B395 (#33): extra OP/ED mark subscription URLs
  /// (JSON list; the first stays in [skipSubscriptionUrl]
  /// for older builds). All user-supplied.
  static const skipSubscriptionUrlsJson = SettingKey<String>(
    'skipSubscriptionUrlsJson',
    '',
    group: SettingGroup.player,
  );

  /// B395 (#38): edge-swipe sensitivity multiplier
  /// (0.5 slow/heavy .. 2.0 fast/light).
  static const edgeSwipeSensitivity = SettingKey<double>(
    'edgeSwipeSensitivity',
    1.0,
    group: SettingGroup.player,
  );

  /// B395 (#37): user-supplied offline-pack update index
  /// URL ('' = none; no built-in source).
  static const offlinePackUpdateUrl = SettingKey<String>(
    'offlinePackUpdateUrl',
    '',
    group: SettingGroup.download,
  );
  static const offlinePackUpdateAutoCheck = SettingKey<bool>(
    'offlinePackUpdateAutoCheck',
    true,
    group: SettingGroup.download,
  );
  static const offlinePackUpdateLastCheckMs = SettingKey<int>(
    'offlinePackUpdateLastCheckMs',
    0,
    group: SettingGroup.download,
  );

  /// B395 (#34): days ahead to warn about a followed
  /// voice actor / character birthday (0 = same day only).
  static const birthdayAdvanceDays = SettingKey<int>(
    'birthdayAdvanceDays',
    3,
    group: SettingGroup.misc,
  );

  /// B395 (#39): screen-reader mode — forces accessible
  /// navigation semantics and stills animation.
  static const a11yScreenReaderMode = SettingKey<bool>(
    'a11yScreenReaderMode',
    false,
    group: SettingGroup.interface,
  );

  /// B395 (#40): custom gamepad bindings JSON
  /// (key label -> action name; empty = defaults).
  static const gamepadBindingsJson = SettingKey<String>(
    'gamepadBindingsJson',
    '',
    group: SettingGroup.player,
  );

  /// B386 (#39): last offline-pack export signatures per
  /// work, for incremental export diffing.
  static const offlinePackExportStateJson = SettingKey<String>(
    'offlinePackExportStateJson',
    '',
    group: SettingGroup.download,
  );

  /// Last known-good road per plugin name, stored as one JSON string.
  static const roadPreferenceJson = SettingKey<String>(
    'roadPreferenceJson',
    '',
    group: SettingGroup.player,
  );

  /// Weekly episode goal shown on the watch-report page.
  static const weeklyGoalEpisodes = SettingKey<int>(
    'weeklyGoalEpisodes',
    7,
    group: SettingGroup.misc,
  );

  /// B390 (#6): stale-collection reminder thresholds.
  static const collectStaleDays = SettingKey<int>(
    'collectStaleDays',
    30,
    group: SettingGroup.misc,
  );
  static const collectStaleWantedDays = SettingKey<int>(
    'collectStaleWantedDays',
    90,
    group: SettingGroup.misc,
  );

  /// B391 (#11): user-supplied local-poster scrape source.
  static const localPosterCustomSourceUrl = SettingKey<String>(
    'localPosterCustomSourceUrl',
    '',
    group: SettingGroup.misc,
  );

  /// B391 (#12): post-download transcode plan + queue.
  static const downloadTranscodeEnabled = SettingKey<bool>(
    'downloadTranscodeEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const downloadTranscodeHeight = SettingKey<int>(
    'downloadTranscodeHeight',
    720,
    group: SettingGroup.misc,
  );
  static const downloadTranscodeBitrateKbps = SettingKey<int>(
    'downloadTranscodeBitrateKbps',
    1500,
    group: SettingGroup.misc,
  );
  static const downloadTranscodeCodec = SettingKey<String>(
    'downloadTranscodeCodec',
    'h264',
    group: SettingGroup.misc,
  );
  static const downloadTranscodeQueueJson = SettingKey<String>(
    'downloadTranscodeQueueJson',
    '',
    group: SettingGroup.misc,
  );

  /// B391 (#15): manual folder backups kept by rotation.
  static const backupRotationKeepCount = SettingKey<int>(
    'backupRotationKeepCount',
    5,
    group: SettingGroup.sync,
  );

  /// Bangumi card visual style: 0 classic, 1 wide, 2 magazine,
  /// 3 minimal, 4 framed. See CardStyle.
  static const cardStyle = SettingKey<int>(
    'cardStyle',
    1,
    group: SettingGroup.theme,
  );

  /// Manga zone favorites, stored as one JSON string.
  static const mangaFavoritesJson = SettingKey<String>(
    'mangaFavoritesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Manga reading progress (per manga: chapter + page), JSON string.
  static const mangaProgressJson = SettingKey<String>(
    'mangaProgressJson',
    '',
    group: SettingGroup.misc,
  );

  /// Novel zone favorites (Legado sources), JSON string.
  static const novelFavoritesJson = SettingKey<String>(
    'novelFavoritesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Novel reading progress (per book: chapter + offset), JSON.
  static const novelProgressJson = SettingKey<String>(
    'novelProgressJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 269: notify when a watching anime airs a new
  /// episode (checked at launch, local notification).
  static const notifyAnimeUpdates = SettingKey<bool>(
    'notifyAnimeUpdates',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 269: notify when a favorite novel gains chapters.
  static const notifyNovelUpdates = SettingKey<bool>(
    'notifyNovelUpdates',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 281: notify when a favorited film-zone series
  /// gains episodes (checked at launch, local notification).
  static const notifyFilmUpdates = SettingKey<bool>(
    'notifyFilmUpdates',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 269: last known aired-episode count per Bangumi
  /// id (JSON object of id -> count). First sighting of a
  /// show baselines silently.
  static const notifyKnownAnimeJson = SettingKey<String>(
    'notifyKnownAnimeJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 269: last known chapter count per novel storage
  /// key (JSON object of key -> count).
  static const notifyKnownNovelJson = SettingKey<String>(
    'notifyKnownNovelJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 281: last known episode total per film-zone
  /// media id (JSON object of id -> count). First sighting
  /// of a series baselines silently.
  static const notifyKnownFilmJson = SettingKey<String>(
    'notifyKnownFilmJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 269: epoch millis of the last update check, for
  /// the launch-check throttle.
  static const notifyLastCheckMs = SettingKey<int>(
    'notifyLastCheckMs',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 270: novel search history (JSON string list,
  /// most recent first).
  static const novelSearchHistoryJson = SettingKey<String>(
    'novelSearchHistoryJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 270: novel reader bookmarks + notes, JSON object
  /// of book storage key -> bookmark list.
  static const novelBookmarksJson = SettingKey<String>(
    'novelBookmarksJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 270: persisted TTS speech rate (0.5–2.0).
  static const novelTtsRate = SettingKey<double>(
    'novelTtsRate',
    1.0,
    group: SettingGroup.misc,
  );

  /// Batch 270: persisted TTS pitch (0.5–2.0).
  static const novelTtsPitch = SettingKey<double>(
    'novelTtsPitch',
    1.0,
    group: SettingGroup.misc,
  );

  /// Batch 270: persisted TTS voice name ('' = engine default).
  static const novelTtsVoice = SettingKey<String>(
    'novelTtsVoice',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 270: per-book TTS rate overrides (JSON object of
  /// book storage key -> rate). Falls back to novelTtsRate.
  static const novelTtsRateByBookJson = SettingKey<String>(
    'novelTtsRateByBookJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 280 (#14): read dialogue lines in a second
  /// voice (or a shifted pitch when the engine has only
  /// one voice). Off by default.
  static const novelTtsMultiVoice = SettingKey<bool>(
    'novelTtsMultiVoice',
    false,
    group: SettingGroup.misc,
  );

  /// User-imported Legado book sources, JSON array string.
  static const novelInstalledSourcesJson = SettingKey<String>(
    'novelInstalledSourcesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 167: user-imported subscription (RSS-format)
  /// sources, JSON array string. Kept apart from book
  /// sources: they carry article rules, not book rules.
  static const novelRssSourcesJson = SettingKey<String>(
    'novelRssSourcesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 169: per-source login form values, JSON object
  /// {sourceId: loginInfoJsonString}. The stored string is
  /// exactly what rule scripts read back as their login
  /// info (the reference stores the same shape).
  static const novelLoginInfoJson = SettingKey<String>(
    'novelLoginInfoJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 176: per-source variable store, JSON object
  /// {sourceId: {key: value}}. Rule scripts read and write
  /// it via source.get/put and java.get/put — line-switching
  /// sources (a stored current-line value) depend on it
  /// surviving restarts. Seeded into the MoYuan engine
  /// after every build and harvested back after calls.
  static const novelSourceVarsJson = SettingKey<String>(
    'novelSourceVarsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 68: persistent cookie jar for novel source
  /// sites, JSON object {domain: {name: value}}. Filled
  /// from Set-Cookie responses and WebView logins.
  static const novelCookieJarJson = SettingKey<String>(
    'novelCookieJarJson',
    '',
    group: SettingGroup.misc,
  );

  /// Active novel source id (a Legado bookSourceUrl or a
  /// built-in id).
  static const novelActiveSource = SettingKey<String>(
    'novelActiveSource',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 203: the 影视 (video) zone's installed interface
  /// sources, JSON array of source entries (id/name/apiJson).
  /// The zone is powered by the vendored 流光 LiuGuang
  /// engine; like the other zones it ships with NO built-in
  /// content sources — everything here is user-imported.
  static const videoInstalledSourcesJson = SettingKey<String>(
    'videoInstalledSourcesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 203: user-added video repository addresses
  /// （仓库）, JSON array of {name, url}. A repository serves
  /// one configuration document listing many interface
  /// sources at once.
  static const videoRepositoriesJson = SettingKey<String>(
    'videoRepositoriesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 209: last source health check per installed
  /// interface source id ({ok, latencyMs, message, atMs}),
  /// so the sources tab can show 上次检测 state across
  /// restarts instead of starting blank every time.
  static const videoSourceHealthJson = SettingKey<String>(
    'videoSourceHealthJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 235 （追书自动更新 pack): auto-check
  /// bookkeeping for the novel zone (JSON {lastAtMs,
  /// stamps: {storageKey: chapterCount}, pending: []}).
  static const novelUpdateCheckJson = SettingKey<String>(
    'novelUpdateCheckJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 237: the film home page's per-channel source
  /// pins (JSON {kindName: sourceEntryId}); a channel with
  /// no pin races every enabled source as before.
  static const filmHomeSourceJson = SettingKey<String>(
    'filmHomeSourceJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 237 (speed half): the film zone's per-source
  /// speed-test table (JSON {entryId: {ms, at}}; ms -1 =
  /// the probe failed). Shared by the sources tab, the
  /// settings 测速 row and the home page's fastest-first
  /// automatic order.
  static const filmSourceSpeedJson = SettingKey<String>(
    'filmSourceSpeedJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 250: the film zone's 看剧取源 pin — the
  /// source entry id whose copy of a work the detail
  /// page settles on; '' means 最快优先 (the speed
  /// table decides). Shares the source list and speed
  /// table with 主页接口 / 自动测速； it is NOT a home
  /// pin (those live in filmHomeSourceJson).
  static const filmPlaybackSourceId = SettingKey<String>(
    'filmPlaybackSourceId',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 238: the film discover page's source choice —
  /// a source entry id, '__all__' for the aggregated
  /// all-source mode, or '' for the default (first
  /// enabled source, single).
  static const filmDiscoverSourceId = SettingKey<String>(
    'filmDiscoverSourceId',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 240: the zone switcher's presentation style —
  /// a ZoneSwitcherStyle key ('panel' default, 'wheel',
  /// 'slide', 'grid', 'segment'); '' reads as the panel.
  static const zoneSwitcherStyle = SettingKey<String>(
    'zoneSwitcherStyle',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 275 (#44): the user's zone display order as
  /// a CSV of AppZone names; '' = the default order.
  static const zoneOrderCsv = SettingKey<String>(
    'zoneOrderCsv',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 262: the app UI language — an AppLanguage storage
  /// value ('system' default, 'zhHans', 'en', 'ja', 'zhHant').
  /// One global setting; every zone's settings surface edits
  /// the same key.
  static const appLanguage = SettingKey<String>(
    'appLanguage',
    'system',
    group: SettingGroup.interface,
  );

  /// Batch 267: the id of the announcement the user muted
  /// with 「下次不再显示」. The startup announcement shows
  /// whenever the published id differs from this value, so
  /// a new announcement always reaches the user once.
  static const announcementDismissedId = SettingKey<String>(
    'announcementDismissedId',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 235 （排版主题 pack): the novel reader theme —
  /// '' (follow the app), 'paper', 'eye' or 'night'.
  static const novelReaderTheme = SettingKey<String>(
    'novelReaderTheme',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 233: the anime zone's feature-repository
  /// install state (JSON array of feature ids) — same
  /// repository pattern as the novel and film zones.
  static const animeFeatureInstallsJson = SettingKey<String>(
    'animeFeatureInstallsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 233: user-added feature catalog addresses for
  /// the anime zone (JSON array of URLs).
  static const animeFeatureReposJson = SettingKey<String>(
    'animeFeatureReposJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 233 （单集进度同步）: episodes already reported
  /// to Bangumi as watched (JSON array of "bangumiId:ep").
  static const animeBgmSyncedJson = SettingKey<String>(
    'animeBgmSyncedJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 233 （追番自动更新）: auto-check bookkeeping
  /// (JSON {lastAtMs, stamps: {id: episodeCount},
  /// pending: [message, ...]}).
  static const animeUpdateCheckJson = SettingKey<String>(
    'animeUpdateCheckJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 233 （弹幕个性化）: per-anime danmaku on/off
  /// memory (JSON object: bangumiId → bool).
  static const animeDanmakuPrefsJson = SettingKey<String>(
    'animeDanmakuPrefsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 234: the manga zone's feature-repository
  /// install state (JSON array of feature ids).
  static const mangaFeatureInstallsJson = SettingKey<String>(
    'mangaFeatureInstallsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 234: user-added feature catalog addresses for
  /// the manga zone (JSON array of URLs).
  static const mangaFeatureReposJson = SettingKey<String>(
    'mangaFeatureReposJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 234 （阅读滤镜 pack): the reader color filter —
  /// '' (off), 'gray', 'invert' or 'warm'.
  static const mangaReaderFilter = SettingKey<String>(
    'mangaReaderFilter',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 234 （自动滚动 pack) / B323 (#8): auto-scroll speed for
  /// the continuous reader, in logical pixels per second. Default
  /// is MangaAutoScroll.mediumSpeed (240 px/s).
  static const mangaAutoScrollSpeed = SettingKey<int>(
    'mangaAutoScrollSpeed',
    240,
    group: SettingGroup.misc,
  );

  /// B351 (#9): auto-scroll reaching the chapter end loads
  /// the next chapter and keeps scrolling (default on);
  /// off restores the old stop-at-chapter-end behaviour.
  static const mangaAutoScrollContinueNextChapter = SettingKey<bool>(
    'mangaAutoScrollContinueNextChapter',
    true,
    group: SettingGroup.misc,
  );

  /// B351 (#11): playback stall/error mid-episode switches
  /// to another road of the same source at the same
  /// position instead of leaving the viewer stuck.
  static const playbackStallFailover = SettingKey<bool>(
    'playbackStallFailover',
    true,
    group: SettingGroup.player,
  );

  /// B353 (#17): user-filled subtitle search address
  /// (may carry {query}/{episode} placeholders). Empty
  /// = no custom source; nothing ships built in.
  static const customSubtitleSourceUrl = SettingKey<String>(
    'customSubtitleSourceUrl',
    '',
    group: SettingGroup.player,
  );

  /// B353 (#18): manga page enhancement filter mode
  /// ('' off / sharpen / denoise / contrast / combo)
  /// and its 0..1 strength.
  static const mangaEnhanceMode = SettingKey<String>(
    'mangaEnhanceMode',
    '',
    group: SettingGroup.misc,
  );
  static const mangaEnhanceStrength = SettingKey<double>(
    'mangaEnhanceStrength',
    0.5,
    group: SettingGroup.misc,
  );

  /// B353 (#19): remembered read-aloud sleep mode
  /// ('' off / 'chapter' / minutes), re-armed when
  /// reading starts.
  static const novelTtsSleepMode = SettingKey<String>(
    'novelTtsSleepMode',
    '',
    group: SettingGroup.misc,
  );

  /// B353 (#20): theme pack extras — cover corner
  /// radius, interface density level (-2..2) and
  /// background tone ('' / deep / soft).
  static const themeCoverRadius = SettingKey<double>(
    'themeCoverRadius',
    20,
    group: SettingGroup.theme,
  );
  static const themeDensityLevel = SettingKey<int>(
    'themeDensityLevel',
    0,
    group: SettingGroup.theme,
  );
  static const themeBackgroundTone = SettingKey<String>(
    'themeBackgroundTone',
    '',
    group: SettingGroup.theme,
  );

  /// Batch 232: the film zone's feature-repository install
  /// state (JSON array of feature ids) — the twin of the
  /// novel zone's key; uninstalled features do not exist
  /// anywhere in the zone.
  static const filmFeatureInstallsJson = SettingKey<String>(
    'filmFeatureInstallsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 232: user-added feature catalog addresses for
  /// the film zone (JSON array of URLs).
  static const filmFeatureReposJson = SettingKey<String>(
    'filmFeatureReposJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 232 （线路测速优选）: per-source preferred line
  /// order (JSON object: sourceId → line titles, fastest
  /// first), written by the detail page's speed probe.
  static const filmLineSpeedJson = SettingKey<String>(
    'filmLineSpeedJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 281: per-work pinned play line (JSON object:
  /// work media id → {sourceId, lineKey}), written by the
  /// film detail page's 收藏线路 toggle. A pin only applies
  /// while the work is opened from the same source and a
  /// line with the same key still exists.
  static const filmLinePinsJson = SettingKey<String>(
    'filmLinePinsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 288 (#11): the film zone's manual source order
  /// (JSON array of source entry ids), set by dragging in
  /// the sources tab's sort mode. The effective order is
  /// this list merged over the installed registry: ids
  /// whose source was removed drop out, sources installed
  /// after the order was saved append at the end.
  static const filmSourceOrderJson = SettingKey<String>(
    'filmSourceOrderJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 232 （追剧自动更新）: auto-check bookkeeping
  /// (JSON {lastAtMs, pending: [message, ...]}).
  static const filmUpdateCheckJson = SettingKey<String>(
    'filmUpdateCheckJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 211: TVmaze cover cache for the film zone's
  /// series (normalizedTitle|year → poster URL, '' for a
  /// confirmed miss). Film zone only — the anime zone's
  /// covers come from its own metadata and never read this.
  static const videoTvmazeCoverCacheJson = SettingKey<String>(
    'videoTvmazeCoverCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 272 (#31): TVmaze show ids resolved for the
  /// 追剧日历 (favorite title → TVmaze show id), so the
  /// calendar does not re-search every favorite on open.
  static const tvmazeCalendarShowIdsJson = SettingKey<String>(
    'tvmazeCalendarShowIdsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 272 (#35): rolling probe history per film
  /// source (source id → latest 30 {at, ms} records,
  /// ms < 0 = failed) behind the 可用性历史 view.
  static const filmSourceHistoryJson = SettingKey<String>(
    'filmSourceHistoryJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 229: TMDB enrichment cache for the film zone's
  /// detail pages (normalizedTitle|year|kind → enrichment
  /// JSON, '' for a confirmed no-match). Written by
  /// TmdbEnrichService; entries go stale after a week.
  static const videoTmdbEnrichCacheJson = SettingKey<String>(
    'videoTmdbEnrichCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 243: TMDB poster cache for the film zone's
  /// cards (mode|normalizedTitle|year|kind → poster URL,
  /// '' for a confirmed miss). Written by TmdbPosterService.
  static const videoTmdbPosterCacheJson = SettingKey<String>(
    'videoTmdbPosterCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 243: the film zone's TMDB data mode — false
  /// （国内） pulls zh-CN metadata; true （海外） pulls
  /// TMDB's default (original-language) metadata.
  static const filmTmdbOverseas = SettingKey<bool>(
    'filmTmdbOverseas',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 254: the film zone's TMDB account session
  /// (v3 auth dance result). Local only; cleared on
  /// logout. The Bangumi side reuses the app-wide
  /// bangumiAccessToken instead of a second credential.
  static const filmTmdbSessionId = SettingKey<String>(
    'filmTmdbSessionId',
    '',
    group: SettingGroup.misc,
  );
  static const filmTmdbAccountId = SettingKey<int>(
    'filmTmdbAccountId',
    0,
    group: SettingGroup.misc,
  );
  static const filmTmdbUsername = SettingKey<String>(
    'filmTmdbUsername',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 254: display name of the connected Bangumi
  /// account (the token itself is bangumiAccessToken).
  static const filmBangumiUsername = SettingKey<String>(
    'filmBangumiUsername',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: the user-center display name (local only,
  /// shown in the profile header; not an account).
  static const profileDisplayName = SettingKey<String>(
    'profileDisplayName',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: GitHub access token from the device-code
  /// sign-in. Lives only in this device's settings box —
  /// never logged, never synced anywhere.
  static const githubAccessToken = SettingKey<String>(
    'githubAccessToken',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: GitHub login name / avatar of the
  /// connected account (display cache).
  static const githubUsername = SettingKey<String>(
    'githubUsername',
    '',
    group: SettingGroup.misc,
  );
  static const githubAvatarUrl = SettingKey<String>(
    'githubAvatarUrl',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: the repository (owner/name) Anikumo syncs
  /// its backup file to; '' until the user picks or
  /// auto-creates one.
  static const githubSyncRepo = SettingKey<String>(
    'githubSyncRepo',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: exportedAt of the backup payload this
  /// device last pushed or pulled — the ordering marker
  /// the sync decision compares the remote file against.
  static const githubLastKnownExportedAt = SettingKey<String>(
    'githubLastKnownExportedAt',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 257: wall-clock time of the last successful
  /// sync (display only).
  static const githubLastSyncAt = SettingKey<String>(
    'githubLastSyncAt',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 245: Bangumi film-metadata cache for the film
  /// zone (normalizedTitle|year|kind → resolved subject
  /// data JSON). Written by BangumiFilmService.
  static const videoBangumiFilmCacheJson = SettingKey<String>(
    'videoBangumiFilmCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 244: TMDB episode-name cache for the film
  /// zone's series (mode|normalizedTitle|year →
  /// {episodeNumber: name} JSON, {} for a confirmed miss).
  static const videoTmdbEpisodeNamesCacheJson = SettingKey<String>(
    'videoTmdbEpisodeNamesCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 212: backfilled source-poster cache (mediaId →
  /// poster URL, '' for confirmed none) for stations whose
  /// list payloads carry no poster field.
  static const videoSourcePosterCacheJson = SettingKey<String>(
    'videoSourcePosterCacheJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 207: film-zone playback preferences — skip
  /// intro/outro lengths (seconds), default speed, danmaku
  /// default, and per-favorite update stamps (mediaId →
  /// remarks) for the favorites update check.
  static const videoSkipIntroSeconds = SettingKey<int>(
    'videoSkipIntroSeconds',
    0,
    group: SettingGroup.misc,
  );
  static const videoSkipOutroSeconds = SettingKey<int>(
    'videoSkipOutroSeconds',
    0,
    group: SettingGroup.misc,
  );
  static const videoDefaultSpeed = SettingKey<double>(
    'videoDefaultSpeed',
    1.0,
    group: SettingGroup.misc,
  );
  static const videoDanmakuEnabled = SettingKey<bool>(
    'videoDanmakuEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const videoFavoriteStampsJson = SettingKey<String>(
    'videoFavoriteStampsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 158: installed optional features of the novel
  /// zone's feature repository, JSON array of feature ids.
  static const novelFeatureInstallsJson = SettingKey<String>(
    'novelFeatureInstallsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 158: user-added feature repository addresses
  /// (catalog JSON URLs), JSON array of strings.
  static const novelFeatureReposJson = SettingKey<String>(
    'novelFeatureReposJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 158: the local-books registry (imported EPUB /
  /// TXT files), JSON array of book entries.
  static const novelLocalBooksJson = SettingKey<String>(
    'novelLocalBooksJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 42: ids of novel sources proven dead (domain no
  /// longer resolves), JSON array string — drives the
  /// 已失效 badge, the one-tap cleanup and optional
  /// auto-delete in the sources tab.
  static const novelDeadSourceIds = SettingKey<String>(
    'novelDeadSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 42: when true, an imported source proven dead
  /// (host lookup failure) is removed automatically.
  static const novelAutoDeleteDeadSources = SettingKey<bool>(
    'novelAutoDeleteDeadSources',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 46: consecutive hard-failure counts per novel
  /// source (JSON object id → count). Auto-delete of an
  /// imported source needs two strikes, so one bad evening
  /// never deletes a source.
  static const novelDeadStrikeCounts = SettingKey<String>(
    'novelDeadStrikeCounts',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 46: user-pinned novel source ids (JSON array,
  /// pin order) — pinned sources lead the sources tab and
  /// the home tab's per-source sections.
  static const novelPinnedSourceIds = SettingKey<String>(
    'novelPinnedSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// Novel reader font size (logical px).
  static const novelFontSize = SettingKey<double>(
    'novelFontSize',
    17,
    group: SettingGroup.misc,
  );

  /// Batch 289 (#6): novel reader line-height override.
  /// 0 = unset (follow the reader theme preset); a
  /// positive value is clamped to 1.4–2.2 when applied
  /// (see services/novel/novel_reader_layout.dart).
  static const novelLineHeight = SettingKey<double>(
    'novelLineHeight',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 289 (#6): novel reader paragraph-spacing
  /// override in logical px. -1 = unset (the historical
  /// 14 px default); a non-negative value is clamped
  /// to 0–32 when applied.
  static const novelParagraphSpacing = SettingKey<double>(
    'novelParagraphSpacing',
    -1,
    group: SettingGroup.misc,
  );

  /// Batch 289 (#23): home （推荐） section layout —
  /// JSON list of {id, visible} in display order,
  /// resolved against the registry in
  /// services/ui/home_sections.dart. '' = default.
  static const homeSectionsJson = SettingKey<String>(
    'homeSectionsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Manga reader mode (Venera-style): 'galleryLTR', 'galleryRTL'
  /// or 'continuous'. Legacy values 'paged'/'scroll' are migrated
  /// by normalizeMangaReaderMode.
  static const mangaReaderMode = SettingKey<String>(
    'mangaReaderMode',
    'galleryLTR',
    group: SettingGroup.misc,
  );

  /// Batch 271: per-work reader-mode overrides (JSON object
  /// of manga storage key -> mode). Falls back to
  /// mangaReaderMode.
  static const mangaReaderModeByWorkJson = SettingKey<String>(
    'mangaReaderModeByWorkJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 271: accumulated per-source health stats (JSON
  /// object of source id -> counters).
  static const mangaSourceHealthJson = SettingKey<String>(
    'mangaSourceHealthJson',
    '',
    group: SettingGroup.misc,
  );

  /// B398-C: per-source custom request headers (JSON object
  /// of source id -> {header name: value}); user-edited or
  /// saved by the auto header probe. Applied to page/cover
  /// image loads over source-declared headers.
  static const mangaCustomHeadersJson = SettingKey<String>(
    'mangaCustomHeadersJson',
    '',
    group: SettingGroup.misc,
  );

  /// B406: signed hotfix channel (data-layer only).
  static const hotfixAutoCheck = SettingKey<bool>(
    'hotfixAutoCheck',
    true,
    group: SettingGroup.misc,
  );
  static const hotfixManifestUrl = SettingKey<String>(
    'hotfixManifestUrl',
    '',
    group: SettingGroup.misc,
  );

  /// B414 gap29 wiring: sandbox learned hosts / strict
  /// mode, request recorder, pre-download, crash log.
  static const gapSandboxHostsJson = SettingKey<String>(
    'gapSandboxHostsJson',
    '',
    group: SettingGroup.misc,
  );
  static const gapSandboxStrict = SettingKey<bool>(
    'gapSandboxStrict',
    false,
    group: SettingGroup.misc,
  );
  static const gapRequestRecorderEnabled = SettingKey<bool>(
    'gapRequestRecorderEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const gapPreDownloadEnabled = SettingKey<bool>(
    'gapPreDownloadEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const gapHealthPatrolEnabled = SettingKey<bool>(
    'gapHealthPatrolEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const gapCrashLogText = SettingKey<String>(
    'gapCrashLogText',
    '',
    group: SettingGroup.misc,
  );

  /// B420: local MCP server for external AI/Codex control.
  /// Default OFF; token required; LAN/private clients only.
  static const mcpEnabled = SettingKey<bool>(
    'mcpEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const mcpToken = SettingKey<String>(
    'mcpToken',
    '',
    group: SettingGroup.misc,
  );
  static const mcpPort = SettingKey<int>(
    'mcpPort',
    8765,
    group: SettingGroup.misc,
  );

  /// B425: feature customization layout JSON (per-surface
  /// order + hidden ids for nav / settings / My entries).
  static const featureLayoutJson = SettingKey<String>(
    'featureLayoutJson',
    '',
    group: SettingGroup.interface,
  );

  /// B426: WanShu （万枢） data-layer engine switch. On =
  /// normalization/merge/diagnosis go through the closed
  /// SDK when present; off or missing library = original
  /// Dart implementation.
  static const wanshuEnabled = SettingKey<bool>(
    'wanshuEnabled',
    true,
    group: SettingGroup.misc,
  );

  /// B420: plugin-style source enable/disable (JSON list of
  /// disabled source ids; disabled sources stay installed).
  static const mangaDisabledSourceIds = SettingKey<String>(
    'mangaDisabledSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// B399-B: last AI-assisted header adaptation result per
  /// source (JSON object of source id -> outcome/tried/at/
  /// via/header NAMES only — never header values, cookies
  /// or keys).
  static const mangaAiAdaptLastJson = SettingKey<String>(
    'mangaAiAdaptLastJson',
    '',
    group: SettingGroup.misc,
  );

  /// Reader: tap the screen sides to turn pages.
  static const mangaTapToTurn = SettingKey<bool>(
    'mangaTapToTurn',
    true,
    group: SettingGroup.misc,
  );

  /// Reader: swap the tap-to-turn sides.
  static const mangaReverseTap = SettingKey<bool>(
    'mangaReverseTap',
    false,
    group: SettingGroup.misc,
  );

  /// Reader: animate page turns instead of jumping.
  static const mangaPageAnimation = SettingKey<bool>(
    'mangaPageAnimation',
    true,
    group: SettingGroup.misc,
  );

  /// Reader: show a small page-number chip over the page.
  static const mangaShowPageNumber = SettingKey<bool>(
    'mangaShowPageNumber',
    true,
    group: SettingGroup.misc,
  );

  /// Reader: keep the screen awake while reading.
  static const mangaKeepScreenOn = SettingKey<bool>(
    'mangaKeepScreenOn',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 279: reader auto-trim — cut the near-uniform
  /// solid border (scan margins, blank gutters) off each
  /// page image before display.
  static const mangaAutoTrim = SettingKey<bool>(
    'mangaAutoTrim',
    false,
    group: SettingGroup.misc,
  );

  /// Reader: auto page turning interval in seconds (0 = off).
  static const mangaAutoPageSeconds = SettingKey<int>(
    'mangaAutoPageSeconds',
    0,
    group: SettingGroup.misc,
  );

  /// Manga source: include 'suggestive' rated titles in listings.
  static const mangaAllowSuggestive = SettingKey<bool>(
    'mangaAllowSuggestive',
    true,
    group: SettingGroup.misc,
  );

  /// How many entries the home history rail shows.
  static const mangaHistoryRailCount = SettingKey<int>(
    'mangaHistoryRailCount',
    10,
    group: SettingGroup.misc,
  );

  /// Grid columns on the manga explore / favorites tabs.
  static const mangaGridColumns = SettingKey<int>(
    'mangaGridColumns',
    3,
    group: SettingGroup.misc,
  );

  /// Chapter image quality: 'original' or 'saver' (MangaDex
  /// data-saver renditions).
  static const mangaImageQuality = SettingKey<String>(
    'mangaImageQuality',
    'original',
    group: SettingGroup.misc,
  );

  /// The active manga source id ('mangadex', 'zaimanhua',
  /// 'komiic', or an installed source's id).
  static const mangaActiveSource = SettingKey<String>(
    'mangaActiveSource',
    'mangadex',
    group: SettingGroup.misc,
  );

  /// Installed Venera JS manga sources: a JSON list of
  /// {key, name, version, fileName, code} entries. The code is
  /// the downloaded .js file, executed by the QuickJS runtime
  /// (the original Venera mechanism).
  static const mangaJsSourcesJson = SettingKey<String>(
    'mangaJsSourcesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 190: source repository (index) URLs the user
  /// imported from — the update checker re-reads them to
  /// learn each installed source's latest version. JSON
  /// list of URL strings.
  static const mangaSourceRepos = SettingKey<String>(
    'mangaSourceRepos',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 47: user-pinned manga source ids (JSON array,
  /// pin order) — pinned sources lead the sources page and
  /// the explore tab's source chips.
  static const mangaPinnedSourceIds = SettingKey<String>(
    'mangaPinnedSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 122: user cabinets for locally imported manga —
  /// {"cabinets": [{id, name, createdAtMs}], "assign":
  /// {bookId: cabinetId}}. Books without an assignment live
  /// in the implicit default cabinet.
  static const mangaCabinetsJson = SettingKey<String>(
    'mangaCabinetsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 124: user cabinets for novels — same shape as
  /// [mangaCabinetsJson], but assignments key on the novel's
  /// storage key (source::bookUrl).
  static const novelCabinetsJson = SettingKey<String>(
    'novelCabinetsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 74: JS source keys with an account session the
  /// user opened through the manga login page (JSON array).
  /// Cookie-based sources keep no token in their KV, so the
  /// host tracks the session itself; token-based sources are
  /// detected from their KV as well.
  static const mangaAccountSessionsJson = SettingKey<String>(
    'mangaAccountSessionsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 75: the user's pinned trio for cross-zone manga
  /// searches (JSON array of source ids, empty = automatic:
  /// active source + next installed).
  static const mangaCrossSearchSourceIds = SettingKey<String>(
    'mangaCrossSearchSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 75: same pin for cross-zone novel searches.
  static const novelCrossSearchSourceIds = SettingKey<String>(
    'novelCrossSearchSourceIds',
    '',
    group: SettingGroup.misc,
  );

  /// Per-JS-source persisted data/settings (the KV mirror the
  /// Venera bridge's load_data / load_setting read): a JSON
  /// object mapping source key → {data: {...}, settings: {...}}.
  static const mangaJsDataJson = SettingKey<String>(
    'mangaJsDataJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 199: which engine runs the JS manga sources —
  /// 'mangakit' (the default) or 'legacy'. Switchable in
  /// 漫画设置 → 漫画引擎； both engines share the same
  /// persisted source data, settings and cookies.
  static const mangaEngineKind = SettingKey<String>(
    'mangaEngineKind',
    'mangakit',
    group: SettingGroup.misc,
  );

  /// Batch 101: the JS sources' cookie jar (host → name →
  /// value), persisted so anti-bot / session cookies survive
  /// engine restarts and app restarts. Until this batch the
  /// jar lived only in the JS runtime's memory and every
  /// engine kill (or app exit) forgot every cookie.
  static const mangaJsCookiesJson = SettingKey<String>(
    'mangaJsCookiesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 25: disk snapshots of per-source popular lists so
  /// the manga home paints instantly on entry (SWR): a JSON
  /// object mapping cache key → {ts, items}.
  static const mangaPopularSnapshotsJson = SettingKey<String>(
    'mangaPopularSnapshotsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15 manga extras: per-manga local ratings + notes.
  static const mangaRatingsJson = SettingKey<String>(
    'mangaRatingsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: pinned favorite keys (JSON list of 'source:id').
  static const mangaPinnedJson = SettingKey<String>(
    'mangaPinnedJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: last known chapter counts per favorite key, for
  /// the 追新 update check.
  static const mangaKnownChaptersJson = SettingKey<String>(
    'mangaKnownChaptersJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: reading statistics (totals + per-day seconds).
  static const mangaReadingStatsJson = SettingKey<String>(
    'mangaReadingStatsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 286: novel reading-time statistics, the
  /// novel counterpart of [mangaReadingStatsJson].
  static const novelReadingStatsJson = SettingKey<String>(
    'novelReadingStatsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: manga search history keywords (JSON list).
  static const mangaSearchHistoryJson = SettingKey<String>(
    'mangaSearchHistoryJson',
    '',
    group: SettingGroup.misc,
  );

  /// B401: category browse sort (MangaItemSort name).
  static const mangaCategorySort = SettingKey<String>(
    'mangaCategorySort',
    'source',
    group: SettingGroup.misc,
  );

  /// B401: category browse status filter ('' = all).
  static const mangaCategoryStatusFilter = SettingKey<String>(
    'mangaCategoryStatusFilter',
    '',
    group: SettingGroup.misc,
  );

  /// B401: record manga requests in the in-memory log
  /// shown on the diagnostics page.
  static const mangaRequestLogEnabled = SettingKey<bool>(
    'mangaRequestLogEnabled',
    true,
    group: SettingGroup.misc,
  );

  /// Batch 15 (big features): global text scale factor.
  static const textScaleFactor = SettingKey<double>(
    'textScaleFactor',
    1,
    group: SettingGroup.theme,
  );

  /// Batch 84: user-imported font — display name of the
  /// picked file ('' = no custom font).
  static const customFontName = SettingKey<String>(
    'customFontName',
    '',
    group: SettingGroup.theme,
  );

  /// Batch 84: the FontLoader family the imported font is
  /// registered under ('' = none). The name carries a
  /// serial — see customFontSerial — because the engine
  /// caches a family once loaded.
  static const customFontFamily = SettingKey<String>(
    'customFontFamily',
    '',
    group: SettingGroup.theme,
  );

  /// Batch 84: bumped on every font import so each import
  /// registers under a fresh family name.
  static const customFontSerial = SettingKey<int>(
    'customFontSerial',
    0,
    group: SettingGroup.theme,
  );

  /// Batch 15: default start tab (0-5 shell tabs, 6 = manga).
  /// Batch 37: the shell grew to 8 tabs — indices were
  /// remapped once (see navTabsV2Migrated); 8 = manga now.
  static const startTabIndex = SettingKey<int>(
    'startTabIndex',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 37: one-time remap marker for startTabIndex after
  /// the 工具箱 / 时光 tabs were inserted into the shell.
  static const navTabsV2Migrated = SettingKey<bool>(
    'navTabsV2Migrated',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 62: the user-supplied rule repository base URL
  /// (restores the batch-59-deleted key of the same name;
  /// empty = no repository configured).
  static const ruleRepositoryUrl = SettingKey<String>(
    'ruleRepositoryUrl',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 55: one-time remap marker for startTabIndex after
  /// 工具箱 moved from the shell into Settings.
  static const navTabsV3Migrated = SettingKey<bool>(
    'navTabsV3Migrated',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 15: scheduled dark mode (21:00-06:00).
  static const scheduledDark = SettingKey<bool>(
    'scheduledDark',
    false,
    group: SettingGroup.theme,
  );

  /// Batch 15: PIN app lock, sha256 hex ('' = off).
  static const pinLockHash = SettingKey<String>(
    'pinLockHash',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: per-anime playback speed overrides (JSON map).
  static const perAnimePlayJson = SettingKey<String>(
    'perAnimePlayJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: title filter keywords (JSON list).
  static const titleFilterJson = SettingKey<String>(
    'titleFilterJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: saved anime search keywords (JSON list).
  static const savedAnimeSearchesJson = SettingKey<String>(
    'savedAnimeSearchesJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 15: smooth/power-save mode master switch.
  static const smoothMode = SettingKey<bool>(
    'smoothMode',
    false,
    group: SettingGroup.misc,
  );

  /// Glass level to restore when smooth mode turns off (-1 none).
  static const glassLevelBackup = SettingKey<int>(
    'glassLevelBackup',
    -1,
    group: SettingGroup.misc,
  );

  /// Batch 15: reader in-app dim level (0..0.7).
  static const mangaReaderDim = SettingKey<double>(
    'mangaReaderDim',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 252: manga/novel reader chrome (UI) auto-hide
  /// delay in seconds — user-adjustable 0.5–5, default
  /// 1.5. Read live every time a reader arms its hide
  /// timer (see reader_chrome_prefs.dart).
  static const readerChromeHideSeconds = SettingKey<double>(
    'readerChromeHideSeconds',
    1.5,
    group: SettingGroup.misc,
  );
  static const privateMode = SettingKey<bool>(
    _SettingBoxKey.privateMode,
    false,
    group: SettingGroup.player,
  );
  static const autoPlay = SettingKey<bool>(
    _SettingBoxKey.autoPlay,
    true,
    group: SettingGroup.player,
  );
  static const autoPlayNext = SettingKey<bool>(
    _SettingBoxKey.autoPlayNext,
    true,
    group: SettingGroup.player,
  );
  static const playResume = SettingKey<bool>(
    _SettingBoxKey.playResume,
    true,
    group: SettingGroup.player,
  );
  static const showPlayerError = SettingKey<bool>(
    _SettingBoxKey.showPlayerError,
    false,
    group: SettingGroup.player,
  );
  static const oledEnhance = SettingKey<bool>(
    _SettingBoxKey.oledEnhance,
    false,
    group: SettingGroup.theme,
  );
  static const displayMode = SettingKey<String?>(
    _SettingBoxKey.displayMode,
    null,
    group: SettingGroup.interface,
  );
  static const enableGitProxy = SettingKey<bool>(
    _SettingBoxKey.enableGitProxy,
    true,
    group: SettingGroup.proxy,
  );
  static const enableBangumiProxy = SettingKey<bool>(
    _SettingBoxKey.enableBangumiProxy,
    true,
    group: SettingGroup.proxy,
  );
  static const imageAcceleration = SettingKey<String>(
    'imageAcceleration',
    'ech',
    group: SettingGroup.proxy,
  );
  // Unset modes inherit the old mirror switches (enabled by default).
  static const bangumiAcceleration = SettingKey<String>(
    'bangumiAcceleration',
    '',
    group: SettingGroup.proxy,
  );
  static const enableSystemProxy = SettingKey<bool>(
    _SettingBoxKey.enableSystemProxy,
    false,
    group: SettingGroup.proxy,
  );
  static const defaultStartupPage = SettingKey<String>(
    _SettingBoxKey.defaultStartupPage,
    '/tab/popular/',
    group: SettingGroup.interface,
  );
  static const webDavEnable = SettingKey<bool>(
    _SettingBoxKey.webDavEnable,
    false,
    group: SettingGroup.webdav,
  );
  static const webDavEnableHistory = SettingKey<bool>(
    _SettingBoxKey.webDavEnableHistory,
    false,
    group: SettingGroup.webdav,
  );
  static const webDavEnableCollect = SettingKey<bool>(
    _SettingBoxKey.webDavEnableCollect,
    false,
    group: SettingGroup.webdav,
  );
  static const webDavEnableDanmakuShield = SettingKey<bool>(
    'webDavEnableDanmakuShield',
    false,
    group: SettingGroup.webdav,
  );
  static const webDavSyncRootMigrated = SettingKey<bool>(
    'webDavSyncRootMigrated',
    false,
    group: SettingGroup.webdav,
  );
  static const danmakuShieldSyncDeviceId = SettingKey<String>(
    'danmakuShieldSyncDeviceId',
    '',
    group: SettingGroup.sync,
  );
  static const danmakuShieldSyncState = SettingKey<String>(
    'danmakuShieldSyncState',
    '',
    group: SettingGroup.sync,
  );
  static const danmakuShieldSyncCorruptState = SettingKey<String>(
    'danmakuShieldSyncCorruptState',
    '',
    group: SettingGroup.sync,
  );
  static const webDavURL = SettingKey<String>(
    _SettingBoxKey.webDavURL,
    '',
    group: SettingGroup.webdav,
  );
  static const webDavUsername = SettingKey<String>(
    _SettingBoxKey.webDavUsername,
    '',
    group: SettingGroup.webdav,
  );
  static const webDavPassword = SettingKey<String>(
    _SettingBoxKey.webDavPassword,
    '',
    group: SettingGroup.webdav,
  );
  static const lowMemoryMode = SettingKey<bool>(
    _SettingBoxKey.lowMemoryMode,
    false,
    group: SettingGroup.player,
  );
  // Null preserves the legacy lowMemoryMode choice until a policy is selected.
  static const lowMemoryPolicy = SettingKey<String?>(
    'lowMemoryPolicy',
    null,
    group: SettingGroup.player,
  );
  static const showWindowButton = SettingKey<bool>(
    _SettingBoxKey.showWindowButton,
    false,
    group: SettingGroup.theme,
  );
  static const useDynamicColor = SettingKey<bool>(
    _SettingBoxKey.useDynamicColor,
    false,
    group: SettingGroup.theme,
  );
  static const exitBehavior = SettingKey<int>(
    _SettingBoxKey.exitBehavior,
    2,
    group: SettingGroup.interface,
  );
  static const playerDebugMode = SettingKey<bool>(
    _SettingBoxKey.playerDebugMode,
    false,
    group: SettingGroup.player,
  );
  static const syncPlayEndPoint = SettingKey<String>(
    _SettingBoxKey.syncPlayEndPoint,
    defaultSyncPlayEndPoint,
    group: SettingGroup.player,
  );
  static const syncPlayUserName = SettingKey<String>(
    'syncPlayUserName',
    '',
    group: SettingGroup.player,
  );
  static const androidEnableOpenSLES = SettingKey<bool>(
    _SettingBoxKey.androidEnableOpenSLES,
    true,
    group: SettingGroup.player,
  );
  static const androidVideoRenderer = SettingKey<String>(
    _SettingBoxKey.androidVideoRenderer,
    'auto',
    group: SettingGroup.player,
  );
  static const androidAutoEnterPIP = SettingKey<bool>(
    _SettingBoxKey.androidAutoEnterPIP,
    false,
    group: SettingGroup.player,
  );
  // Batch 113: in-app mini player (PiP) preferences. Default mode is
  // the in-app floating window over the app's own pages; the external
  // mode is the system picture-in-picture. Entering the manga/novel
  // zones hides the mini window (and optionally mutes it) until the
  // user comes back.
  static const pipInAppMode = SettingKey<bool>(
    _SettingBoxKey.pipInAppMode,
    true,
    group: SettingGroup.player,
  );
  static const pipHideInOtherZones = SettingKey<bool>(
    _SettingBoxKey.pipHideInOtherZones,
    true,
    group: SettingGroup.player,
  );
  static const pipMuteWhenHidden = SettingKey<bool>(
    _SettingBoxKey.pipMuteWhenHidden,
    false,
    group: SettingGroup.player,
  );
  // Batch 116: while the in-app mini window is playing, leaving the
  // app (Home button) can hand playback over to the SYSTEM picture
  // in picture instead of letting the mini window vanish into the
  // background. Opt-in; only applies in in-app mode on Android.
  static const pipAutoSystemOnLeave = SettingKey<bool>(
    _SettingBoxKey.pipAutoSystemOnLeave,
    false,
    group: SettingGroup.player,
  );
  // Batch 117: mini player personalisation. Theme: 0 dark glass,
  // 1 moon white, 2 fog blue, 3 light purple. Control mode caps the
  // layout tier: 0 simple, 1 standard, 2 full. Double-tap action:
  // 0 play/pause, 1 side seek (left back / right forward).
  static const pipTheme = SettingKey<int>(
    _SettingBoxKey.pipTheme,
    0,
    group: SettingGroup.player,
  );
  static const pipControlMode = SettingKey<int>(
    _SettingBoxKey.pipControlMode,
    1,
    group: SettingGroup.player,
  );
  static const pipControlsOpacity = SettingKey<double>(
    _SettingBoxKey.pipControlsOpacity,
    0.85,
    group: SettingGroup.player,
  );
  static const pipAutoHideSeconds = SettingKey<int>(
    _SettingBoxKey.pipAutoHideSeconds,
    3,
    group: SettingGroup.player,
  );
  static const pipSeekSeconds = SettingKey<int>(
    _SettingBoxKey.pipSeekSeconds,
    10,
    group: SettingGroup.player,
  );
  // B362 (#54): side double-tap seek is the default;
  // stored choices are untouched.
  static const pipDoubleTapAction = SettingKey<int>(
    _SettingBoxKey.pipDoubleTapAction,
    1,
    group: SettingGroup.player,
  );
  static const pipSideGestures = SettingKey<bool>(
    _SettingBoxKey.pipSideGestures,
    true,
    group: SettingGroup.player,
  );
  static const pipHaptics = SettingKey<bool>(
    _SettingBoxKey.pipHaptics,
    false,
    group: SettingGroup.player,
  );
  static const pipAnimations = SettingKey<bool>(
    _SettingBoxKey.pipAnimations,
    true,
    group: SettingGroup.player,
  );
  static const pipDefaultSize = SettingKey<int>(
    _SettingBoxKey.pipDefaultSize,
    1,
    group: SettingGroup.player,
  );
  // Batch 126: the docked mini-player bubble's face — 0 is
  // the app's own logo (the cat-ear girl), 1 is the user's
  // uploaded image(s) in pipCatImages (a JSON path list;
  // several images play as a flipbook).
  static const pipCatStyle = SettingKey<int>(
    _SettingBoxKey.pipCatStyle,
    0,
    group: SettingGroup.player,
  );
  static const pipCatImages = SettingKey<String>(
    _SettingBoxKey.pipCatImages,
    '',
    group: SettingGroup.player,
  );
  // Remembered window geometry, as screen fractions; -1 / 0 unset.
  static const pipOffsetX = SettingKey<double>(
    _SettingBoxKey.pipOffsetX,
    -1,
    group: SettingGroup.player,
  );
  static const pipOffsetY = SettingKey<double>(
    _SettingBoxKey.pipOffsetY,
    -1,
    group: SettingGroup.player,
  );
  static const pipScale = SettingKey<double>(
    _SettingBoxKey.pipScale,
    0,
    group: SettingGroup.player,
  );
  static const defaultSuperResolutionMode = SettingKey<int>(
    _SettingBoxKey.defaultSuperResolutionMode,
    1,
    group: SettingGroup.player,
  );
  static const disableSuperResolutionWarning = SettingKey<bool>(
    _SettingBoxKey.disableSuperResolutionWarning,
    false,
    group: SettingGroup.player,
  );
  static const playerDisableAnimations = SettingKey<bool>(
    _SettingBoxKey.playerDisableAnimations,
    false,
    group: SettingGroup.player,
  );
  static const playerLogLevel = SettingKey<int>(
    _SettingBoxKey.playerLogLevel,
    2,
    group: SettingGroup.player,
  );
  static const timelineNotShowAbandonedBangumis = SettingKey<bool>(
    _SettingBoxKey.timelineNotShowAbandonedBangumis,
    false,
    group: SettingGroup.collect,
  );
  static const timelineNotShowWatchedBangumis = SettingKey<bool>(
    _SettingBoxKey.timelineNotShowWatchedBangumis,
    false,
    group: SettingGroup.collect,
  );
  static const timelineOnlyShowWatchingBangumis = SettingKey<bool>(
    _SettingBoxKey.timelineOnlyShowWatchingBangumis,
    false,
    group: SettingGroup.collect,
  );
  static const useSystemFont = SettingKey<bool>(
    _SettingBoxKey.useSystemFont,
    false,
    group: SettingGroup.theme,
  );
  static const forceAdBlocker = SettingKey<bool>(
    _SettingBoxKey.forceAdBlocker,
    false,
    group: SettingGroup.player,
  );
  static const backgroundPlayback = SettingKey<bool>(
    _SettingBoxKey.backgroundPlayback,
    false,
    group: SettingGroup.player,
  );

  /// Batch 273 (#52): audio equalizer record
  /// ({on, g: [5 gains]}) applied as an mpv `af` chain.
  static const audioEqJson = SettingKey<String>(
    'audioEqJson',
    '',
    group: SettingGroup.player,
  );

  /// Batch 273 (#12): player timestamp bookmarks,
  /// episode key → [{s, n, at}].
  static const videoBookmarksJson = SettingKey<String>(
    'videoBookmarksJson',
    '',
    group: SettingGroup.player,
  );

  /// Batch 277 (#1): cross-work play queue,
  /// [{b, n, e, r, a, s, c, at}] oldest first.
  static const playQueueJson = SettingKey<String>(
    'playQueueJson',
    '',
    group: SettingGroup.player,
  );

  /// Batch 285 (#13): player eye-care warm filter
  /// strength — 0 off, 1 weak, 2 medium, 3 strong.
  /// The panel's quick submenu mirrors this value.
  static const eyeCareLevel = SettingKey<int>(
    'eyeCareLevel',
    0,
    group: SettingGroup.player,
  );

  /// Batch 285 (#12): cold-start resume prompt master
  /// switch (on by default).
  static const resumePromptEnabled = SettingKey<bool>(
    'resumePromptEnabled',
    true,
    group: SettingGroup.player,
  );

  /// Batch 285 (#12): identity ("bangumiId:episode")
  /// of the resume candidate the user last dismissed;
  /// that exact candidate never prompts again.
  static const resumePromptDismissedKey = SettingKey<String>(
    'resumePromptDismissedKey',
    '',
    group: SettingGroup.player,
  );

  /// Batch 285 (#12): epoch millis of the last resume
  /// prompt dismissal.
  static const resumePromptDismissedMs = SettingKey<int>(
    'resumePromptDismissedMs',
    0,
    group: SettingGroup.player,
  );

  /// Batch 285 (#18): subtitle font scale factor,
  /// one of 0.8 / 1.0 / 1.25 / 1.5.
  static const subtitleFontScale = SettingKey<double>(
    'subtitleFontScale',
    1.0,
    group: SettingGroup.player,
  );

  /// Batch 285 (#18): subtitle text color preset —
  /// 'pink' (the long-standing default look), 'white',
  /// 'yellow' or 'black'.
  static const subtitleColorPreset = SettingKey<String>(
    'subtitleColorPreset',
    'pink',
    group: SettingGroup.player,
  );

  /// Batch 285 (#18): subtitle outline (contrast
  /// shadow) on/off.
  static const subtitleOutline = SettingKey<bool>(
    'subtitleOutline',
    true,
    group: SettingGroup.player,
  );

  /// Batch 285 (#18): subtitle background —
  /// 'none' or 'translucent'.
  static const subtitleBackground = SettingKey<String>(
    'subtitleBackground',
    'none',
    group: SettingGroup.player,
  );

  /// Batch 285 (#18): subtitle bottom padding in dp.
  static const subtitleBottomPadding = SettingKey<double>(
    'subtitleBottomPadding',
    24,
    group: SettingGroup.player,
  );

  /// Batch 282 (#20): in-app notification inbox,
  /// [{t, b, at, c, r}] newest first, capped at 100.
  static const notificationInboxJson = SettingKey<String>(
    'notificationInboxJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 282 (#24): timed auto sync of the WebDAV
  /// zone bundles (and GitHub when signed in). Runs
  /// when the app opens / while it runs — the app has
  /// no background executor.
  static const autoSyncEnabled = SettingKey<bool>(
    'autoSyncEnabled',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 282 (#24): hours between automatic syncs.
  static const autoSyncIntervalHours = SettingKey<int>(
    'autoSyncIntervalHours',
    24,
    group: SettingGroup.misc,
  );

  /// Batch 282 (#24): epoch millis of the last
  /// automatic sync run (attempted, win or lose).
  static const autoSyncLastMs = SettingKey<int>(
    'autoSyncLastMs',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 282 (#25): when on, anime/manga downloads
  /// and auto sync only start on unmetered networks.
  static const wifiOnlyDownloads = SettingKey<bool>(
    'wifiOnlyDownloads',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 282 (#26): global download speed cap in
  /// KB/s shared by anime + manga downloads; 0 = off.
  static const downloadRateLimitKbps = SettingKey<int>(
    'downloadRateLimitKbps',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 283 (#21): cross-zone favorite tags,
  /// {itemKey: [tag, ...]} — see FavoriteTags for the
  /// itemKey shapes per zone.
  static const favoriteTagsJson = SettingKey<String>(
    'favoriteTagsJson',
    '',
    group: SettingGroup.misc,
  );

  /// B381 (#8): same-day update conflict threshold.
  static const calendarConflictThreshold = SettingKey<int>(
    'calendarConflictThreshold',
    3,
    group: SettingGroup.misc,
  );

  /// Batch 283 (#23): move watching anime whose final
  /// episode has aired (and been watched) to 看过
  /// automatically. On by default — the rule only
  /// fires on complete data.
  static const autoArchiveFinished = SettingKey<bool>(
    'autoArchiveFinished',
    true,
    group: SettingGroup.misc,
  );

  /// Batch 283 (#23): epoch millis of the last
  /// auto-archive run (attempted, win or lose).
  static const autoArchiveLastMs = SettingKey<int>(
    'autoArchiveLastMs',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 283 (#27): total cap for the cleanable
  /// image/playback cache stores, in MB;
  /// 0 = no cap (the per-store budgets still apply).
  static const cacheCapMb = SettingKey<int>(
    'cacheCapMb',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 283 (#28): days of watch history to keep;
  /// 0 = keep forever.
  static const historyRetentionDays = SettingKey<int>(
    'historyRetentionDays',
    0,
    group: SettingGroup.misc,
  );

  /// Batch 273 (#54): what a double tap on the video
  /// does — 'toggle' (play/pause, the classic behavior),
  /// 'seek' (left/right thirds seek ∓10s, center
  /// toggles), or 'fullscreen'.
  static const doubleTapAction = SettingKey<String>(
    'doubleTapAction',
    'toggle',
    group: SettingGroup.player,
  );

  /// Batch 274: per-zone WebDAV sync ledger
  /// ({zone: {syncedHash, at}}).
  static const zoneSyncStateJson = SettingKey<String>(
    'zoneSyncStateJson',
    '',
    group: SettingGroup.sync,
  );

  /// Batch 274 (#39): parked zone sync conflicts
  /// ([{zone, at, remoteAt, payload}]).
  static const syncConflictsJson = SettingKey<String>(
    'syncConflictsJson',
    '',
    group: SettingGroup.sync,
  );

  /// Batch 297 (#25): pre-sync zone payload snapshots
  /// for rollback ([{zone, at, reason, payload}]).
  static const syncRollbackJson = SettingKey<String>(
    'syncRollbackJson',
    '',
    group: SettingGroup.sync,
  );

  /// Batch 275 (#46): app lock via device biometrics /
  /// PIN at cold start and after 5 minutes backgrounded.
  static const appLockEnabled = SettingKey<bool>(
    'appLockEnabled',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 275 (#47): guest mode — hides history,
  /// favorites and continue surfaces (display only).
  static const guestMode = SettingKey<bool>(
    'guestMode',
    false,
    group: SettingGroup.misc,
  );

  /// Batch 304 (#11): minutes in the background before
  /// the app lock asks again (0 = lock immediately,
  /// -1 = only at cold start). Default keeps the old
  /// fixed five minutes.
  static const appLockGraceMinutes = SettingKey<int>(
    'appLockGraceMinutes',
    5,
    group: SettingGroup.misc,
  );

  /// Batch 304 (#12): per-day network traffic buckets
  /// ({'yyyy-MM-dd': {'api': bytes, 'download': bytes}}),
  /// kept on-device only.
  static const trafficStatsJson = SettingKey<String>(
    'trafficStatsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 274 (#41): automatic local backup schedule.
  static const autoBackupEnabled = SettingKey<bool>(
    'autoBackupEnabled',
    false,
    group: SettingGroup.sync,
  );
  static const autoBackupIntervalDays = SettingKey<int>(
    'autoBackupIntervalDays',
    7,
    group: SettingGroup.sync,
  );
  static const lastAutoBackupMs = SettingKey<int>(
    'lastAutoBackupMs',
    0,
    group: SettingGroup.sync,
  );

  /// Batch 287 (#3): scheduled ENCRYPTED cloud backup —
  /// on the auto-backup rhythm, the full bundle is
  /// encrypted with [cloudBackupPassword] and uploaded
  /// to the user's WebDAV (newest 3 kept remotely). The
  /// password is stored on-device by design: a scheduled
  /// upload cannot ask for it each time, and the
  /// settings copy says so plainly.
  static const cloudBackupEnabled = SettingKey<bool>(
    'cloudBackupEnabled',
    false,
    group: SettingGroup.sync,
  );
  static const cloudBackupPassword = SettingKey<String>(
    'cloudBackupPassword',
    '',
    group: SettingGroup.sync,
  );
  static const lastCloudBackupMs = SettingKey<int>(
    'lastCloudBackupMs',
    0,
    group: SettingGroup.sync,
  );

  /// Batch 287 (#9): system notification when an anime
  /// episode or manga chapter download finishes or
  /// fails. Default on (also recorded in the inbox).
  static const notifyDownloadFinished = SettingKey<bool>(
    'notifyDownloadFinished',
    true,
    group: SettingGroup.misc,
  );
  static const proxyEnable = SettingKey<bool>(
    _SettingBoxKey.proxyEnable,
    false,
    group: SettingGroup.proxy,
  );
  static const proxyConfigured = SettingKey<bool>(
    _SettingBoxKey.proxyConfigured,
    false,
    group: SettingGroup.proxy,
  );
  static const proxyUrl = SettingKey<String>(
    _SettingBoxKey.proxyUrl,
    '',
    group: SettingGroup.proxy,
  );
  static const proxyTestUrl = SettingKey<String>(
    _SettingBoxKey.proxyTestUrl,
    '',
    group: SettingGroup.proxy,
  );
  static const showRating = SettingKey<bool>(
    _SettingBoxKey.showRating,
    true,
    group: SettingGroup.interface,
  );
  static const defaultCollectLayout = SettingKey<String>(
    'defaultCollectLayout',
    'list',
    group: SettingGroup.interface,
  );
  static const downloadParallelEpisodes = SettingKey<int>(
    _SettingBoxKey.downloadParallelEpisodes,
    2,
    group: SettingGroup.download,
  );
  static const downloadParallelSegments = SettingKey<int>(
    _SettingBoxKey.downloadParallelSegments,
    3,
    group: SettingGroup.download,
  );
  static const downloadDanmaku = SettingKey<bool>(
    _SettingBoxKey.downloadDanmaku,
    true,
    group: SettingGroup.download,
  );
  static const downloadDirectory = SettingKey<String>(
    _SettingBoxKey.downloadDirectory,
    '',
    group: SettingGroup.download,
  );
  // macOS only: security-scoped bookmark that keeps downloadDirectory
  // writable across app restarts under the sandbox.
  static const downloadDirectoryBookmark = SettingKey<String>(
    'downloadDirectoryBookmark',
    '',
    group: SettingGroup.download,
  );
  // B375: past custom download roots (JSON array) so old downloads
  // stay deletable/resumable after the directory changes.
  static const downloadDirectoryHistory = SettingKey<String>(
    'downloadDirectoryHistory',
    '',
    group: SettingGroup.download,
  );
  static const shortcutDialogShown = SettingKey<bool>(
    _SettingBoxKey.shortcutDialogShown,
    false,
    group: SettingGroup.misc,
  );
  static const onboardingCompleted = SettingKey<bool>(
    'onboardingCompleted',
    false,
    group: SettingGroup.misc,
  );
  static const bangumiSyncEnable = SettingKey<bool>(
    _SettingBoxKey.bangumiSyncEnable,
    false,
    group: SettingGroup.bangumi,
  );
  static const bangumiAccessToken = SettingKey<String>(
    _SettingBoxKey.bangumiAccessToken,
    '',
    group: SettingGroup.bangumi,
  );
  // Batch 324 (#10): multi-account profiles. The current
  // account's token stays in bangumiAccessToken (the sync
  // service reads only that); profiles JSON holds every
  // account's label + token, current id picks the active one.
  static const bangumiAccountProfiles = SettingKey<String>(
    'bangumiAccountProfiles',
    '',
    group: SettingGroup.bangumi,
  );
  static const bangumiCurrentAccountId = SettingKey<String>(
    'bangumiCurrentAccountId',
    '',
    group: SettingGroup.bangumi,
  );
  static const bangumiSyncPriority = SettingKey<int>(
    _SettingBoxKey.bangumiSyncPriority,
    0,
    group: SettingGroup.bangumi,
  );
  static const bangumiImmediateSyncToastEnable = SettingKey<bool>(
    _SettingBoxKey.bangumiImmediateSyncToastEnable,
    true,
    group: SettingGroup.bangumi,
  );

  /// Batch 288 (#15): AniList list sync — the user's own
  /// access token, pasted in the sync settings (AniList
  /// has no shared/public client id an app can ship, so
  /// the connection follows the same bring-your-own-token
  /// pattern as the Bangumi token above).
  static const anilistAccessToken = SettingKey<String>(
    'anilistAccessToken',
    '',
    group: SettingGroup.sync,
  );

  /// Batch 288 (#15): AniList link table (JSON object:
  /// bangumiId → {mediaId, entryId, status}), written by
  /// AniList import; export only ever pushes entries
  /// recorded here, so nothing the user never imported
  /// is touched on the AniList side.
  static const anilistLinksJson = SettingKey<String>(
    'anilistLinksJson',
    '',
    group: SettingGroup.sync,
  );

  /// Batch 288 (#19): the user's own ratings kept locally
  /// (JSON object: bangumiId → rate 1..10). BangumiItem's
  /// interest is not a Hive field, so a rating submitted
  /// while not connected to Bangumi would otherwise be
  /// lost on restart; this store is the local copy the
  /// info page displays and re-seeds the editor from.
  static const userLocalRatingsJson = SettingKey<String>(
    'userLocalRatingsJson',
    '',
    group: SettingGroup.collect,
  );

  /// Batch 294 (#1): local video library (JSON object:
  /// imported file paths, remembered scan folders, and
  /// per-path playback progress). See
  /// services/local_media/local_video_library.dart.
  static const localVideoLibraryJson = SettingKey<String>(
    'localVideoLibraryJson',
    '',
    group: SettingGroup.download,
  );
  static const brightnessVolumeGesture = SettingKey<bool>(
    _SettingBoxKey.brightnessVolumeGesture,
    true,
    group: SettingGroup.player,
  );
  static const historySyncDeviceId = SettingKey<String>(
    _SettingBoxKey.historySyncDeviceId,
    '',
    group: SettingGroup.sync,
  );
  static const historySyncSequence = SettingKey<int>(
    _SettingBoxKey.historySyncSequence,
    0,
    group: SettingGroup.sync,
  );
  static const historySyncSnapshotInitialized = SettingKey<bool>(
    _SettingBoxKey.historySyncSnapshotInitialized,
    false,
    group: SettingGroup.sync,
  );
  static const playerControllerLayerDisappearTime = SettingKey<int>(
    'playerControllerLayerDisappearTime',
    4000,
    group: SettingGroup.player,
  );
  static const defaultVolume = SettingKey<double>(
    'defaultVolume',
    100.0,
    group: SettingGroup.player,
  );
  static const playerMuted = SettingKey<bool>(
    'playerMuted',
    false,
    group: SettingGroup.player,
  );

  static const rememberWorkSpeed = SettingKey<bool>(
    'rememberWorkSpeed',
    true,
    group: SettingGroup.player,
  );
  static const notificationQuietEnabled = SettingKey<bool>(
    'notificationQuietEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const notificationQuietStart = SettingKey<int>(
    'notificationQuietStart',
    1320,
    group: SettingGroup.misc,
  );
  static const notificationQuietEnd = SettingKey<int>(
    'notificationQuietEnd',
    480,
    group: SettingGroup.misc,
  );
  static const novelSourceOriginsJson = SettingKey<String>(
    'novelSourceOriginsJson',
    '',
    group: SettingGroup.misc,
  );
  static const expiredSyncTokensJson = SettingKey<String>(
    'expiredSyncTokensJson',
    '',
    group: SettingGroup.sync,
  );

  // B296: local reading preferences and data.
  static const mangaDoublePage = SettingKey<bool>(
    'mangaDoublePage',
    false,
    group: SettingGroup.misc,
  );
  static const novelHighlightsJson = SettingKey<String>(
    'novelHighlightsJson',
    '',
    group: SettingGroup.misc,
  );
  // B323 (#9): novel vocabulary book (JSON list).
  static const novelVocabularyJson = SettingKey<String>(
    'novelVocabularyJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelPurificationRulesJson = SettingKey<String>(
    'novelPurificationRulesJson',
    '',
    group: SettingGroup.misc,
  );
  // B331 (#25): user-subscribed purification rule lists (JSON).
  static const novelPurificationSubsJson = SettingKey<String>(
    'novelPurificationSubsJson',
    '',
    group: SettingGroup.misc,
  );
  // B331 (#26): focus mode.
  static const focusModeEnabled = SettingKey<bool>(
    'focusModeEnabled',
    false,
    group: SettingGroup.player,
  );
  static const focusModeGoalMinutes = SettingKey<int>(
    'focusModeGoalMinutes',
    0,
    group: SettingGroup.player,
  );
  static const focusModeStartedAtMs = SettingKey<int>(
    'focusModeStartedAtMs',
    0,
    group: SettingGroup.player,
  );
  // B332 (#27): smart playback speed.
  static const smartSpeedEnabled = SettingKey<bool>(
    'smartSpeedEnabled',
    false,
    group: SettingGroup.player,
  );
  static const smartSpeedIntensity = SettingKey<String>(
    'smartSpeedIntensity',
    'standard',
    group: SettingGroup.player,
  );

  /// Batch 333 (#30): selected show ids for the broadcast
  /// countdown page ('' = all followed shows).
  static const countdownWidgetIds = SettingKey<String>(
    'countdownWidgetIds',
    '',
    group: SettingGroup.misc,
  );

  // B356 (#29): adaptive playback quality.
  static const adaptiveQualityEnabled = SettingKey<bool>(
    'adaptiveQualityEnabled',
    false,
    group: SettingGroup.player,
  );
  // Height cap in px; 0 = no cap.
  static const adaptiveQualityMaxHeight = SettingKey<int>(
    'adaptiveQualityMaxHeight',
    0,
    group: SettingGroup.player,
  );

  // B356 (#31): novel shelf custom tags (JSON map).
  static const novelShelfTagsJson = SettingKey<String>(
    'novelShelfTagsJson',
    '',
    group: SettingGroup.misc,
  );

  // B356 (#32): repaired-cover cache registry (JSON map);
  // image files live under documents/cover_repairs.
  static const coverRepairsJson = SettingKey<String>(
    'coverRepairsJson',
    '',
    group: SettingGroup.misc,
  );

  // B357 (#33): watch-environment custom presets (JSON
  // list) and the last applied preset id.
  static const watchEnvCustomJson = SettingKey<String>(
    'watchEnvCustomJson',
    '',
    group: SettingGroup.player,
  );
  static const watchEnvActiveId = SettingKey<String>(
    'watchEnvActiveId',
    '',
    group: SettingGroup.player,
  );

  // B357 (#34): headphone disconnect behavior per kind
  // (pause / notify / none).
  static const headsetWiredDisconnectAction = SettingKey<String>(
    'headsetWiredDisconnectAction',
    'pause',
    group: SettingGroup.player,
  );
  static const headsetBluetoothDisconnectAction = SettingKey<String>(
    'headsetBluetoothDisconnectAction',
    'pause',
    group: SettingGroup.player,
  );

  // B357 (#35): side-by-side player + tabs on wide windows.
  static const splitScreenEnabled = SettingKey<bool>(
    'splitScreenEnabled',
    true,
    group: SettingGroup.interface,
  );

  // B357 (#36): aggregated-search zone weights (JSON map).
  static const searchZoneWeightsJson = SettingKey<String>(
    'searchZoneWeightsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 352 (#14): download scheduling — night-only
  /// start window and auto-clean of watched downloads.
  static const downloadNightOnly = SettingKey<bool>(
    'downloadNightOnly',
    false,
    group: SettingGroup.misc,
  );
  static const downloadNightStartHour = SettingKey<int>(
    'downloadNightStartHour',
    23,
    group: SettingGroup.misc,
  );
  static const downloadNightEndHour = SettingKey<int>(
    'downloadNightEndHour',
    7,
    group: SettingGroup.misc,
  );
  static const downloadAutoCleanWatched = SettingKey<bool>(
    'downloadAutoCleanWatched',
    false,
    group: SettingGroup.misc,
  );

  /// B382 (#11): rename finished episode folders by
  /// template ({title}/{ep}/{episode}/{source}).
  static const downloadOrganizeEnabled = SettingKey<bool>(
    'downloadOrganizeEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const downloadOrganizeTemplate = SettingKey<String>(
    'downloadOrganizeTemplate',
    '{title} - EP{ep}',
    group: SettingGroup.misc,
  );

  /// B382 (#13): storage cleanup policy. Threshold 0
  /// and retention 0 disable that trigger.
  static const storageCleanupEnabled = SettingKey<bool>(
    'storageCleanupEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const storageCleanupThresholdGb = SettingKey<int>(
    'storageCleanupThresholdGb',
    20,
    group: SettingGroup.misc,
  );
  static const storageCleanupRetentionDays = SettingKey<int>(
    'storageCleanupRetentionDays',
    30,
    group: SettingGroup.misc,
  );

  /// B382 (#14): pause running downloads outside the
  /// window (minutes from midnight), not just gate starts.
  static const downloadWindowPauseOutside = SettingKey<bool>(
    'downloadWindowPauseOutside',
    false,
    group: SettingGroup.misc,
  );
  static const downloadWindowStartMinute = SettingKey<int>(
    'downloadWindowStartMinute',
    1380,
    group: SettingGroup.misc,
  );
  static const downloadWindowEndMinute = SettingKey<int>(
    'downloadWindowEndMinute',
    420,
    group: SettingGroup.misc,
  );

  /// B382 (#15): WebDAV manifest incremental sync.
  static const webDavIncrementalSync = SettingKey<bool>(
    'webDavIncrementalSync',
    true,
    group: SettingGroup.misc,
  );

  /// Batch 352 (#15): offline smart prefetch of the
  /// next episode while watching.
  static const offlinePrefetchEnabled = SettingKey<bool>(
    'offlinePrefetchEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const offlinePrefetchWifiOnly = SettingKey<bool>(
    'offlinePrefetchWifiOnly',
    true,
    group: SettingGroup.misc,
  );
  static const offlinePrefetchCapMb = SettingKey<int>(
    'offlinePrefetchCapMb',
    2048,
    group: SettingGroup.misc,
  );
  static const offlinePrefetchRegistryJson = SettingKey<String>(
    'offlinePrefetchRegistryJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelImportedFontsJson = SettingKey<String>(
    'novelImportedFontsJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelFontFamily = SettingKey<String>(
    'novelFontFamily',
    '',
    group: SettingGroup.misc,
  );

  // B299 (#23): voice enhancement (dialogue clarity)
  // toggle, applied as part of the mpv `af` chain.
  static const voiceEnhanceEnabled = SettingKey<bool>(
    'voiceEnhanceEnabled',
    false,
    group: SettingGroup.player,
  );

  // B298: floating subtitle window + launcher icon variant.
  static const subtitleOverlayEnabled = SettingKey<bool>(
    'subtitleOverlayEnabled',
    false,
    group: SettingGroup.player,
  );
  static const appIconVariant = SettingKey<String>(
    'appIconVariant',
    'default',
    group: SettingGroup.interface,
  );

  // B300: clipboard work-link prompt + last prompted
  // content fingerprint (same content prompts once).
  static const clipboardLinkPromptEnabled = SettingKey<bool>(
    'clipboardLinkPromptEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const clipboardLinkLastFingerprint = SettingKey<String>(
    'clipboardLinkLastFingerprint',
    '',
    group: SettingGroup.misc,
  );

  static const localPosterWallEnabled = SettingKey<bool>(
    'localPosterWallEnabled',
    false,
    group: SettingGroup.interface,
  );
  static const localPosterCacheJson = SettingKey<String>(
    'localPosterCacheJson',
    '',
    group: SettingGroup.download,
  );
  // Device-local server references only; credentials live in the OS vault.
  static const nasVideoServersJson = SettingKey<String>(
    'nasVideoServersJson',
    '',
    group: SettingGroup.download,
  );

  // B303: episode recap cache + optional user-configured
  // OpenAI-compatible endpoint for AI recaps (empty = the
  // local non-AI fallback). The key stays on-device and is
  // never logged or exported.
  static const episodeRecapCacheJson = SettingKey<String>(
    'episodeRecapCacheJson',
    '',
    group: SettingGroup.misc,
  );
  static const aiRecapEndpoint = SettingKey<String>(
    'aiRecapEndpoint',
    '',
    group: SettingGroup.misc,
  );
  static const aiRecapApiKey = SettingKey<String>(
    'aiRecapApiKey',
    '',
    group: SettingGroup.misc,
  );
  static const aiRecapModel = SettingKey<String>(
    'aiRecapModel',
    '',
    group: SettingGroup.misc,
  );

  // B303: followed persons (voice actors / staff) with
  // their known subject-id snapshot, plus the launch
  // new-work check throttle stamp.
  static const personFollowsJson = SettingKey<String>(
    'personFollowsJson',
    '',
    group: SettingGroup.misc,
  );
  static const personFollowLastCheckMs = SettingKey<int>(
    'personFollowLastCheckMs',
    0,
    group: SettingGroup.misc,
  );

  // B365 (#67/#68): abandoned-work win-back reminder
  // (weekly, opt-out) and focus-mode session stats
  // (per-day minutes/sessions JSON).
  static const abandonedWinbackEnabled = SettingKey<bool>(
    'abandonedWinbackEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const abandonedWinbackLastMs = SettingKey<int>(
    'abandonedWinbackLastMs',
    0,
    group: SettingGroup.misc,
  );
  static const abandonedWinbackNotifiedJson = SettingKey<String>(
    'abandonedWinbackNotifiedJson',
    '',
    group: SettingGroup.misc,
  );
  static const focusStatsJson = SettingKey<String>(
    'focusStatsJson',
    '',
    group: SettingGroup.player,
  );

  // B366 (#72): last keyword used in the rule-source
  // sandbox preview trial run.
  static const ruleSandboxKeyword = SettingKey<String>(
    'ruleSandboxKeyword',
    '',
    group: SettingGroup.misc,
  );

  // B368 (#5): smart-speed rate for no-dialogue stretches
  // (multiplier on the base speed, 1.0 = never speed up).
  static const smartSpeedQuietRate = SettingKey<double>(
    'smartSpeedQuietRate',
    1.5,
    group: SettingGroup.player,
  );

  // B368 (#6): OP/ED skip learning mode
  // ('off' | 'prompt' | 'auto').
  static const skipLearnMode = SettingKey<String>(
    'skipLearnMode',
    'auto',
    group: SettingGroup.player,
  );

  // B368 (#3): vocabulary SRS states JSON, keyed by the
  // entry dedupe key.
  static const vocabSrsJson = SettingKey<String>(
    'vocabSrsJson',
    '',
    group: SettingGroup.misc,
  );

  // B369 (#7): default picture filter preset id
  // (off/sharpen/denoise/color/warm/cinema).
  static const videoFilterPreset = SettingKey<String>(
    'videoFilterPreset',
    'off',
    group: SettingGroup.player,
  );

  // B369 (#13): persisted per-rule-source cookies JSON
  // (plugin -> cookies + UA). Local only, never uploaded;
  // excluded from any settings export by virtue of being
  // credentials.
  static const pluginCookiesJson = SettingKey<String>(
    'pluginCookiesJson',
    '',
    group: SettingGroup.misc,
  );

  // B370 (#14): archived outgoing rule-source versions
  // JSON (per source, newest first, capped).
  static const ruleVersionArchiveJson = SettingKey<String>(
    'ruleVersionArchiveJson',
    '',
    group: SettingGroup.misc,
  );

  // B370 (#15): single-source search auto-fallback —
  // how many other sources to try on no-result/failure
  // (0 = off).
  static const searchAutoFallbackCount = SettingKey<int>(
    'searchAutoFallbackCount',
    2,
    group: SettingGroup.misc,
  );

  // B305: player gesture map (JSON; empty = legacy
  // double-tap / long-press / vertical behavior) and its
  // seek step, subtitle imported-font selection (shares
  // the novel font catalog + storage), and screenshot
  // watermark style (off by default).
  static const playerGestureMapJson = SettingKey<String>(
    'playerGestureMapJson',
    '',
    group: SettingGroup.player,
  );
  static const playerGestureSeekSeconds = SettingKey<int>(
    'playerGestureSeekSeconds',
    10,
    group: SettingGroup.player,
  );
  // B389 #3: bilingual subtitle learning mode.
  static const subtitleLearningMode = SettingKey<bool>(
    'subtitleLearningMode',
    false,
    group: SettingGroup.player,
  );
  // B389 #5: seen cross-device handoff prompt keys (JSON).
  static const handoffPromptSeenJson = SettingKey<String>(
    'handoffPromptSeenJson',
    '',
    group: SettingGroup.sync,
  );
  static const subtitleFontFamily = SettingKey<String>(
    'subtitleFontFamily',
    '',
    group: SettingGroup.player,
  );
  static const screenshotWatermarkEnabled = SettingKey<bool>(
    'screenshotWatermarkEnabled',
    false,
    group: SettingGroup.player,
  );
  static const screenshotWatermarkShowApp = SettingKey<bool>(
    'screenshotWatermarkShowApp',
    true,
    group: SettingGroup.player,
  );
  static const screenshotWatermarkShowWork = SettingKey<bool>(
    'screenshotWatermarkShowWork',
    true,
    group: SettingGroup.player,
  );
  static const screenshotWatermarkShowTime = SettingKey<bool>(
    'screenshotWatermarkShowTime',
    false,
    group: SettingGroup.player,
  );
  static const screenshotWatermarkCorner = SettingKey<String>(
    'screenshotWatermarkCorner',
    'bottomRight',
    group: SettingGroup.player,
  );
  static const screenshotWatermarkOpacity = SettingKey<double>(
    'screenshotWatermarkOpacity',
    0.85,
    group: SettingGroup.player,
  );

  // B306: accessibility (high contrast, reduce motion;
  // font scale reuses textScaleFactor) and the player
  // voice-control entry toggle.
  static const a11yHighContrast = SettingKey<bool>(
    'a11yHighContrast',
    false,
    group: SettingGroup.interface,
  );
  static const a11yReduceMotion = SettingKey<bool>(
    'a11yReduceMotion',
    false,
    group: SettingGroup.interface,
  );
  // B338 (#40): large-text mode multiplies the font scale.
  static const a11yLargeText = SettingKey<bool>(
    'a11yLargeText',
    false,
    group: SettingGroup.interface,
  );
  // B338 (#39): cached source speed ranking results (JSON).
  static const sourceSpeedRankJson = SettingKey<String>(
    'sourceSpeedRankJson',
    '',
    group: SettingGroup.misc,
  );
  // B360 (#45): cached subtitle-word definitions (JSON map
  // word -> definition), filled by the AI lookup.
  static const subtitleWordDefsJson = SettingKey<String>(
    'subtitleWordDefsJson',
    '',
    group: SettingGroup.player,
  );
  // B360 (#47): rule sources the user disabled from the
  // health report (JSON list of names; never deleted).
  static const disabledRuleSourcesJson = SettingKey<String>(
    'disabledRuleSourcesJson',
    '',
    group: SettingGroup.misc,
  );
  // B360 (#46): badge share-card template id.
  static const badgeShareTemplate = SettingKey<String>(
    'badgeShareTemplate',
    'classic',
    group: SettingGroup.interface,
  );
  // B354 (#22): auto-backup versions kept on disk.
  static const autoBackupKeepCount = SettingKey<int>(
    'autoBackupKeepCount',
    3,
    group: SettingGroup.sync,
  );
  // B354 (#22): encrypt scheduled local backups. The
  // password is stored on-device (a scheduled run
  // cannot ask); the settings copy says so plainly,
  // same as the cloud-backup password.
  static const autoBackupEncrypted = SettingKey<bool>(
    'autoBackupEncrypted',
    false,
    group: SettingGroup.sync,
  );
  static const autoBackupPassword = SettingKey<String>(
    'autoBackupPassword',
    '',
    group: SettingGroup.sync,
  );
  // B354 (#24): screenshot / quote-card album index
  // (JSON list; image files live in the app-private
  // anikumo_screenshots folder).
  static const screenshotAlbumJson = SettingKey<String>(
    'screenshotAlbumJson',
    '',
    group: SettingGroup.misc,
  );
  // B361 (#49-52): daily plan / scene moments / manga
  // and novel update alerts.
  static const dailyPlanFreeMinutes = SettingKey<int>(
    'dailyPlanFreeMinutes',
    90,
    group: SettingGroup.misc,
  );
  static const dailyPlanDoneJson = SettingKey<String>(
    'dailyPlanDoneJson',
    '',
    group: SettingGroup.misc,
  );
  static const sceneMomentsJson = SettingKey<String>(
    'sceneMomentsJson',
    '',
    group: SettingGroup.misc,
  );
  static const mangaUpdateAlertEnabled = SettingKey<bool>(
    'mangaUpdateAlertEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const mangaUpdateAlertThreshold = SettingKey<int>(
    'mangaUpdateAlertThreshold',
    1,
    group: SettingGroup.misc,
  );
  static const mangaUpdateAnnouncedJson = SettingKey<String>(
    'mangaUpdateAnnouncedJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelUpdateAlertEnabled = SettingKey<bool>(
    'novelUpdateAlertEnabled',
    true,
    group: SettingGroup.misc,
  );
  // B362 (#53/#55): search hot-term counts and the
  // danmaku quick-phrase list (both JSON, local only).
  static const searchTermCountsJson = SettingKey<String>(
    'searchTermCountsJson',
    '',
    group: SettingGroup.misc,
  );
  static const danmakuQuickPhrasesJson = SettingKey<String>(
    'danmakuQuickPhrasesJson',
    '',
    group: SettingGroup.player,
  );
  // B363 (#58/#59/#60): offline mode master switch,
  // monthly traffic cap (MB, 0 = no cap) and fine font
  // steps (global line height 0 = theme default, reader
  // scale/line-height multipliers for the novel reader).
  static const offlineModeEnabled = SettingKey<bool>(
    'offlineModeEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const trafficMonthlyCapMb = SettingKey<int>(
    'trafficMonthlyCapMb',
    0,
    group: SettingGroup.misc,
  );
  static const globalLineHeight = SettingKey<double>(
    'globalLineHeight',
    0,
    group: SettingGroup.interface,
  );
  static const readerFontScale = SettingKey<double>(
    'readerFontScale',
    1.0,
    group: SettingGroup.interface,
  );
  static const readerLineHeightScale = SettingKey<double>(
    'readerLineHeightScale',
    1.0,
    group: SettingGroup.interface,
  );

  // B364 (#61-63): per-work manga mode memory toggle,
  // novel layout presets (custom JSON + active id) and
  // AI season reviews (stored JSON + prompted ids).
  static const mangaReaderModeMemoryEnabled = SettingKey<bool>(
    'mangaReaderModeMemoryEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const novelLayoutPresetsJson = SettingKey<String>(
    'novelLayoutPresetsJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelLayoutPresetActiveId = SettingKey<String>(
    'novelLayoutPresetActiveId',
    '',
    group: SettingGroup.misc,
  );
  static const seasonReviewsJson = SettingKey<String>(
    'seasonReviewsJson',
    '',
    group: SettingGroup.misc,
  );
  static const seasonReviewPromptedIdsJson = SettingKey<String>(
    'seasonReviewPromptedIdsJson',
    '',
    group: SettingGroup.misc,
  );
  static const voiceControlEnabled = SettingKey<bool>(
    'voiceControlEnabled',
    false,
    group: SettingGroup.player,
  );

  // B334 (#31): prefer on-device speech recognition
  // for voice control; falling back to online
  // recognition is disclosed in the sheet.
  // B373 (#31): low-battery playback mode.
  static const lowBatteryEnabled = SettingKey<bool>(
    'lowBatteryEnabled',
    false,
    group: SettingGroup.player,
  );
  static const lowBatteryThreshold = SettingKey<int>(
    'lowBatteryThreshold',
    20,
    group: SettingGroup.player,
  );
  static const lowBatteryDim = SettingKey<bool>(
    'lowBatteryDim',
    true,
    group: SettingGroup.player,
  );
  static const lowBatteryDanmaku = SettingKey<bool>(
    'lowBatteryDanmaku',
    true,
    group: SettingGroup.player,
  );
  static const lowBatteryQuality = SettingKey<bool>(
    'lowBatteryQuality',
    true,
    group: SettingGroup.player,
  );

  static const voiceControlOfflineFirst = SettingKey<bool>(
    'voiceControlOfflineFirst',
    true,
    group: SettingGroup.player,
  );

  // B334 (#32): draw-a-circle region search inside
  // the image-search sheet.
  static const imageCircleSearchEnabled = SettingKey<bool>(
    'imageCircleSearchEnabled',
    true,
    group: SettingGroup.misc,
  );

  // B355 (#25): AI weekly digest push toggle, the stored
  // digest card (JSON) and the week key last notified.
  static const weeklyDigestEnabled = SettingKey<bool>(
    'weeklyDigestEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const weeklyDigestJson = SettingKey<String>(
    'weeklyDigestJson',
    '',
    group: SettingGroup.misc,
  );
  static const weeklyDigestLastWeek = SettingKey<String>(
    'weeklyDigestLastWeek',
    '',
    group: SettingGroup.misc,
  );

  // B355 (#27): character / voice-actor birthday
  // reminders — toggle, followed characters (JSON),
  // cached birthdays (JSON) and the day last notified.
  static const birthdayReminderEnabled = SettingKey<bool>(
    'birthdayReminderEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const characterFollowsJson = SettingKey<String>(
    'characterFollowsJson',
    '',
    group: SettingGroup.misc,
  );
  static const birthdayCacheJson = SettingKey<String>(
    'birthdayCacheJson',
    '',
    group: SettingGroup.misc,
  );
  static const birthdayNotifiedDay = SettingKey<String>(
    'birthdayNotifiedDay',
    '',
    group: SettingGroup.misc,
  );

  // B355 (#28): catch-up plan (JSON) and the finished
  // works already celebrated (JSON id list).
  static const catchupPlanJson = SettingKey<String>(
    'catchupPlanJson',
    '',
    group: SettingGroup.misc,
  );
  static const catchupCelebratedIdsJson = SettingKey<String>(
    'catchupCelebratedIdsJson',
    '',
    group: SettingGroup.misc,
  );

  // B335 (#33): days without activity before a watching /
  // want-to-watch entry counts as long-unwatched in the
  // library health audit.
  static const libraryHealthStaleDays = SettingKey<int>(
    'libraryHealthStaleDays',
    180,
    group: SettingGroup.misc,
  );

  // B335 (#34): display name used in watch-together
  // rooms; empty falls back to a generic label.
  static const watchRoomNickname = SettingKey<String>(
    'watchRoomNickname',
    '',
    group: SettingGroup.misc,
  );

  // B350 (#6): user-filled watch-room relay base address
  // (self-hosted; empty = LAN only, nothing bundled).
  static const watchRoomRelayUrl = SettingKey<String>(
    'watchRoomRelayUrl',
    '',
    group: SettingGroup.misc,
  );

  // B336 (#35): saved AI playlists (JSON list of
  // AiPlaylist; cards keep real-source identity).
  static const aiPlaylistsJson = SettingKey<String>(
    'aiPlaylistsJson',
    '',
    group: SettingGroup.misc,
  );

  // B337 (#37): in-app video wallpaper (discover background).
  static const videoWallpaperEnabled = SettingKey<bool>(
    'videoWallpaperEnabled',
    false,
    group: SettingGroup.interface,
  );
  static const videoWallpaperPath = SettingKey<String>(
    'videoWallpaperPath',
    '',
    group: SettingGroup.interface,
  );
  // In-app power save: pauses the wallpaper decoder. The OS
  // battery-saver state is not readable without a new plugin.
  static const videoWallpaperPowerSave = SettingKey<bool>(
    'videoWallpaperPowerSave',
    false,
    group: SettingGroup.interface,
  );
  static const videoWallpaperDim = SettingKey<double>(
    'videoWallpaperDim',
    0.55,
    group: SettingGroup.interface,
  );

  // B307: platform companions. Android Auto / Wear default
  // on like the media session they ride on (they only
  // surface when a car/watch connects); desktop
  // multi-window only adds a menu entry.
  static const androidAutoEnabled = SettingKey<bool>(
    'androidAutoEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const wearCompanionEnabled = SettingKey<bool>(
    'wearCompanionEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const desktopMultiWindowEnabled = SettingKey<bool>(
    'desktopMultiWindowEnabled',
    true,
    group: SettingGroup.misc,
  );

  // B309: capsule dock edge ('bottom' default, or
  // 'left' / 'right' / 'top' after a long-press drag),
  // sentence-loop (AB 精听） repeat count (0 = endless),
  // inter-repeat gap and shadowing mode, and the dual
  // subtitle secondary-track placement + scale.
  static const capsuleDockEdge = SettingKey<String>(
    'capsuleDockEdge',
    'bottom',
    group: SettingGroup.interface,
  );
  static const sentenceLoopRepeat = SettingKey<int>(
    'sentenceLoopRepeat',
    3,
    group: SettingGroup.player,
  );
  static const sentenceLoopGapMs = SettingKey<int>(
    'sentenceLoopGapMs',
    800,
    group: SettingGroup.player,
  );
  static const sentenceLoopShadow = SettingKey<bool>(
    'sentenceLoopShadow',
    false,
    group: SettingGroup.player,
  );
  static const dualSubtitlePosition = SettingKey<String>(
    'dualSubtitlePosition',
    'top',
    group: SettingGroup.player,
  );
  static const dualSubtitleScale = SettingKey<double>(
    'dualSubtitleScale',
    1.0,
    group: SettingGroup.player,
  );

  // B310
  static const danmakuTranslateEnabled = SettingKey<bool>(
    'danmakuTranslateEnabled',
    false,
    group: SettingGroup.danmaku,
  );
  static const danmakuTranslateTarget = SettingKey<String>(
    'danmakuTranslateTarget',
    'zh',
    group: SettingGroup.danmaku,
  );
  static const danmakuTranslateDual = SettingKey<bool>(
    'danmakuTranslateDual',
    false,
    group: SettingGroup.danmaku,
  );
  static const collectGroupsJson = SettingKey<String>(
    'collectGroupsJson',
    '',
    group: SettingGroup.collect,
  );
  static const tasteProfileAdjustJson = SettingKey<String>(
    'tasteProfileAdjustJson',
    '',
    group: SettingGroup.misc,
  );
  static const gamepadEnabled = SettingKey<bool>(
    'gamepadEnabled',
    true,
    group: SettingGroup.player,
  );

  // B325 #12: user-subscribed remote shield word lists (JSON,
  // cached words included; no preset sources).
  static const shieldWordSubscriptions = SettingKey<String>(
    'shieldWordSubscriptions',
    '',
    group: SettingGroup.player,
  );

  // B325 #13: desktop app-wide playback hotkeys (degraded from
  // OS-global: no native hotkey plugin bundled).
  static const desktopGlobalHotkeysEnabled = SettingKey<bool>(
    'desktopGlobalHotkeysEnabled',
    false,
    group: SettingGroup.player,
  );
  static const desktopGlobalHotkeyBindings = SettingKey<String>(
    'desktopGlobalHotkeyBindings',
    '',
    group: SettingGroup.player,
  );

  // B320 #1: TV big-screen mode (larger text, adaptive poster
  // columns, stronger focus highlight; reuses gamepad/d-pad
  // focus traversal).
  static const tvBigScreenMode = SettingKey<bool>(
    'tvBigScreenMode',
    false,
    group: SettingGroup.interface,
  );

  // B320 #2: read-only DLNA media server (SSDP announce +
  // HTTP ContentDirectory + direct media links).
  static const dlnaServerEnabled = SettingKey<bool>(
    'dlnaServerEnabled',
    false,
    group: SettingGroup.misc,
  );

  // B327 #17: DLNA cast receiver (MediaRenderer; senders push a
  // URI and this device plays it). Default off.
  static const dlnaReceiverEnabled = SettingKey<bool>(
    'dlnaReceiverEnabled',
    false,
    group: SettingGroup.misc,
  );

  // B328 #18: level-driven audio visualization overlay
  // (no FFT in player; labelled non-spectrum) + style
  // (0 bars / 1 wave).
  static const audioVisualizerEnabled = SettingKey<bool>(
    'audioVisualizerEnabled',
    false,
    group: SettingGroup.player,
  );
  static const audioVisualizerStyle = SettingKey<int>(
    'audioVisualizerStyle',
    0,
    group: SettingGroup.player,
  );

  // B322 #6: frame interpolation tier (0 off / 1 balanced / 2 smooth).
  static const frameInterpMode = SettingKey<int>(
    'frameInterpMode',
    0,
    group: SettingGroup.player,
  );

  // B322 #7: HDR tone mapping mode (0 auto / 1 on / 2 off) and
  // target display peak brightness in nits.
  static const hdrToneMapMode = SettingKey<int>(
    'hdrToneMapMode',
    0,
    group: SettingGroup.player,
  );
  static const hdrTargetPeakNits = SettingKey<double>(
    'hdrTargetPeakNits',
    203,
    group: SettingGroup.player,
  );

  // B311: weekly minutes goal (0 = unset), the week stamp
  // already notified for the challenge, the user-filled
  // music-recognition token (on-device only), the manga
  // colorize toggle, and the novel character-card /
  // continuation stores (JSON).
  static const weeklyGoalMinutes = SettingKey<int>(
    'weeklyGoalMinutes',
    0,
    group: SettingGroup.misc,
  );
  static const watchChallengeNotifiedWeek = SettingKey<String>(
    'watchChallengeNotifiedWeek',
    '',
    group: SettingGroup.misc,
  );
  static const musicRecognizeToken = SettingKey<String>(
    'musicRecognizeToken',
    '',
    group: SettingGroup.misc,
  );
  static const mangaColorizeEnabled = SettingKey<bool>(
    'mangaColorizeEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const novelCharacterCardsJson = SettingKey<String>(
    'novelCharacterCardsJson',
    '',
    group: SettingGroup.misc,
  );
  static const novelContinuationsJson = SettingKey<String>(
    'novelContinuationsJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 312 (#15): family main profile id ('' = none).
  static const familyMainProfileId = SettingKey<String>(
    'familyMainProfileId',
    '',
    group: SettingGroup.sync,
  );
  static const familyMirrorEnabled = SettingKey<bool>(
    'familyMirrorEnabled',
    false,
    group: SettingGroup.sync,
  );

  /// Batch 312 (#16): custom EQ presets JSON list.
  static const eqPresetsJson = SettingKey<String>(
    'eqPresetsJson',
    '',
    group: SettingGroup.player,
  );

  /// Batch 312 (#17): finale reminder toggle + notified ids.
  static const finaleReminderEnabled = SettingKey<bool>(
    'finaleReminderEnabled',
    true,
    group: SettingGroup.collect,
  );
  static const finaleNotifiedIdsJson = SettingKey<String>(
    'finaleNotifiedIdsJson',
    '',
    group: SettingGroup.collect,
  );

  /// Batch 313 (#21-#26): notes / spoiler guard /
  /// achievements / next-episode preload.
  static const watchNotesJson = SettingKey<String>(
    'watchNotesJson',
    '',
    group: SettingGroup.collect,
  );

  /// Batch 329 (#20/#22): viewing mood log + per-work
  /// subtitle offset memory.
  static const moodLogJson = SettingKey<String>(
    'moodLogJson',
    '',
    group: SettingGroup.collect,
  );
  static const moodPromptEnabled = SettingKey<bool>(
    'moodPromptEnabled',
    true,
    group: SettingGroup.interface,
  );
  static const subtitleOffsetsJson = SettingKey<String>(
    'subtitleOffsetsJson',
    '',
    group: SettingGroup.player,
  );
  static const spoilerGuardEnabled = SettingKey<bool>(
    'spoilerGuardEnabled',
    false,
    group: SettingGroup.interface,
  );
  static const spoilerExemptJson = SettingKey<String>(
    'spoilerExemptJson',
    '',
    group: SettingGroup.interface,
  );

  /// Batch 358 (#39): spoiler text guard (comments /
  /// danmaku / synopsis masking) + strength + AI lane.
  static const spoilerTextGuardEnabled = SettingKey<bool>(
    'spoilerTextGuardEnabled',
    false,
    group: SettingGroup.interface,
  );
  static const spoilerTextStrength = SettingKey<int>(
    'spoilerTextStrength',
    1,
    group: SettingGroup.interface,
  );
  static const spoilerTextUseAi = SettingKey<bool>(
    'spoilerTextUseAi',
    false,
    group: SettingGroup.interface,
  );
  static const achievementNotifiedJson = SettingKey<String>(
    'achievementNotifiedJson',
    '',
    group: SettingGroup.collect,
  );
  // Batch 326 (#15): user-subscribed RSS/Atom sources.
  static const newsSourcesJson = SettingKey<String>(
    'newsSourcesJson',
    '',
    group: SettingGroup.collect,
  );
  static const nextEpisodePreloadEnabled = SettingKey<bool>(
    'nextEpisodePreloadEnabled',
    true,
    group: SettingGroup.player,
  );
  static const nextEpisodePreloadWifiOnly = SettingKey<bool>(
    'nextEpisodePreloadWifiOnly',
    false,
    group: SettingGroup.player,
  );
  static const nextEpisodePreloadHeadSeconds = SettingKey<int>(
    'nextEpisodePreloadHeadSeconds',
    30,
    group: SettingGroup.player,
  );

  /// Batch 314 (#27-#31): VR split-screen (IPD offset
  /// -1..1, picture scale, barrel approximation), gyro
  /// parallax (toggle + sensitivity), lock-screen
  /// subtitle line, headset-button mapping. All default
  /// off / neutral — current behavior is unchanged
  /// until the user opts in.
  static const vrIpdOffset = SettingKey<double>(
    'vrIpdOffset',
    0,
    group: SettingGroup.player,
  );
  static const vrScreenScale = SettingKey<double>(
    'vrScreenScale',
    0.9,
    group: SettingGroup.player,
  );
  static const vrBarrelDistortion = SettingKey<bool>(
    'vrBarrelDistortion',
    false,
    group: SettingGroup.player,
  );
  static const gyroParallaxEnabled = SettingKey<bool>(
    'gyroParallaxEnabled',
    false,
    group: SettingGroup.player,
  );
  static const gyroSensitivity = SettingKey<double>(
    'gyroSensitivity',
    1,
    group: SettingGroup.player,
  );
  static const lockScreenSubtitleEnabled = SettingKey<bool>(
    'lockScreenSubtitleEnabled',
    false,
    group: SettingGroup.player,
  );
  static const headsetKeysEnabled = SettingKey<bool>(
    'headsetKeysEnabled',
    false,
    group: SettingGroup.player,
  );
  static const headsetKeysJson = SettingKey<String>(
    'headsetKeysJson',
    '',
    group: SettingGroup.player,
  );

  /// Batch 315 (#32-#35): OST playlist store (JSON),
  /// manga panel-by-panel reading toggle, novel TTS voice
  /// preset id + per-book voice map (JSON). All default
  /// off / empty — current behavior is unchanged until
  /// the user opts in.
  static const ostPlaylistJson = SettingKey<String>(
    'ostPlaylistJson',
    '',
    group: SettingGroup.misc,
  );
  static const mangaPanelMode = SettingKey<bool>(
    'mangaPanelMode',
    false,
    group: SettingGroup.interface,
  );
  static const novelTtsPreset = SettingKey<String>(
    'novelTtsPreset',
    '',
    group: SettingGroup.misc,
  );
  static const novelTtsVoiceByBookJson = SettingKey<String>(
    'novelTtsVoiceByBookJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 316: AI recommendation assistant — discover
  /// entry toggle, the user's own provider key (direct
  /// channel, wins over the relay; stays on-device, never
  /// logged or exported), the random per-device id sent to
  /// the relay for rate limiting, and the local chat
  /// history JSON. No AI key ships inside the app (user
  /// ruling): the default channel is the Supabase relay
  /// (Batch 342: Slexer DeepSeek only).
  static const aiAssistantEntryEnabled = SettingKey<bool>(
    'aiAssistantEntryEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const aiAssistantModel = SettingKey<String>(
    'aiAssistantModel',
    'deepseek-v4.1-flash-1214',
    group: SettingGroup.misc,
  );
  static const aiAssistantApiKey = SettingKey<String>(
    'aiAssistantApiKey',
    '',
    group: SettingGroup.misc,
  );
  static const aiAssistantDeviceId = SettingKey<String>(
    'aiAssistantDeviceId',
    '',
    group: SettingGroup.misc,
  );
  static const aiAssistantHistoryJson = SettingKey<String>(
    'aiAssistantHistoryJson',
    '',
    group: SettingGroup.misc,
  );

  /// Batch 318: the user's own provider, fully custom —
  /// base URL (empty = OpenMinds prefill), API format
  /// ('responses' default or 'chat'), plus the key/model
  /// above. Only used on the direct channel; clearing
  /// the key returns to the app relay.
  /// Batch 344: multi-conversation payload (JSON), see
  /// ai_conversations.dart. Legacy single history above
  /// is migrated into it on first load.
  static const aiAssistantConversationsJson = SettingKey<String>(
    'aiAssistantConversationsJson',
    '',
    group: SettingGroup.misc,
  );
  static const aiAssistantBaseUrl = SettingKey<String>(
    'aiAssistantBaseUrl',
    '',
    group: SettingGroup.misc,
  );
  static const aiAssistantApiFormat = SettingKey<String>(
    'aiAssistantApiFormat',
    'responses',
    group: SettingGroup.misc,
  );

  /// B399-A: user-downloaded local model registry (JSON,
  /// see local_model.dart) and the selected current model
  /// id. No model file or source ships in the app.
  static const localModelsJson = SettingKey<String>(
    'localModelsJson',
    '',
    group: SettingGroup.misc,
  );
  static const localModelCurrentId = SettingKey<String>(
    'localModelCurrentId',
    '',
    group: SettingGroup.misc,
  );

  // B359 (#41): reading eye-care mode.
  static const eyeCareEnabled = SettingKey<bool>(
    'eyeCareEnabled',
    false,
    group: SettingGroup.interface,
  );
  static const eyeCareSchedule = SettingKey<bool>(
    'eyeCareSchedule',
    true,
    group: SettingGroup.interface,
  );
  static const eyeCareStartHour = SettingKey<int>(
    'eyeCareStartHour',
    21,
    group: SettingGroup.interface,
  );
  static const eyeCareEndHour = SettingKey<int>(
    'eyeCareEndHour',
    7,
    group: SettingGroup.interface,
  );
  static const eyeCareWarmth = SettingKey<double>(
    'eyeCareWarmth',
    0.5,
    group: SettingGroup.interface,
  );
  static const eyeCareDim = SettingKey<double>(
    'eyeCareDim',
    0.15,
    group: SettingGroup.interface,
  );

  // B371 (#19/#23): relation graph actor layer + legal
  // watch provider region.
  static const characterGraphShowActors = SettingKey<bool>(
    'characterGraphShowActors',
    true,
    group: SettingGroup.interface,
  );
  static const watchProvidersRegion = SettingKey<String>(
    'watchProvidersRegion',
    'JP',
    group: SettingGroup.misc,
  );

  // B372 (#26/#27): rest reminder + privacy space.
  static const restReminderEnabled = SettingKey<bool>(
    'restReminderEnabled',
    true,
    group: SettingGroup.player,
  );
  static const restReminderMinutes = SettingKey<int>(
    'restReminderMinutes',
    60,
    group: SettingGroup.player,
  );
  static const privacySpaceJson = SettingKey<String>(
    'privacySpaceJson',
    '',
    group: SettingGroup.misc,
  );
  // B375: minutes in background before the privacy space relocks
  // (0 = immediately, -1 = cold start only).
  static const privacyRelockMinutes = SettingKey<int>(
    'privacyRelockMinutes',
    5,
    group: SettingGroup.misc,
  );
  // B375: app PIN failed-attempt lockout state (JSON).
  static const pinAttemptStateJson = SettingKey<String>(
    'pinAttemptStateJson',
    '',
    group: SettingGroup.misc,
  );

  // B374 (#34): user-supplied S3-compatible backup target.
  // Keys live only in local settings, never in logs/UI echo.
  static const s3BackupEndpoint = SettingKey<String>(
    's3BackupEndpoint',
    '',
    group: SettingGroup.sync,
  );
  static const s3BackupBucket = SettingKey<String>(
    's3BackupBucket',
    '',
    group: SettingGroup.sync,
  );
  static const s3BackupRegion = SettingKey<String>(
    's3BackupRegion',
    'us-east-1',
    group: SettingGroup.sync,
  );
  static const s3BackupAccessKey = SettingKey<String>(
    's3BackupAccessKey',
    '',
    group: SettingGroup.sync,
  );
  static const s3BackupSecretKey = SettingKey<String>(
    's3BackupSecretKey',
    '',
    group: SettingGroup.sync,
  );
  static const s3BackupPrefix = SettingKey<String>(
    's3BackupPrefix',
    'anikumo/',
    group: SettingGroup.sync,
  );
  // B375: explicit opt-in for insecure http S3 endpoints.
  static const s3BackupAllowHttp = SettingKey<bool>(
    's3BackupAllowHttp',
    false,
    group: SettingGroup.sync,
  );

  // B374 (#35): daily update digest — one aggregated report
  // at a fixed local time; silent when nothing updated.
  static const dailyDigestEnabled = SettingKey<bool>(
    'dailyDigestEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const dailyDigestHour = SettingKey<int>(
    'dailyDigestHour',
    9,
    group: SettingGroup.misc,
  );
  static const dailyDigestMinute = SettingKey<int>(
    'dailyDigestMinute',
    0,
    group: SettingGroup.misc,
  );
  static const dailyDigestLastDay = SettingKey<String>(
    'dailyDigestLastDay',
    '',
    group: SettingGroup.misc,
  );

  // B374 (#36): playback do-not-disturb — toasts queue while
  // playing and flush as one summary on pause/exit.
  static const playbackDndEnabled = SettingKey<bool>(
    'playbackDndEnabled',
    false,
    group: SettingGroup.player,
  );

  // B380 (#1/#3/#4): frame-step fps, danmaku heatmap
  // strip toggle, sleep fade-out before timed pause.
  static const frameStepFps = SettingKey<int>(
    'frameStepFps',
    24,
    group: SettingGroup.player,
  );
  static const danmakuHeatmapEnabled = SettingKey<bool>(
    'danmakuHeatmapEnabled',
    true,
    group: SettingGroup.player,
  );
  static const sleepFadeEnabled = SettingKey<bool>(
    'sleepFadeEnabled',
    true,
    group: SettingGroup.player,
  );
  static const sleepFadeSeconds = SettingKey<int>(
    'sleepFadeSeconds',
    30,
    group: SettingGroup.player,
  );

  // B383 (#18/#19/#20): privacy-entry disguise, guest
  // temporary favorites, notification group switches +
  // quiet-hours queue.
  static const privacyDisguiseEnabled = SettingKey<bool>(
    'privacyDisguiseEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const privacyDisguiseName = SettingKey<String>(
    'privacyDisguiseName',
    '',
    group: SettingGroup.misc,
  );
  static const guestTempFavoritesJson = SettingKey<String>(
    'guestTempFavoritesJson',
    '',
    group: SettingGroup.misc,
  );
  static const notificationGroupsJson = SettingKey<String>(
    'notificationGroupsJson',
    '',
    group: SettingGroup.misc,
  );
  static const notificationQueueJson = SettingKey<String>(
    'notificationQueueJson',
    '',
    group: SettingGroup.misc,
  );

  // B384 (#23/#24/#26): car voice broadcast switch and
  // user-supplied TTS / manga OCR endpoints. Keys are
  // stored only on this device and never logged.
  static const carVoiceBroadcastEnabled = SettingKey<bool>(
    'carVoiceBroadcastEnabled',
    false,
    group: SettingGroup.misc,
  );
  static const novelTtsEndpoint = SettingKey<String>(
    'novelTtsEndpoint',
    '',
    group: SettingGroup.misc,
  );
  static const novelTtsApiKey = SettingKey<String>(
    'novelTtsApiKey',
    '',
    group: SettingGroup.misc,
  );
  static const novelTtsModel = SettingKey<String>(
    'novelTtsModel',
    '',
    group: SettingGroup.misc,
  );
  static const novelTtsNarrationVoice = SettingKey<String>(
    'novelTtsNarrationVoice',
    '',
    group: SettingGroup.misc,
  );
  static const novelTtsDialogueVoice = SettingKey<String>(
    'novelTtsDialogueVoice',
    '',
    group: SettingGroup.misc,
  );
  static const mangaOcrEndpoint = SettingKey<String>(
    'mangaOcrEndpoint',
    '',
    group: SettingGroup.misc,
  );
  static const mangaOcrApiKey = SettingKey<String>(
    'mangaOcrApiKey',
    '',
    group: SettingGroup.misc,
  );
  // B387 (#15): explicit opt-in for insecure http
  // TTS/OCR endpoints (mirrors s3BackupAllowHttp).
  // Default false: http is refused until the user
  // confirms the cleartext risk in settings.
  static const novelTtsAllowHttp = SettingKey<bool>(
    'novelTtsAllowHttp',
    false,
    group: SettingGroup.misc,
  );
  static const mangaOcrAllowHttp = SettingKey<bool>(
    'mangaOcrAllowHttp',
    false,
    group: SettingGroup.misc,
  );

  static const watchGoalMinutes = SettingKey<int>(
    'watchGoalMinutes',
    60,
    group: SettingGroup.misc,
  );
  static const watchGoalEpisodes = SettingKey<int>(
    'watchGoalEpisodes',
    0,
    group: SettingGroup.misc,
  );
  static const pomodoroFocusMinutes = SettingKey<int>(
    'pomodoroFocusMinutes',
    25,
    group: SettingGroup.misc,
  );
  static const pomodoroBreakMinutes = SettingKey<int>(
    'pomodoroBreakMinutes',
    5,
    group: SettingGroup.misc,
  );
  static const pomodoroCyclesJson = SettingKey<String>(
    'pomodoroCyclesJson',
    '',
    group: SettingGroup.misc,
  );
  static const watchGoalReachedDay = SettingKey<String>(
    'watchGoalReachedDay',
    '',
    group: SettingGroup.misc,
  );
  static const sourceSpeedHistoryJson = SettingKey<String>(
    'sourceSpeedHistoryJson',
    '',
    group: SettingGroup.misc,
  );

  // B392 (#17): foreground idle minutes before an
  // unlocked privacy space relocks (0 = off).
  static const privacyIdleLockMinutes = SettingKey<int>(
    'privacyIdleLockMinutes',
    0,
    group: SettingGroup.misc,
  );
  // B392 (#18): guest-mode time limit in minutes
  // (0 = unlimited) and when the current guest session
  // started (epoch ms, 0 = not in guest mode).
  static const guestModeLimitMinutes = SettingKey<int>(
    'guestModeLimitMinutes',
    0,
    group: SettingGroup.misc,
  );
  static const guestModeStartedAtMs = SettingKey<int>(
    'guestModeStartedAtMs',
    0,
    group: SettingGroup.misc,
  );
  // B392 (#19): update notifications only ping when the
  // title/body contains one of these keywords
  // (comma/space separated; empty = no filtering).
  static const notificationKeywords = SettingKey<String>(
    'notificationKeywords',
    '',
    group: SettingGroup.misc,
  );

  // B393 (#21): lock-screen media style — button set
  // (episode/seek/minimal), artwork and album line.
  // The OS renders the lock screen; these only choose
  // what the app publishes.
  static const lockScreenControlsStyle = SettingKey<String>(
    'lockScreenControlsStyle',
    'episode',
    group: SettingGroup.player,
  );
  static const lockScreenShowArtwork = SettingKey<bool>(
    'lockScreenShowArtwork',
    true,
    group: SettingGroup.player,
  );
  static const lockScreenShowAlbum = SettingKey<bool>(
    'lockScreenShowAlbum',
    true,
    group: SettingGroup.player,
  );
  // B393 (#22): custom voice phrases JSON
  // {phrase: actionName}, wins over built-in parsing.
  static const voiceCustomPhrasesJson = SettingKey<String>(
    'voiceCustomPhrasesJson',
    '',
    group: SettingGroup.player,
  );
  // B393 (#25): double-page fit mode ('' = derive
  // from legacy mangaDoublePage, else off/auto/always).
  static const mangaDoublePageMode = SettingKey<String>(
    'mangaDoublePageMode',
    '',
    group: SettingGroup.misc,
  );
  // B393 (#26): manga progress rides the existing
  // WebDAV zone sync as a cloud bookmark.
  static const mangaCloudBookmarkEnabled = SettingKey<bool>(
    'mangaCloudBookmarkEnabled',
    true,
    group: SettingGroup.sync,
  );

  // B394 (#27): per-list collab sync state JSON
  // {listId: {url, base, sync, remote}}; address is
  // user-supplied, credentials refused at entry.
  static const listCollabJson = SettingKey<String>(
    'listCollabJson',
    '',
    group: SettingGroup.sync,
  );
  // B394 (#30): weekly watch-goal report push toggle
  // and the ISO week key last notified.
  static const watchGoalWeeklyReportEnabled = SettingKey<bool>(
    'watchGoalWeeklyReportEnabled',
    true,
    group: SettingGroup.misc,
  );
  static const watchGoalWeeklyReportLastWeek = SettingKey<String>(
    'watchGoalWeeklyReportLastWeek',
    '',
    group: SettingGroup.misc,
  );

  static final List<SettingKey<Object?>> all = [
    listCollabJson,
    watchGoalWeeklyReportEnabled,
    watchGoalWeeklyReportLastWeek,
    lockScreenControlsStyle,
    lockScreenShowArtwork,
    lockScreenShowAlbum,
    voiceCustomPhrasesJson,
    mangaDoublePageMode,
    mangaCloudBookmarkEnabled,
    privacyIdleLockMinutes,
    guestModeLimitMinutes,
    guestModeStartedAtMs,
    notificationKeywords,
    watchGoalMinutes,
    watchGoalEpisodes,
    pomodoroFocusMinutes,
    pomodoroBreakMinutes,
    pomodoroCyclesJson,
    watchGoalReachedDay,
    sourceSpeedHistoryJson,
    carVoiceBroadcastEnabled,
    novelTtsEndpoint,
    novelTtsApiKey,
    novelTtsModel,
    novelTtsNarrationVoice,
    novelTtsDialogueVoice,
    mangaOcrEndpoint,
    mangaOcrApiKey,
    novelTtsAllowHttp,
    mangaOcrAllowHttp,
    s3BackupEndpoint,
    s3BackupBucket,
    s3BackupRegion,
    s3BackupAccessKey,
    s3BackupSecretKey,
    s3BackupPrefix,
    s3BackupAllowHttp,
    dailyDigestEnabled,
    dailyDigestHour,
    dailyDigestMinute,
    dailyDigestLastDay,
    playbackDndEnabled,
    frameStepFps,
    danmakuHeatmapEnabled,
    sleepFadeEnabled,
    sleepFadeSeconds,
    privacyDisguiseEnabled,
    privacyDisguiseName,
    guestTempFavoritesJson,
    notificationGroupsJson,
    notificationQueueJson,
    restReminderEnabled,
    restReminderMinutes,
    privacySpaceJson,
    privacyRelockMinutes,
    pinAttemptStateJson,
    characterGraphShowActors,
    watchProvidersRegion,
    eyeCareEnabled,
    eyeCareSchedule,
    eyeCareStartHour,
    eyeCareEndHour,
    eyeCareWarmth,
    eyeCareDim,
    aiAssistantEntryEnabled,
    aiAssistantModel,
    aiAssistantApiKey,
    aiAssistantDeviceId,
    aiAssistantHistoryJson,
    aiAssistantConversationsJson,
    aiAssistantBaseUrl,
    aiAssistantApiFormat,
    localModelsJson,
    localModelCurrentId,
    ostPlaylistJson,
    mangaPanelMode,
    novelTtsPreset,
    novelTtsVoiceByBookJson,
    vrIpdOffset,
    vrScreenScale,
    vrBarrelDistortion,
    gyroParallaxEnabled,
    gyroSensitivity,
    lockScreenSubtitleEnabled,
    headsetKeysEnabled,
    headsetKeysJson,
    watchNotesJson,
    moodLogJson,
    moodPromptEnabled,
    subtitleOffsetsJson,
    skipLibraryTitlesJson,
    skipSubscriptionUrl,
    skipSubscriptionLastSyncMs,
    edgeSwipeEpisodeEnabled,
    skipSubscriptionUrlsJson,
    edgeSwipeSensitivity,
    offlinePackUpdateUrl,
    offlinePackUpdateAutoCheck,
    offlinePackUpdateLastCheckMs,
    birthdayAdvanceDays,
    a11yScreenReaderMode,
    gamepadBindingsJson,
    offlinePackExportStateJson,
    spoilerGuardEnabled,
    spoilerExemptJson,
    spoilerTextGuardEnabled,
    spoilerTextStrength,
    spoilerTextUseAi,
    achievementNotifiedJson,
    newsSourcesJson,
    nextEpisodePreloadEnabled,
    nextEpisodePreloadWifiOnly,
    nextEpisodePreloadHeadSeconds,
    familyMainProfileId,
    familyMirrorEnabled,
    eqPresetsJson,
    finaleReminderEnabled,
    finaleNotifiedIdsJson,
    weeklyGoalMinutes,
    watchChallengeNotifiedWeek,
    musicRecognizeToken,
    mangaColorizeEnabled,
    novelCharacterCardsJson,
    novelContinuationsJson,
    danmakuTranslateEnabled,
    danmakuTranslateTarget,
    danmakuTranslateDual,
    collectGroupsJson,
    tasteProfileAdjustJson,
    gamepadEnabled,
    shieldWordSubscriptions,
    desktopGlobalHotkeysEnabled,
    desktopGlobalHotkeyBindings,
    capsuleDockEdge,
    sentenceLoopRepeat,
    sentenceLoopGapMs,
    sentenceLoopShadow,
    dualSubtitlePosition,
    dualSubtitleScale,
    androidAutoEnabled,
    wearCompanionEnabled,
    desktopMultiWindowEnabled,
    a11yHighContrast,
    a11yReduceMotion,
    voiceControlEnabled,
    voiceControlOfflineFirst,
    lowBatteryEnabled,
    lowBatteryThreshold,
    lowBatteryDim,
    lowBatteryDanmaku,
    lowBatteryQuality,
    imageCircleSearchEnabled,
    libraryHealthStaleDays,
    watchRoomNickname,
    watchRoomRelayUrl,
    aiPlaylistsJson,
    videoWallpaperEnabled,
    videoWallpaperPath,
    videoWallpaperPowerSave,
    videoWallpaperDim,
    a11yLargeText,
    sourceSpeedRankJson,
    subtitleWordDefsJson,
    disabledRuleSourcesJson,
    badgeShareTemplate,
    autoBackupKeepCount,
    autoBackupEncrypted,
    autoBackupPassword,
    screenshotAlbumJson,
    dailyPlanFreeMinutes,
    dailyPlanDoneJson,
    sceneMomentsJson,
    mangaUpdateAlertEnabled,
    mangaUpdateAlertThreshold,
    mangaUpdateAnnouncedJson,
    novelUpdateAlertEnabled,
    searchTermCountsJson,
    danmakuQuickPhrasesJson,
    offlineModeEnabled,
    trafficMonthlyCapMb,
    globalLineHeight,
    readerFontScale,
    readerLineHeightScale,
    mangaReaderModeMemoryEnabled,
    novelLayoutPresetsJson,
    novelLayoutPresetActiveId,
    seasonReviewsJson,
    seasonReviewPromptedIdsJson,
    weeklyDigestEnabled,
    weeklyDigestJson,
    weeklyDigestLastWeek,
    birthdayReminderEnabled,
    characterFollowsJson,
    birthdayCacheJson,
    birthdayNotifiedDay,
    catchupPlanJson,
    catchupCelebratedIdsJson,
    playerGestureMapJson,
    subtitleLearningMode,
    handoffPromptSeenJson,
    playerGestureSeekSeconds,
    subtitleFontFamily,
    screenshotWatermarkEnabled,
    screenshotWatermarkShowApp,
    screenshotWatermarkShowWork,
    screenshotWatermarkShowTime,
    screenshotWatermarkCorner,
    screenshotWatermarkOpacity,
    episodeRecapCacheJson,
    aiRecapEndpoint,
    aiRecapApiKey,
    aiRecapModel,
    personFollowsJson,
    personFollowLastCheckMs,
    abandonedWinbackEnabled,
    abandonedWinbackLastMs,
    abandonedWinbackNotifiedJson,
    focusStatsJson,
    ruleSandboxKeyword,
    smartSpeedQuietRate,
    skipLearnMode,
    vocabSrsJson,
    videoFilterPreset,
    pluginCookiesJson,
    ruleVersionArchiveJson,
    searchAutoFallbackCount,
    localPosterWallEnabled,
    localPosterCacheJson,
    nasVideoServersJson,
    clipboardLinkPromptEnabled,
    clipboardLinkLastFingerprint,
    voiceEnhanceEnabled,
    subtitleOverlayEnabled,
    appIconVariant,
    mangaDoublePage,
    mangaAutoScrollSpeed,
    mangaAutoScrollContinueNextChapter,
    playbackStallFailover,
    autoSwitchRoad,
    novelHighlightsJson,
    novelVocabularyJson,
    novelPurificationRulesJson,
    novelPurificationSubsJson,
    focusModeEnabled,
    focusModeGoalMinutes,
    focusModeStartedAtMs,
    smartSpeedEnabled,
    smartSpeedIntensity,
    countdownWidgetIds,
    adaptiveQualityEnabled,
    adaptiveQualityMaxHeight,
    novelShelfTagsJson,
    coverRepairsJson,
    watchEnvCustomJson,
    watchEnvActiveId,
    headsetWiredDisconnectAction,
    headsetBluetoothDisconnectAction,
    splitScreenEnabled,
    searchZoneWeightsJson,
    downloadNightOnly,
    downloadNightStartHour,
    downloadNightEndHour,
    downloadAutoCleanWatched,
    downloadOrganizeEnabled,
    downloadOrganizeTemplate,
    storageCleanupEnabled,
    storageCleanupThresholdGb,
    storageCleanupRetentionDays,
    downloadWindowPauseOutside,
    downloadWindowStartMinute,
    downloadWindowEndMinute,
    webDavIncrementalSync,
    offlinePrefetchEnabled,
    offlinePrefetchWifiOnly,
    offlinePrefetchCapMb,
    offlinePrefetchRegistryJson,
    novelImportedFontsJson,
    novelFontFamily,

    rememberWorkSpeed,
    notificationQuietEnabled,
    notificationQuietStart,
    notificationQuietEnd,
    novelSourceOriginsJson,
    expiredSyncTokensJson,

    hAenable,
    hardwareDecoder,
    searchEnhanceEnable,
    autoUpdate,
    alwaysOntop,
    defaultPlaySpeed,
    defaultShortcutForwardPlaySpeed,
    defaultAspectRatioType,
    buttonSkipTime,
    arrowKeySkipTime,
    danmakuEnhance,
    pauseOnDanmakuEdit,
    danmakuBorder,
    danmakuBorderSize,
    danmakuOpacity,
    danmakuFontSize,
    danmakuTop,
    danmakuScroll,
    danmakuBottom,
    danmakuMassive,
    danmakuDeduplication,
    danmakuChConvert,
    danmakuArea,
    danmakuColor,
    danmakuDuration,
    danmakuLineHeight,
    danmakuTimeOffset,
    danmakuEnabledByDefault,
    danmakuBiliBiliSource,
    danmakuGamerSource,
    danmakuDanDanSource,
    danmakuFontWeight,
    danmakuFollowSpeed,
    themeMode,
    themeColor,
    privateMode,
    autoPlay,
    autoPlayNext,
    playResume,
    showPlayerError,
    oledEnhance,
    displayMode,
    enableGitProxy,
    enableBangumiProxy,
    imageAcceleration,
    bangumiAcceleration,
    enableSystemProxy,
    defaultStartupPage,
    webDavEnable,
    webDavEnableHistory,
    webDavEnableCollect,
    webDavEnableDanmakuShield,
    danmakuShieldSyncDeviceId,
    danmakuShieldSyncState,
    danmakuShieldSyncCorruptState,
    webDavURL,
    webDavUsername,
    webDavPassword,
    lowMemoryMode,
    lowMemoryPolicy,
    showWindowButton,
    useDynamicColor,
    exitBehavior,
    playerDebugMode,
    syncPlayEndPoint,
    syncPlayUserName,
    androidEnableOpenSLES,
    androidVideoRenderer,
    androidAutoEnterPIP,
    pipInAppMode,
    pipHideInOtherZones,
    pipMuteWhenHidden,
    pipAutoSystemOnLeave,
    pipTheme,
    pipControlMode,
    pipControlsOpacity,
    pipAutoHideSeconds,
    pipSeekSeconds,
    pipDoubleTapAction,
    pipSideGestures,
    pipHaptics,
    pipAnimations,
    pipDefaultSize,
    pipCatStyle,
    pipCatImages,
    pipOffsetX,
    pipOffsetY,
    pipScale,
    defaultSuperResolutionMode,
    disableSuperResolutionWarning,
    playerDisableAnimations,
    playerLogLevel,
    timelineNotShowAbandonedBangumis,
    timelineNotShowWatchedBangumis,
    timelineOnlyShowWatchingBangumis,
    useSystemFont,
    forceAdBlocker,
    backgroundPlayback,
    proxyEnable,
    proxyConfigured,
    proxyUrl,
    proxyTestUrl,
    showRating,
    defaultCollectLayout,
    downloadParallelEpisodes,
    downloadParallelSegments,
    downloadDanmaku,
    downloadDirectory,
    downloadDirectoryBookmark,
    downloadDirectoryHistory,
    shortcutDialogShown,
    onboardingCompleted,
    bangumiSyncEnable,
    bangumiAccessToken,
    bangumiAccountProfiles,
    bangumiCurrentAccountId,
    bangumiSyncPriority,
    bangumiImmediateSyncToastEnable,
    brightnessVolumeGesture,
    historySyncDeviceId,
    historySyncSequence,
    historySyncSnapshotInitialized,
    playerControllerLayerDisappearTime,
    defaultVolume,
    playerMuted,
    notificationInboxJson,
    autoSyncEnabled,
    autoSyncIntervalHours,
    autoSyncLastMs,
    cloudBackupEnabled,
    cloudBackupPassword,
    lastCloudBackupMs,
    notifyDownloadFinished,
    wifiOnlyDownloads,
    downloadRateLimitKbps,
    favoriteTagsJson,
    calendarConflictThreshold,
    autoArchiveFinished,
    autoArchiveLastMs,
    cacheCapMb,
    historyRetentionDays,
    novelReadingStatsJson,
    eyeCareLevel,
    resumePromptEnabled,
    resumePromptDismissedKey,
    resumePromptDismissedMs,
    subtitleFontScale,
    subtitleColorPreset,
    subtitleOutline,
    subtitleBackground,
    subtitleBottomPadding,
    filmSourceOrderJson,
    anilistAccessToken,
    anilistLinksJson,
    userLocalRatingsJson,
    novelLineHeight,
    novelParagraphSpacing,
    homeSectionsJson,
    localVideoLibraryJson,
    syncRollbackJson,
    appLockGraceMinutes,
    trafficStatsJson,
    tvBigScreenMode,
    dlnaServerEnabled,
    dlnaReceiverEnabled,
    frameInterpMode,
    hdrToneMapMode,
    hdrTargetPeakNits,
    audioVisualizerEnabled,
    audioVisualizerStyle,
    customSubtitleSourceUrl,
    mangaEnhanceMode,
    mangaEnhanceStrength,
    novelTtsSleepMode,
    themeCoverRadius,
    themeDensityLevel,
    themeBackgroundTone,
    // B379 （高6): registry completion — every defined
    // key is listed here; byGroup() (player/danmaku
    // reset, webdav reset) filters this list, so an
    // unlisted key silently escaped its group's reset.
    danmakuAppId,
    danmakuAppKey,
    danmakuLocalSentJson,
    tmdbApiKey,
    tmdbMatchCache,
    onlineSubtitleApiKey,
    glassEffectLevel,
    userListsJson,
    bangumiNotesJson,
    playbackMode,
    bufferProfile,
    defaultOpSkipSeconds,
    defaultEdSkipSeconds,
    skipMemoryJson,
    roadPreferenceJson,
    weeklyGoalEpisodes,
    collectStaleDays,
    collectStaleWantedDays,
    localPosterCustomSourceUrl,
    downloadTranscodeEnabled,
    downloadTranscodeHeight,
    downloadTranscodeBitrateKbps,
    downloadTranscodeCodec,
    downloadTranscodeQueueJson,
    backupRotationKeepCount,
    cardStyle,
    mangaFavoritesJson,
    mangaProgressJson,
    novelFavoritesJson,
    novelProgressJson,
    notifyAnimeUpdates,
    notifyNovelUpdates,
    notifyFilmUpdates,
    notifyKnownAnimeJson,
    notifyKnownNovelJson,
    notifyKnownFilmJson,
    notifyLastCheckMs,
    novelSearchHistoryJson,
    novelBookmarksJson,
    novelTtsRate,
    novelTtsPitch,
    novelTtsVoice,
    novelTtsRateByBookJson,
    novelTtsMultiVoice,
    novelInstalledSourcesJson,
    novelRssSourcesJson,
    novelLoginInfoJson,
    novelSourceVarsJson,
    novelCookieJarJson,
    novelActiveSource,
    videoInstalledSourcesJson,
    videoRepositoriesJson,
    videoSourceHealthJson,
    novelUpdateCheckJson,
    filmHomeSourceJson,
    filmSourceSpeedJson,
    filmPlaybackSourceId,
    filmDiscoverSourceId,
    zoneSwitcherStyle,
    zoneOrderCsv,
    appLanguage,
    announcementDismissedId,
    novelReaderTheme,
    animeFeatureInstallsJson,
    animeFeatureReposJson,
    animeBgmSyncedJson,
    animeUpdateCheckJson,
    animeDanmakuPrefsJson,
    mangaFeatureInstallsJson,
    mangaFeatureReposJson,
    mangaReaderFilter,
    filmFeatureInstallsJson,
    filmFeatureReposJson,
    filmLineSpeedJson,
    filmLinePinsJson,
    filmUpdateCheckJson,
    videoTvmazeCoverCacheJson,
    tvmazeCalendarShowIdsJson,
    filmSourceHistoryJson,
    videoTmdbEnrichCacheJson,
    videoTmdbPosterCacheJson,
    filmTmdbOverseas,
    filmTmdbSessionId,
    filmTmdbAccountId,
    filmTmdbUsername,
    filmBangumiUsername,
    profileDisplayName,
    githubAccessToken,
    githubUsername,
    githubAvatarUrl,
    githubSyncRepo,
    githubLastKnownExportedAt,
    githubLastSyncAt,
    videoBangumiFilmCacheJson,
    videoTmdbEpisodeNamesCacheJson,
    videoSourcePosterCacheJson,
    videoSkipIntroSeconds,
    videoSkipOutroSeconds,
    videoDefaultSpeed,
    videoDanmakuEnabled,
    videoFavoriteStampsJson,
    novelFeatureInstallsJson,
    novelFeatureReposJson,
    novelLocalBooksJson,
    novelDeadSourceIds,
    novelAutoDeleteDeadSources,
    novelDeadStrikeCounts,
    novelPinnedSourceIds,
    novelFontSize,
    mangaReaderMode,
    mangaReaderModeByWorkJson,
    mangaSourceHealthJson,
    mangaCustomHeadersJson,
    hotfixAutoCheck,
    hotfixManifestUrl,
    gapSandboxHostsJson,
    gapSandboxStrict,
    gapRequestRecorderEnabled,
    gapPreDownloadEnabled,
    gapHealthPatrolEnabled,
    gapCrashLogText,
    mcpEnabled,
    mcpToken,
    mcpPort,
    featureLayoutJson,
    wanshuEnabled,
    mangaDisabledSourceIds,
    mangaAiAdaptLastJson,
    mangaTapToTurn,
    mangaReverseTap,
    mangaPageAnimation,
    mangaShowPageNumber,
    mangaKeepScreenOn,
    mangaAutoTrim,
    mangaAutoPageSeconds,
    mangaAllowSuggestive,
    mangaHistoryRailCount,
    mangaGridColumns,
    mangaImageQuality,
    mangaActiveSource,
    mangaJsSourcesJson,
    mangaSourceRepos,
    mangaPinnedSourceIds,
    mangaCabinetsJson,
    novelCabinetsJson,
    mangaAccountSessionsJson,
    mangaCrossSearchSourceIds,
    novelCrossSearchSourceIds,
    mangaJsDataJson,
    mangaEngineKind,
    mangaJsCookiesJson,
    mangaPopularSnapshotsJson,
    mangaRatingsJson,
    mangaPinnedJson,
    mangaKnownChaptersJson,
    mangaReadingStatsJson,
    mangaSearchHistoryJson,
    mangaCategorySort,
    mangaCategoryStatusFilter,
    mangaRequestLogEnabled,
    textScaleFactor,
    customFontName,
    customFontFamily,
    customFontSerial,
    startTabIndex,
    navTabsV2Migrated,
    ruleRepositoryUrl,
    navTabsV3Migrated,
    scheduledDark,
    pinLockHash,
    perAnimePlayJson,
    titleFilterJson,
    savedAnimeSearchesJson,
    smoothMode,
    glassLevelBackup,
    mangaReaderDim,
    readerChromeHideSeconds,
    webDavSyncRootMigrated,
    audioEqJson,
    videoBookmarksJson,
    playQueueJson,
    doubleTapAction,
    zoneSyncStateJson,
    syncConflictsJson,
    appLockEnabled,
    guestMode,
    autoBackupEnabled,
    autoBackupIntervalDays,
    lastAutoBackupMs,
  ];

  static List<SettingKey<Object?>> byGroup(SettingGroup group) {
    return [
      for (final key in all)
        if (key.group == group) key,
    ];
  }

  SettingsKeys._();
}

// Historical Hive key names used by settings created before the typed registry.
// Keep these strings stable so existing users keep their saved settings.
// New settings do not need to be added here unless they intentionally reuse an
// existing persisted key.
class _SettingBoxKey {
  static const String hAenable = 'hAenable',
      hardwareDecoder = 'hardwareDecoder',
      searchEnhanceEnable = 'searchEnhanceEnable',
      autoUpdate = 'autoUpdate',
      alwaysOntop = 'alwaysOntop',
      defaultPlaySpeed = 'defaultPlaySpeed',
      defaultShortcutForwardPlaySpeed = 'defaultShortcutForwardPlaySpeed',
      defaultAspectRatioType = 'defaultAspectRatioType',
      buttonSkipTime = 'buttonSkipTime',
      arrowKeySkipTime = 'arrowKeySkipTime',
      danmakuEnhance = 'danmakuEnhance',
      danmakuBorder = 'danmakuBorder',
      danmakuBorderSize = 'danmakuBorderSize',
      danmakuOpacity = 'danmakuOpacity',
      danmakuFontSize = 'danmakuFontSize',
      danmakuTop = 'danmakuTop',
      danmakuScroll = 'danmakuScroll',
      danmakuBottom = 'danmakuBottom',
      danmakuMassive = 'danmakuMassive',
      danmakuDeduplication = 'danmakuDeduplication',
      danmakuArea = 'danmakuArea',
      danmakuColor = 'danmakuColor',
      danmakuDuration = 'danmakuDuration',
      danmakuLineHeight = 'danmakuLineHeight',
      danmakuTimeOffset = 'danmakuTimeOffset',
      danmakuEnabledByDefault = 'danmakuEnabledByDefault',
      danmakuBiliBiliSource = 'danmakuBiliBiliSource',
      danmakuGamerSource = 'danmakuGamerSource',
      danmakuDanDanSource = 'danmakuDanDanSource',
      danmakuFontWeight = 'danmakuFontWeight',
      danmakuFollowSpeed = 'danmakuFollowSpeed',
      themeMode = 'themeMode',
      themeColor = 'themeColor',
      privateMode = 'privateMode',
      autoPlay = 'autoPlay',
      autoPlayNext = 'autoPlayNext',
      playResume = 'playResume',
      showPlayerError = 'showPlayerError',
      oledEnhance = 'oledEnhance',
      displayMode = 'displayMode',
      enableGitProxy = 'enableGitProxy',
      enableBangumiProxy = 'enableBangumiProxy',
      enableSystemProxy = 'enableSystemProxy',
      defaultStartupPage = 'defaultStartupPage',
      webDavEnable = 'webDavEnable',
      webDavEnableHistory = 'webDavEnableHistory',
      webDavEnableCollect = 'webDavEnableCollect',
      webDavURL = 'webDavURL',
      webDavUsername = 'webDavUsername',
      webDavPassword = 'webDavPasswd',
      lowMemoryMode = 'lowMemoryMode',
      showWindowButton = 'showWindowButton',
      useDynamicColor = 'useDynamicColor',
      exitBehavior = 'exitBehavior',
      playerDebugMode = 'playerDebugMode',
      syncPlayEndPoint = 'syncPlayEndPoint',
      androidEnableOpenSLES = 'androidEnableOpenSLES',
      androidVideoRenderer = 'androidVideoRenderer',
      androidAutoEnterPIP = 'androidAutoEnterPIP',
      pipInAppMode = 'pipInAppMode',
      pipHideInOtherZones = 'pipHideInOtherZones',
      pipMuteWhenHidden = 'pipMuteWhenHidden',
      pipAutoSystemOnLeave = 'pipAutoSystemOnLeave',
      pipTheme = 'pipTheme',
      pipControlMode = 'pipControlMode',
      pipControlsOpacity = 'pipControlsOpacity',
      pipAutoHideSeconds = 'pipAutoHideSeconds',
      pipSeekSeconds = 'pipSeekSeconds',
      pipDoubleTapAction = 'pipDoubleTapAction',
      pipSideGestures = 'pipSideGestures',
      pipHaptics = 'pipHaptics',
      pipAnimations = 'pipAnimations',
      pipDefaultSize = 'pipDefaultSize',
      pipCatStyle = 'pipCatStyle',
      pipCatImages = 'pipCatImages',
      pipOffsetX = 'pipOffsetX',
      pipOffsetY = 'pipOffsetY',
      pipScale = 'pipScale',
      defaultSuperResolutionMode = 'defaultSuperResolutionType',
      disableSuperResolutionWarning = 'superResolutionWarn',
      playerDisableAnimations = 'playerDisableAnimations',
      playerLogLevel = 'playerLogLevel',
      timelineNotShowAbandonedBangumis = 'timelineNotShowAbandonedBangumis',
      timelineNotShowWatchedBangumis = 'timelineNotShowWatchedBangumis',
      timelineOnlyShowWatchingBangumis = 'timelineOnlyShowWatchingBangumis',
      useSystemFont = 'useSystemFont',
      forceAdBlocker = 'forceAdBlocker',
      backgroundPlayback = 'backgroundPlayback',
      proxyEnable = 'proxyEnable',
      proxyConfigured = 'proxyConfigured',
      proxyUrl = 'proxyUrl',
      proxyTestUrl = 'proxyTestUrl',
      showRating = 'showRating',
      downloadParallelEpisodes = 'downloadParallelEpisodes',
      downloadParallelSegments = 'downloadParallelSegments',
      downloadDanmaku = 'downloadDanmaku',
      downloadDirectory = 'downloadDirectory',
      shortcutDialogShown = 'shortcutDialogShown',
      bangumiSyncEnable = 'bangumiSyncEnable',
      bangumiAccessToken = 'bangumiAccessToken',
      bangumiSyncPriority = 'bangumiSyncPriority',
      bangumiImmediateSyncToastEnable = 'bangumiImmediateSyncToastEnable',
      brightnessVolumeGesture = 'brightnessVolumeGesture',
      historySyncDeviceId = 'historySyncDeviceId',
      historySyncSequence = 'historySyncSequence',
      historySyncSnapshotInitialized = 'historySyncSnapshotInitialized';
}
