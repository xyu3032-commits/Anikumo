import 'dart:async';

/// B348b: coalesces a high-frequency preview stream (AI
/// tokens arrive many times per second) down to at most
/// one emission per [interval], with a trailing emission
/// so the latest value is never lost.
///
/// Before this, every stream delta ran the preview
/// extraction (regex + JSON decode over the whole buffer,
/// O(n) each) and notified listeners, rebuilding the
/// whole chat page / sheet per token.
///
/// The value is read lazily through a getter at emission
/// time, so callers with a growing buffer pay no
/// per-token copy either.
class PreviewThrottler {
  PreviewThrottler({this.interval = const Duration(milliseconds: 100)});

  final Duration interval;

  DateTime? _lastEmit;
  String Function()? _pendingValue;
  void Function(String value)? _pendingEmit;
  Timer? _timer;

  /// Offer the latest value. Emits immediately when the
  /// interval has elapsed, otherwise schedules one
  /// trailing emission carrying the newest value.
  void add(String Function() value, void Function(String value) emit) {
    final now = DateTime.now();
    final last = _lastEmit;
    if (last == null || now.difference(last) >= interval) {
      _timer?.cancel();
      _timer = null;
      _pendingValue = null;
      _pendingEmit = null;
      _lastEmit = now;
      emit(value());
      return;
    }
    _pendingValue = value;
    _pendingEmit = emit;
    _timer ??= Timer(interval - now.difference(last), _fireTrailing);
  }

  void _fireTrailing() {
    _timer = null;
    final value = _pendingValue;
    final emit = _pendingEmit;
    _pendingValue = null;
    _pendingEmit = null;
    if (value == null || emit == null) return;
    _lastEmit = DateTime.now();
    emit(value());
  }

  /// Emit any pending value now (stream finished / failed,
  /// so the final partial text is what stays on screen).
  void flush() {
    _timer?.cancel();
    _timer = null;
    _fireTrailing();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pendingValue = null;
    _pendingEmit = null;
  }
}
