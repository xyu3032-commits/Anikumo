import 'dart:convert';

import 'package:anikumo/plugins/plugins.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B370 (#14): rule-source version archive. Whenever an
/// installed rule is replaced (import / update / edit),
/// the outgoing version is archived locally so the user
/// can roll back from the source-management page.
/// Newest first, capped per source; identical re-imports
/// are not archived again. Local only, never uploaded.
const int ruleArchiveCapPerSource = 5;

class RuleArchiveEntry {
  const RuleArchiveEntry({
    required this.name,
    required this.version,
    required this.savedAtMs,
    required this.pluginJson,
  });

  final String name;
  final String version;
  final int savedAtMs;
  final Map<String, dynamic> pluginJson;

  Map<String, dynamic> toJson() => {
    'name': name,
    'version': version,
    'savedAtMs': savedAtMs,
    'plugin': pluginJson,
  };

  static RuleArchiveEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw['name'] ?? '').toString().trim();
    final plugin = raw['plugin'];
    if (name.isEmpty || plugin is! Map) return null;
    return RuleArchiveEntry(
      name: name,
      version: (raw['version'] ?? '').toString(),
      savedAtMs: raw['savedAtMs'] is num
          ? (raw['savedAtMs'] as num).toInt()
          : 0,
      pluginJson: Map<String, dynamic>.from(plugin),
    );
  }
}

/// Reserved key under which a wholly unreadable archive
/// document is preserved verbatim on the next write
/// instead of being overwritten (B375 bad-row isolation).
const String ruleArchiveCorruptKey = '__corrupt_backup__';

/// Pure: decode the whole archive map; bad rows dropped
/// from the usable view (see [decodeRuleArchiveRich]
/// for the preserving variant writers must use).
Map<String, List<RuleArchiveEntry>> decodeRuleArchive(String raw) =>
    decodeRuleArchiveRich(raw).archive;

/// B375: per-row isolation. A source whose value is not
/// a list is kept raw in badRows; individual malformed
/// entries are kept raw in badItems; a wholly unreadable
/// document is preserved under [ruleArchiveCorruptKey].
/// Rewriting with [encodeRuleArchiveRich] is therefore
/// lossless for everything decode could not read.
({
  Map<String, List<RuleArchiveEntry>> archive,
  Map<String, dynamic> badRows,
  Map<String, List<dynamic>> badItems,
})
decodeRuleArchiveRich(String raw) {
  final archive = <String, List<RuleArchiveEntry>>{};
  final badRows = <String, dynamic>{};
  final badItems = <String, List<dynamic>>{};
  if (raw.trim().isEmpty) {
    return (archive: archive, badRows: badRows, badItems: badItems);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    badRows[ruleArchiveCorruptKey] = raw;
    return (archive: archive, badRows: badRows, badItems: badItems);
  }
  if (decoded is! Map) {
    badRows[ruleArchiveCorruptKey] = raw;
    return (archive: archive, badRows: badRows, badItems: badItems);
  }
  for (final e in decoded.entries) {
    final key = e.key.toString();
    if (key == ruleArchiveCorruptKey) {
      badRows[key] = e.value;
      continue;
    }
    if (e.value is! List) {
      badRows[key] = e.value;
      continue;
    }
    final entries = <RuleArchiveEntry>[];
    final bad = <dynamic>[];
    for (final item in e.value as List) {
      final parsed = RuleArchiveEntry.fromJson(item);
      if (parsed == null) {
        bad.add(item);
      } else {
        entries.add(parsed);
      }
    }
    if (bad.isNotEmpty) badItems[key] = bad;
    if (entries.isNotEmpty) archive[key] = entries;
  }
  return (archive: archive, badRows: badRows, badItems: badItems);
}

String encodeRuleArchive(Map<String, List<RuleArchiveEntry>> archive) =>
    encodeRuleArchiveRich(archive, const {}, const {});

