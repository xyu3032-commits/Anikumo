import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/discover/taste_profile_page.dart';
import 'package:anikumo/pages/insights/traffic_stats_page.dart';
import 'package:anikumo/pages/insights/broadcast_countdown_page.dart';
import 'package:anikumo/pages/insights/watch_calendar_page.dart';
import 'package:anikumo/pages/insights/watch_notes_page.dart';
import 'package:anikumo/pages/insights/web_remote_page.dart';

/// Batch 304 (#9/#12): watch calendar + traffic usage.
final insightsModule = createModule(
  path: '/insights',
  register: (c) {
    c.route('/calendar', child: (context, state) => const WatchCalendarPage());
    c.route('/countdown',
        child: (context, state) => const BroadcastCountdownPage());
    c.route('/traffic', child: (context, state) => const TrafficStatsPage());
    c.route('/taste', child: (context, state) => const TasteProfilePage());
    c.route('/notes', child: (context, state) => const WatchNotesPage());
    c.route('/remote', child: (context, state) => const WebRemotePage());
  },
);
