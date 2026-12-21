import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B336 (#35): AI 片单生成器 — say a theme / mood /
/// time budget, get a playlist of real works.
///
/// Generation rides the assistant turn ([AiAssistantService.ask])
/// so every card is resolved against a real data source
/// and a candidate no source can find is dropped, never
/// faked — the same guarantee as the AI assistant.
/// Playlists save on-device (cards keep their real-source
/// identity via [AiCard.toJson]) and export as text/JSON.

const List<String> kPlaylistMoods = [
  '治愈',
  '热血',
  '搞笑',
  '悬疑',
  '感动',
  '轻松',
  '燃',
  '致郁',
];

const List<String> kPlaylistDurations = ['一晚看完', '一个周末', '长假慢慢看', '时长不限'];

const int kPlaylistMaxSaved = 30;
const int kPlaylistMaxCards = 12;

class AiPlaylist {
  const AiPlaylist({
    required this.id,
    required this.name,
    this.theme = '',
    this.mood = '',
    this.durationLabel = '',
    this.note = '',
    this.createdAtMs = 0,
    this.cards = const [],
  });

  final String id;
  final String name;
  final String theme;
  final String mood;
  final String durationLabel;

  /// The assistant's one-line reply when generated.
  final String note;
  final int createdAtMs;
  final List<AiCard> cards;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'theme': theme,
    'mood': mood,
    'duration': durationLabel,
    'note': note,
    'createdAtMs': createdAtMs,
    'cards': [for (final card in cards) card.toJson()],
  };

  static AiPlaylist? fromJson(dynamic json) {
    if (json is! Map) return null;
    final name = (json['name']?.toString() ?? '').trim();
    if (name.isEmpty) return null;
    final cards = <AiCard>[];
    final rawCards = json['cards'];
    if (rawCards is List) {
      for (final raw in rawCards) {
        final card = AiCard.fromJson(raw);
        if (card != null) cards.add(card);
        if (cards.length >= kPlaylistMaxCards) break;
      }
    }
    return AiPlaylist(
      id: (json['id']?.toString() ?? '').trim().isEmpty
          ? 'pl-${json['createdAtMs'] ?? 0}-$name'
          : json['id'].toString(),
      name: name,
      theme: json['theme']?.toString() ?? '',
      mood: json['mood']?.toString() ?? '',
      durationLabel: json['duration']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      cards: cards,
    );
  }
}

/// Default playlist name from the request parts. Pure.
String playlistName({
  String theme = '',
  String mood = '',
  String durationLabel = '',
}) {
  final parts = [
    for (final part in [theme.trim(), mood.trim(), durationLabel.trim()])
      if (part.isNotEmpty) part,
  ];
  return parts.isEmpty ? 'AI 片单' : '${parts.join(' · ')}片单';
}

/// The user turn sent to the assistant. Pure.
String buildPlaylistPrompt({
  String theme = '',
  String mood = '',
  String durationLabel = '',
  int count = 8,
}) {
  final wanted = count.clamp(3, kPlaylistMaxCards);
  final lines = <String>['帮我生成一个片单，推荐 $wanted 部作品。'];
  if (theme.trim().isNotEmpty) lines.add('主题：${theme.trim()}');
  if (mood.trim().isNotEmpty) lines.add('心情：${mood.trim()}');
  if (durationLabel.trim().isNotEmpty) {
    lines.add('时间预算：${durationLabel.trim()}，请按这个时长挑集数/篇幅合适的作品');
  }
  lines.add('每部给一句推荐理由，并说明为什么适合这个主题/心情/时长。');
  return lines.join('\n');
}

/// Assembles a playlist from an assistant answer: cards
/// are already real-source verified; duplicates by
/// [AiCard.dedupeKey] drop, order kept. Pure.
AiPlaylist assemblePlaylist({
  required String theme,
  required String mood,
  required String durationLabel,
  required String note,
  required List<AiCard> cards,
  required int createdAtMs,
}) {
  final seen = <String>{};
  final kept = <AiCard>[];
  for (final card in cards) {
    if (!seen.add(card.dedupeKey)) continue;
    kept.add(card);
    if (kept.length >= kPlaylistMaxCards) break;
  }
  return AiPlaylist(
    id: 'pl-$createdAtMs',
    name: playlistName(theme: theme, mood: mood, durationLabel: durationLabel),
    theme: theme.trim(),
    mood: mood.trim(),
    durationLabel: durationLabel.trim(),
    note: note.trim(),
    createdAtMs: createdAtMs,
    cards: kept,
  );
}