String encodeRuleArchiveRich(
  Map<String, List<RuleArchiveEntry>> archive,
  Map<String, dynamic> badRows,
  Map<String, List<dynamic>> badItems,
) {
  final keys = {...archive.keys, ...badItems.keys};
  return jsonEncode({
    for (final e in badRows.entries) e.key: e.value,
    for (final key in keys)
      if ((archive[key]?.isNotEmpty ?? false) ||
          (badItems[key]?.isNotEmpty ?? false))
        key: [
          for (final entry in archive[key] ?? const <RuleArchiveEntry>[])
            entry.toJson(),
          ...?badItems[key],
        ],
  });
}

/// Pure: prepend [outgoing] to its source list. Returns
/// false when an identical copy is already the newest
/// archive (re-import of the same rule).
bool addRuleArchiveEntry(
  Map<String, List<RuleArchiveEntry>> archive,
  RuleArchiveEntry outgoing, {
  int cap = ruleArchiveCapPerSource,
}) {
  final key = pluginNameKey(outgoing.name);
  final list = archive.putIfAbsent(key, () => []);
  final fingerprint = jsonEncode(outgoing.pluginJson);
  if (list.isNotEmpty && jsonEncode(list.first.pluginJson) == fingerprint) {
    return false;
  }
  list.insert(0, outgoing);
  if (list.length > cap) list.removeRange(cap, list.length);
  return true;
}

class RuleVersionArchive {
  // B375: load-modify-save is serialized through this
  // chain and awaited. Concurrent imports used to race
  // (the save was fire-and-forget), each writing back
  // the snapshot it loaded and dropping the other's
  // archive entry.
  static Future<void> _queue = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  static Map<String, List<RuleArchiveEntry>> load() {
    try {
      return decodeRuleArchive(
        GStorage.getSetting(SettingsKeys.ruleVersionArchiveJson),
      );
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveRich(
    Map<String, List<RuleArchiveEntry>> archive,
    Map<String, dynamic> badRows,
    Map<String, List<dynamic>> badItems,
  ) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.ruleVersionArchiveJson,
        encodeRuleArchiveRich(archive, badRows, badItems),
      );
    } catch (_) {
      // Archiving must never break an import.
    }
  }

  /// Archive the outgoing copy of a rule being replaced.
  /// Serialized and awaitable; failures are swallowed so
  /// archiving can never break an import.
  static Future<void> archiveOutgoing(Plugin outgoing, Plugin incoming) {
    return _serialized(() async {
      try {
        if (jsonEncode(outgoing.toJson()) == jsonEncode(incoming.toJson())) {
          return;
        }
        final rich = decodeRuleArchiveRich(
          GStorage.getSetting(SettingsKeys.ruleVersionArchiveJson),
        );
        final added = addRuleArchiveEntry(
          rich.archive,
          RuleArchiveEntry(
            name: outgoing.name,
            version: outgoing.version,
            savedAtMs: DateTime.now().millisecondsSinceEpoch,
            pluginJson: outgoing.toJson(),
          ),
        );
        if (added) {
          await _saveRich(rich.archive, rich.badRows, rich.badItems);
        }
      } catch (_) {}
    });
  }

  static List<RuleArchiveEntry> entriesFor(String name) =>
      load()[pluginNameKey(name)] ?? const [];

  static Future<void> removeEntry(RuleArchiveEntry entry) {
    return _serialized(() async {
      final rich = decodeRuleArchiveRich(
        GStorage.getSetting(SettingsKeys.ruleVersionArchiveJson),
      );
      final list = rich.archive[pluginNameKey(entry.name)];
      list?.removeWhere(
        (e) =>
            e.savedAtMs == entry.savedAtMs &&
            jsonEncode(e.pluginJson) == jsonEncode(entry.pluginJson),
      );
      await _saveRich(rich.archive, rich.badRows, rich.badItems);
    });
  }
}
