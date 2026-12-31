// B413 gap items 21-23,25-30 (features; 24 struck by user).
// Pure logic; hosts wire persistence/UI.

/// 21 Cross-zone unified search merge + rank.
List<Map<String, dynamic>> crossZoneRank(
    List<Map<String, dynamic>> items, String query) {
  final q = query.toLowerCase();
  int score(Map<String, dynamic> i) {
    final t = '${i['title']}'.toLowerCase();
    if (t == q) return 100;
    if (t.startsWith(q)) return 80;
    if (t.contains(q)) return 60;
    return 10;
  }

  return [...items]..sort((a, b) => score(b) - score(a));
}

/// 22 Annual report aggregate.
Map<String, dynamic> annualReport(List<Map<String, dynamic>> events) {
  final byZone = <String, int>{};
  var minutes = 0;
  final titles = <String>{};
  for (final e in events) {
    byZone['${e['zone']}'] = (byZone['${e['zone']}'] ?? 0) + 1;
    minutes += e['minutes'] as int? ?? 0;
    titles.add('${e['title']}');
  }
  return {
    'totalEvents': events.length,
    'totalMinutes': minutes,
    'uniqueTitles': titles.length,
    'byZone': byZone,
  };
}

/// 23 Local recommendation by tag affinity (no server).
List<Map<String, dynamic>> localRecommend(
  List<Map<String, dynamic>> candidates,
  Map<String, double> tagAffinity, {
  int limit = 20,
}) {
  double score(Map<String, dynamic> c) => ((c['tags'] as List?) ?? const [])
      .fold(0.0, (s, t) => s + (tagAffinity['$t'] ?? 0));
  final sorted = [...candidates]..sort((a, b) => score(b).compareTo(score(a)));
  return sorted.where((c) => score(c) > 0).take(limit).toList();
}

/// 25 Manga OCR overlay: reading order + box scaling.
List<Map<String, dynamic>> ocrReadingOrder(List<Map<String, dynamic>> boxes) {
  return [...boxes]..sort((a, b) {
      final dy = (a['y'] as num) - (b['y'] as num);
      if (dy.abs() > 12) return dy.sign.toInt();
      return ((a['x'] as num) - (b['x'] as num)).sign.toInt();
    });
}

Map<String, double> scaleOcrBox(
    Map<String, dynamic> box, double scaleX, double scaleY) {
  return {
    'x': (box['x'] as num) * scaleX,
    'y': (box['y'] as num) * scaleY,
    'w': (box['w'] as num) * scaleX,
    'h': (box['h'] as num) * scaleY,
  };
}

/// 26 Novel TTS chunking (sentence-aware, max length) + voice pick.
List<String> ttsChunks(String text, {int maxLen = 180}) {
  final sentences = text.split(RegExp(r'(?<=[。！？.!?])'));
  final out = <String>[];
  var buf = '';
  for (final s in sentences) {
    if (buf.length + s.length > maxLen && buf.isNotEmpty) {
      out.add(buf);
      buf = '';
    }
    buf += s;
  }
  if (buf.trim().isNotEmpty) out.add(buf);
  return out;
}

String? pickVoice(List<String> voices, String langPrefix) {
  for (final v in voices) {
    if (v.toLowerCase().startsWith(langPrefix.toLowerCase())) return v;
  }
  return voices.isEmpty ? null : voices.first;
}

/// 27 Cast (DLNA) device ranking + session state.
List<Map<String, dynamic>> rankCastDevices(
    List<Map<String, dynamic>> devices) {
  int score(Map<String, dynamic> d) =>
      (d['supportsVideo'] == true ? 50 : 0) +
      (d['lastUsedMs'] as int? ?? 0).clamp(0, 40);
  return [...devices]..sort((a, b) => score(b) - score(a));
}

/// 28 Unified download center ordering across zones.
List<Map<String, dynamic>> downloadCenterOrder(
    List<Map<String, dynamic>> tasks) {
  int rank(Map<String, dynamic> t) => switch (t['state']) {
        'downloading' => 0,
        'queued' => 1,
        'paused' => 2,
        'failed' => 3,
        _ => 4,
      };
  return [...tasks]..sort((a, b) {
      final r = rank(a) - rank(b);
      return r != 0
          ? r
          : (a['createdMs'] as int? ?? 0) - (b['createdMs'] as int? ?? 0);
    });
}

/// 29 Cross-zone tags normalize/merge.
List<String> mergeTags(Iterable<String> tags) {
  final seen = <String, String>{};
  for (final t in tags) {
    final norm = t.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (norm.isNotEmpty) seen.putIfAbsent(norm, () => t.trim());
  }
  return seen.values.toList()..sort();
}

/// 30 Shortcuts / home widget payload.
Map<String, dynamic> widgetPayload({
  required String title,
  required String subtitle,
  required String deepLink,
}) =>
    {
      'title': title,
      'subtitle': subtitle,
      'deepLink': deepLink.startsWith('anikumo://') ? deepLink : 'anikumo://',
      'updatedMs': DateTime.now().millisecondsSinceEpoch,
    };
