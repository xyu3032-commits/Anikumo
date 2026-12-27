import 'package:dio/dio.dart';

import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 311 (#10): OP/ED 主题曲 + 识曲.
///
/// Theme songs come from the subject infobox (片头曲 /
/// 片尾曲 / 主题歌 …). There is no free keyless music
/// recognition service we can ship: the well-known ones
/// all need a personal token. So recognition is the B303
/// self-filled pattern — the user pastes their own token
/// and picks an audio clip; without a token the sheet
/// honestly degrades to the theme list plus an external
/// search, and says so. No recording permission is taken:
/// the clip is a file the user chooses.

class ThemeSong {
  const ThemeSong({required this.kind, required this.title, this.artist = ''});

  /// Infobox key as-is （片头曲 / 片尾曲 / 主题歌 …).
  final String kind;
  final String title;
  final String artist;

  String get searchQuery =>
      [title, artist].where((s) => s.trim().isNotEmpty).join(' ');
}

const _themeKeys = {'片头曲', '片尾曲', '主题歌', '主题曲', '插入歌', 'OP', 'ED', 'op', 'ed'};

/// Splits one infobox value like `「曲名」/ 歌手` or
/// `曲名（歌手）` into title + artist. Pure.
({String title, String artist}) splitThemeSongValue(String raw) {
  var text = raw.trim();
  var artist = '';
  final slash = text.lastIndexOf('/');
  if (slash > 0) {
    artist = text.substring(slash + 1).trim();
    text = text.substring(0, slash).trim();
  } else {
    final paren = RegExp(r'[（(]([^）)]+)[）)]\s*$').firstMatch(text);
    if (paren != null) {
      artist = paren.group(1)!.trim();
      text = text.substring(0, paren.start).trim();
    }
  }
  text = text
      .replaceAll(RegExp(r'^[「『《〈"\x27]+'), '')
      .replaceAll(RegExp(r'[」』》〉"\x27]+$'), '')
      .trim();
  return (title: text, artist: artist);
}

/// Theme songs from a subject infobox list (v0 `value` /
/// p1 `values` shapes both). Pure.
List<ThemeSong> parseThemeSongs(dynamic infobox) {
  if (infobox is! List) return const [];
  final songs = <ThemeSong>[];
  for (final item in infobox) {
    if (item is! Map) continue;
    final key = item['key']?.toString().trim() ?? '';
    if (!_themeKeys.contains(key)) continue;
    final raw = item['values'] ?? item['value'];
    final values = <String>[];
    if (raw is List) {
      for (final element in raw) {
        if (element is Map && element.containsKey('v')) {
          values.add(element['v'].toString());
        } else {
          values.add(element.toString());
        }
      }
    } else if (raw != null) {
      values.add(raw.toString());
    }
    for (final value in values) {
      // One infobox line may carry several songs.
      for (final part in value.split(RegExp(r'[;；\n]'))) {
        if (part.trim().isEmpty) continue;
        final split = splitThemeSongValue(part);
        if (split.title.isEmpty) continue;
        songs.add(
          ThemeSong(kind: key, title: split.title, artist: split.artist),
        );
      }
    }
  }
  return songs;
}

class MusicRecognition {
  const MusicRecognition({
    required this.title,
    this.artist = '',
    this.album = '',
  });

  final String title;
  final String artist;
  final String album;
}

/// Parses an AudD-style recognition payload
/// (`result.title/artist/album`); null when nothing was
/// recognized or the shape is foreign. Pure.
MusicRecognition? parseMusicRecognition(dynamic data) {
  if (data is! Map) return null;
  final result = data['result'];
  if (result is! Map) return null;
  final title = result['title']?.toString().trim() ?? '';
  if (title.isEmpty) return null;
  return MusicRecognition(
    title: title,
    artist: result['artist']?.toString().trim() ?? '',
    album: result['album']?.toString().trim() ?? '',
  );
}

/// External web search for a song (the no-token lane).
Uri themeSongSearchUri(ThemeSong song, {String workTitle = ''}) {
  final query = [
    workTitle,
    song.searchQuery,
  ].where((s) => s.trim().isNotEmpty).join(' ');
  return Uri.https('www.google.com', '/search', {'q': query});
}

abstract final class ThemeSongService {
  static bool get recognizeConfigured =>
      readSettingOrDefault(SettingsKeys.musicRecognizeToken).trim().isNotEmpty;

  /// Fetches the subject infobox and extracts theme songs.
  /// Empty on any failure (the sheet shows its empty state).
  static Future<List<ThemeSong>> fetch(int subjectId) async {
    try {
      final response = await Dio().get<dynamic>(
        '${ApiEndpoints.bangumiAPINextDomain}'
        '${ApiEndpoints.bangumiInfoByIDNext.replaceAll('{0}', '$subjectId')}',
        options: Options(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final data = response.data;
      if (data is Map) return parseThemeSongs(data['infobox']);
    } catch (_) {}
    return const [];
  }

  /// Recognizes a user-chosen audio clip with the user's
  /// own token. Null when unconfigured / unrecognized /
  /// failed — the caller keeps the honest degradation.
  static Future<MusicRecognition?> recognizeFile(String path) async {
    final token = readSettingOrDefault(SettingsKeys.musicRecognizeToken).trim();
    if (token.isEmpty) return null;
    try {
      final form = FormData.fromMap({
        'api_token': token,
        'file': await MultipartFile.fromFile(path),
        'return': 'apple_music,spotify',
      });
      final response = await Dio().post<dynamic>(
        'https://api.audd.io/',
        data: form,
        options: Options(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return parseMusicRecognition(response.data);
    } catch (_) {
      return null;
    }
  }
}

/// Batch 358 (#40): matches a recognition result to one
/// of the work's registered theme songs by normalized
/// title (case/space/punctuation-insensitive, either
/// side containing the other). Null when nothing is
/// close — the recognized track then stands alone.
ThemeSong? matchRecognizedTheme(
  MusicRecognition recognized,
  List<ThemeSong> songs,
) {
  String norm(String value) {
    final buffer = StringBuffer();
    for (final rune in value.toLowerCase().runes) {
      final isWord =
          (rune >= 0x30 && rune <= 0x39) || // digits
          (rune >= 0x61 && rune <= 0x7A) || // a-z
          rune >= 0x2E80; // CJK and beyond
      if (isWord) buffer.writeCharCode(rune);
    }
    return buffer.toString();
  }

  final target = norm(recognized.title);
  if (target.isEmpty) return null;
  for (final song in songs) {
    final candidate = norm(song.title);
    if (candidate.isEmpty) continue;
    if (candidate == target ||
        candidate.contains(target) ||
        target.contains(candidate)) {
      return song;
    }
  }
  return null;
}
