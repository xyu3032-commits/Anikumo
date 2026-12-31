import 'dart:convert';
import 'dart:math' as math;

/// B413 gap items 11-20 (system). Pure logic; hosts wire persistence/UI.

/// 11 Automatic backup policy (user-supplied destination only).
bool autoBackupDue({
  required int lastBackupMs,
  required int nowMs,
  required int intervalHours,
  required bool chargingOnly,
  required bool charging,
}) {
  if (chargingOnly && !charging) return false;
  return nowMs - lastBackupMs >= intervalHours * 3600000;
}

/// 12 Multi-profile isolation: namespaced storage keys.
String profileKey(String profileId, String key) =>
    'profile:${profileId.replaceAll(':', '_')}:$key';
bool keyBelongsToProfile(String profileId, String key) =>
    key.startsWith('profile:${profileId.replaceAll(':', '_')}:');

/// 13 App lock policy.
bool appLockRequired({
  required int lastUnlockMs,
  required int nowMs,
  required int timeoutMinutes,
}) =>
    timeoutMinutes >= 0 && nowMs - lastUnlockMs >= timeoutMinutes * 60000;

/// 14 Notification center grouping/dedupe.
List<Map<String, dynamic>> groupNotifications(
    List<Map<String, dynamic>> items) {
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final n in items) {
    final key = '${n['group']}|${n['title']}|${n['body']}';
    if (seen.add(key)) out.add(n);
  }
  out.sort((a, b) => (b['atMs'] as int? ?? 0) - (a['atMs'] as int? ?? 0));
  return out;
}

/// 15 Storage cleanup plan: oldest/largest first within category.
List<Map<String, dynamic>> storageCleanupPlan(
  List<Map<String, dynamic>> entries, {
  required int targetBytes,
}) {
  final sorted = [...entries]..sort((a, b) {
      final byAge = (a['atMs'] as int? ?? 0) - (b['atMs'] as int? ?? 0);
      return byAge != 0
          ? byAge
          : (b['bytes'] as int? ?? 0) - (a['bytes'] as int? ?? 0);
    });
  final plan = <Map<String, dynamic>>[];
  var freed = 0;
  for (final e in sorted) {
    if (freed >= targetBytes) break;
    if (e['protected'] == true) continue;
    plan.add(e);
    freed += e['bytes'] as int? ?? 0;
  }
  return plan;
}

/// 16 Crash log ring with redacted export.
class CrashLog {
  CrashLog({this.capacity = 50});
  final int capacity;
  final _items = <String>[];
  void add(String entry) {
    _items.add(entry
        .replaceAll(RegExp(r'(token|key|password)=\S+', caseSensitive: false),
            r'$1=***'));
    while (_items.length > capacity) {
      _items.removeAt(0);
    }
  }

  String export() => _items.join('\n');
  int get length => _items.length;
}

/// 17 Hotfix pipeline manifest validation (seq monotonic, whitelist).
bool hotfixManifestValid(Map<String, dynamic> m, {required int currentSeq}) {
  final seq = m['seq'];
  if (seq is! int || seq <= currentSeq) return false;
  final files = m['files'];
  if (files is! List || files.isEmpty) return false;
  const allowed = {'mangakit.js', 'config', 'copy', 'source_adapt'};
  for (final f in files) {
    if (f is! Map) return false;
    final path = '${f['path']}';
    if (!allowed.any(path.contains)) return false;
    if (!'${f['url']}'.startsWith('https://')) return false;
    if ('${f['sha256']}'.length != 64) return false;
  }
  return '${m['signature']}'.isNotEmpty;
}

/// 18 Accessibility: contrast ratio + tap target audit.
double contrastRatio(int fgArgb, int bgArgb) {
  double lum(int c) {
    double ch(int v) {
      final s = v / 255;
      return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * ch((c >> 16) & 255) +
        0.7152 * ch((c >> 8) & 255) +
        0.0722 * ch(c & 255);
  }

  final a = lum(fgArgb), b = lum(bgArgb);
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

bool tapTargetOk(double w, double h) => w >= 48 && h >= 48;

/// 19 Tablet / foldable layout breakpoints.
({int columns, bool twoPane}) tabletLayout(double widthDp) {
  if (widthDp >= 1200) return (columns: 6, twoPane: true);
  if (widthDp >= 840) return (columns: 4, twoPane: true);
  if (widthDp >= 600) return (columns: 3, twoPane: false);
  return (columns: 2, twoPane: false);
}

/// 20 Desktop window state clamp/restore.
Map<String, double> clampWindowState(
    Map<String, double> s, double screenW, double screenH) {
  final w = (s['w'] ?? 1100).clamp(640, screenW).toDouble();
  final h = (s['h'] ?? 750).clamp(480, screenH).toDouble();
  return {
    'w': w,
    'h': h,
    'x': (s['x'] ?? 0).clamp(0, math.max(0, screenW - w)).toDouble(),
    'y': (s['y'] ?? 0).clamp(0, math.max(0, screenH - h)).toDouble(),
  };
}

String encodeWindowState(Map<String, double> s) => jsonEncode(s);
