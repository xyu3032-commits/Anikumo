import 'package:anikumo/services/manga/manga_header_library.dart';
import 'package:anikumo/services/manga/manga_header_presets.dart';

/// B419: extra preset templates + staged / failure-aware
/// probe ordering (see manga_header_library.dart).

/// Extra one-tap templates (merged into the editor list).
const mangaHeaderPresetsExtra = <MangaHeaderPreset>[
  MangaHeaderPreset(id: 'mobile-safari', labelKey: '移动 Safari', headers: {
    'User-Agent': MangaUaLibraryExtra.safariIphone17,
    'Referer': '{root}',
    ...MangaHeaderGroupsExtra.acceptImageStrict,
    ...MangaHeaderGroupsExtra.langZhHans,
  }),
  MangaHeaderPreset(id: 'chrome-android', labelKey: 'Chrome Android', headers: {
    'User-Agent': MangaUaLibrary.chromeAndroid,
    'Referer': '{root}',
    ...MangaHeaderGroups.acceptImage,
    ...MangaHeaderGroupsExtra.clientHintsMobile,
    ...MangaHeaderGroupsExtra.deviceHints,
  }),
  MangaHeaderPreset(id: 'desktop-firefox', labelKey: '桌面 Firefox', headers: {
    'User-Agent': MangaUaLibrary.firefoxWin,
    'Referer': '{root}',
    ...MangaHeaderGroupsExtra.acceptHtml,
    ...MangaHeaderGroupsExtra.langZhHans,
    ...MangaHeaderGroupsExtra.privacy,
  }),
  MangaHeaderPreset(id: 'tablet', labelKey: '平板', headers: {
    'User-Agent': MangaUaLibrary.chromeTablet,
    'Referer': '{root}',
    ...MangaHeaderGroups.acceptImage,
    ...MangaHeaderGroupsExtra.langMulti,
  }),
  MangaHeaderPreset(id: 'image-anti-leech', labelKey: '图片防盗链', headers: {
    'User-Agent': MangaUaLibrary.chromeWin,
    'Referer': '{root}',
    ...MangaHeaderGroupsExtra.acceptImageStrict,
    ...MangaHeaderGroups.secFetchImage,
    ...MangaHeaderGroupsExtra.priorityImage,
  }),
  MangaHeaderPreset(id: 'app-ua', labelKey: 'App UA', headers: {
    'User-Agent': MangaUaLibraryExtra.okhttp,
    ...MangaHeaderGroupsExtra.acceptAny,
  }),
  MangaHeaderPreset(id: 'minimal', labelKey: '极简头', headers: {
    'User-Agent': MangaUaLibrary.chromeWin,
  }),
  MangaHeaderPreset(id: 'xhr-api', labelKey: 'XHR 接口', headers: {
    'User-Agent': MangaUaLibrary.chromeWin,
    'Referer': '{root}',
    ...MangaHeaderGroupsExtra.acceptJson,
    ...MangaHeaderGroupsExtra.xhr,
  }),
  MangaHeaderPreset(id: 'zh-hant', labelKey: '繁体中文站', headers: {
    'User-Agent': MangaUaLibrary.chromeWin,
    'Referer': '{root}',
    ...MangaHeaderGroups.acceptImage,
    ...MangaHeaderGroupsExtra.langZhHant,
  }),
  MangaHeaderPreset(id: 'korean-site', labelKey: '韩站常用', headers: {
    'User-Agent': MangaUaLibrary.chromeWin,
    'Referer': '{root}',
    ...MangaHeaderGroups.acceptImage,
    ...MangaHeaderGroupsExtra.langKo,
    ...MangaHeaderGroups.secFetchSameSite,
  }),
];

enum MangaProbeFailure {
  forbidden, notImage, badRequest, rateLimited, serverError, network, unknown,
}

MangaProbeFailure classifyProbeFailure({int? status, String error = ''}) {
  if (status == 401 || status == 403) return MangaProbeFailure.forbidden;
  if (status == 400 || status == 406 || status == 415) {
    return MangaProbeFailure.badRequest;
  }
  if (status == 429) return MangaProbeFailure.rateLimited;
  if (status != null && status >= 500) return MangaProbeFailure.serverError;
  if (error == 'not-image') return MangaProbeFailure.notImage;
  if (status == null && error.isNotEmpty) return MangaProbeFailure.network;
  return MangaProbeFailure.unknown;
}

