import 'package:anikumo/services/i18n/app_strings.dart';

String formatTimestampToRelativeTime(int timeStamp) {
  final difference = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(timeStamp * 1000),
  );

  if (difference.inDays > 365) {
    return S.f('{}年前', [difference.inDays ~/ 365]);
  } else if (difference.inDays > 30) {
    return S.f('{}个月前', [difference.inDays ~/ 30]);
  } else if (difference.inDays > 0) {
    return S.f('{}天前', [difference.inDays]);
  } else if (difference.inHours > 0) {
    return S.f('{}小时前', [difference.inHours]);
  } else if (difference.inMinutes > 0) {
    return S.f('{}分钟前', [difference.inMinutes]);
  }
  return S.t('刚刚');
}

String dateFormat(int timeStamp, {String formatType = 'list'}) {
  final time = (DateTime.now().millisecondsSinceEpoch / 1000).round();
  final distance = time - timeStamp;
  var currentYearStr = S.t('MM月DD日 hh:mm');
  var lastYearStr = S.t('YY年MM月DD日 hh:mm');
  if (formatType == 'detail') {
    currentYearStr = 'MM-DD hh:mm';
    lastYearStr = 'YY-MM-DD hh:mm';
    return _customTimestampString(
      timestamp: timeStamp,
      date: lastYearStr,
      toInt: false,
      formatType: formatType,
    );
  }
  if (distance <= 60) {
    return S.t('刚刚');
  } else if (distance <= 3600) {
    return S.f('{}分钟前', [(distance / 60).floor()]);
  } else if (distance <= 43200) {
    return S.f('{}小时前', [(distance / 60 / 60).floor()]);
  } else if (DateTime.fromMillisecondsSinceEpoch(time * 1000).year ==
      DateTime.fromMillisecondsSinceEpoch(timeStamp * 1000).year) {
    return _customTimestampString(
      timestamp: timeStamp,
      date: currentYearStr,
      toInt: false,
      formatType: formatType,
    );
  }
  return _customTimestampString(
    timestamp: timeStamp,
    date: lastYearStr,
    toInt: false,
    formatType: formatType,
  );
}

String _customTimestampString({
  int? timestamp,
  String? date,
  bool toInt = true,
  String? formatType,
}) {
  timestamp ??= (DateTime.now().millisecondsSinceEpoch / 1000).round();
  final timeStr = DateTime.fromMillisecondsSinceEpoch(
    timestamp * 1000,
  ).toString();
  final dateArr = timeStr.split(' ')[0];
  final timeArr = timeStr.split(' ')[1];

  final yy = dateArr.split('-')[0];
  var mm = dateArr.split('-')[1];
  var dd = dateArr.split('-')[2];
  var hh = timeArr.split(':')[0];
  var minute = timeArr.split(':')[1];
  var ss = timeArr.split(':')[2].split('.')[0];

  if (toInt) {
    mm = int.parse(mm).toString();
    dd = int.parse(dd).toString();
    hh = int.parse(hh).toString();
    minute = int.parse(minute).toString();
  }

  if (date == null) {
    return timeStr;
  }

  final formatted = date
      .replaceAll('YY', yy)
      .replaceAll('MM', mm)
      .replaceAll('DD', dd)
      .replaceAll('hh', hh)
      .replaceAll('mm', minute)
      .replaceAll('ss', ss);
  if (int.parse(yy) == DateTime.now().year &&
      int.parse(mm) == DateTime.now().month &&
      int.parse(dd) == DateTime.now().day) {
    return S.t('今天');
  }
  return formatted;
}

int dateStringToWeekday(String dateString) {
  try {
    return DateTime.parse(dateString).weekday;
  } catch (_) {
    return 1;
  }
}

String formatDate(String dateString) {
  try {
    final date = DateTime.parse(dateString);
    return formatDateTime(date);
  } catch (_) {
    return dateString;
  }
}

String formatDateTime(DateTime date) {
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

/// B387 (low): a stored "last sync/backup" timestamp
/// can be dirty — forged by a restored backup, written
/// in seconds instead of milliseconds, or far in the
/// future after a clock change. Such a value must
/// neither crash the UI (`fromMillisecondsSinceEpoch`
/// throws out of range, `substring(0, 16)` throws on a
/// short string) nor make a schedule "never due".
/// Returns the value when it is a plausible past
/// instant (2000-01-01 .. now + 1 day of clock skew),
/// else null = "never / unknown".
int? saneLastSyncMs(int rawMs, {int? nowMs, bool requirePlausibleEra = false}) {
  const earliestMs = 946684800000; // 2000-01-01 UTC
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  if (rawMs <= 0) return null;
  // Display additionally rejects pre-2000 values (e.g.
  // seconds stored as milliseconds); schedule checks
  // only need the future guard, an old stamp is due.
  if (requirePlausibleEra && rawMs < earliestMs) return null;
  if (rawMs > now + Duration.millisecondsPerDay) return null;
  return rawMs;
}

/// `yyyy-MM-dd HH:mm` for a stored ms timestamp, or
/// null when [saneLastSyncMs] rejects it.
String? formatLastSyncMs(int rawMs) {
  final sane = saneLastSyncMs(rawMs, requirePlausibleEra: true);
  if (sane == null) return null;
  try {
    return DateTime.fromMillisecondsSinceEpoch(
      sane,
    ).toString().substring(0, 16);
  } catch (_) {
    return null;
  }
}

/// Same for a stored ISO-8601 string (GitHub sync).
String? formatLastSyncIso(String raw) {
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return null;
  return formatLastSyncMs(parsed.millisecondsSinceEpoch);
}
