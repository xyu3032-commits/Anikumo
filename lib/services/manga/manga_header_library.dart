/// B419: header library expansion — more UA families /
/// versions, Accept + language sets, client-hint and
/// device hint groups, cache/privacy groups, extra preset
/// templates, and staged / failure-aware probe ordering.
/// Forbidden hop-by-hop headers are stripped from every
/// combination this file builds (a manual Accept-Encoding
/// disables Dart auto-decompression — B405 red line).

const mangaForbiddenHeaders = {
  'host', 'content-length', 'connection', 'keep-alive',
  'proxy-connection', 'proxy-authorization',
  'transfer-encoding', 'te', 'trailer', 'upgrade',
  'accept-encoding', 'expect',
};

Map<String, String> stripForbiddenHeaders(Map<String, String> headers) => {
      for (final e in headers.entries)
        if (!mangaForbiddenHeaders.contains(e.key.trim().toLowerCase()))
          e.key: e.value,
    };

/// Extra UAs beyond MangaUaLibrary.all (13): older/newer
/// browser versions (some CDNs gate on version), other
/// Chromium shells, mobile Firefox, in-app and native-app
/// agents (APIs that whitelist app traffic).
class MangaUaLibraryExtra {
  MangaUaLibraryExtra._();
  static const chromeWin120 =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
  static const chromeWin136 =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36';
  static const chromeAndroid128 =
      'Mozilla/5.0 (Linux; Android 13; SM-S918B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36';
  static const edgeMac =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0';
  static const firefoxMac =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 14.7; rv:133.0) '
      'Gecko/20100101 Firefox/133.0';
  static const firefoxAndroid =
      'Mozilla/5.0 (Android 14; Mobile; rv:133.0) Gecko/133.0 Firefox/133.0';
  static const firefoxTablet =
      'Mozilla/5.0 (Android 14; Tablet; rv:133.0) Gecko/133.0 Firefox/133.0';
  static const safariMac17 =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15';
  static const safariIphone17 =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 '
      'Mobile/15E148 Safari/604.1';
  static const chromeIphone =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 '
      'Mobile/15E148 Safari/604.1';
  static const chromeIpad =
      'Mozilla/5.0 (iPad; CPU OS 18_1 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 '
      'Mobile/15E148 Safari/604.1';
  static const operaWin =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 OPR/116.0.0.0';
  /// Identical to chromeWin (Brave sends no distinct UA);
  /// kept for compatibility, excluded from [all] so probe
  /// slots are not wasted on a duplicate (B420).
  static const braveWin =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const duckDuckGoAndroid =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36 '
      'DuckDuckGo/5';
  static const androidWebView =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8 Build/AP2A.240905.003; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/131.0.0.0 Mobile Safari/537.36';
  static const okhttp = 'okhttp/4.12.0';
  static const dalvik =
      'Dalvik/2.1.0 (Linux; U; Android 14; Pixel 8 Build/AP2A.240905.003)';
  static const cfNetworkIos =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 '
      'CFNetwork/1568.200.51 Darwin/24.1.0';
  static const curl = 'curl/8.7.1';

  static const all = [
    chromeWin136, chromeWin120, chromeAndroid128, edgeMac,
    firefoxMac, firefoxAndroid, safariMac17, safariIphone17,
    chromeIphone, operaWin, androidWebView, firefoxTablet,
    chromeIpad, duckDuckGoAndroid, okhttp,
    dalvik, cfNetworkIos, curl,
  ];
}

