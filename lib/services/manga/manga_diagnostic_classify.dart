/// B398-B: pure classification of manga source diagnostic
/// outcomes, so the diagnostics report can tell the user
/// WHY a source failed and what to do next instead of only
/// dumping the raw error text.
///
/// Deliberately dependency-free (no Flutter, no i18n): the
/// page maps [MangaDiagnosticCategory] to localized label /
/// advice strings, and this file stays unit-testable with
/// plain inputs. Classification is keyword-based on the
/// error text the device actually produced; order matters
/// and is documented per branch.
enum MangaDiagnosticCategory {
  /// The site put up a verification wall (Cloudflare /
  /// captcha / login gate). Fixable by the user personally
  /// clearing the wall in a WebView so the earned cookies
  /// ride later requests (verification page / web login).
  verification,

  /// The source script itself crashed in the JS engine
  /// (unsupported API, null dereference, ...). Not fixable
  /// by retrying; the source needs an update or a report.
  engineIncompatible,

  /// The site answered but its address / page structure no
  /// longer matches what the source parses (404, parse of
  /// an empty / unexpected body).
  sourceChanged,

  /// The step succeeded yet returned zero items. Kept
  /// separate from [sourceChanged]: it often means the
  /// content was filtered / login-gated, not that the
  /// request failed.
  emptyResult,

  /// Transport-level failure: timeout, DNS, refused /
  /// reset connection, TLS, gateway errors.
  network,

  /// B403: the site wants an account session (401 / login
  /// wording / access-block:login from MangaHttp).
  loginRequired,

  /// B403: geo/region restriction (access-block:region).
  regionBlocked,

  /// B403: rate limited (429 / access-block:rate-limit);
  /// waiting, not fixing, is the remedy.
  rateLimited,

  /// B409: HTTP 400 — the server rejected the request's
  /// spelling (headers / body / query encoding). The
  /// transport already retried equivalent spellings;
  /// still-400 usually means the source's parameters no
  /// longer match the site's API.
  badRequest,

  /// Anything else; the raw error in the report is the
  /// evidence to hand to a developer.
  unknown,
}

class MangaDiagnosticFinding {
  const MangaDiagnosticFinding(this.category, {this.verificationUrl});

  final MangaDiagnosticCategory category;

  /// For [MangaDiagnosticCategory.verification], the site
  /// URL extracted from the error text when present, so
  /// the page can offer a tappable "完成验证" entry that
  /// opens the verification WebView on that exact page.
  final String? verificationUrl;
}

final _urlPattern = RegExp(r'https?://[^\s)）\]】>"]+');

String? _extractUrl(String text) {
  final match = _urlPattern.firstMatch(text);
  if (match == null) return null;
  // Trim sentence punctuation glued onto the URL.
  return match.group(0)!.replaceAll(RegExp(r'[.,;:，。；：]+$'), '');
}

bool _hasAny(String haystack, List<String> needles) =>
    needles.any(haystack.contains);

