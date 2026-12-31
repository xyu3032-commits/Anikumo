import 'dart:async';

/// B410: small, testable performance primitives for the
/// manga zone. The pages wire these into search, detail,
/// reader and download paths; keeping the decisions pure
/// makes the quantified behaviour regression-testable.

/// Runs [tasks] with at most [concurrency] in flight and
/// reports every completion immediately. Search used to
/// Future.wait every source, so one 25 s source hid the
/// results that had already landed; callers can now paint
/// partial results while the tail is still running.
/// Results are returned in task order regardless of the
/// completion order.
Future<List<T>> runMangaBoundedStreaming<T>(
  List<Future<T> Function()> tasks, {
  int concurrency = 4,
  void Function(int index, T value)? onPartial,
}) async {
  if (tasks.isEmpty) return const [];
  final results = List<T?>.filled(tasks.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < tasks.length) {
      final index = next++;
      final value = await tasks[index]();
      results[index] = value;
      onPartial?.call(index, value);
    }
  }

  final workers = concurrency.clamp(1, tasks.length);
  await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  return [for (final value in results) value as T];
}

/// Download progress fires once per page; notifying the
/// whole queue/detail page for every page of a 200-page
/// chapter is pure rebuild churn. Notify on a >=1% step,
/// at most every 120 ms, and always at completion.
bool mangaProgressShouldNotify({
  required double lastNotified,
  required double current,
  required int lastNotifiedMs,
  required int nowMs,
}) {
  if (current >= 1) return lastNotified < 1;
  if (current <= lastNotified) return false;
  if (current - lastNotified >= 0.01) return true;
  return nowMs - lastNotifiedMs >= 120;
}

/// Chapter rows are built eagerly inside the detail page's
/// ListView. 300 rows up front janked long series; start
/// with a screenful-ish window and grow in steps.
int mangaChapterVisibleLimit(int total, int expandSteps) {
  if (total <= 0) return 0;
  final limit = 80 + expandSteps.clamp(0, 1000) * 160;
  return limit >= total ? total : limit;
}

/// Prefix-sum index over strip page heights: page lookup
/// by scroll offset becomes a binary search instead of an
/// O(pages) scan (plus a fresh URL list) on every scroll
/// event. Heights are aspect ratios (height/width); the
/// index is width-independent and scales at query time.
class MangaStripIndex {
  MangaStripIndex(List<double> aspects) : _prefix = _build(aspects);

  final List<double> _prefix;

  static List<double> _build(List<double> aspects) {
    final prefix = List<double>.filled(aspects.length + 1, 0);
    for (var i = 0; i < aspects.length; i++) {
      final aspect = aspects[i];
      prefix[i + 1] =
          prefix[i] + (aspect.isFinite && aspect > 0 ? aspect : 1.4);
    }
    return prefix;
  }

  int get pageCount => _prefix.length - 1;

  /// Offset where [page] starts, in aspect units.
  double offsetOfPage(int page) =>
      _prefix[page.clamp(0, pageCount)];

  /// Page under [offsetAspect] (scroll offset / width),
  /// with the reading line at viewport middle.
  int pageAt(double offsetAspect, double viewportAspect) {
    if (pageCount == 0) return 0;
    final line = offsetAspect + viewportAspect / 2;
    var lo = 0;
    var hi = pageCount - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_prefix[mid] <= line) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }
}

/// First-screen cover prefetch selection: the first
/// [limit] distinct http(s) covers not already warmed.
List<String> mangaCoverPrefetchUrls(
  Iterable<String> coverUrls, {
  required Set<String> alreadyWarmed,
  int limit = 12,
}) {
  final picked = <String>[];
  final seen = {...alreadyWarmed};
  for (final url in coverUrls) {
    if (picked.length >= limit) break;
    if (!url.startsWith('http')) continue;
    if (seen.add(url)) picked.add(url);
  }
  return picked;
}