/// Named header groups the probe/presets layer on.
class MangaHeaderGroupsExtra {
  MangaHeaderGroupsExtra._();
  static const acceptHtml = {
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,'
        'image/avif,image/webp,*/*;q=0.8',
  };
  static const acceptJson = {'Accept': 'application/json, text/plain, */*'};
  static const acceptImageStrict = {
    'Accept': 'image/avif,image/webp,image/png,image/jpeg,image/gif',
  };
  static const acceptImageWebp = {'Accept': 'image/webp,image/*,*/*;q=0.8'};
  static const acceptAny = {'Accept': '*/*'};
  static const langZhHans = {
    'Accept-Language': 'zh-Hans-CN,zh-Hans;q=0.9,zh;q=0.8,en;q=0.6',
  };
  static const langZhHant = {
    'Accept-Language': 'zh-TW,zh-Hant;q=0.9,zh;q=0.8,en;q=0.6',
  };
  static const langJaOnly = {'Accept-Language': 'ja-JP,ja;q=0.9'};
  static const langKo = {'Accept-Language': 'ko-KR,ko;q=0.9,en;q=0.7'};
  static const langEnGb = {'Accept-Language': 'en-GB,en;q=0.9'};
  static const langMulti = {
    'Accept-Language': 'zh-CN,zh;q=0.9,ja;q=0.8,en;q=0.7,ko;q=0.6',
  };
  static const clientHintsFull = {
    'Sec-CH-UA': '"Chromium";v="131", "Google Chrome";v="131", '
        '"Not?A_Brand";v="99"',
    'Sec-CH-UA-Mobile': '?0',
    'Sec-CH-UA-Platform': '"Windows"',
    'Sec-CH-UA-Arch': '"x86"',
    'Sec-CH-UA-Bitness': '"64"',
    'Sec-CH-UA-Model': '""',
    'Sec-CH-UA-Platform-Version': '"15.0.0"',
    'Sec-CH-UA-Full-Version-List': '"Chromium";v="131.0.6778.86", '
        '"Google Chrome";v="131.0.6778.86", "Not?A_Brand";v="99.0.0.0"',
  };
  static const clientHintsMobile = {
    'Sec-CH-UA': '"Chromium";v="131", "Google Chrome";v="131"',
    'Sec-CH-UA-Mobile': '?1',
    'Sec-CH-UA-Platform': '"Android"',
    'Sec-CH-UA-Model': '"Pixel 8"',
    'Sec-CH-UA-Platform-Version': '"14.0.0"',
  };
  static const deviceHints = {
    'Viewport-Width': '1280',
    'DPR': '2',
    'Device-Memory': '8',
    'Downlink': '10',
    'ECT': '4g',
    'RTT': '50',
    'Save-Data': 'off',
  };
  static const cacheRevalidate = {
    'Cache-Control': 'max-age=0',
    'Pragma': 'no-cache',
  };
  static const cacheNoStore = {'Cache-Control': 'no-store'};
  static const privacy = {'DNT': '1', 'Sec-GPC': '1'};
  static const xhr = {'X-Requested-With': 'XMLHttpRequest'};
  static const priorityImage = {'Priority': 'i'};
  static const upgradeInsecure = {'Upgrade-Insecure-Requests': '1'};

  /// Priority order (B420): groups most likely to flip a
  /// 403/400 first, so capped probing reaches them.
  static const all = [
    clientHintsFull, xhr, privacy, deviceHints, acceptHtml,
    langZhHans, acceptJson, langZhHant, clientHintsMobile,
    acceptImageStrict, langJaOnly, langKo, acceptAny,
    cacheRevalidate, priorityImage, upgradeInsecure,
    langMulti, langEnGb, acceptImageWebp, cacheNoStore,
  ];
}

/// Referer forms worth probing, deduped, http(s) only;
/// '' (no Referer) always last.
List<String> mangaRefererForms({
  String? sourceRoot,
  String? detailUrl,
  String? imageUrl,
}) {
  String rootOf(String? url) {
    final uri = Uri.tryParse((url ?? '').trim());
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}/';
  }

  final forms = <String>[];
  for (final form in [
    rootOf(sourceRoot),
    (detailUrl ?? '').trim(),
    rootOf(detailUrl),
    rootOf(imageUrl),
  ]) {
    if (form.startsWith('http') && !forms.contains(form)) forms.add(form);
  }
  forms.add('');
  return forms;
}
