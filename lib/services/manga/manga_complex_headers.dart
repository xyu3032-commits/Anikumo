/// B402: complex header sets — full browser header order,
/// Sec-CH-UA client hints derived from the UA, priority /
/// fetch-metadata headers, {variable} substitution in
/// custom headers, cookie merging across domains, header
/// conflict resolution, and per-domain header policies.
/// Pure logic; values the user set always win.

/// Canonical browser send order (Chrome-like). Unknown
/// headers keep their relative order after these.
const mangaHeaderOrder = [
  'host', 'connection', 'sec-ch-ua', 'sec-ch-ua-mobile',
  'sec-ch-ua-platform', 'upgrade-insecure-requests',
  'user-agent', 'accept', 'sec-fetch-site', 'sec-fetch-mode',
  'sec-fetch-user', 'sec-fetch-dest', 'referer',
  'accept-encoding', 'accept-language', 'priority', 'cookie',
];

Map<String, String> orderMangaHeaders(Map<String, String> headers) {
  final byLower = <String, MapEntry<String, String>>{};
  for (final e in headers.entries) {
    byLower[e.key.toLowerCase()] = e;
  }
  final out = <String, String>{};
  for (final name in mangaHeaderOrder) {
    final e = byLower.remove(name);
    if (e != null) out[e.key] = e.value;
  }
  for (final e in byLower.values) {
    out[e.key] = e.value;
  }
  return out;
}

/// Client hints matching a Chrome-family UA; empty for
/// non-Chromium UAs (sending them would be a tell).
Map<String, String> mangaClientHints(String userAgent) {
  final chrome = RegExp(r'Chrome/(\d+)').firstMatch(userAgent);
  if (chrome == null) return const {};
  final major = chrome.group(1)!;
  final mobile = userAgent.contains('Mobile') || userAgent.contains('Android');
  final platform = userAgent.contains('Windows')
      ? '"Windows"'
      : userAgent.contains('Android')
          ? '"Android"'
          : userAgent.contains('Macintosh') || userAgent.contains('iPhone')
              ? '"macOS"'
              : '"Linux"';
  final brand = userAgent.contains('Edg/')
      ? '"Microsoft Edge";v="$major", "Chromium";v="$major"'
      : userAgent.contains('SamsungBrowser')
          ? '"Samsung Internet";v="$major", "Chromium";v="$major"'
          : '"Google Chrome";v="$major", "Chromium";v="$major", '
              '"Not?A_Brand";v="99"';
  return {
    'Sec-CH-UA': brand,
    'Sec-CH-UA-Mobile': mobile ? '?1' : '?0',
    'Sec-CH-UA-Platform': platform,
  };
}

/// Fetch-metadata + priority for a request kind:
/// 'page' (document), 'image', 'api' (fetch/XHR).
Map<String, String> mangaFetchMetadata(String kind, {bool crossSite = true}) {
  final site = crossSite ? 'cross-site' : 'same-origin';
  return switch (kind) {
    'image' => {
        'Sec-Fetch-Dest': 'image',
        'Sec-Fetch-Mode': 'no-cors',
        'Sec-Fetch-Site': site,
        'Priority': 'i',
      },
    'api' => {
        'Sec-Fetch-Dest': 'empty',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Site': site,
        'Priority': 'u=1, i',
      },
    _ => {
        'Sec-Fetch-Dest': 'document',
        'Sec-Fetch-Mode': 'navigate',
        'Sec-Fetch-Site': 'none',
        'Sec-Fetch-User': '?1',
        'Upgrade-Insecure-Requests': '1',
        'Priority': 'u=0, i',
      },
  };
}

/// Substitute {host} {origin} {scheme} {path} {referer}
/// {url} in a custom header value for [url].
String substituteMangaHeaderVars(
  String value, {
  required String url,
  String? referer,
}) {
  final uri = Uri.tryParse(url);
  if (uri == null) return value;
  return value
      .replaceAll('{host}', uri.host)
      .replaceAll('{origin}', uri.host.isEmpty ? '' : uri.origin)
      .replaceAll('{scheme}', uri.scheme)
      .replaceAll('{path}', uri.path)
      .replaceAll('{referer}', referer ?? '')
      .replaceAll('{url}', url);
}

