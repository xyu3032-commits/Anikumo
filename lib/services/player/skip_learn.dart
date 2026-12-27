/// B368 (#6): learn OP/ED skip points from manual seeks.
///
/// The player ticks once a second; a forward jump far
/// larger than one tick while playing is a manual seek.
/// Only two shapes are learned, everything else (resume
/// seeks, scrubbing mid-episode, rewinds) is ignored:
///
/// - OP: seek started in the first 3 minutes and landed
///   45s..6min in, jumping at least 30s. Learned OP
///   length = landing position.
/// - ED: seek started with 6min or less remaining and
///   landed within the last 30s (or the very end),
///   jumping at least 30s. Learned ED length = remaining
///   time when the seek started.
///
/// Application mode is user-configurable: off (no learn,
/// no apply change), prompt (learn, ask before skipping
/// next time), auto (learn and skip automatically — the
/// pre-existing behaviour for marked points).
enum SkipLearnMode { off, prompt, auto }

SkipLearnMode skipLearnModeFromName(String? name) => switch (name) {
  'off' => SkipLearnMode.off,
  'prompt' => SkipLearnMode.prompt,
  _ => SkipLearnMode.auto,
};

sealed class LearnedSkip {
  const LearnedSkip();
}

class LearnedOpSkip extends LearnedSkip {
  const LearnedOpSkip(this.opSeconds);
  final int opSeconds;
}

class LearnedEdSkip extends LearnedSkip {
  const LearnedEdSkip(this.edSeconds);
  final int edSeconds;
}

/// Classifies one observed position jump. [playedSeconds]
/// is how long this episode has actually been playing, so
/// the resume seek at episode start never teaches.
/// [currentOpSeconds] suppresses re-learning the point the
/// auto-skip itself just seeked to. Pure.
LearnedSkip? classifyManualSkip({
  required Duration from,
  required Duration to,
  required Duration duration,
  required int playedSeconds,
  required int currentOpSeconds,
}) {
  if (duration <= Duration.zero || playedSeconds < 10) return null;
  final jump = to - from;
  if (jump < const Duration(seconds: 30)) return null;
  if (from > const Duration(seconds: 5) &&
      from <= const Duration(minutes: 3) &&
      to >= const Duration(seconds: 45) &&
      to <= const Duration(minutes: 6)) {
    final opSeconds = to.inSeconds;
    if (opSeconds == currentOpSeconds) return null;
    return LearnedOpSkip(opSeconds);
  }
  final remainingFrom = duration - from;
  final remainingTo = duration - to;
  if (remainingFrom <= const Duration(minutes: 6) &&
      remainingFrom > const Duration(seconds: 30) &&
      remainingTo <= const Duration(seconds: 30) &&
      remainingTo >= Duration.zero) {
    return LearnedEdSkip(remainingFrom.inSeconds);
  }
  return null;
}
