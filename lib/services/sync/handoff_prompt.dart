import 'dart:convert';
import 'dart:io';

import 'package:anikumo/modules/history/history_sync.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B389 (#5): cross-device handoff prompt.
///
/// After a WebDAV history sync merges remote event logs,
/// progress written by *another* device (deviceId differs
/// from this device and is not the synthetic `local-state`
/// source) becomes a "continue where the other device left
/// off" prompt. Detection is a pure function over the
/// merged events; nothing is invented when no other-device
/// data exists — no sync, no prompt.
///
/// Dedupe: seen prompt keys live in memory plus the
/// `handoffPromptSeenJson` setting (JSON list of strings,
/// bounded). The key is declared locally until the parent
/// session registers it in SettingsKeys with the same
/// name/type/default/group; then this const is replaced.

/// One handoff prompt: another device's newer progress.
class HandoffPrompt {
  const HandoffPrompt({
    required this.entityKey,
    required this.workTitle,
    required this.episode,
    required this.episodeName,
    required this.progressMs,
    required this.updatedAtMs,
    required this.deviceId,
    this.itemKey,
  });

  final String entityKey;
  final String workTitle;

  /// Episode index from the progress event, if carried.
  final int? episode;
  final String? episodeName;
  final int progressMs;
  final int updatedAtMs;
  final String deviceId;

  /// PrivacySpace key shape (`anime:<id>`), when known.
  final String? itemKey;

  /// mm:ss (h:mm:ss past an hour). Pure.
  String get progressLabel {
    final totalSeconds = progressMs ~/ 1000;
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  /// Stable dedupe key. Progress is bucketed to 5 minutes
  /// so re-syncs of the same viewing session prompt once,
  /// while real progress on the other device can prompt
  /// again. Pure.
  String get dedupeKey =>
      '$deviceId|$entityKey|${episode ?? -1}|${progressMs ~/ 300000}';
}

/// Pure detection: other-device progress events worth a
/// handoff prompt, newest first, one per work.
///
/// Filters: progress ops only; deviceId must be a real
/// other device (not [localDeviceId], not `local-state`);
/// at least [minProgressMs] watched; updated within
/// [maxAgeMs] (and not implausibly future-dated); title
/// must be known (no title, no prompt — never invented);
/// hidden works ([isHiddenItem] on `anime:<id>`, the
/// PrivacySpace key shape) and already-seen keys excluded.
List<HandoffPrompt> detectHandoffPrompts({
  required Iterable<HistorySyncEvent> events,
  required String localDeviceId,
  required Set<String> seenKeys,
  required int nowMs,
  bool Function(String itemKey)? isHiddenItem,
  int maxAgeMs = 7 * 24 * 60 * 60 * 1000,
  int minProgressMs = 10000,
  int limit = 3,
}) {
  final latestByEntity = <String, HandoffPrompt>{};
  for (final event in events) {
    if (event.op != HistorySyncOp.upsertProgress) continue;
    final deviceId = event.deviceId.trim();
    if (deviceId.isEmpty ||
        deviceId == localDeviceId ||
        deviceId == 'local-state' ||
        event.eventId.startsWith('local-state:')) {
      continue;
    }
    final progressMs = event.progressMs;
    if (progressMs == null || progressMs < minProgressMs) continue;
    if (event.updatedAt < nowMs - maxAgeMs ||
        event.updatedAt > nowMs + 24 * 60 * 60 * 1000) {
      continue;
    }
    final item = event.bangumiItem;
    final title = (item?.nameCn.trim().isNotEmpty ?? false)
        ? item!.nameCn.trim()
        : (item?.name.trim() ?? '');
    if (title.isEmpty) continue;
    if (item != null && (isHiddenItem?.call('anime:${item.id}') ?? false)) {
      continue;
    }
    final entityKey = (event.entityKey?.trim().isNotEmpty ?? false)
        ? event.entityKey!.trim()
        : 'anime:${item?.id ?? title}';
    final prompt = HandoffPrompt(
      entityKey: entityKey,
      workTitle: title,
      episode: event.episode,
      episodeName: (event.lastWatchEpisodeName?.trim().isNotEmpty ?? false)
          ? event.lastWatchEpisodeName!.trim()
          : null,
      progressMs: progressMs,
      updatedAtMs: event.updatedAt,
      deviceId: deviceId,
      itemKey: item == null ? null : 'anime:${item.id}',
    );
    if (seenKeys.contains(prompt.dedupeKey)) continue;
    final existing = latestByEntity[entityKey];
    if (existing == null ||
        prompt.updatedAtMs > existing.updatedAtMs ||
        (prompt.updatedAtMs == existing.updatedAtMs &&
            prompt.progressMs > existing.progressMs)) {
      latestByEntity[entityKey] = prompt;
    }
  }
  final prompts = latestByEntity.values.toList()
    ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  return prompts.take(limit).toList();
}

/// Seen-key codec (JSON list of strings). Pure.
List<String> decodeHandoffSeenKeys(String raw) {
  try {
    final data = jsonDecode(raw);
    if (data is List) {
      return [
        for (final entry in data)
          if (entry is String && entry.isNotEmpty) entry,
      ];
    }
  } catch (_) {}
  return const [];
}

/// Bounded encode: only the newest [cap] keys survive.
String encodeHandoffSeenKeys(Iterable<String> keys, {int cap = 200}) {
  final list = keys.toList();
  return jsonEncode(
    list.length <= cap ? list : list.sublist(list.length - cap),
  );
}

abstract final class HandoffPromptService {
  static final Set<String> _memorySeen = {};
  static bool _loaded = false;

