import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:anikumo/modules/download/download_module.dart';
import 'package:anikumo/services/storage/safe_settings.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// B355 (#26): 台词搜索 — find a line, land on the exact
/// episode and second.
///
/// The index is strictly local and its coverage is
/// stated on the page: cached danmaku files of
/// downloaded episodes, subtitle files sitting in those
/// download folders, and danmaku the user sent from
/// this device. Nothing is fetched online and episodes
/// never downloaded are simply not in the index — the
/// search never pretends otherwise.

enum QuoteSource { subtitle, danmaku, localSent }

class QuoteEntry {
  const QuoteEntry({
    required this.bangumiId,
    required this.title,
    required this.episodeNumber,
    required this.episodeLabel,
    required this.seconds,
    required this.text,
    required this.source,
  });

  final int bangumiId;
  final String title;
  final int episodeNumber;
  final String episodeLabel;
  final double seconds;
  final String text;
  final QuoteSource source;
}

class QuoteIndex {
  const QuoteIndex({
    required this.entries,
    required this.episodesIndexed,
    required this.subtitleFiles,
    required this.danmakuFiles,
  });

  final List<QuoteEntry> entries;
  final int episodesIndexed;
  final int subtitleFiles;
  final int danmakuFiles;

  bool get isEmpty => entries.isEmpty;
}

/// Lowercase, drop whitespace and common punctuation so
/// 「走吧！」 matches a query typed as 走吧.
String normalizeQuoteText(String raw) => raw.toLowerCase().replaceAll(
  RegExp(r'[\s，。！？；：、,.!?;:\-—~～「」『』"“”‘’()（）\[\]]'),
  '',
);

/// Pure search: exact normalized equality first, then
/// substring hits; subtitles rank above danmaku at the
/// same tier (a subtitle line is the actual dialogue).
/// Near-duplicate danmaku at the same second collapse.
List<QuoteEntry> searchQuotes(
  List<QuoteEntry> entries,
  String query, {
  int limit = 60,
}) {
  final needle = normalizeQuoteText(query);
  if (needle.isEmpty) return const [];
  final scored = <(int, QuoteEntry)>[];
  final seen = <String>{};
  for (final entry in entries) {
    final hay = normalizeQuoteText(entry.text);
    if (!hay.contains(needle)) continue;
    final tier = hay == needle ? 0 : (hay.startsWith(needle) ? 1 : 2);
    final sourceRank = switch (entry.source) {
      QuoteSource.subtitle => 0,
      QuoteSource.localSent => 1,
      QuoteSource.danmaku => 2,
    };
    final dedupe =
        '${entry.bangumiId}|${entry.episodeNumber}|${entry.seconds.round()}|$hay';
    if (!seen.add(dedupe)) continue;
    scored.add((tier * 10 + sourceRank, entry));
  }
  scored.sort((a, b) {
    final byScore = a.$1.compareTo(b.$1);
    if (byScore != 0) return byScore;
    final byTitle = a.$2.title.compareTo(b.$2.title);
    if (byTitle != 0) return byTitle;
    final byEpisode = a.$2.episodeNumber.compareTo(b.$2.episodeNumber);
    if (byEpisode != 0) return byEpisode;
    return a.$2.seconds.compareTo(b.$2.seconds);
  });
  return [for (final s in scored.take(limit)) s.$2];
}

