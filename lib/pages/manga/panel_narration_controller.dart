import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show decodeImageFromList;

import 'package:anikumo/services/manga/manga_page_translation.dart';
import 'package:anikumo/services/manga/panel_detection.dart';
import 'package:anikumo/services/manga/panel_narration.dart';
import 'package:anikumo/services/novel/tts_service.dart';

/// B336 (#36): drives panel narration for one manga page.
///
/// OCR runs once per page (ML Kit seam, Android/iOS
/// only), blocks are assigned to panels, and each
/// panel's text is spoken through the novel TTS engine;
/// when an utterance finishes the view zooms to the
/// next speakable panel. Unsupported platform / missing
/// TTS engine / no recognized text are stated via
/// [noticeKey] (a Chinese source string for S.t) —
/// silent panels are skipped, never narrated with
/// invented text. Pause resumes from the panel start
/// (panel text is short).
class PanelNarrationController extends ChangeNotifier {
  PanelNarrationController({
    required this.pageFile,
    required this.panels,
    required this.rtl,
    required this.onShowPanel,
  });

  /// The downloaded page image file (null = unavailable).
  final Future<File?> Function() pageFile;

  /// Current panels in reading order.
  final List<PanelRect> Function() panels;
  final bool rtl;

  /// Zooms the view to a panel index.
  final void Function(int panelIndex) onShowPanel;

  NarrationQueue? _queue;
  bool _ocrDone = false;
  bool busy = false;

  /// Chinese source string (S.t) for the status line;
  /// '' = nothing to state.
  String noticeKey = '';
  int _generation = 0;
  void Function()? _previousOnQueueFinished;
  bool _hookedTts = false;

  NarrationState get state => _queue?.state ?? NarrationState.idle;
  bool get isPlaying => state == NarrationState.playing;
  bool get isPaused => state == NarrationState.paused;
  int get currentPanel => _queue?.current?.panelIndex ?? -1;
  int get entryCount => _queue?.entries.length ?? 0;
  int get entryIndex => (_queue?.index ?? -1) + 1;

  /// Play/pause toggle. [fromPanel] is the panel the
  /// view currently shows; first play OCRs the page.
  Future<void> togglePlay(int fromPanel) async {
    if (busy) return;
    if (isPlaying) {
      _queue?.pause();
      await TtsPlayer.instance.stop();
      noticeKey = '分镜朗读已暂停';
      notifyListeners();
      return;
    }
    if (isPaused && _queue?.current != null) {
      _queue?.resume();
      await _speakCurrent();
      return;
    }
    await _start(fromPanel);
  }

  Future<void> _start(int fromPanel) async {
    if (!mangaPageTranslationSupported) {
      noticeKey = '当前平台不支持 OCR 朗读（仅 Android/iOS）';
      notifyListeners();
      return;
    }
    if (!await TtsPlayer.isAvailable()) {
      noticeKey = '当前设备没有可用的语音引擎，无法朗读';
      notifyListeners();
      return;
    }
    if (!_ocrDone) {
      final ok = await _runOcr();
      if (!ok) return;
    }
    final entry = _queue?.start(fromPanel: fromPanel);
    if (entry == null) {
      noticeKey = '本页没有识别到文字，无法朗读';
      notifyListeners();
      return;
    }
    await _speakCurrent();
  }

  Future<bool> _runOcr() async {
    busy = true;
    noticeKey = '正在识别本页文字…';
    notifyListeners();
    final generation = _generation;
    MangaPageOcr? ocr;
    try {
      final file = await pageFile();
      if (file == null) {
        noticeKey = '本页图片还没下载好，稍后再试朗读';
        return false;
      }
      final bytes = await file.readAsBytes();
      final image = await decodeImageFromList(bytes);
      final width = image.width.toDouble();
      final height = image.height.toDouble();
      image.dispose();
      ocr = MlKitMangaPageOcr();
      final blocks = await ocr.recognize(file);
      if (generation != _generation) return false;
      final texts = assignBlocksToPanels(
        blocks: blocks,
        panels: panels(),
        imageWidth: width,
        imageHeight: height,
        rtl: rtl,
      );
      _queue = NarrationQueue(buildNarrationQueue(texts));
      _ocrDone = true;
      return true;
    } catch (_) {
      if (generation == _generation) {
        noticeKey = '文字识别失败，无法朗读本页';
      }
      return false;
    } finally {
      await ocr?.close();
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _speakCurrent() async {
    final entry = _queue?.current;
    if (entry == null) return;
    onShowPanel(entry.panelIndex);
    noticeKey = '';
    _hookTts();
    notifyListeners();
    await TtsPlayer.instance.speakParagraphs([entry.text]);
  }

  void _hookTts() {
    if (_hookedTts) return;
    _hookedTts = true;
    _previousOnQueueFinished = TtsPlayer.instance.onQueueFinished;
    TtsPlayer.instance.onQueueFinished = _onUtteranceDone;
  }

  void _unhookTts() {
    if (!_hookedTts) return;
    _hookedTts = false;
    TtsPlayer.instance.onQueueFinished = _previousOnQueueFinished;
    _previousOnQueueFinished = null;
  }

  void _onUtteranceDone() {
    if (!isPlaying) return;
    final next = _queue?.advance();
    if (next == null) {
      noticeKey = '本页朗读完毕';
      _unhookTts();
      notifyListeners();
      return;
    }
    _speakCurrent();
  }

  /// Skip to the previous/next speakable panel.
  Future<void> skip(int delta) async {
    if (busy) return;
    if (_queue == null || _queue!.isEmpty) {
      noticeKey = '先点播放，识别本页文字后才能跳格朗读';
      notifyListeners();
      return;
    }
    final wasPlaying = isPlaying;
    await TtsPlayer.instance.stop();
    final entry = _queue!.skip(delta);
    if (entry == null) return;
    onShowPanel(entry.panelIndex);
    if (wasPlaying) {
      await _speakCurrent();
    } else {
      noticeKey = '分镜朗读已暂停';
      notifyListeners();
    }
  }

  /// Page changed: forget OCR + queue, stop speaking.
  void reset() {
    _generation++;
    _queue = null;
    _ocrDone = false;
    busy = false;
    noticeKey = '';
    if (_hookedTts) {
      TtsPlayer.instance.stop();
      _unhookTts();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    if (_hookedTts) {
      TtsPlayer.instance.stop();
      _unhookTts();
    }
    super.dispose();
  }
}
