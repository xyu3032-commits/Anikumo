import 'package:flutter/material.dart';

import 'package:anikumo/navigation.dart';
import 'package:anikumo/pages/settings/dlna_receiver_page.dart';
import 'package:anikumo/services/dlna/dlna_renderer.dart';
import 'package:anikumo/services/dlna/dlna_renderer_server.dart';
import 'package:anikumo/services/dlna/dlna_server.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B379: DLNA startup restore.
///
/// The DLNA server / cast-receiver switches persist, but
/// the services themselves only came back when the user
/// opened the settings section that owned the switches —
/// after an app restart a TV could no longer find this
/// device (and senders could no longer push to it) until
/// someone visited that page. [restoreDlnaOnStartup] is
/// called once from main() after storage init and brings
/// back whichever services were left on.
///
/// A failed start keeps the switch on (unlike the settings
/// toggle, which flips it off with a toast): a transient
/// startup failure — port momentarily taken, network not
/// up yet — must not silently erase the user's choice.
/// The settings section retries the sync when opened, and
/// its status tile says the service is not running.
Future<void>? _restoreInFlight;

Future<void> restoreDlnaOnStartup() {
  return _restoreInFlight ??= _restore().whenComplete(() {
    _restoreInFlight = null;
  });
}

Future<void> _restore() async {
  final jobs = <Future<void>>[];
  if (readSettingOrDefault(SettingsKeys.dlnaServerEnabled) &&
      !DlnaServer.instance.isRunning) {
    jobs.add(_startServer());
  }
  if (readSettingOrDefault(SettingsKeys.dlnaReceiverEnabled) &&
      !DlnaRendererServer.instance.isRunning) {
    installDlnaReceiverHook();
    jobs.add(_startReceiver());
  }
  await Future.wait(jobs);
}

Future<void> _startServer() async {
  try {
    final ok = await DlnaServer.instance.start();
    if (!ok) {
      debugPrint('DLNA server restore failed; switch left on');
    }
  } catch (e) {
    debugPrint('DLNA server restore error: $e');
  }
}

Future<void> _startReceiver() async {
  try {
    final ok = await DlnaRendererServer.instance.start();
    if (!ok) {
      debugPrint('DLNA receiver restore failed; switch left on');
    }
  } catch (e) {
    debugPrint('DLNA receiver restore error: $e');
  }
}

bool _receiverHookInstalled = false;
bool _receiverPageOpen = false;

/// One app-wide subscription: when a sender pushes a URI
/// while the receiver is on, open the receiver page
/// (once). Shared by startup restore and the settings
/// toggle so the page can never be pushed twice.
void installDlnaReceiverHook() {
  if (_receiverHookInstalled) return;
  _receiverHookInstalled = true;
  DlnaRendererServer.instance.commands.listen((command) {
    if (command.action != DlnaRendererAction.setUri) return;
    if (_receiverPageOpen) return;
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    _receiverPageOpen = true;
    navigator
        .push(MaterialPageRoute<void>(builder: (_) => const DlnaReceiverPage()))
        .whenComplete(() => _receiverPageOpen = false);
  });
}
