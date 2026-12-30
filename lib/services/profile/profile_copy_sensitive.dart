import 'package:anikumo/services/storage/settings_keys.dart';

/// B396 (#1): which setting keys may travel between
/// profiles during a profile copy.
///
/// Whitelist-first, deny-by-default:
///  1. A key in the explicit sensitive table below, or
///     matching a sensitive pattern, NEVER copies —
///     credentials, cookies, sessions, user-filled
///     addresses that may embed a key (TTS / OCR / S3 /
///     subscription / proxy / WebDAV / source repos),
///     device ids, PIN / privacy / guest state and
///     account identity all stay in the source profile.
///  2. Only keys registered in [SettingsKeys.all] (plus
///     the known-safe dynamic `shortcut_*` bindings)
///     copy at all. An unregistered / legacy / future
///     key is skipped, not copied: when a new setting
///     is added, registering it opts it into copying,
///     and the table + patterns below still veto it if
///     it looks like a credential. Over-blocking a
///     harmless preference is acceptable; leaking a
///     credential into another profile is not.

/// Explicit sensitive keys (lowercase). Grouped by the
/// credential / address / identity they carry; several
/// would also match a pattern below, but are listed so
/// the veto survives a pattern edit.
const Set<String> profileCopySensitiveKeys = {
  // WebDAV sync account + address.
  'webdavpasswd', 'webdavurl', 'webdavusername',
  'webdavenable', 'webdavenablecollect',
  'webdavenabledanmakushield', 'webdavenablehistory',
  'webdavincrementalsync', 'webdavsyncrootmigrated',
  // Proxy address (may embed user:pass@) + toggles.
  'proxyurl', 'proxytesturl', 'proxyenable',
  'proxyconfigured', 'enablebangumiproxy',
  'enablegitproxy', 'enablesystemproxy',
  // Account tokens / sessions / identity.
  'bangumiaccesstoken', 'bangumiaccountprofiles',
  'bangumicurrentaccountid', 'filmbangumiusername',
  'filmtmdbsessionid', 'filmtmdbaccountid',
  'filmtmdbusername', 'anilistaccesstoken',
  'githubaccesstoken', 'githubusername',
  'githubavatarurl', 'githubsyncrepo',
  'githublastknownexportedat', 'githublastsyncat',
  'danmakuappid', 'danmakuappkey', 'musicrecognizetoken',
  'expiredsynctokensjson', 'profiledisplayname',
  // Bring-your-own API keys + user-filled endpoints.
  'tmdbapikey', 'onlinesubtitleapikey',
  'aiassistantapikey', 'aiassistantbaseurl',
  'airecapapikey', 'airecapendpoint',
  'novelttsapikey', 'novelttsendpoint',
  'mangaocrapikey', 'mangaocrendpoint',
  's3backupaccesskey', 's3backupsecretkey',
  's3backupendpoint', 's3backupbucket', 's3backupprefix',
  's3backupregion', 's3backupallowhttp',
  'novelttsallowhttp', 'mangaocrallowhttp',
  // Cookie jars / login state / per-source variables
  // (rule scripts stash tokens in these).
  'plugincookiesjson', 'novelcookiejarjson',
  'mangajscookiesjson', 'mangaaccountsessionsjson',
  'novellogininfojson', 'novelsourcevarsjson',
  'mangajsdatajson',
  // User-filled addresses / subscriptions / source
  // definitions — any of these may embed a key in the
  // URL or headers, so none of them travel.
  'customsubtitlesourceurl', 'localpostercustomsourceurl',
  'rulerepositoryurl', 'skipsubscriptionurl',
  'skipsubscriptionurlsjson', 'skipsubscriptionlastsyncms',
  'shieldwordsubscriptions', 'novelpurificationsubsjson',
  'offlinepackupdateurl', 'offlinepackupdatelastcheckms',
  'watchroomrelayurl', 'syncplayendpoint',
  'syncplayusername', 'nasvideoserversjson',
  'novelinstalledsourcesjson', 'videoinstalledsourcesjson',
  'mangajssourcesjson', 'novelrsssourcesjson',
  'newssourcesjson', 'videorepositoriesjson',
  'animefeaturereposjson', 'mangafeaturereposjson',
  'novelfeaturereposjson', 'filmfeaturereposjson',
  'mangasourcerepos',
  // Device ids + sync bookkeeping tied to them.
  'aiassistantdeviceid', 'danmakushieldsyncdeviceid',
  'danmakushieldsyncstate', 'danmakushieldsynccorruptstate',
  'historysyncdeviceid', 'historysyncsequence',
  'historysyncsnapshotinitialized', 'zonesyncstatejson',
  'syncconflictsjson', 'syncrollbackjson',
  // PIN / privacy / guest / app-lock state. The hidden
  // markers inside privacySpaceJson travel separately
  // (merged, PIN fields stripped) — never raw.
  'privacyspacejson', 'privacydisguiseenabled',
  'privacydisguisename', 'privacyidlelockminutes',
  'privacyrelockminutes', 'pinlockhash',
  'pinattemptstatejson', 'applockenabled',
  'applockgraceminutes', 'guestmode',
  'guestmodelimitminutes', 'guestmodestartedatms',
  'guesttempfavoritesjson', 'privatemode',
  // Backup passwords + their enable switches (an
  // enabled backup with no password in the target
  // would silently run unencrypted / against nothing).
  'autobackuppassword', 'cloudbackuppassword',
  'autobackupenabled', 'autobackupencrypted',
  'autobackupintervaldays', 'autobackupkeepcount',
  'cloudbackupenabled', 'lastautobackupms',
  'lastcloudbackupms',
  // Device-local paths / bookmarks / profile registry
  // cross-references.
  'downloaddirectory', 'downloaddirectorybookmark',
  'downloaddirectoryhistory', 'videowallpaperpath',
  'customfontname', 'customfontfamily', 'customfontserial',
  'familymainprofileid', 'familymirrorenabled',
};

