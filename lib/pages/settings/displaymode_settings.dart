import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';

import 'package:anikumo/bean/settings/settings_list.dart';
import 'package:anikumo/bean/settings/settings_detail_scaffold.dart';
import 'package:anikumo/bean/widget/loading_indicator.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';

class SetDisplayMode extends StatefulWidget {
  const SetDisplayMode({super.key});

  @override
  State<SetDisplayMode> createState() => _SetDisplayModeState();
}

class _SetDisplayModeState extends State<SetDisplayMode> {
  List<DisplayMode> modes = <DisplayMode>[];
  DisplayMode? active;
  DisplayMode? preferred;

  @override
  void initState() {
    super.initState();
    init();
  }

  /// B379 （中）: read-only refresh. This used to also
  /// WRITE the platform's current preferred mode back
  /// into the stored setting, racing init(): whichever
  /// landed last won, so merely opening the page could
  /// overwrite the user's saved choice with auto.
  Future<void> fetchAll() async {
    final nextPreferred = await FlutterDisplayMode.preferred;
    final nextActive = await FlutterDisplayMode.active;
    if (!mounted) return;
    setState(() {
      preferred = nextPreferred;
      active = nextActive;
    });
  }

  Future<void> init() async {
    try {
      modes = await FlutterDisplayMode.supported;
    } on PlatformException catch (_) {}
    final res = getDisplayModeType(modes);
    // A stored mode the panel no longer offers (or an
    // empty supported list) falls back to auto instead
    // of throwing in firstWhere.
    preferred = modes.firstWhere(
      (el) => el == res,
      orElse: () => DisplayMode.auto,
    );
    await FlutterDisplayMode.setPreferredMode(preferred!);
    if (!mounted) return;
    setState(() {});
    SchedulerBinding.instance.addPostFrameCallback((_) {
      fetchAll();
    });
  }

  DisplayMode getDisplayModeType(List<DisplayMode> modes) {
    final value = GStorage.getSetting(SettingsKeys.displayMode);
    if (value == null) return DisplayMode.auto;
    return modes.firstWhere(
      (e) => e.toString() == value,
      orElse: () => DisplayMode.auto,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: Text(S.t('屏幕帧率设置')),
      body: (modes.isEmpty)
          ? const LoadingIndicator()
          : SettingsList(
              sections: [
                SettingsRadioSection<DisplayMode>(
                  title: Text(S.t('没有生效? 重启app试试')),
                  groupValue: preferred,
                  onChanged: (DisplayMode? newMode) async {
                    if (newMode == null) return;
                    // Only an explicit pick writes the
                    // stored setting (B379).
                    await GStorage.putSetting(
                      SettingsKeys.displayMode,
                      newMode.toString(),
                    );
                    await FlutterDisplayMode.setPreferredMode(newMode);
                    await Future<dynamic>.delayed(
                      const Duration(milliseconds: 100),
                    );
                    await fetchAll();
                  },
                  tiles: modes
                      .map((e) => SettingsTile<DisplayMode>.radioTile(
                            radioValue: e,
                            title: e == DisplayMode.auto
                                ? Text(S.t('自动'))
                                : Text('$e${e == active ? S.t('  [系统]') : ''}'),
                          ))
                      .toList(),
                ),
              ],
            ),
    );
  }
}
