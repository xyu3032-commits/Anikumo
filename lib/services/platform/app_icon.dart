import 'dart:io';

import 'package:flutter/services.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 298 (#19): launcher icon switching. Android
/// activity-alias components carry the variants (see
/// AndroidManifest); the native side toggles which alias
/// is enabled through the `com.anikumo.app/app_icon`
/// channel. The main activity itself never gets disabled,
/// so deep links and share intents keep landing. iOS has
/// no alternate-icon set in this project, so the entry
/// is Android-only.

class AppIconVariant {
  const AppIconVariant({
    required this.id,
    required this.label,
    required this.backgroundArgb,
  });

  /// Stored in settings and sent over the channel.
  final String id;

  /// Chinese source string; run through S.t at display.
  final String label;

  /// Adaptive-icon background, mirrored in
  /// res/values/colors.xml for the settings preview.
  final int backgroundArgb;
}

const List<AppIconVariant> kAppIconVariants = [
  AppIconVariant(id: 'default', label: '紫夜', backgroundArgb: 0xFF2B1854),
  AppIconVariant(id: 'sand', label: '暖沙', backgroundArgb: 0xFF8A6D4F),
  AppIconVariant(id: 'teal', label: '青碧', backgroundArgb: 0xFF0E5A56),
  AppIconVariant(id: 'crimson', label: '绯红', backgroundArgb: 0xFF7E1F2E),
  AppIconVariant(id: 'ink', label: '墨黑', backgroundArgb: 0xFF111318),
  AppIconVariant(id: 'sakura', label: '樱粉', backgroundArgb: 0xFF8E3A5B),
];

/// Resolves a stored/unknown id to a known variant,
/// falling back to the default. Pure — unit-tested.
AppIconVariant appIconVariantById(String? id) {
  for (final variant in kAppIconVariants) {
    if (variant.id == id) return variant;
  }
  return kAppIconVariants.first;
}

abstract final class AppIcon {
  static const MethodChannel _channel =
      MethodChannel('com.anikumo.app/app_icon');

  static bool get supported => Platform.isAndroid;

  static String get storedVariantId {
    try {
      return appIconVariantById(
        GStorage.getSetting(SettingsKeys.appIconVariant),
      ).id;
    } catch (_) {
      return 'default';
    }
  }

  /// The variant the launcher currently shows, asked
  /// from the native component states. Falls back to
  /// the stored choice when the channel is unreachable.
  static Future<String> currentVariantId() async {
    if (!supported) return storedVariantId;
    try {
      final id = await _channel.invokeMethod<String>('getCurrentIcon');
      return appIconVariantById(id).id;
    } catch (e) {
      AnikumoLogger().w('AppIcon: current icon query failed', error: e);
      return storedVariantId;
    }
  }

  /// Switches the launcher icon. Returns true when the
  /// native side applied it. B375 (#7): the choice is
  /// persisted only on success — persisting first left
  /// the stored variant claiming an icon the launcher
  /// never showed after a failed switch (the native
  /// side rolls back to the previous alias).
  static Future<bool> setVariant(String id) async {
    final variant = appIconVariantById(id);
    if (!supported) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'setIcon',
        {'variant': variant.id},
      );
      if (ok != true) return false;
      try {
        await GStorage.putSetting(SettingsKeys.appIconVariant, variant.id);
      } catch (e) {
        // The icon did switch; currentVariantId reads
        // the native state, so a stale stored value only
        // affects the pre-query placeholder.
        AnikumoLogger().w('AppIcon: persist variant failed', error: e);
      }
      return true;
    } catch (e) {
      AnikumoLogger().w('AppIcon: set icon failed', error: e);
      return false;
    }
  }
}
