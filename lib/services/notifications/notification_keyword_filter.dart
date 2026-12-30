import '../storage/safe_settings.dart';
import '../storage/storage.dart';

/// B392 (#19): notification keyword filter.
///
/// When keywords are set, update notifications
/// (anime / novel / film) only post a system ping when
/// the title or body contains one of them; the in-app
/// inbox record always stands, and other groups
/// (downloads, digest, sync...) are never filtered.
/// Empty keyword list = no filtering, the default.
abstract final class NotificationKeywordFilter {
  /// Splits on commas, whitespace and newlines;
  /// de-duplicates case-insensitively. Pure.
  static List<String> parse(String raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,，、;；\n\r]+'))) {
      final word = part.trim();
      if (word.isEmpty) continue;
      if (seen.add(word.toLowerCase())) out.add(word);
    }
    return out;
  }

  /// True when the ping may post: no keywords set, or
  /// title/body contains one (case-insensitive). Pure.
  static bool allows({
    required String title,
    required String body,
    required List<String> keywords,
  }) {
    if (keywords.isEmpty) return true;
    final haystack = '$title\n$body'.toLowerCase();
    return keywords.any((k) => haystack.contains(k.toLowerCase()));
  }

  static List<String> get keywords =>
      parse(readSettingOrDefault(SettingsKeys.notificationKeywords));

  static Future<void> save(String raw) async {
    try {
      await GStorage.putSetting(
        SettingsKeys.notificationKeywords,
        parse(raw).join(', '),
      );
    } catch (_) {}
  }

  /// Whether an update ping with this title/body may
  /// post under the current keywords.
  static bool allowsUpdate(String title, String body) =>
      allows(title: title, body: body, keywords: keywords);
}