/// Classifies one diagnostic step outcome.
///
/// Pass [errorText] for a failed step, or
/// `resultCount: 0` for a step that succeeded with no
/// items (yields [MangaDiagnosticCategory.emptyResult]).
/// Successful steps with items are not findings and must
/// not be classified.
MangaDiagnosticFinding classifyMangaDiagnostic({
  String? errorText,
  int? resultCount,
}) {
  assert(
    (errorText != null && errorText.trim().isNotEmpty) ||
        resultCount == null ||
        resultCount == 0,
    'only classify failures or zero-result successes',
  );
  final raw = (errorText ?? '').trim();
  if (raw.isEmpty) {
    return const MangaDiagnosticFinding(MangaDiagnosticCategory.emptyResult);
  }
  final text = raw.toLowerCase();

  // 0. B403: explicit access-block markers annotated by
  //    MangaHttp (detectMangaAccessBlock) win over every
  //    keyword bucket below.
  if (text.contains('access-block:login')) {
    return MangaDiagnosticFinding(
      MangaDiagnosticCategory.loginRequired,
      verificationUrl: _extractUrl(raw),
    );
  }
  if (text.contains('access-block:region')) {
    return const MangaDiagnosticFinding(
      MangaDiagnosticCategory.regionBlocked,
    );
  }
  if (text.contains('access-block:rate-limit') ||
      text.contains('too many requests') ||
      text.contains('http 429') ||
      text.contains('status code 429')) {
    return const MangaDiagnosticFinding(
      MangaDiagnosticCategory.rateLimited,
    );
  }
  if (text.contains('access-block:cloudflare')) {
    return MangaDiagnosticFinding(
      MangaDiagnosticCategory.verification,
      verificationUrl: _extractUrl(raw),
    );
  }
  if (RegExp(r'not available in your (country|region)|geo.?block|'
          r'region.?lock|地区限制|所在地区|仅限.{0,6}地区')
      .hasMatch(text)) {
    return const MangaDiagnosticFinding(
      MangaDiagnosticCategory.regionBlocked,
    );
  }

  // 1. Verification wall first: its text often also carries
  //    403 / fetch / timeout wording that would otherwise
  //    land in a later bucket. Device sample:
  //    "verification required (cloudflare) at https://…".
  if (_hasAny(text, const [
    'cloudflare',
    'captcha',
    'verification required',
    'mk_verification_required',
    'just a moment',
    'attention required',
    '人机验证',
    '需要验证',
    '完成验证',
    '验证码',
    '请先登录',
    'login required',
    'unauthorized',
    'http 401',
    'status code 401',
    'http 403',
    'status code 403',
  ])) {
    return MangaDiagnosticFinding(
      MangaDiagnosticCategory.verification,
      verificationUrl: _extractUrl(raw),
    );
  }

  // 2. JSON / body parse failures mean the site returned
  //    something the source did not expect (structure
  //    change, HTML error page) — checked before the
  //    generic JS-error bucket because "Unexpected token"
  //    also reads as a SyntaxError.
  if (_hasAny(text, const [
        'unexpected token',
        'not valid json',
        'invalid json',
        'formatexception',
        '解析失败',
        '解析为空',
        '解析结果为空',
      ]) ||
      _hasAny(text, const [
        'http 404',
        'status code 404',
        '404 not found',
        'http 410',
        'status code 410',
      ])) {
    return const MangaDiagnosticFinding(MangaDiagnosticCategory.sourceChanged);
  }

  // 3. Transport failures. The fetch-specific phrases come
  //    before the engine bucket: "TypeError: Failed to
  //    fetch" is a network failure wearing a JS costume,
  //    while the device sample "failed fetch: undefined"
  //    (no "to") is an engine gap and falls through.
  if (_hasAny(text, const [
    'failed to fetch',
    'network request failed',
    'timeout',
    'timed out',
    '步骤超时',
    '超时',
    'socketexception',
    'failed host lookup',
    'no address associated',
    'name or service not known',
    'dns',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection terminated',
    'network is unreachable',
    'handshake',
    'certificate',
    'http 502',
    'http 503',
    'http 504',
    'status code 502',
    'status code 503',
    'status code 504',
  ])) {
    return const MangaDiagnosticFinding(MangaDiagnosticCategory.network);
  }

  // 4. JS engine / source-script crashes. Device samples:
  //    "failed fetch: undefined" (hitomi),
  //    "cannot read property 'attributes' of null" (漫小肆).
  if (_hasAny(text, const [
    'undefined',
    'typeerror',
    'referenceerror',
    'syntaxerror',
    'rangeerror',
    'cannot read propert',
    'is not a function',
    'is not defined',
    'not a constructor',
    'quickjs',
    'js error',
    'javascript error',
    '脚本错误',
    '引擎不支持',
  ])) {
    return const MangaDiagnosticFinding(
      MangaDiagnosticCategory.engineIncompatible,
    );
  }

  // 4b. B409: HTTP 400 gets its own bucket (checked after
  //     verification/parse/network/engine wording, which
  //     can ride along in a 400's message).
  if (_hasAny(text, const [
    'http 400',
    'status code 400',
    'statuscode: 400',
    'invalid status code: 400',
    '400 bad request',
    'bad request',
  ])) {
    return const MangaDiagnosticFinding(MangaDiagnosticCategory.badRequest);
  }

  // 5. A bare "not found" with no status code still reads
  //    as the site having moved the content.
  if (text.contains('not found') || text.contains('不存在')) {
    return const MangaDiagnosticFinding(MangaDiagnosticCategory.sourceChanged);
  }

  return const MangaDiagnosticFinding(MangaDiagnosticCategory.unknown);
}
