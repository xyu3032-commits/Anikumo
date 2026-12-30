import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/discover/achievements_page.dart';
import 'package:anikumo/pages/discover/ai_assistant_page.dart';
import 'package:anikumo/pages/discover/ai_playlist_page.dart';
import 'package:anikumo/pages/discover/annual_report_page.dart';
import 'package:anikumo/pages/discover/catchup_plan_page.dart';
import 'package:anikumo/pages/discover/daily_plan_page.dart';
import 'package:anikumo/pages/discover/scene_moments_page.dart';
import 'package:anikumo/pages/discover/abandoned_winback_page.dart';
import 'package:anikumo/pages/discover/rating_prediction_page.dart';
import 'package:anikumo/pages/discover/season_review_page.dart';
import 'package:anikumo/pages/discover/series_page.dart';
import 'package:anikumo/pages/discover/season_guide_page.dart';
import 'package:anikumo/pages/discover/weekly_digest_page.dart';
import 'package:anikumo/pages/search/quote_search_page.dart';
import 'package:anikumo/pages/social/birthday_page.dart';
import 'package:anikumo/pages/discover/video_wallpaper_page.dart';
import 'package:anikumo/pages/discover/coming_page.dart';
import 'package:anikumo/pages/discover/cross_favorites_page.dart';
import 'package:anikumo/pages/discover/collect_insights_page.dart';
import 'package:anikumo/pages/discover/cross_zone_continue_page.dart';
import 'package:anikumo/pages/discover/cross_ranks_page.dart';
import 'package:anikumo/pages/discover/daily_page.dart';
import 'package:anikumo/pages/discover/discover_page.dart';
import 'package:anikumo/pages/discover/moments_page.dart';
import 'package:anikumo/pages/discover/my_lists_page.dart';
import 'package:anikumo/pages/discover/news_page.dart';
import 'package:anikumo/pages/discover/notes_page.dart';
import 'package:anikumo/pages/discover/random_episode_page.dart';
import 'package:anikumo/pages/discover/random_page.dart';
import 'package:anikumo/pages/discover/rank_page.dart';
import 'package:anikumo/pages/discover/report_page.dart';
import 'package:anikumo/pages/discover/similar_page.dart';
import 'package:anikumo/pages/discover/today_page.dart';
import 'package:anikumo/pages/discover/updates_page.dart';
import 'package:anikumo/pages/discover/watch_stats_page.dart';
import 'package:anikumo/pages/discover/watch_heatmap_page.dart';
import 'package:anikumo/pages/discover/mood_diary_page.dart';
import 'package:anikumo/pages/discover/privacy_space_page.dart';
import 'package:anikumo/pages/discover/car_mode_page.dart';
import 'package:anikumo/pages/discover/migration_page.dart';

final discoverModule = createModule(
  path: '/discover',
  register: (c) {
    c
      ..route(
        '/',
        transition: TransitionType.none,
        child: (context, state) => const DiscoverPage(),
      )
      // Hub zone pages （内容发现 / 我的时光 / 工具箱 entries).
      ..route('/rank', child: (context, state) => const RankPage())
      ..route('/today', child: (context, state) => const TodayPage())
      ..route('/daily', child: (context, state) => const DailyPage())
      ..route('/updates', child: (context, state) => const UpdatesPage())
      ..route('/similar', child: (context, state) => const SimilarPage())
      ..route('/coming', child: (context, state) => const ComingPage())
      ..route('/random', child: (context, state) => const RandomPage())
      ..route(
        '/random-episode',
        child: (context, state) => const RandomEpisodePage(),
      )
      // Batch 316: AI recommendation assistant.
      ..route(
        '/ai-assistant',
        child: (context, state) => const AiAssistantPage(),
      )
      // Batch 336 (#35): AI playlist generator.
      ..route('/ai-playlist', child: (context, state) => const AiPlaylistPage())
      ..route('/my-lists', child: (context, state) => const MyListsPage())
      // B359 (#43): launcher shortcut target (continue watching).
      ..route(
        '/cross-continue',
        child: (context, state) => const CrossZoneContinuePage(),
      )
      ..route('/watch-stats', child: (context, state) => const WatchStatsPage())
      // B372 (#24/#25/#27): heatmap / mood diary / privacy.
      ..route(
        '/watch-heatmap',
        child: (context, state) => const WatchHeatmapPage(),
      )
      ..route('/mood-diary', child: (context, state) => const MoodDiaryPage())
      ..route(
        '/privacy-space',
        child: (context, state) => const PrivacySpacePage(),
      )
      // B373 (#30/#33): car big-button mode / migration.
      ..route('/car-mode', child: (context, state) => const CarModePage())
      ..route('/migration', child: (context, state) => const MigrationPage())
      ..route('/report', child: (context, state) => const ReportPage())
      // B337 (#38): cross-zone annual report.
      ..route(
        '/annual-report',
        child: (context, state) => const AnnualReportPage(),
      )
      // B355 (#25-28): weekly digest / quote search /
      // birthdays / catch-up plan.
      ..route(
        '/weekly-digest',
        child: (context, state) => const WeeklyDigestPage(),
      )
      ..route(
        '/quote-search',
        child: (context, state) => const QuoteSearchPage(),
      )
      ..route('/birthdays', child: (context, state) => const BirthdayPage())
      ..route(
        '/catchup-plan',
        child: (context, state) => const CatchupPlanPage(),
      )
      // B361 (#49-50): daily plan / scene moments.
      ..route('/daily-plan', child: (context, state) => const DailyPlanPage())
      ..route(
        '/scene-moments',
        child: (context, state) => const SceneMomentsPage(),
      )
      // B364 (#63): AI season reviews.
      ..route(
        '/season-review',
        child: (context, state) => const SeasonReviewPage(),
      )
      // B370 (#16-18): series groups / season guide.
      ..route('/series', child: (context, state) => const SeriesPage())
      ..route(
        '/season-guide',
        child: (context, state) => const SeasonGuidePage(),
      )
      // B365 (#66/#67): rating prediction / win-back.
      ..route(
        '/rating-prediction',
        child: (context, state) => const RatingPredictionPage(),
      )
      ..route(
        '/abandoned-winback',
        child: (context, state) => const AbandonedWinbackPage(),
      )
      // B337 (#37): in-app video wallpaper settings.
      ..route(
        '/video-wallpaper',
        child: (context, state) => const VideoWallpaperPage(),
      )
      ..route(
        '/achievements',
        child: (context, state) => const AchievementsPage(),
      )
      ..route('/notes', child: (context, state) => const NotesPage())
      // Batch 326 (#15): user-subscribed RSS/Atom news.
      ..route('/news', child: (context, state) => const NewsPage())
      // Batch 275 (#43): cross-zone favorites overview.
      ..route(
        '/cross-favorites',
        child: (context, state) => const CrossFavoritesPage(),
      )
      // B381 (#6-#10): collect insights.
      ..route(
        '/collect-insights',
        child: (context, state) => const CollectInsightsPage(),
      )
      // Batch 276 (#58): cross-zone hot chart.
      ..route(
        '/cross-ranks',
        child: (context, state) => const CrossRanksPage(),
      );
    // Batch 55: /glass, /card-style and /backup moved with
    // the toolbox into Settings (/settings/toolbox/*).
  },
);

/// Batch 37: the 时光 tab module (split out of discover).
final momentsModule = createModule(
  path: '/moments',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const MomentsPage(),
    );
  },
);