/// Merge header layers low→high priority. Case-insensitive
/// conflicts: higher layer wins, EXCEPT Cookie, whose
/// pairs merge (later layer wins per cookie name).
Map<String, String> mergeMangaHeaderLayers(
  List<Map<String, String>> layers,
) {
  final out = <String, String>{};
  void put(String key, String value) {
    if (key.trim().isEmpty || value.trim().isEmpty) return;
    if (key.toLowerCase() == 'cookie') {
      final existingKey =
          out.keys.where((k) => k.toLowerCase() == 'cookie').firstOrNull;
      if (existingKey != null) {
        out[existingKey] = mergeMangaCookieHeaders(out[existingKey]!, value);
        return;
      }
    }
    out.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
    out[key.trim()] = value.trim();
  }

  for (final layer in layers) {
    layer.forEach(put);
  }
  return out;
}

/// Merge two Cookie header values; [later] wins per name,
/// order = first-seen.
String mergeMangaCookieHeaders(String earlier, String later) {
  final pairs = <String, String>{};
  for (final header in [earlier, later]) {
    for (final part in header.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      pairs[part.substring(0, eq).trim()] = part.substring(eq + 1).trim();
    }
  }
  return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Cookie header for [host] from a domain→cookies jar:
/// exact host and parent domains ride along, the longest
/// (most specific) domain wins per cookie name.
String mangaCookieHeaderForHost(
  String host,
  Map<String, Map<String, String>> jar,
) {
  final domains = jar.keys
      .map((d) => d.startsWith('.') ? d.substring(1) : d)
      .where((d) => host == d || host.endsWith('.$d'))
      .toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  final pairs = <String, String>{};
  for (final domain in domains) {
    final cookies = jar[domain] ?? jar['.$domain'] ?? const {};
    cookies.forEach((k, v) => pairs[k] = v);
  }
  return pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// Per-domain header policy: keys are exact hosts,
/// '.parent' suffixes, or '*' — most specific wins,
/// merged over [base] with conflict rules above.
Map<String, String> applyMangaDomainPolicy(
  Map<String, String> base, {
  required String url,
  required Map<String, Map<String, String>> policies,
}) {
  final host = Uri.tryParse(url)?.host ?? '';
  final layers = <Map<String, String>>[base];
  if (policies.containsKey('*')) layers.add(policies['*']!);
  final suffixes = policies.keys
      .where((k) => k.startsWith('.') && host.endsWith(k))
      .toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  for (final s in suffixes) {
    layers.add(policies[s]!);
  }
  if (policies.containsKey(host)) layers.add(policies[host]!);
  return mergeMangaHeaderLayers(layers);
}

/// One-call complex set: browser defaults + client hints +
/// fetch metadata + user layers (vars substituted), ordered.
Map<String, String> buildMangaComplexHeaders({
  required String url,
  required String userAgent,
  String kind = 'image',
  String? referer,
  List<Map<String, String>> userLayers = const [],
  Map<String, Map<String, String>> domainPolicies = const {},
}) {
  final uri = Uri.tryParse(url);
  final crossSite = referer == null ||
      Uri.tryParse(referer)?.host != uri?.host;
  var merged = mergeMangaHeaderLayers([
    {
      'User-Agent': userAgent,
      'Accept': kind == 'image'
          ? 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8'
          : 'text/html,application/json,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
      ...mangaClientHints(userAgent),
      ...mangaFetchMetadata(kind, crossSite: crossSite),
    },
    for (final layer in userLayers)
      {
        for (final e in layer.entries)
          // B405: Accept-Encoding must stay transport-owned.
          // Setting it manually disables Dart HttpClient
          // auto-decompression, so gzip/br page bytes failed
          // the image-magic check on EVERY source (black
          // reader). Drop it from every layer.
          if (e.key.toLowerCase() != 'accept-encoding')
            e.key: substituteMangaHeaderVars(e.value, url: url, referer: referer),
      },
  ]);
  if (domainPolicies.isNotEmpty) {
    merged = applyMangaDomainPolicy(merged, url: url, policies: domainPolicies);
  }
  return orderMangaHeaders(merged);
}
