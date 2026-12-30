/// B393 (#21): lock-screen media control style.
///
/// The lock screen itself is rendered by the OS media
/// session — colors, layout and typography are not
/// ours to change (disclosed in settings). What the
/// app CAN choose is which controls to publish and
/// which metadata lines to fill: button set
/// (episode skip / seek ±10s / play-pause only),
/// artwork on/off, album line on/off. This model is
/// the pure decision; AudioController maps the tokens
/// to platform MediaControls.
abstract final class LockScreenStyle {
  static const episode = 'episode';
  static const seek = 'seek';
  static const minimal = 'minimal';

  static const styles = <String>[episode, seek, minimal];

  static String normalize(String? raw) =>
      styles.contains(raw) ? raw! : episode;

  /// Control tokens in display order. [canPrevious] /
  /// [canNext] only gate the episode style; seek and
  /// minimal never publish episode buttons.
  static List<String> controlsFor(
    String style, {
    required bool playing,
    required bool canPrevious,
    required bool canNext,
  }) {
    final playPause = playing ? 'pause' : 'play';
    return switch (normalize(style)) {
      seek => ['rewind', playPause, 'fastForward'],
      minimal => [playPause],
      _ => [
        if (canPrevious) 'previous',
        playPause,
        if (canNext) 'next',
      ],
    };
  }

  /// Seconds one rewind/fast-forward press jumps.
  static const seekStepSeconds = 10;

  /// Target position for a relative seek from the
  /// last published state. [elapsed] is wall time
  /// since that state was published; while playing
  /// the position has advanced by elapsed × speed.
  /// Clamped to [0, duration] when duration is known.
  static Duration relativeSeekTarget({
    required Duration publishedPosition,
    required Duration elapsed,
    required bool playing,
    required double speed,
    required int deltaSeconds,
    Duration? duration,
  }) {
    var ms = publishedPosition.inMilliseconds;
    if (playing && elapsed.inMilliseconds > 0) {
      ms += (elapsed.inMilliseconds * speed).round();
    }
    ms += deltaSeconds * 1000;
    if (ms < 0) ms = 0;
    if (duration != null && duration > Duration.zero) {
      if (ms > duration.inMilliseconds) ms = duration.inMilliseconds;
    }
    return Duration(milliseconds: ms);
  }
}
