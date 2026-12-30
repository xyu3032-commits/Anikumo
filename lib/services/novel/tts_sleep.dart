/// B353 (#19): novel read-aloud sleep timer model.
///
/// The reader already had an in-session sleep picker
/// (batch 235); this adds the persisted default: the
/// last picked mode is remembered and re-armed when
/// reading starts, and the remaining time is computable
/// for display. Modes encode as '' (off), 'chapter'
/// (stop after this chapter) or minutes as a number.
abstract final class TtsSleep {
  static const chapterMode = 'chapter';

  /// Minute choices offered in the picker.
  static const minuteChoices = <int>[5, 10, 15, 30, 45, 60, 90];

  /// Normalizes a stored/raw mode; unknown values read
  /// as off instead of arming a nonsense timer.
  static String normalize(String? raw) {
    final value = (raw ?? '').trim();
    if (value == chapterMode) return chapterMode;
    final minutes = int.tryParse(value);
    if (minutes != null && minutes >= 1 && minutes <= 600) {
      return '$minutes';
    }
    return '';
  }

  static bool isArmed(String mode) => normalize(mode).isNotEmpty;

  static bool stopsAfterChapter(String mode) => normalize(mode) == chapterMode;

  /// Minutes for a timed mode, null for off/chapter.
  static int? minutesOf(String mode) {
    final normalized = normalize(mode);
    if (normalized.isEmpty || normalized == chapterMode) return null;
    return int.parse(normalized);
  }

  /// When a timed mode armed at [armedAt] fires.
  static DateTime? deadline(String mode, DateTime armedAt) {
    final minutes = minutesOf(mode);
    return minutes == null ? null : armedAt.add(Duration(minutes: minutes));
  }

  /// Remaining time at [now] for a timer armed at
  /// [armedAt]; zero once past, null when not timed.
  static Duration? remaining(String mode, DateTime armedAt, DateTime now) {
    final end = deadline(mode, armedAt);
    if (end == null) return null;
    final left = end.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  /// B393 (#23): a user-typed minute count, clamped
  /// to the same 1–600 window [normalize] accepts.
  /// Null for non-numeric / non-positive input.
  static int? customMinutes(String raw) {
    final value = int.tryParse(raw.trim());
    if (value == null || value <= 0) return null;
    return value > 600 ? 600 : value;
  }

  /// B393 (#23): armed-at shifted so the deadline
  /// moves [extraMinutes] later (extend button).
  static DateTime extendedArmedAt(DateTime armedAt, int extraMinutes) =>
      armedAt.add(Duration(minutes: extraMinutes));

  /// Whole minutes left, rounded up, for compact labels.
  static int? remainingMinutes(String mode, DateTime armedAt, DateTime now) {
    final left = remaining(mode, armedAt, now);
    if (left == null) return null;
    return (left.inSeconds + 59) ~/ 60;
  }
}