String formatQuoteTime(double seconds) {
  final total = seconds.round().clamp(0, 359999);
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Parses one cached danmaku.json payload (wrapper or
/// bare array, same shapes the download store writes).
List<QuoteEntry> quoteEntriesFromDanmakuJson(
  String content, {
  required int bangumiId,
  required String title,
  required int episodeNumber,
  required String episodeLabel,
}) {
  try {
    final decoded = jsonDecode(content);
    final List<dynamic> list = switch (decoded) {
      List l => l,
      Map m => (m['danmakus'] as List?) ?? const [],
      _ => const [],
    };
    final out = <QuoteEntry>[];
    for (final item in list) {
      if (item is! Map) continue;
      final text = item['m']?.toString().trim() ?? '';
      final parts = (item['p']?.toString() ?? '').split(',');
      final seconds = parts.isEmpty ? null : double.tryParse(parts.first);
      if (text.isEmpty || seconds == null) continue;
      out.add(
        QuoteEntry(
          bangumiId: bangumiId,
          title: title,
          episodeNumber: episodeNumber,
          episodeLabel: episodeLabel,
          seconds: seconds,
          text: text,
          source: QuoteSource.danmaku,
        ),
      );
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Parses the locally-sent danmaku store payload; keys
/// are `bangumiId|plugin|episode|title`.
List<QuoteEntry> quoteEntriesFromLocalSent(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return const [];
    final out = <QuoteEntry>[];
    for (final e in decoded.entries) {
      final keyParts = e.key.toString().split('|');
      if (keyParts.length < 4) continue;
      final bangumiId = int.tryParse(keyParts[0]) ?? 0;
      final episode = int.tryParse(keyParts[2]) ?? 0;
      final title = keyParts.sublist(3).join('|');
      for (final item in (e.value is List ? e.value as List : const [])) {
        if (item is! Map) continue;
        final text = item['m']?.toString().trim() ?? '';
        final parts = (item['p']?.toString() ?? '').split(',');
        final seconds = parts.isEmpty ? null : double.tryParse(parts.first);
        if (text.isEmpty || seconds == null) continue;
        out.add(
          QuoteEntry(
            bangumiId: bangumiId,
            title: title,
            episodeNumber: episode,
            episodeLabel: '第$episode集',
            seconds: seconds,
            text: text,
            source: QuoteSource.localSent,
          ),
        );
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

abstract final class QuoteSearchService {
  static const _subtitleExts = {'.srt', '.vtt', '.ass', '.ssa'};

  /// Builds the local index from download records.
  /// Corrupt files are skipped, never fatal.
  static Future<QuoteIndex> buildIndex(List<DownloadRecord> records) async {
    final entries = <QuoteEntry>[];
    var episodes = 0;
    var subtitleFiles = 0;
    var danmakuFiles = 0;
    for (final record in records) {
      for (final episode in record.episodes.values) {
        final dir = episode.downloadDirectory;
        if (dir.isEmpty) continue;
        var indexed = false;
        final label = episode.episodeName.isNotEmpty
            ? episode.episodeName
            : '第${episode.episodeNumber}集';
        try {
          final danmakuFile = File(p.join(dir, 'danmaku.json'));
          if (await danmakuFile.exists()) {
            final found = quoteEntriesFromDanmakuJson(
              await danmakuFile.readAsString(),
              bangumiId: record.bangumiId,
              title: record.bangumiName,
              episodeNumber: episode.episodeNumber,
              episodeLabel: label,
            );
            if (found.isNotEmpty) {
              entries.addAll(found);
              danmakuFiles++;
              indexed = true;
            }
          }
          final folder = Directory(dir);
          if (await folder.exists()) {
            await for (final entity in folder.list()) {
              if (entity is! File) continue;
              final ext = p.extension(entity.path).toLowerCase();
              if (!_subtitleExts.contains(ext)) continue;
              try {
                final cues = parseSubtitleDocument(
                  ext.substring(1),
                  await entity.readAsString(),
                );
                if (cues.isEmpty) continue;
                subtitleFiles++;
                indexed = true;
                for (final cue in cues) {
                  final text = stripSubtitleMarkup(cue.text).trim();
                  if (text.isEmpty) continue;
                  entries.add(
                    QuoteEntry(
                      bangumiId: record.bangumiId,
                      title: record.bangumiName,
                      episodeNumber: episode.episodeNumber,
                      episodeLabel: label,
                      seconds: cue.start.inMilliseconds / 1000,
                      text: text,
                      source: QuoteSource.subtitle,
                    ),
                  );
                }
              } catch (_) {
                // One bad subtitle file never sinks the index.
              }
            }
          }
        } catch (_) {
          // Same for the episode folder as a whole.
        }
        if (indexed) episodes++;
      }
    }
    entries.addAll(
      quoteEntriesFromLocalSent(
        readSettingOrDefault(SettingsKeys.danmakuLocalSentJson),
      ),
    );
    return QuoteIndex(
      entries: entries,
      episodesIndexed: episodes,
      subtitleFiles: subtitleFiles,
      danmakuFiles: danmakuFiles,
    );
  }
}
