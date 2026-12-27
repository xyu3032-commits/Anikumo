import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/calendar/watch_calendar.dart';
import 'package:anikumo/services/liuguang/tvmaze_calendar.dart';

/// Batch 287 (#17): 追番/追剧日历 export as an iCalendar
/// (.ics) file, importable by any system calendar.
///
/// Timezone policy, stated once for the whole file:
/// events carry FLOATING local times — no TZID, no UTC
/// conversion — so a timed event reads as the same wall
/// clock in whatever calendar opens the file. That
/// matches the source data: TVmaze air times are the
/// show's local broadcast times, and the Bangumi
/// calendar carries no time of day at all, so anime
/// entries become all-day weekly events (a date, not an
/// invented hour). DTSTAMP is the one UTC field, as the
/// format requires.
///
/// Layout of this file: [IcsEvent] + [IcsBuilder] are
/// pure (escaping, 75-octet folding, DTSTAMP injected)
/// and unit-tested; the two `export…File` functions at
/// the bottom are the thin IO shell the pages call.
class IcsEvent {
  const IcsEvent({
    required this.uid,
    required this.summary,
    required this.start,
    this.allDay = false,
    this.end,
    this.rrule,
    this.description,
  });

  final String uid;
  final String summary;

  /// Local wall-clock start (a bare date when [allDay]).
  final DateTime start;
  final bool allDay;

  /// Timed events: the end (defaults to one hour after
  /// the start). All-day events ignore this — the
  /// builder always emits the next day, the format's
  /// exclusive-end convention.
  final DateTime? end;

  /// A full RRULE value, e.g. `FREQ=WEEKLY`.
  final String? rrule;
  final String? description;
}

abstract final class IcsBuilder {
  static const String _crlf = '\r\n';

  /// RFC 5545 TEXT escaping: backslash first, then the
  /// structural characters, then newlines.
  static String escapeText(String value) {
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll(';', '\\;')
        .replaceAll(',', '\\,')
        .replaceAll('\r\n', '\\n')
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\n');
  }

  /// Folds one content line to at most 75 OCTETS per
  /// physical line (RFC 5545 §3.1): continuation lines
  /// start with a single space, which itself counts
  /// toward the 75. Folding walks runes and counts
  /// UTF-8 bytes, so a multi-byte character is never
  /// split across a fold.
  static String foldLine(String line) {
    if (utf8.encode(line).length <= 75) return line;
    final out = StringBuffer();
    var budget = 75;
    for (final rune in line.runes) {
      final char = String.fromCharCode(rune);
      final bytes = utf8.encode(char).length;
      if (bytes > budget) {
        out.write(_crlf);
        out.write(' ');
        budget = 74;
      }
      out.write(char);
      budget -= bytes;
    }
    return out.toString();
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// `20261130T101500Z` — for DTSTAMP.
  static String formatUtcStamp(DateTime dt) {
    final u = dt.toUtc();
    return '${u.year}${_two(u.month)}${_two(u.day)}'
        'T${_two(u.hour)}${_two(u.minute)}${_two(u.second)}Z';
  }

  /// `20261130T203000` — floating local time.
  static String formatFloating(DateTime dt) =>
      '${dt.year}${_two(dt.month)}${_two(dt.day)}'
      'T${_two(dt.hour)}${_two(dt.minute)}${_two(dt.second)}';

  /// `20261130` — an all-day date.
  static String formatDate(DateTime dt) =>
      '${dt.year}${_two(dt.month)}${_two(dt.day)}';

  /// Builds the whole VCALENDAR document. [dtstamp] is
  /// a parameter (rather than read from the clock) so
  /// tests can pin it.
  static String buildCalendar({
    required List<IcsEvent> events,
    required DateTime dtstamp,
  }) {
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Anikumo//Calendar Export//CN',
      'CALSCALE:GREGORIAN',
    ];
    for (final event in events) {
      lines.add('BEGIN:VEVENT');
      lines.add('UID:${event.uid}');
      lines.add('DTSTAMP:${formatUtcStamp(dtstamp)}');
      if (event.allDay) {
        lines.add('DTSTART;VALUE=DATE:${formatDate(event.start)}');
        final end = event.start.add(const Duration(days: 1));
        lines.add('DTEND;VALUE=DATE:${formatDate(end)}');
      } else {
        lines.add('DTSTART:${formatFloating(event.start)}');
        final end = event.end ?? event.start.add(const Duration(hours: 1));
        lines.add('DTEND:${formatFloating(end)}');
      }
      if (event.rrule != null) lines.add('RRULE:${event.rrule}');
      lines.add('SUMMARY:${escapeText(event.summary)}');
      final description = event.description;
      if (description != null && description.isNotEmpty) {
        lines.add('DESCRIPTION:${escapeText(description)}');
      }
      lines.add('END:VEVENT');
    }
    lines.add('END:VCALENDAR');
    return '${lines.map(foldLine).join(_crlf)}$_crlf';
  }

  /// The first date on or after [from] whose weekday
  /// (1 = Monday … 7 = Sunday, as in [DateTime.weekday])
  /// is [weekday].
  static DateTime nextWeekdayOnOrAfter(DateTime from, int weekday) {
    final day = DateTime(from.year, from.month, from.day);
    final delta = (weekday - day.weekday) % 7;
    return day.add(Duration(days: delta));
  }

