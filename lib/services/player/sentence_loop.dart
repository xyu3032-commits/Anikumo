import 'package:anikumo/services/subtitle/subtitle_document.dart';

/// Batch 309 (#3): AB sentence-loop （精听） decisions.
/// The sheet owns playback; everything decidable about
/// cue selection and loop progression lives here.

/// Index of the cue playing at [position] (start <=
/// position < end), or the last cue that started before
/// it when in a gap; -1 before the first cue. Pure.
int cueIndexAt(List<SubtitleCue> cues, Duration position) {
  var index = -1;
  for (var i = 0; i < cues.length; i++) {
    if (cues[i].start <= position) {
      index = i;
    } else {
      break;
    }
  }
  return index;
}

/// The loop range for a selection of cues [startIndex]
/// through [endIndex] (inclusive, order-insensitive):
/// A = first cue's start, B = last cue's end. Null when
/// the selection is empty or degenerate. Pure.
({Duration a, Duration b})? sentenceLoopRange(
  List<SubtitleCue> cues,
  int startIndex,
  int endIndex,
) {
  if (cues.isEmpty) return null;
  final lo = startIndex < endIndex ? startIndex : endIndex;
  final hi = startIndex < endIndex ? endIndex : startIndex;
  if (lo < 0 || hi >= cues.length) return null;
  final a = cues[lo].start;
  var b = cues[hi].end;
  if (b <= a) b = a + const Duration(milliseconds: 500);
  return (a: a, b: b);
}

enum SentenceLoopAction {
  /// Keep playing; B not reached yet.
  none,

  /// Seek back to A and play again.
  repeat,

  /// Repeats exhausted: stop looping, play on.
  finish,

  /// Shadowing: pause at B, then advance to next cue.
  shadowAdvance,
}

/// What to do when the playhead is at [position] inside
/// a loop of [a]..[b] that has already repeated
/// [repeatsDone] times. [repeatTarget] 0 means endless.
/// In shadow mode each pass advances instead of
/// repeating (play one sentence, pause, next). Pure.
SentenceLoopAction sentenceLoopDecision({
  required Duration position,
  required Duration a,
  required Duration b,
  required int repeatsDone,
  required int repeatTarget,
  required bool shadowMode,
}) {
  if (b <= a || position < b) return SentenceLoopAction.none;
  if (shadowMode) return SentenceLoopAction.shadowAdvance;
  if (repeatTarget > 0 && repeatsDone + 1 >= repeatTarget) {
    return SentenceLoopAction.finish;
  }
  return SentenceLoopAction.repeat;
}

/// Next cue index for prev/next sentence stepping,
/// clamped to the list. Pure.
int stepCueIndex(int current, int delta, int cueCount) {
  if (cueCount <= 0) return -1;
  return (current + delta).clamp(0, cueCount - 1).toInt();
}
