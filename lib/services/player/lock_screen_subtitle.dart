/// Batch 314 (#29): lock-screen subtitle line throttle.
///
/// The media-session notification is not a subtitle
/// renderer: republishing the media item on every cue
/// would spam the system UI and drain the notification
/// shade. This gate decides which lines actually reach
/// the lock screen — changed text only, at most one
/// update per [minInterval], with the episode label as
/// the fallback when no cue is on screen.
class LockScreenSubtitleGate {
  LockScreenSubtitleGate({
    this.minInterval = const Duration(milliseconds: 1200),
  });

  final Duration minInterval;

  String? _published;
  DateTime? _publishedAt;

  /// The line currently shown on the lock screen.
  String? get published => _published;

  /// Offers the current subtitle [lines] (raw player
  /// cue lines) at time [now]. Returns the text to
  /// publish, or null when this offer should be dropped
  /// (unchanged, or inside the throttle window — the
  /// next cue after the window will publish then).
  String? offer(
    List<String> lines, {
    required String fallback,
    required DateTime now,
  }) {
    final text = clean(lines) ?? fallback;
    if (text == _published) return null;
    final last = _publishedAt;
    if (last != null && now.difference(last) < minInterval) {
      return null;
    }
    _published = text;
    _publishedAt = now;
    return text;
  }

  /// Forces the fallback line (pause / episode change /
  /// toggle off cleanup is the caller's job).
  String? offerFallback({required String fallback, required DateTime now}) {
    if (fallback == _published) return null;
    _published = fallback;
    _publishedAt = now;
    return fallback;
  }

  void reset() {
    _published = null;
    _publishedAt = null;
  }

  /// Joins cue lines into one display line: strips
  /// markup tags, collapses whitespace, caps length so
  /// the notification never truncates mid-glyph.
  static String? clean(List<String> lines) {
    final joined = lines
        .map((l) => l.replaceAll(RegExp(r'<[^>]*>'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (joined.isEmpty) return null;
    return joined.length > 80 ? '${joined.substring(0, 80)}…' : joined;
  }
}
