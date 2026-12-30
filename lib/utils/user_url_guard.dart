/// B396 (#10): the one shared validator for every
/// user-supplied subscription / sync address (danmaku
/// shield words, OP/ED skip marks, novel purification
/// rules, list collab, offline-pack index). Before
/// this batch each surface checked something slightly
/// different — some refused only `user:pass@host`,
/// one had a short query-key list, one checked almost
/// nothing — so a credential riding in the query
/// (`?token=…`, `?api_key=…`) could still land in
/// settings, backups and logs.
///
/// Rule: plain http(s), a real host, no userInfo, and
/// no credential-looking query parameter. Ordinary
/// parameters (`?page=2`, `?author=x`, `?monkey=1`)
/// stay allowed: keys are split on separators and
/// camelCase humps and matched per segment, so
/// `author` / `monkey` do not trip `auth` / `key`.
library;

/// Query-key segments that mark a credential.
const Set<String> _credentialSegments = {
  'token',
  'key',
  'passwd',
  'password',
  'pwd',
  'secret',
  'auth',
  'authorization',
  'credential',
  'credentials',
  'session',
  'cookie',
  'signature',
  'sig',
  'bearer',
  'private',
};

/// Whole normalized keys (separators removed) that
/// mark a credential even without a segment split,
/// e.g. `apikey`, `accesstoken`, `authkey`.
const Set<String> _credentialWholeKeys = {
  'apikey',
  'xapikey',
  'accesstoken',
  'refreshtoken',
  'idtoken',
  'authtoken',
  'authkey',
  'accesskey',
  'secretkey',
  'privatekey',
  'clientsecret',
  'sessionid',
  'passwd',
  'password',
};

List<String> _keySegments(String key) {
  final spaced = key.replaceAllMapped(
    RegExp(r'(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])'),
    (_) => ' ',
  );
  return [
    for (final part in spaced.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
      if (part.isNotEmpty) part,
  ];
}

/// True when [key] (one query parameter name) looks
/// like it carries a credential.
bool isCredentialQueryKey(String key) {
  final segments = _keySegments(key);
  if (segments.any(_credentialSegments.contains)) return true;
  final whole = segments.join();
  if (_credentialWholeKeys.contains(whole)) return true;
  // Fused forms like `tokenvalue` / `mytoken` /
  // `secretstuff`: a credential word glued to either
  // end still counts. `author` is safe (starts with
  // `auth` only when the rest is not `or…`).
  for (final word in const ['token', 'secret', 'passwd', 'password']) {
    if (whole.startsWith(word) || whole.endsWith(word)) return true;
  }
  if (whole.startsWith('auth') && !whole.startsWith('author')) {
    return true;
  }
  return false;
}

/// True when [uri] carries credentials anywhere they
/// would persist: userInfo or a credential query key.
bool uriCarriesCredentials(Uri uri) {
  if (uri.userInfo.isNotEmpty) return true;
  return uri.queryParameters.keys.any(isCredentialQueryKey);
}

/// Normalizes a user-typed http(s) address, or null
/// when it is not a plain credential-free URL.
/// [placeholders] (e.g. `{query}`) are substituted
/// with a dummy segment for validation only; the
/// returned string keeps the original template text.
String? normalizeUserHttpUrl(
  String raw, {
  List<String> placeholders = const [],
}) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  var probe = text;
  for (final placeholder in placeholders) {
    probe = probe.replaceAll(placeholder, 'x');
  }
  final uri = Uri.tryParse(probe);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty || uriCarriesCredentials(uri)) return null;
  return placeholders.isEmpty ? uri.toString() : text;
}
