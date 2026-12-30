import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/services/hub/command_registry.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// 命令面板： type a few characters, jump straight to a feature.
/// Matching is pure (see command_registry); this widget is only the
/// sheet, the search field and the result list.
Future<void> showCommandPalette(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      var query = '';
      return StatefulBuilder(
        builder: (context, setSheetState) {
          // B376: guest mode hides personal entries here
          // too, not only on the pages themselves.
          // B383 (#18): a disguised privacy entry also
          // disappears from command search.
          final disguised =
              readSettingOrDefault(SettingsKeys.privacyDisguiseEnabled);
          final results = matchCommands(
            query,
            [
              for (final c in hubCommands)
                if (!disguised || c.route != '/tab/discover/privacy-space')
                  c,
            ],
            PrivacyGate.guestMode,
          );
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final screenHeight = MediaQuery.sizeOf(context).height;
          // B378: 0.62 of the screen plus the keyboard
          // inset overflowed / hid the field; cap the
          // sheet to the space actually above the keys.
          final available = screenHeight - keyboard - 24;
          return Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: SizedBox(
              height: available < screenHeight * 0.62
                  ? (available < 0 ? 0 : available)
                  : screenHeight * 0.62,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: S.t('输入功能名，如 备份 / 排行 / 弹幕'),
                        prefixIcon: Icon(AnikumoIcons.search_rounded),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) => setSheetState(() => query = value),
                    ),
                  ),
                  Expanded(
                    child: results.isEmpty
                        ? Center(child: Text(S.t('没有匹配的功能')))
                        : ListView.builder(
                            itemCount: results.length,
                            itemBuilder: (context, index) {
                              final command = results[index];
                              return ListTile(
                                leading: const Icon(
                                  AnikumoIcons.arrow_forward_rounded,
                                ),
                                title: Text(S.t(command.title)),
                                onTap: () {
                                  Navigator.of(sheetContext).pop();
                                  context.pushNamed(command.route);
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
