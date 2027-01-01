/// B401: expanded header library — many more UA variants,
/// Referer forms and header groups for 自动寻找头, plus
/// one-tap preset templates for the custom-header editor.
/// Combinations are tiered most-likely first and capped so
/// probing stays bounded; every combination is still
/// proven by a real request before it is saved.
class MangaUaLibrary {
  MangaUaLibrary._();

  static const chromeWin =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const chromeMac =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const chromeLinux =
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const edgeWin =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0';
  static const firefoxWin =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) '
      'Gecko/20100101 Firefox/133.0';
  static const safariMac =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15';
  static const chromeAndroid =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const samsungAndroid =
      'Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) SamsungBrowser/27.0 Chrome/125.0.0.0 '
      'Mobile Safari/537.36';
  static const safariIphone =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 '
      'Mobile/15E148 Safari/604.1';
  static const safariIpad =
      'Mozilla/5.0 (iPad; CPU OS 18_1 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 '
      'Mobile/15E148 Safari/604.1';
  static const chromeTablet =
      'Mozilla/5.0 (Linux; Android 14; SM-X710) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const wechatAndroid =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8 Build/AP2A.240905.003; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/131.0.0.0 Mobile Safari/537.36 '
      'MicroMessenger/8.0.54.2760(0x2800363B) WeChat/arm64';
  static const qqBrowser =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 '
      'MQQBrowser/15.9 Mobile Safari/537.36';

  /// Desktop first (anti-leech CDNs most often whitelist
  /// desktop), then mobile, tablet, in-app webviews.
  static const all = [
    chromeWin, chromeAndroid, chromeMac, safariIphone,
    edgeWin, firefoxWin, safariMac, samsungAndroid,
    safariIpad, chromeTablet, chromeLinux, wechatAndroid,
    qqBrowser,
  ];
}

/// Header groups layered onto later tiers.
class MangaHeaderGroups {
  MangaHeaderGroups._();
  static const acceptImage = {
    'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
  };
  static const acceptZh = {'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'};
  static const acceptJa = {'Accept-Language': 'ja,zh-CN;q=0.8,en;q=0.7'};
  static const acceptEn = {'Accept-Language': 'en-US,en;q=0.9'};
  static const secFetchImage = {
    'Sec-Fetch-Dest': 'image',
    'Sec-Fetch-Mode': 'no-cors',
    'Sec-Fetch-Site': 'cross-site',
  };
  static const secFetchSameSite = {
    'Sec-Fetch-Dest': 'image',
    'Sec-Fetch-Mode': 'no-cors',
    'Sec-Fetch-Site': 'same-site',
  };
  static const browserExtras = {
    'Upgrade-Insecure-Requests': '1',
    'DNT': '1',
    'Cache-Control': 'no-cache',
    'Pragma': 'no-cache',
  };
  static const clientHints = {
    'Sec-CH-UA': '"Chromium";v="131", "Google Chrome";v="131"',
    'Sec-CH-UA-Mobile': '?0',
    'Sec-CH-UA-Platform': '"Windows"',
  };
}

/// One-tap preset template for the header editor.
/// `{root}` in a value is replaced with the source root.
class MangaHeaderPreset {
  const MangaHeaderPreset({
    required this.id,
    required this.labelKey,
    required this.headers,
  });
  final String id;
  final String labelKey;
  final Map<String, String> headers;

  Map<String, String> resolve(String sourceRoot) => {
        for (final e in headers.entries)
          e.key: e.value.replaceAll('{root}', sourceRoot),
      };
}