/// Known-safe keys that a broad pattern below would
/// otherwise veto (keyboard bindings, not credentials).
const Set<String> _profileCopySafeExceptions = {
  'arrowkeyskiptime', 'headsetkeysenabled',
  'headsetkeysjson', 'desktopglobalhotkeybindings',
  'desktopglobalhotkeysenabled', 'resumepromptdismissedkey',
  // 'keyword' / 'bookmark' / 'report' contain a broad
  // pattern substring but carry no credential.
  'notificationkeywords', 'rulesandboxkeyword',
  'mangacloudbookmarkenabled', 'novelbookmarksjson',
  'videobookmarksjson', 'watchgoalweeklyreportenabled',
  'watchgoalweeklyreportlastweek',
};

/// Sensitive substrings (lowercase). Deliberately
/// broad — a future `fooRefreshToken` / `barEndpoint`
/// is vetoed even before anyone updates the table.
const List<String> _profileCopySensitivePatterns = [
  'token', 'passwd', 'password', 'cookie', 'session',
  'secret', 'credential', 'proxy', 'device', 'apikey',
  'appkey', 'accesskey', 'privatekey', 'authkey',
  'signingkey', 'key', 'auth', 'login', 'account',
  'endpoint', 'url', 'address', 'repos', 'repository',
  'subscription', 's3', 'webdav', 'salt', 'hash',
  'directory', 'certificate',
];

/// True when [key] must never be copied between
/// profiles. Pure — unit-tested.
///
/// `pin` is matched narrowly (`pinLock…`, `pinAttempt…`,
/// `pinCode…`, a bare `pin`) so pinned-favorites keys
/// (`mangaPinnedJson`, `filmLinePinsJson`) still copy.
bool isSensitiveSettingKey(String key) {
  final k = key.toLowerCase();
  if (_profileCopySafeExceptions.contains(k)) return false;
  if (profileCopySensitiveKeys.contains(k)) return true;
  if (k == 'pin' ||
      k.startsWith('pinlock') ||
      k.startsWith('pinattempt') ||
      k.startsWith('pinhash') ||
      k.contains('pincode') ||
      k.contains('privacy') ||
      k.contains('guest') ||
      k.contains('applock')) {
    return true;
  }
  return _profileCopySensitivePatterns.any(k.contains);
}

/// Registered setting key names — the copy whitelist.
final Set<String> _registeredSettingKeys = {
  for (final key in SettingsKeys.all) key.name,
};

/// Whitelist decision for one setting-box entry: copy
/// only a registered, non-sensitive key (or a known
/// safe dynamic keyboard binding). Unknown keys never
/// copy. Pure — unit-tested.
bool isCopyableSettingKey(String key) {
  if (isSensitiveSettingKey(key)) return false;
  if (_registeredSettingKeys.contains(key)) return true;
  return key.startsWith('shortcut_');
}

/// True when a whole engine table (a `liuguang_<table>`
/// box) must not copy: download records point at files
/// the source profile owns, sync tables carry device /
/// account state, and settings-like tables may hold
/// source addresses or credentials. Pure.
bool isSensitiveCopyTable(String base) {
  final b = base.toLowerCase();
  return b.contains('download') ||
      b.contains('cookie') ||
      b.contains('token') ||
      b.contains('session') ||
      b.contains('auth') ||
      b.contains('secret') ||
      b.contains('password') ||
      b.contains('credential') ||
      b.contains('proxy') ||
      b.contains('sync') ||
      b.endsWith('_settings') ||
      b.endsWith('_setting') ||
      b.endsWith('_config') ||
      b.endsWith('_credentials');
}
