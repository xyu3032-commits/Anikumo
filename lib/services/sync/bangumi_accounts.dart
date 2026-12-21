import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:anikumo/services/storage/storage.dart';

/// Batch 324 (#10): multiple Bangumi accounts.
///
/// Profiles live in one settings JSON string (same storage
/// as the existing single token — Hive settings box). The
/// *current* account's token is mirrored into
/// [SettingsKeys.bangumiAccessToken], which is the only key
/// BangumiSyncService reads, so sync always uses the
/// current account with no sync-service changes. Tokens
/// never enter logs or exports.
class BangumiAccountProfile {
  const BangumiAccountProfile({
    required this.id,
    required this.label,
    required this.token,
  });

  final String id;

  /// Display name (username once verified, else user label).
  final String label;
  final String token;

  BangumiAccountProfile copyWith({String? label, String? token}) =>
      BangumiAccountProfile(
        id: id,
        label: label ?? this.label,
        token: token ?? this.token,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'token': token,
      };

  static BangumiAccountProfile? fromJson(Map<dynamic, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final token = json['token']?.toString() ?? '';
    if (id.isEmpty || token.isEmpty) return null;
    return BangumiAccountProfile(
      id: id,
      label: json['label']?.toString() ?? '',
      token: token,
    );
  }
}

/// Pure codec + migration, unit-tested without storage.
class BangumiAccountsCodec {
  BangumiAccountsCodec._();

  static List<BangumiAccountProfile> decode(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map)
            if (BangumiAccountProfile.fromJson(entry) case final p?) p,
      ];
    } catch (_) {
      return const [];
    }
  }

  static String encode(List<BangumiAccountProfile> profiles) =>
      jsonEncode([for (final p in profiles) p.toJson()]);

  /// Legacy single-token install → one default profile.
  /// Returns null when there is nothing to migrate.
  static BangumiAccountProfile? migrateLegacy({
    required List<BangumiAccountProfile> profiles,
    required String legacyToken,
    required String defaultLabel,
  }) {
    if (profiles.isNotEmpty || legacyToken.trim().isEmpty) return null;
    return BangumiAccountProfile(
      id: 'default',
      label: defaultLabel,
      token: legacyToken.trim(),
    );
  }

  /// Resolves the current profile: stored id if it still
  /// exists, else the profile matching the live token,
  /// else the first profile.
  static BangumiAccountProfile? resolveCurrent(
    List<BangumiAccountProfile> profiles, {
    required String currentId,
    required String liveToken,
  }) {
    if (profiles.isEmpty) return null;
    for (final p in profiles) {
      if (p.id == currentId) return p;
    }
    for (final p in profiles) {
      if (p.token == liveToken.trim()) return p;
    }
    return profiles.first;
  }
}

class BangumiAccountsStore {
  BangumiAccountsStore._();

  /// Bumped on every profile change so open pages refresh.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static List<BangumiAccountProfile> load() {
    try {
      return BangumiAccountsCodec.decode(
        GStorage.getSetting(SettingsKeys.bangumiAccountProfiles),
      );
    } catch (_) {
      return const [];
    }
  }

  static BangumiAccountProfile? current() {
    try {
      return BangumiAccountsCodec.resolveCurrent(
        load(),
        currentId:
            GStorage.getSetting(SettingsKeys.bangumiCurrentAccountId),
        liveToken:
            GStorage.getSetting(SettingsKeys.bangumiAccessToken),
      );
    } catch (_) {
      return null;
    }
  }

  /// One-time legacy migration; safe to call on every open.
  static Future<void> ensureMigrated(String defaultLabel) async {
    final migrated = BangumiAccountsCodec.migrateLegacy(
      profiles: load(),
      legacyToken: GStorage.getSetting(SettingsKeys.bangumiAccessToken),
      defaultLabel: defaultLabel,
    );
    if (migrated == null) return;
    await _save([migrated], migrated.id);
  }

  static Future<BangumiAccountProfile> add({
    required String label,
    required String token,
  }) async {
    final profile = BangumiAccountProfile(
      id: 'acc-${DateTime.now().millisecondsSinceEpoch}',
      label: label.trim(),
      token: token.trim(),
    );
    await _save([...load(), profile], profile.id);
    return profile;
  }

  /// Switches the current account: mirrors its token into
  /// the key the sync service reads.
  static Future<void> switchTo(String id) async {
    final profiles = load();
    final target = profiles.where((p) => p.id == id).firstOrNull;
    if (target == null) return;
    await _save(profiles, target.id);
  }

  /// Removes an account. Deleting the current one falls
  /// back to the next profile (or clears the live token
  /// when none remain).
  static Future<void> remove(String id) async {
    final profiles = load().where((p) => p.id != id).toList();
    final wasCurrent = current()?.id == id;
    final nextId = wasCurrent
        ? (profiles.firstOrNull?.id ?? '')
        : GStorage.getSetting(SettingsKeys.bangumiCurrentAccountId);
    await _save(profiles, nextId);
  }

  static Future<void> rename(String id, String label) async {
    final profiles = [
      for (final p in load())
        if (p.id == id) p.copyWith(label: label.trim()) else p,
    ];
    await _save(
      profiles,
      GStorage.getSetting(SettingsKeys.bangumiCurrentAccountId),
    );
  }

  static Future<void> _save(
    List<BangumiAccountProfile> profiles,
    String currentId,
  ) async {
    await GStorage.putSetting(
      SettingsKeys.bangumiAccountProfiles,
      BangumiAccountsCodec.encode(profiles),
    );
    await GStorage.putSetting(
      SettingsKeys.bangumiCurrentAccountId,
      currentId,
    );
    final live = profiles.where((p) => p.id == currentId).firstOrNull;
    await GStorage.putSetting(
      SettingsKeys.bangumiAccessToken,
      live?.token ?? '',
    );
    revision.value++;
  }
}