  /// An anime calendar entry: an all-day event that
  /// repeats every week on [weekday], starting with the
  /// next such day. The Bangumi calendar data has a
  /// weekday and a premiere date but no time of day —
  /// hence all-day rather than an invented hour.
  static IcsEvent animeWeeklyEvent({
    required BangumiItem item,
    required int weekday,
    required DateTime from,
  }) {
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    return IcsEvent(
      uid: 'anime-${item.id}@anikumo',
      summary: title,
      start: nextWeekdayOnOrAfter(from, weekday),
      allDay: true,
      rrule: 'FREQ=WEEKLY',
    );
  }

  static final RegExp _airTimePattern = RegExp(r'^(\d{1,2}):(\d{2})');

  /// A film-zone episode: a single event on its air
  /// date. TVmaze's `airtime` ("21:00") becomes a
  /// floating local start and the runtime the duration
  /// (one hour when unknown); an entry without a usable
  /// time falls back to an all-day event.
  static IcsEvent filmEpisodeEvent(TvmazeCalendarEntry entry) {
    final summary = [
      entry.showTitle,
      entry.code,
      if (entry.episodeName.isNotEmpty) entry.episodeName,
    ].join(' ');
    final uid =
        'film-${_uidPart(entry.showTitle)}'
        '-s${entry.season}e${entry.number}'
        '-${formatDate(entry.airDate)}@anikumo';
    final match = _airTimePattern.firstMatch(entry.airTime.trim());
    if (match != null) {
      final hour = int.parse(match.group(1)!);
      final minute = int.parse(match.group(2)!);
      if (hour < 24 && minute < 60) {
        final start = DateTime(
          entry.airDate.year,
          entry.airDate.month,
          entry.airDate.day,
          hour,
          minute,
        );
        return IcsEvent(
          uid: uid,
          summary: summary,
          start: start,
          end: start.add(Duration(minutes: entry.runtimeMinutes ?? 60)),
        );
      }
    }
    return IcsEvent(
      uid: uid,
      summary: summary,
      start: entry.airDate,
      allDay: true,
    );
  }

  static String _uidPart(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
}

/// The anime calendar as events: one weekly all-day
/// event per show in the Bangumi calendar's seven
/// weekday buckets (bucket 0 is Monday).
List<IcsEvent> animeCalendarEvents(
  List<List<BangumiItem>> calendar, {
  required DateTime from,
}) {
  final events = <IcsEvent>[];
  for (var i = 0; i < calendar.length && i < 7; i++) {
    for (final item in calendar[i]) {
      events.add(
        IcsBuilder.animeWeeklyEvent(item: item, weekday: i + 1, from: from),
      );
    }
  }
  return events;
}

/// Fetches the Bangumi calendar and writes it as
/// `anikumo_anime_calendar.ics` in the documents
/// folder — the favorites export's landing, which the
/// page mirrors (path copied to the clipboard + toast).
Future<({int count, File file})> exportAnimeCalendarFile() async {
  final calendar = await BangumiApi.getCalendar();
  final events = animeCalendarEvents(calendar, from: DateTime.now());
  final docs = await getApplicationDocumentsDirectory();
  final file = File('${docs.path}/anikumo_anime_calendar.ics');
  await file.writeAsString(
    IcsBuilder.buildCalendar(events: events, dtstamp: DateTime.now()),
  );
  return (count: events.length, file: file);
}

/// The film zone's upcoming episodes (the next 90 days
/// for the favorited series [titles]) as single events,
/// written to `anikumo_film_calendar.ics`.
Future<({int count, File file})> exportFilmCalendarFile(
  List<String> titles,
) async {
  final entries = await TvmazeCalendar.upcoming(titles: titles, days: 90);
  final events = [for (final e in entries) IcsBuilder.filmEpisodeEvent(e)];
  final docs = await getApplicationDocumentsDirectory();
  final file = File('${docs.path}/anikumo_film_calendar.ics');
  await file.writeAsString(
    IcsBuilder.buildCalendar(events: events, dtstamp: DateTime.now()),
  );
  return (count: events.length, file: file);
}

/// Batch 352 (#13): followed shows only — one weekly
/// all-day event per broadcast slot (the source data
/// has a weekday, no time of day, so all-day rather
/// than an invented hour). Duplicate ids keep the
/// first slot; invalid weekdays are dropped.
List<IcsEvent> followedCalendarEvents(
  List<BroadcastSlot> slots, {
  required DateTime from,
}) {
  final seen = <int>{};
  final events = <IcsEvent>[];
  for (final slot in slots) {
    if (slot.weekday < 1 || slot.weekday > 7) continue;
    if (!seen.add(slot.bangumiId)) continue;
    events.add(
      IcsEvent(
        uid: 'anime-${slot.bangumiId}@anikumo',
        summary: slot.title,
        start: IcsBuilder.nextWeekdayOnOrAfter(from, slot.weekday),
        allDay: true,
        rrule: 'FREQ=WEEKLY',
      ),
    );
  }
  return events;
}

/// Writes the followed shows as
/// `anikumo_followed_calendar.ics` in the documents
/// folder — same landing as the other exports (path
/// copied to the clipboard + toast by the page).
Future<({int count, File file})> exportFollowedCalendarFile(
  List<BroadcastSlot> slots,
) async {
  final events = followedCalendarEvents(slots, from: DateTime.now());
  final docs = await getApplicationDocumentsDirectory();
  final file = File('${docs.path}/anikumo_followed_calendar.ics');
  await file.writeAsString(
    IcsBuilder.buildCalendar(events: events, dtstamp: DateTime.now()),
  );
  return (count: events.length, file: file);
}
