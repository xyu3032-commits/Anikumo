import 'dart:ui' show Rect;

import 'package:anikumo/services/manga/manga_page_translation.dart'
    show OcrBlock;
import 'package:anikumo/services/manga/panel_detection.dart' show PanelRect;

/// B336 (#36): 漫画分镜朗读 — panel-by-panel narration.
///
/// The whole page is OCR'd once (existing ML Kit seam,
/// Android/iOS only); each recognized block is assigned
/// to the panel containing its center, blocks inside a
/// panel are ordered for reading (top→bottom, then
/// right→left for RTL manga), cleaned, and queued for
/// the novel TTS engine. Panels with no text are skipped
/// in the queue and stated as such — nothing is invented
/// for a silent panel.

/// Cleans one panel's OCR text for speech: joins lines,
/// collapses whitespace, drops symbol-only noise lines.
/// Pure.
String cleanPanelText(Iterable<String> lines) {
  final kept = <String>[];
  for (final line in lines) {
    final text = line.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) continue;
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text)) continue;
    kept.add(text);
  }
  return kept
      .join(' ')
      .replaceAllMapped(
        RegExp(r'\s+([，。！？；：、,.!?;:])'),
        (m) => m.group(1)!,
      )
      .trim();
}

/// Assigns OCR blocks (image-pixel rects) to normalized
/// panels. A block belongs to the panel containing its
/// center; blocks outside every panel (page numbers,
/// margins) are dropped. Returns one cleaned text per
/// panel, '' when the panel has no recognized text. Pure.
List<String> assignBlocksToPanels({
  required List<OcrBlock> blocks,
  required List<PanelRect> panels,
  required double imageWidth,
  required double imageHeight,
  bool rtl = false,
}) {
  if (panels.isEmpty || imageWidth <= 0 || imageHeight <= 0) {
    return [for (final _ in panels) ''];
  }
  final perPanel = [for (final _ in panels) <OcrBlock>[]];
  for (final block in blocks) {
    final cx = block.rect.center.dx / imageWidth;
    final cy = block.rect.center.dy / imageHeight;
    for (var i = 0; i < panels.length; i++) {
      final panel = panels[i];
      if (cx >= panel.left &&
          cx <= panel.right &&
          cy >= panel.top &&
          cy <= panel.bottom) {
        perPanel[i].add(block);
        break;
      }
    }
  }
  return [
    for (final panelBlocks in perPanel)
      cleanPanelText([
        for (final block in _readingOrder(panelBlocks, rtl: rtl)) block.text,
      ]),
  ];
}

/// Reading order inside one panel: rows top→bottom
/// (blocks whose vertical centers are within half the
/// taller block count as one row), within a row
/// right→left for RTL, left→right otherwise. Pure.
List<OcrBlock> _readingOrder(List<OcrBlock> blocks, {required bool rtl}) {
  final sorted = [...blocks]
    ..sort((a, b) {
      final rowBand =
          (a.rect.height > b.rect.height ? a.rect.height : b.rect.height) / 2;
      if ((a.rect.center.dy - b.rect.center.dy).abs() > rowBand) {
        return a.rect.center.dy.compareTo(b.rect.center.dy);
      }
      return rtl
          ? b.rect.center.dx.compareTo(a.rect.center.dx)
          : a.rect.center.dx.compareTo(b.rect.center.dx);
    });
  return sorted;
}

/// One speakable panel in the narration queue.
class NarrationEntry {
  const NarrationEntry({required this.panelIndex, required this.text});

  final int panelIndex;
  final String text;
}

/// Builds the queue from per-panel texts: silent panels
/// (empty text) are skipped, panel indices preserved so
/// the view can zoom to the panel being read. Pure.
List<NarrationEntry> buildNarrationQueue(List<String> panelTexts) => [
  for (var i = 0; i < panelTexts.length; i++)
    if (panelTexts[i].trim().isNotEmpty)
      NarrationEntry(panelIndex: i, text: panelTexts[i].trim()),
];

enum NarrationState { idle, playing, paused, finished }

/// Pure narration queue state machine. The controller
/// speaks [current] through TTS and calls [advance] when
/// the utterance finishes; skip moves within the queue
/// and reports the entry to speak (null = nothing).
class NarrationQueue {
  NarrationQueue(this.entries);

  final List<NarrationEntry> entries;
  int _index = -1;
  NarrationState state = NarrationState.idle;

  bool get isEmpty => entries.isEmpty;
  int get index => _index;
  NarrationEntry? get current =>
      (_index >= 0 && _index < entries.length) ? entries[_index] : null;

  /// Starts (or restarts) at the first entry at/after
  /// [fromPanel]; null when the queue is empty.
  NarrationEntry? start({int fromPanel = 0}) {
    if (entries.isEmpty) {
      state = NarrationState.finished;
      return null;
    }
    var target = entries.indexWhere((e) => e.panelIndex >= fromPanel);
    if (target < 0) target = 0;
    _index = target;
    state = NarrationState.playing;
    return current;
  }

  void pause() {
    if (state == NarrationState.playing) state = NarrationState.paused;
  }

  void resume() {
    if (state == NarrationState.paused) state = NarrationState.playing;
  }

  /// Utterance finished: move to the next entry, or
  /// finish. Returns the entry to speak next, if any.
  NarrationEntry? advance() {
    if (_index + 1 >= entries.length) {
      state = NarrationState.finished;
      return null;
    }
    _index++;
    state = NarrationState.playing;
    return current;
  }

  /// Skip [delta] entries (clamped); returns the entry
  /// now current. Skipping keeps playing/paused state,
  /// except from idle/finished it lands paused so the
  /// user presses play explicitly.
  NarrationEntry? skip(int delta) {
    if (entries.isEmpty) return null;
    final base = _index < 0 ? 0 : _index;
    _index = (base + delta).clamp(0, entries.length - 1);
    if (state == NarrationState.idle || state == NarrationState.finished) {
      state = NarrationState.paused;
    }
    return current;
  }

  void stop() {
    _index = -1;
    state = NarrationState.idle;
  }
}

/// Panel rect in image pixels (for tests / overlays).
Rect panelPixelRect(PanelRect panel, double imageWidth, double imageHeight) =>
    Rect.fromLTRB(
      panel.left * imageWidth,
      panel.top * imageHeight,
      panel.right * imageWidth,
      panel.bottom * imageHeight,
    );