const mangaHeaderPresets = <MangaHeaderPreset>[
  MangaHeaderPreset(
    id: 'desktop-chrome',
    labelKey: '桌面 Chrome',
    headers: {
      'User-Agent': MangaUaLibrary.chromeWin,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptZh,
    },
  ),
  MangaHeaderPreset(
    id: 'mobile-chrome',
    labelKey: '手机 Chrome',
    headers: {
      'User-Agent': MangaUaLibrary.chromeAndroid,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptZh,
    },
  ),
  MangaHeaderPreset(
    id: 'iphone-safari',
    labelKey: 'iPhone Safari',
    headers: {
      'User-Agent': MangaUaLibrary.safariIphone,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
    },
  ),
  MangaHeaderPreset(
    id: 'ipad-safari',
    labelKey: 'iPad Safari',
    headers: {
      'User-Agent': MangaUaLibrary.safariIpad,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
    },
  ),
  MangaHeaderPreset(
    id: 'firefox',
    labelKey: 'Firefox 桌面',
    headers: {
      'User-Agent': MangaUaLibrary.firefoxWin,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptZh,
    },
  ),
  MangaHeaderPreset(
    id: 'japanese-site',
    labelKey: '日站常用',
    headers: {
      'User-Agent': MangaUaLibrary.chromeWin,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptJa,
      ...MangaHeaderGroups.secFetchSameSite,
    },
  ),
  MangaHeaderPreset(
    id: 'strict-cdn',
    labelKey: '严格防盗链',
    headers: {
      'User-Agent': MangaUaLibrary.chromeWin,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptZh,
      ...MangaHeaderGroups.secFetchImage,
      ...MangaHeaderGroups.clientHints,
      ...MangaHeaderGroups.browserExtras,
    },
  ),
  MangaHeaderPreset(
    id: 'wechat-webview',
    labelKey: '微信内置浏览器',
    headers: {
      'User-Agent': MangaUaLibrary.wechatAndroid,
      'Referer': '{root}',
      ...MangaHeaderGroups.acceptImage,
      ...MangaHeaderGroups.acceptZh,
    },
  ),
  MangaHeaderPreset(
    id: 'no-referer',
    labelKey: '无 Referer',
    headers: {
      'User-Agent': MangaUaLibrary.chromeWin,
      ...MangaHeaderGroups.acceptImage,
    },
  ),
];

/// Expanded probe combinations, tiered:
/// 1. top UAs × every Referer form (source root / detail /
///    image host / none)
/// 2. remaining UAs × source root
/// 3. top UA + header groups (language / Sec-Fetch /
///    client hints / browser extras) × source root
/// 4. bare attempts (no UA)
/// Deduped and capped at [cap] so a dead source cannot
/// turn probing into a hammering session.
List<Map<String, String>> expandedHeaderCandidates({
  required Map<String, String> keep,
  required List<String> referers,
  int cap = 36,
}) {
  final combos = <Map<String, String>>[];
  final seen = <String>{};
  void add(Map<String, String> extra) {
    if (combos.length >= cap) return;
    final combo = <String, String>{...keep, ...extra};
    final key = (combo.entries.map((e) => '${e.key}=${e.value}').toList()
          ..sort())
        .join('|');
    if (seen.add(key)) combos.add(combo);
  }

  final refs = referers.where((r) => r.isEmpty || r.startsWith('http')).toList();
  final root = refs.firstWhere((r) => r.isNotEmpty, orElse: () => '');
  Map<String, String> base(String ua, String referer) => {
        'User-Agent': ua,
        if (referer.isNotEmpty) 'Referer': referer,
        ...MangaHeaderGroups.acceptImage,
      };

  for (final ua in MangaUaLibrary.all.take(4)) {
    for (final referer in refs) {
      add(base(ua, referer));
    }
  }
  for (final ua in MangaUaLibrary.all.skip(4)) {
    add(base(ua, root));
  }
  for (final group in const [
    MangaHeaderGroups.acceptZh,
    MangaHeaderGroups.acceptJa,
    MangaHeaderGroups.acceptEn,
    MangaHeaderGroups.secFetchImage,
    MangaHeaderGroups.secFetchSameSite,
    MangaHeaderGroups.clientHints,
    MangaHeaderGroups.browserExtras,
  ]) {
    add({...base(MangaUaLibrary.chromeWin, root), ...group});
    add({...base(MangaUaLibrary.chromeAndroid, root), ...group});
  }
  add({
    ...base(MangaUaLibrary.chromeWin, root),
    ...MangaHeaderGroups.acceptZh,
    ...MangaHeaderGroups.secFetchImage,
    ...MangaHeaderGroups.clientHints,
  });
  add({
    if (root.isNotEmpty) 'Referer': root,
    ...MangaHeaderGroups.acceptImage,
  });
  add({...MangaHeaderGroups.acceptImage});
  return combos;
}

/// Score a combination for ordering/reporting: proven
/// shapes (desktop UA + source Referer + image Accept)
/// rank above exotic ones.
int headerComboScore(Map<String, String> combo) {
  // B420: user/AI combos may use lowercase header names.
  final lower = {for (final e in combo.entries) e.key.toLowerCase(): e.value};
  var score = 0;
  final ua = lower['user-agent'] ?? '';
  if (ua == MangaUaLibrary.chromeWin) score += 40;
  if (ua == MangaUaLibrary.chromeAndroid) score += 35;
  if (ua.isNotEmpty) score += 10;
  if ((lower['referer'] ?? '').isNotEmpty) score += 20;
  if ((lower['accept'] ?? '').contains('image')) score += 10;
  if (lower.containsKey('accept-language')) score += 5;
  if (lower.containsKey('sec-fetch-dest')) score += 5;
  return score;
}