/// Reorder the not-yet-tried combinations for the failure
/// just seen: 403 wants Referer/Sec-Fetch/app-UA shapes,
/// 400 wants minimal headers, a 200 non-image wants a
/// browser-like Accept/language set, 429/5xx wants the
/// plainest request. Stable within equal scores.
List<Map<String, String>> reorderCombosForFailure(
  List<Map<String, String>> combos,
  MangaProbeFailure failure,
) {
  int score(Map<String, String> c) {
    final lower = {for (final e in c.entries) e.key.toLowerCase(): e.value};
    final keys = lower.keys.toSet();
    final ua = lower['user-agent'] ?? '';
    return switch (failure) {
      MangaProbeFailure.forbidden =>
        (keys.contains('referer') ? 30 : 0) +
            (keys.contains('sec-fetch-dest') ? 20 : 0) +
            (ua == MangaUaLibraryExtra.okhttp ||
                    ua == MangaUaLibraryExtra.dalvik
                ? 15
                : 0) +
            headerComboScore(c) ~/ 4,
      MangaProbeFailure.badRequest ||
      MangaProbeFailure.rateLimited ||
      MangaProbeFailure.serverError =>
        100 - c.length * 10 + (ua.isNotEmpty ? 5 : 0),
      MangaProbeFailure.notImage =>
        ((lower['accept'] ?? '').contains('text/html') ? 30 : 0) +
            (keys.contains('accept-language') ? 20 : 0) +
            headerComboScore(c) ~/ 4,
      _ => headerComboScore(c),
    };
  }

  final scored = [
    for (var i = 0; i < combos.length; i++) (i, combos[i], score(combos[i])),
  ]..sort((a, b) {
      final byScore = b.$3.compareTo(a.$3);
      return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
    });
  return [for (final e in scored) e.$2];
}

/// Staged probe combinations: stage 1 = the B401 tiered
/// set, stage 2 = extra UAs × source root, stage 3 =
/// extra header groups on the top UAs, stage 4 = app /
/// minimal shapes. Deduped, forbidden-stripped, capped.
List<Map<String, String>> stagedHeaderCandidates({
  required Map<String, String> keep,
  required List<String> referers,
  int cap = 48,
}) {
  final cleanKeep = stripForbiddenHeaders(keep);
  final combos = <Map<String, String>>[];
  final seen = <String>{};
  void add(Map<String, String> extra) {
    if (combos.length >= cap) return;
    final combo = stripForbiddenHeaders({...cleanKeep, ...extra});
    final key = (combo.entries.map((e) => '${e.key}=${e.value}').toList()
          ..sort())
        .join('|');
    if (seen.add(key)) combos.add(combo);
  }

  // B420: build each stage as its own list, then
  // round-robin them into the cap. Sequential filling
  // starved the header-group stages (extra UAs ate the
  // budget); interleaving keeps every family represented
  // even at small caps, most-likely shapes still first.
  final root = referers.firstWhere(
    (r) => r.startsWith('http'),
    orElse: () => '',
  );
  Map<String, String> base(String ua) => {
        'User-Agent': ua,
        if (root.isNotEmpty) 'Referer': root,
        ...MangaHeaderGroups.acceptImage,
      };
  final stages = <List<Map<String, String>>>[
    expandedHeaderCandidates(
      keep: cleanKeep,
      referers: referers,
      cap: cap < 36 ? cap : 36,
    ),
    [for (final ua in MangaUaLibraryExtra.all) base(ua)],
    [
      for (final group in MangaHeaderGroupsExtra.all)
        {...base(MangaUaLibrary.chromeWin), ...group},
    ],
    [
      for (final group in const [
        MangaHeaderGroupsExtra.clientHintsMobile,
        MangaHeaderGroupsExtra.acceptHtml,
        MangaHeaderGroupsExtra.langZhHant,
        MangaHeaderGroupsExtra.xhr,
      ])
        {...base(MangaUaLibrary.chromeAndroid), ...group},
      {
        'User-Agent': MangaUaLibraryExtra.okhttp,
        ...MangaHeaderGroupsExtra.acceptAny,
      },
      {'User-Agent': MangaUaLibrary.chromeWin},
      const {},
    ],
  ];
  // The proven B401 head goes first untouched; only the
  // tail is interleaved for diversity.
  final head = stages.first.take(8).toList();
  for (final combo in head) {
    add(combo);
  }
  stages[0] = stages.first.skip(8).toList();
  // Weighted: header groups (stage 3) get two slots per
  // round — they flip more failures than another UA
  // spelling, and there are more of them.
  const weights = [1, 1, 2, 1];
  final cursors = List<int>.filled(stages.length, 0);
  var progressed = true;
  while (progressed && combos.length < cap) {
    progressed = false;
    for (var i = 0; i < stages.length; i++) {
      for (var w = 0; w < weights[i]; w++) {
        if (cursors[i] < stages[i].length) {
          progressed = true;
          add(stages[i][cursors[i]++]);
          if (combos.length >= cap) break;
        }
      }
      if (combos.length >= cap) break;
    }
  }
  return combos;
}