  static void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    _memorySeen.addAll(
      decodeHandoffSeenKeys(readSettingOrDefault(SettingsKeys.handoffPromptSeenJson)),
    );
  }

  /// Tolerant per-line parse of downloaded remote event
  /// logs: one malformed line never sinks the rest, and
  /// oversized files are skipped rather than read whole.
  static Future<List<HistorySyncEvent>> parseEventFiles(
    Iterable<File> files,
  ) async {
    final events = <HistorySyncEvent>[];
    for (final file in files) {
      try {
        if (await file.length() > 4 * 1024 * 1024) continue;
        final content = await file.readAsString();
        for (final line in const LineSplitter().convert(content)) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          try {
            events.add(
              HistorySyncEvent.fromJson(
                Map<String, dynamic>.from(jsonDecode(trimmed) as Map),
              ),
            );
          } catch (_) {}
          if (events.length >= 5000) return events;
        }
      } catch (_) {}
    }
    return events;
  }

  /// Post-sync check. Returns prompts to surface (already
  /// marked seen, so each prompts once). Guest mode
  /// returns nothing and marks nothing — the prompt may
  /// still surface after exiting guest mode and syncing
  /// again. Hidden works are marked seen silently so they
  /// can never surface later. Never throws into sync.
  static Future<List<HandoffPrompt>> checkAfterSync({
    required Iterable<HistorySyncEvent> remoteEvents,
    required String localDeviceId,
    required bool guestMode,
    bool Function(String itemKey)? isHiddenItem,
    int? nowMs,
  }) async {
    if (guestMode) return const [];
    try {
      _ensureLoaded();
      final all = detectHandoffPrompts(
        events: remoteEvents,
        localDeviceId: localDeviceId,
        seenKeys: _memorySeen,
        nowMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
        limit: 50,
      );
      if (all.isEmpty) return const [];
      // Partition hidden vs visible: detect ran without
      // the hidden filter so hidden prompts get marked
      // seen here instead of leaking on a later sync.
      final visible = <HandoffPrompt>[];
      var changed = false;
      for (final prompt in all) {
        final itemKey = prompt.itemKey;
        final hidden =
            itemKey != null && (isHiddenItem?.call(itemKey) ?? false);
        if (hidden) {
          changed = _memorySeen.add(prompt.dedupeKey) || changed;
        } else if (visible.length < 3) {
          visible.add(prompt);
          changed = _memorySeen.add(prompt.dedupeKey) || changed;
        }
      }
      if (changed) {
        try {
          await GStorage.putSetting(
            SettingsKeys.handoffPromptSeenJson,
            encodeHandoffSeenKeys(_memorySeen),
          );
        } catch (_) {}
      }
      return visible;
    } catch (_) {
      return const [];
    }
  }
}
