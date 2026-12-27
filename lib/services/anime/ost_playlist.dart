import 'dart:convert';

import 'package:media_kit/media_kit.dart' as mk;

import 'package:anikumo/services/anime/theme_songs.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 315 (#33): 作品 OST 歌单.
///
/// Theme songs themselves come from the B311 infobox
/// parse — there is no bundled audio source, so a track
/// normally has no playable URL and the honest lane is
/// external search/open, exactly like the theme sheet.
/// A track only plays in-app when it carries a direct
/// audio URL (user-pasted, or a future source that
/// provides one); the UI labels the two lanes and never
/// fake-plays. The playlist is a local JSON store.

class OstTrack {
  const OstTrack({
    required this.subjectId,
    required this.workTitle,
    required this.kind,
    required this.title,
    this.artist = '',
    this.url = '',
    this.episode = 0,
  });

  final int subjectId;
  final String workTitle;

  /// Infobox kind as-is （片头曲 / 片尾曲 / 插入歌 …).
  final String kind;
  final String title;
  final String artist;

  /// Direct audio URL; '' = external-open only.
  final String url;

  /// Batch 358 (#40): episode this song belongs to
  /// (0 = unknown); the playlist jump lane opens the
  /// work at this episode.
  final int episode;

  bool get playableInApp => url.trim().isNotEmpty;

  /// Stable identity for dedupe: same work + same song.
  String get key => '$subjectId|$kind|$title|$artist';

  String get searchQuery =>
      [workTitle, title, artist].where((s) => s.trim().isNotEmpty).join(' ');

  OstTrack copyWith({String? url, int? episode}) => OstTrack(
    subjectId: subjectId,
    workTitle: workTitle,
    kind: kind,
    title: title,
    artist: artist,
    url: url ?? this.url,
    episode: episode ?? this.episode,
  );

  Map<String, Object?> toJson() => {
    'subjectId': subjectId,
    'workTitle': workTitle,
    'kind': kind,
    'title': title,
    'artist': artist,
    'url': url,
    'episode': episode,
  };

  static OstTrack? fromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;
    return OstTrack(
      subjectId: json['subjectId'] is num
          ? (json['subjectId'] as num).toInt()
          : 0,
      workTitle: json['workTitle']?.toString() ?? '',
      kind: json['kind']?.toString() ?? '',
      title: title,
      artist: json['artist']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      episode: json['episode'] is num
          ? (json['episode'] as num).toInt().clamp(0, 9999)
          : 0,
    );
  }

  static OstTrack fromThemeSong(
    ThemeSong song, {
    required int subjectId,
    required String workTitle,
    int episode = 0,
  }) => OstTrack(
    subjectId: subjectId,
    workTitle: workTitle,
    kind: song.kind,
    title: song.title,
    artist: song.artist,
    episode: episode,
  );

  /// Batch 358 (#40): a recognition result collected
  /// into the playlist. [matched] is the theme song it
  /// matched (kind/title/artist from the infobox), or
  /// null for a free-standing recognized track.
  static OstTrack fromRecognition(
    MusicRecognition recognized, {
    required int subjectId,
    required String workTitle,
    ThemeSong? matched,
    int episode = 0,
  }) => OstTrack(
    subjectId: subjectId,
    workTitle: workTitle,
    kind: matched?.kind ?? '',
    title: matched?.title ?? recognized.title,
    artist: matched?.artist.isNotEmpty == true
        ? matched!.artist
        : recognized.artist,
    episode: episode,
  );
}

/// Pure playlist codec: JSON list, deduped by track key
/// (first wins), corrupt entries dropped.
abstract final class OstPlaylistCodec {
  static String encode(List<OstTrack> tracks) =>
      jsonEncode([for (final t in dedupe(tracks)) t.toJson()]);

  static List<OstTrack> decode(String raw) {
    if (raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return dedupe([for (final entry in decoded) ?OstTrack.fromJson(entry)]);
    } catch (_) {
      return const [];
    }
  }

  static List<OstTrack> dedupe(List<OstTrack> tracks) {
    final seen = <String>{};
    return [
      for (final track in tracks)
        if (seen.add(track.key)) track,
    ];
  }
}

abstract final class OstPlaylistStore {
  static List<OstTrack> load() => OstPlaylistCodec.decode(
    readSettingOrDefault(SettingsKeys.ostPlaylistJson),
  );

  static Future<void> _save(List<OstTrack> tracks) => GStorage.putSetting(
    SettingsKeys.ostPlaylistJson,
    OstPlaylistCodec.encode(tracks),
  );

  static bool contains(OstTrack track) => load().any((t) => t.key == track.key);

  /// Adds [track]; returns false when already collected.
  static Future<bool> add(OstTrack track) async {
    final tracks = load();
    if (tracks.any((t) => t.key == track.key)) return false;
    await _save([...tracks, track]);
    return true;
  }

  static Future<void> remove(OstTrack track) => _save([
    for (final t in load())
      if (t.key != track.key) t,
  ]);

  /// Attaches / clears a direct audio URL on a collected
  /// track (the in-app playback lane).
  static Future<void> setEpisode(OstTrack track, int episode) => _save([
    for (final t in load())
      if (t.key == track.key)
        t.copyWith(episode: episode.clamp(0, 9999))
      else
        t,
  ]);

  static Future<void> setUrl(OstTrack track, String url) => _save([
    for (final t in load())
      if (t.key == track.key) t.copyWith(url: url.trim()) else t,
  ]);
}

/// In-app audio for tracks with a direct URL, on the
/// app's existing media_kit engine. One shared player;
/// starting a track replaces whatever was playing.
abstract final class OstAudioPlayer {
  static mk.Player? _player;
  static String _playingKey = '';

  static String get playingKey => _playingKey;

  static Future<void> play(OstTrack track) async {
    if (!track.playableInApp) return;
    _player ??= mk.Player();
    _playingKey = track.key;
    await _player!.open(mk.Media(track.url.trim()));
  }

  static Future<void> stop() async {
    _playingKey = '';
    try {
      await _player?.stop();
    } catch (_) {}
  }
}
