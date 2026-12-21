import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/pages/collect/collect_page.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/pages/collect/library_health_page.dart';

final collectModule = createModule(
  path: '/collect',
  register: (c) {
    // B335 (#33): library health audit.
    c.route('/health', child: (context, state) => const LibraryHealthPage());
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) =>
          CollectPage(controller: inject<CollectController>()),
    );
  },
);
