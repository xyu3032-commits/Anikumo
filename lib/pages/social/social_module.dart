import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/pages/social/friends_page.dart';
import 'package:anikumo/pages/social/person_follows_page.dart';
import 'package:anikumo/pages/social/watch_room_page.dart';

/// Batch 303 (#7/#8): friends activity + followed
/// persons routes.
final socialModule = createModule(
  path: '/social',
  register: (c) {
    c.route('/friends', child: (context, state) => const FriendsPage());
    // B335 (#34): watch-together room.
    c.route('/watch-room', child: (context, state) => const WatchRoomPage());
    c.route('/follows', child: (context, state) => const PersonFollowsPage());
  },
);