String encodePlaylists(List<AiPlaylist> playlists) => jsonEncode({
  'app': 'anikumo',
  'kind': 'ai-playlists',
  'version': 1,
  'playlists': [
    for (final playlist in playlists.take(kPlaylistMaxSaved)) playlist.toJson(),
  ],
});

/// Tolerant decode: bare list or wrapped object, bad rows
/// dropped, newest first, capped. Pure.
List<AiPlaylist> decodePlaylists(String raw) {
  if (raw.trim().isEmpty) return const [];
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const [];
  }
  final rows = decoded is Map ? decoded['playlists'] : decoded;
  if (rows is! List) return const [];
  final playlists = <AiPlaylist>[];
  for (final row in rows) {
    final playlist = AiPlaylist.fromJson(row);
    if (playlist != null) playlists.add(playlist);
  }
  playlists.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
  return playlists.take(kPlaylistMaxSaved).toList();
}

/// Human-readable export (share / paste anywhere). Pure.
String playlistExportText(AiPlaylist playlist) {
  final buffer = StringBuffer()..writeln(playlist.name);
  final meta = [
    if (playlist.theme.isNotEmpty) '主题：${playlist.theme}',
    if (playlist.mood.isNotEmpty) '心情：${playlist.mood}',
    if (playlist.durationLabel.isNotEmpty) '时长：${playlist.durationLabel}',
  ];
  if (meta.isNotEmpty) buffer.writeln(meta.join(' · '));
  if (playlist.note.isNotEmpty) buffer.writeln(playlist.note);
  for (var i = 0; i < playlist.cards.length; i++) {
    final card = playlist.cards[i];
    final score = (card.score ?? 0) > 0
        ? '（${card.score!.toStringAsFixed(1)}）'
        : '';
    buffer.writeln('${i + 1}. 《${card.title}》$score');
    if (card.reason.isNotEmpty) buffer.writeln('   ${card.reason}');
  }
  return buffer.toString().trim();
}

abstract final class AiPlaylistService {
  static List<AiPlaylist> loadSaved() =>
      decodePlaylists(readSettingOrDefault(SettingsKeys.aiPlaylistsJson));

  static Future<void> saveAll(List<AiPlaylist> playlists) =>
      GStorage.putSetting(
        SettingsKeys.aiPlaylistsJson,
        encodePlaylists(playlists),
      );

  /// Prepends [playlist] (same id replaces), capped.
  static Future<List<AiPlaylist>> saveOne(AiPlaylist playlist) async {
    final all = [
      playlist,
      for (final saved in loadSaved())
        if (saved.id != playlist.id) saved,
    ].take(kPlaylistMaxSaved).toList();
    await saveAll(all);
    return all;
  }

  static Future<List<AiPlaylist>> deleteOne(String id) async {
    final all = [
      for (final saved in loadSaved())
        if (saved.id != id) saved,
    ];
    await saveAll(all);
    return all;
  }

  /// One generation turn through the assistant rotation;
  /// throws [AiAssistantException] like the assistant.
  static Future<({AiPlaylist playlist, String? notice})> generate({
    String theme = '',
    String mood = '',
    String durationLabel = '',
    int count = 8,
    void Function(String preview)? onPreview,
    CancelToken? cancelToken,
  }) async {
    final answer = await AiAssistantService.ask(
      history: const [],
      userText: buildPlaylistPrompt(
        theme: theme,
        mood: mood,
        durationLabel: durationLabel,
        count: count,
      ),
      onPreview: onPreview,
      cancelToken: cancelToken,
    );
    return (
      playlist: assemblePlaylist(
        theme: theme,
        mood: mood,
        durationLabel: durationLabel,
        note: answer.reply,
        cards: answer.cards,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
      notice: answer.notice,
    );
  }
}
