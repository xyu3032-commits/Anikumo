import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

import '../../bean/dialog/dialog.dart';
import '../../models/novel_item.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/accessibility.dart';
import '../../services/novel/legado_http.dart';
import '../../services/novel/legado_parse.dart';
import '../../services/novel/moyuan_host.dart';
import '../../services/novel/novel_api.dart';
import '../../services/reader_chrome_prefs.dart';
import '../../services/novel/novel_features.dart';
import '../../services/novel/novel_reader_layout.dart';
import '../../services/novel/novel_reader_themes.dart';
import 'novel_layout_preset_sheet.dart';
import '../../services/novel/novel_bookmarks.dart';
import '../../services/novel/tts_presets.dart';
import '../../services/novel/tts_service.dart';
import '../../bean/widget/endpoint_fields.dart';
import '../../services/novel/tts_sleep.dart';
import '../../services/player/audio_controller.dart';
import '../../services/novel/novel_sources.dart';
import '../../services/novel/novel_downloads.dart';
import '../../services/novel/novel_library.dart';
import '../../services/novel/novel_stats.dart';
import '../../services/storage/storage.dart';
import 'novel_selection_sheet.dart';
import 'package:anikumo/pages/reader/eye_care_widgets.dart';
import 'novel_highlights_page.dart';
import 'novel_fonts_page.dart';
import 'novel_purification_page.dart';
import '../../services/novel/novel_highlights.dart';
import '../../services/novel/novel_vocabulary.dart';
import '../../services/novel/novel_purification.dart';
import '../../services/novel/novel_purification_subs.dart';
import '../../services/novel/novel_fonts.dart';
import 'novel_verification_dialog.dart';
import 'novel_widgets.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

/// Args for the /novel/reader route.
typedef NovelReaderArgs = ({
  NovelItem item,
  List<NovelChapter> chapters,
  int chapterIndex,
});

/// Batch 184: what the chapter list's tail shows. The
/// chapter-end marker is a READER state, not a claim
/// about the source: [complete] means this chapter's
/// content loaded and nothing known is missing;
/// [truncated] means the engine stopped following the
/// chapter's pagination early, so the text may continue
/// beyond what is shown; [none] (no readable content)
/// renders no tail at all — the page shows its empty
/// state instead of crowning a blank chapter as finished.
/// Batch 195 adds [verification]: the site gated the
/// chapter behind a verification check and only a short
/// preview was served — the tail then explains that and
/// offers the browser view instead of a warning alone.
enum NovelChapterTail { none, complete, truncated, verification }

/// B376: decode-width cap for in-chapter illustrations —
/// screen width at device pixel ratio, bounded so a huge
/// source image never allocates a full-size bitmap for a
/// column-wide display.
int _illustrationCacheWidth(BuildContext context) {
  final width =
      (MediaQuery.sizeOf(context).width *
              MediaQuery.devicePixelRatioOf(context))
          .round();
  if (width < 720) return 720;
  if (width > 1600) return 1600;
  return width;
}

NovelChapterTail novelChapterTail({
  required bool hasContent,
  required bool possiblyTruncated,
  bool verificationRequired = false,
}) => !hasContent
    ? NovelChapterTail.none
    : verificationRequired
    ? NovelChapterTail.verification
    : possiblyTruncated
    ? NovelChapterTail.truncated
    : NovelChapterTail.complete;

/// Batch 196: the cookie-jar hosts for a chapter URL —
/// the full host plus its registrable-looking parent
/// (wap.example.com → example.com), mirroring the login
/// page's harvest keys so a session planted from the
/// WebView lands where the engine jar looks for it.
List<String> novelCookieJarHosts(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  if (host.isEmpty) return const [];
  final labels = host.split('.');
  if (labels.length >= 3) {
    return [host, labels.sublist(labels.length - 2).join('.')];
  }
  return [host];
}

/// B346: chrome theme derived from the paper theme. Only the
/// body text/background used to follow the reader theme — with
/// 夜间 (#121212) under a light app theme the AppBar, chapter
/// bar, TTS strip, error/tail text and every sheet stayed light
/// (and vice versa for 纸黄 under a dark app theme). Brightness,
/// surface/onSurface, app-bar, sheet and dialog colors now all
/// come from the paper; the app accent (primary) is kept.
ThemeData novelReaderChromeTheme(ThemeData base, NovelReaderTheme? reader) {
  if (reader == null) return base;
  final dark = reader.background.computeLuminance() < 0.5;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: base.colorScheme.primary,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: base.colorScheme.primary,
        onPrimary: base.colorScheme.onPrimary,
        surface: reader.background,
        onSurface: reader.foreground,
        surfaceContainerLowest: reader.background,
        surfaceContainerLow: reader.background,
        surfaceContainer: Color.alphaBlend(
          reader.foreground.withValues(alpha: 0.05),
          reader.background,
        ),
        surfaceContainerHigh: Color.alphaBlend(
          reader.foreground.withValues(alpha: 0.08),
          reader.background,
        ),
        surfaceContainerHighest: Color.alphaBlend(
          reader.foreground.withValues(alpha: 0.12),
          reader.background,
        ),
        onSurfaceVariant: reader.foreground.withValues(alpha: 0.75),
        outline: reader.foreground.withValues(alpha: 0.55),
        outlineVariant: reader.foreground.withValues(alpha: 0.25),
      );
  return base.copyWith(
    brightness: dark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: reader.background,
    canvasColor: reader.background,
    textTheme: base.textTheme.apply(
      bodyColor: reader.foreground,
      displayColor: reader.foreground,
    ),
    iconTheme: base.iconTheme.copyWith(color: reader.foreground),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: reader.background,
      foregroundColor: reader.foreground,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: reader.background,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: reader.background,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: reader.background,
      surfaceTintColor: Colors.transparent,
    ),
    dividerTheme: base.dividerTheme.copyWith(color: scheme.outlineVariant),
  );
}

/// The novel reader: a scrolling page of text paragraphs
/// and inline images, chapter by chapter.
class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({super.key, required this.args});

  final NovelReaderArgs args;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  late int _index = widget.args.chapterIndex;

  // Batch 46: the reader holds its own copies so a failed
  // chapter can switch the whole book to another source
  // in place （换源阅读） without leaving the reader.
  // Batch 186: this field self-initialized (`= _item`)
  // since batch 46 — a late field whose initializer reads
  // itself throws StackOverflowError on first access, so
  // every chapter load died before it could render (the
  // error state's own message reads the field too, which
  // is why the page showed nothing at all). It must seed
  // from the route arguments; _switchSource reassigns it.
  late NovelItem _item = widget.args.item;
  late List<NovelChapter> _chapters = widget.args.chapters;
  bool _switchingSource = false;
  List<NovelBlock> _blocks = const [];
  bool _loading = true;
  String? _fontFamily;
  List<NovelPurificationRule> _purificationRules =
      loadMergedPurificationRules();
  final Map<int, NovelPurifiedText> _displayText = {};

  NovelPurifiedText _purified(int index, String source) =>
      _displayText.putIfAbsent(
        index,
        () => NovelPurification.apply(source, _purificationRules),
      );

  /// B346: the active paper theme (same rule as build), so
  /// sheets/dialogs launched from the State context — above the
  /// page Theme — can re-wrap in the reader's colors.
  NovelReaderTheme? get _readerTheme =>
      NovelFeatures.isInstalled(NovelFeatures.readerThemesId)
      ? NovelReaderTheme.byId(
          GStorage.getSetting(SettingsKeys.novelReaderTheme),
        )
      : null;

  ThemeData get _chromeTheme =>
      novelReaderChromeTheme(Theme.of(context), _readerTheme);

  Future<void> _reloadFont() async {
    final family = await NovelFonts.loadSelected();
    if (mounted) setState(() => _fontFamily = family);
  }

  Future<void> _readingTools(String action) async {
    _chromeTimer?.cancel();
    // B364 (#62): layout presets apply in place.
    if (action == 'presets') {
      await showModalBottomSheet<void>(
        backgroundColor: _chromeTheme.colorScheme.surface,
        context: context,
        isScrollControlled: true,
        builder: (_) => Theme(
          data: _chromeTheme,
          child: NovelLayoutPresetSheet(
            onApplied: () {
              _reloadFont();
              if (mounted) setState(() {});
            },
          ),
        ),
      );
      if (mounted) _armChromeTimer();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => switch (action) {
          'fonts' => const NovelFontsPage(),
          'eye' => Scaffold(
            appBar: AppBar(title: Text(S.t('阅读护眼模式'))),
            body: const SingleChildScrollView(child: EyeCareSettingsSection()),
          ),
          'rules' => const NovelPurificationPage(),
          _ => NovelHighlightsPage(
            bookKey: _item.storageKey,
            bookTitle: _item.title,
          ),
        },
      ),
    );
    if (!mounted) return;
    await _reloadFont();
    if (!mounted) return;
    setState(() {
      _purificationRules = loadMergedPurificationRules();
      _displayText.clear();
    });
    _armChromeTimer();
  }

  Future<void> _selectParagraph(int blockIndex, String source) async {
    final display = _purified(blockIndex, source);
    if (display.text.isEmpty) return;
    final key = _item.storageKey;
    final bookTitle = _item.title;
    final chapter = _chapter;
    _chromeTimer?.cancel();
    await showModalBottomSheet<void>(
      backgroundColor: _chromeTheme.colorScheme.surface,
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      // B346: sheet follows the paper theme (dict sheet launched
      // from inside inherits this wrap).
      builder: (_) => Theme(
        data: _chromeTheme,
        child: NovelSelectionSheet(
          text: display.text,
          onHighlight: (start, end) async {
            final range = display.sourceRange(start, end);
            if (range == null) return;
            await NovelHighlights.add(
              key,
              NovelHighlight(
                id: DateTime.now().microsecondsSinceEpoch.toString(),
                bookTitle: bookTitle,
                chapterUrl: chapter.url,
                chapterTitle: chapter.title,
                blockIndex: blockIndex,
                start: range.start,
                end: range.end,
                quote: source.substring(range.start, range.end),
                selectedText: display.text.substring(start, end),
              ),
            );
            if (mounted) setState(() {});
          },
          onAddVocabulary: (start, end) => NovelVocabulary.add(
            NovelVocabularyEntry(
              word: display.text.substring(start, end).trim(),
              context: NovelVocabulary.contextAround(display.text, start, end),
              bookTitle: bookTitle,
              chapterTitle: chapter.title,
              addedAtMs: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        ),
      ),
    );
    if (mounted) _armChromeTimer();
  }

  Widget _paragraph(
    int index,
    String source,
    TextStyle? style,
    List<NovelHighlight> highlights,
  ) {
    final display = _purified(index, source);
    if (display.text.isEmpty) return const SizedBox.shrink();
    final ranges = NovelHighlights.restoredRanges(
      highlights: highlights,
      chapterUrl: _chapter.url,
      blockIndex: index,
      source: source,
      display: display,
    );
    final spans = <InlineSpan>[const TextSpan(text: '　　')];
    var cursor = 0;
    for (final range in ranges) {
      spans.add(TextSpan(text: display.text.substring(cursor, range.start)));
      spans.add(
        TextSpan(
          text: display.text.substring(range.start, range.end),
          style: const TextStyle(
            backgroundColor: Color(0x668FBC54),
            decoration: TextDecoration.underline,
          ),
        ),
      );
      cursor = range.end;
    }
    spans.add(TextSpan(text: display.text.substring(cursor)));
    return GestureDetector(
      onLongPress: () => _selectParagraph(index, source),
      child: Text.rich(TextSpan(children: spans), style: style),
    );
  }

  String? _errorText;
  // Batch 184: the current chapter may be truncated (the
  // engine's page cap stopped its pagination) — the tail
  // marker then warns instead of declaring completion.
  bool _possiblyTruncated = false;
  // Batch 195: the chapter stopped at a verification wall
  // (preview + captcha gate) — the tail explains and offers
  // the web view where the check can actually be passed.
  bool _verificationRequired = false;
  // Batch 196: the current WebView session was entered to
  // pass a verification wall. Leaving it for a native load
  // first plants the WebView's cookies into the engine
  // jar, so the native fetch rides the cleared session.
  bool _verificationWebView = false;
  bool _finishingVerification = false;
  // Batch 197: the wall's challenge descriptor (image-code
  // form), when the engine extracted one — the tail and
  // the empty state then offer an in-place solve prompt.
  Map<String, dynamic>? _verification;
  // Batch 30: chapter changes reset the scroll position, and
  // a load ticket keeps a slow earlier chapter from winning
  // the race against a newer one.
  final _scrollController = ScrollController();
  int _loadTicket = 0;

  // Batch 31: WebView reading mode for chapters the source
  // declares WebView-only (their content is injected by page
  // scripts — image chapters on 读漫屋 are the canonical
  // case: the HTTP page has an empty image container and
  // only a real browser rendering fills it). The site's own
  // page becomes the reader; our bottom bar still drives
  // chapter navigation.
  bool _webViewMode = false;
  int? _forcedWebViewIndex;
  PlatformInAppWebViewWidget? _webView;
  PlatformInAppWebViewController? _webController;

  // Batch 158: read-aloud (feature repository's 语音朗读，
  // present only while that feature is installed). The
  // player is a shared singleton; this page feeds it the
  // current chapter's paragraphs and, when a chapter's
  // queue runs out, advances and feeds the next one.
  final _tts = TtsPlayer.instance;
  bool _ttsContinue = false;
  // Batch 315 (#35): selected voice preset + its lane note.
  String _ttsPresetId = '';
  String _ttsPresetNote = '';
  // B347: cached voice-list future — created in build it
  // refetched on every sheet rebuild, and loading/error
  // both rendered as "no voices available".
  Future<List<Map<String, String>>>? _ttsVoicesFuture;

  // Batch 251: reader chrome auto-hide — the app bar
  // and chapter bar used to be on screen for the whole
  // chapter. They now fade after a few idle seconds and
  // come back on a tap; scrolling restarts the countdown
  // while they are visible. WebView chapters keep their
  // chrome (their taps belong to the page, so there
  // would be no way to call the bars back).
  bool _chromeVisible = true;
  Timer? _chromeTimer;

  // Batch 286 (#1): reading-time accumulation for the
  // stats page, mirroring the manga reader's Batch 15
  // stamp. Flushed on chapter switches, on scroll at a
  // 30-second cadence, and on dispose; failures are
  // swallowed inside NovelStatsStore.
  DateTime _statsStamp = DateTime.now();

  void _flushReadingStats() {
    final now = DateTime.now();
    final seconds = now.difference(_statsStamp).inSeconds;
    _statsStamp = now;
    if (seconds > 0) NovelStatsStore.recordSeconds(seconds, now);
  }

  void _armChromeTimer() {
    _chromeTimer?.cancel();
    if (!_chromeVisible || _webViewMode) return;
    _chromeTimer = Timer(readerChromeHideDelay(), () {
      if (!mounted || !_chromeVisible) return;
      setState(() => _chromeVisible = false);
      _syncSystemUi();
    });
  }

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
    _syncSystemUi();
    _armChromeTimer();
  }

  void _showChrome() {
    if (!_chromeVisible) {
      setState(() => _chromeVisible = true);
      _syncSystemUi();
    }
    _armChromeTimer();
  }

  void _pokeChrome() {
    if (_chromeVisible) _armChromeTimer();
    // Batch 286: keep the reading-time stamp fresh on
    // the same cadence the manga reader uses, so a long
    // session is not lost if the app dies.
    if (DateTime.now().difference(_statsStamp).inSeconds >= 30) {
      _flushReadingStats();
    }
  }

  void _syncSystemUi() {
    SystemChrome.setEnabledSystemUIMode(
      _chromeVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    );
  }

  // Batch 235 （听书定时关闭 pack): sleep state — stop at
  // the end of the current chapter, or when the timer
  // fires.
  bool _ttsSleepAfterChapter = false;
  Timer? _ttsSleepTimer;
  // B353 (#19): when the sleep timer was armed, for the
  // remaining-time label.
  DateTime? _ttsSleepArmedAt;
  String _ttsSleepMode = '';

  @override
  void dispose() {
    _flushReadingStats();
    _chromeTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _tts.removeListener(_onTtsChanged);
    if (_tts.onQueueFinished == _onTtsQueueFinished) {
      _tts.onQueueFinished = null;
    }
    _ttsSleepTimer?.cancel();
    _tts.stop();
    if (_ttsMediaBound) {
      _ttsMediaBound = false;
      unawaited(_deactivateTtsMedia());
    }
    _scrollController.dispose();
    _webView?.dispose();
    super.dispose();
  }

  void _onTtsChanged() {
    _onTtsMediaChanged();
    if (mounted) setState(() {});
  }

  void _onTtsQueueFinished() {
    if (!mounted) return;
    // Batch 235 （听书定时关闭）: "stop after this chapter"
    // consumes the auto-advance once.
    if (_ttsSleepAfterChapter) {
      _ttsSleepAfterChapter = false;
      return;
    }
    if (_index < _chapters.length - 1) {
      _ttsContinue = true;
      setState(() => _index++);
      _load();
    }
  }

  void _speakChapter() {
    final paragraphs = [
      for (final block in _blocks)
        if (block is NovelTextBlock) block.text,
    ];
    if (paragraphs.isEmpty) {
      AnikumoDialog.showToast(message: S.t('这一章没有可朗读的文字'));
      return;
    }
    unawaited(() async {
      await _tts.applySettings();
      // Batch 270: a rate remembered for this book wins
      // over the global one.
      final bookRate = TtsPlayer.rateForBook(_item.storageKey);
      if (bookRate != null && bookRate != _tts.rate) {
        await _tts.setRate(bookRate);
      }
      // Batch 315 (#35): a voice remembered for this book
      // wins over the global one.
      final bookVoice = TtsPlayer.voiceForBook(_item.storageKey);
      if (bookVoice.isNotEmpty && bookVoice != _tts.voiceName) {
        await _tts.setVoice(bookVoice);
      }
    }());
    _tts.speakParagraphs(paragraphs);
    _armPersistedTtsSleep();
  }

  /// B353 (#19): re-arm the remembered sleep mode when
  /// reading starts (only when nothing is armed yet).
  void _armPersistedTtsSleep() {
    if (_ttsSleepTimer != null || _ttsSleepAfterChapter) return;
    final mode = TtsSleep.normalize(
      GStorage.getSetting(SettingsKeys.novelTtsSleepMode),
    );
    if (mode.isNotEmpty) _applyTtsSleep(mode);
  }

  void _applyTtsSleep(String mode) {
    _ttsSleepTimer?.cancel();
    _ttsSleepTimer = null;
    _ttsSleepMode = TtsSleep.normalize(mode);
    _ttsSleepAfterChapter = TtsSleep.stopsAfterChapter(_ttsSleepMode);
    _ttsSleepArmedAt = DateTime.now();
    final minutes = TtsSleep.minutesOf(_ttsSleepMode);
    if (minutes != null) {
      _ttsSleepTimer = Timer(Duration(minutes: minutes), () {
        if (mounted) _stopTts();
      });
    }
  }

  // Batch 270: media-session bridge for listening —
  // lock-screen / headset controls drive the TTS through
  // the shared audio handler while it speaks.
  bool _ttsMediaBound = false;

  void _onTtsMediaChanged() {
    if (_tts.speaking && !_ttsMediaBound) {
      _ttsMediaBound = true;
      unawaited(_bindTtsMedia());
    } else if (_tts.speaking && _ttsMediaBound) {
      unawaited(_pushTtsMediaState());
    } else if (!_tts.speaking && _ttsMediaBound) {
      _ttsMediaBound = false;
      unawaited(_deactivateTtsMedia());
    }
  }

  Future<void> _deactivateTtsMedia() async {
    try {
      await context.read<AudioController>().deactivate();
    } catch (_) {
      // Already unmounted or never initialized.
    }
  }

  Future<void> _bindTtsMedia() async {
    try {
      final audio = context.read<AudioController>();
      await audio.bindCallbacks(
        onPlay: () async => _tts.resume(),
        onPause: () async => _tts.pause(),
        onSkipToNext: () async => _ttsSkipChapter(1),
        onSkipToPrevious: () async => _ttsSkipChapter(-1),
        onSeek: (_) async {},
        artworkUrl: null,
      );
      await _pushTtsMediaState();
    } catch (_) {
      // Media controls are an enhancement; listening itself
      // must never fail because the bridge did.
    }
  }

  Future<void> _pushTtsMediaState() async {
    try {
      await context.read<AudioController>().updateSession(
        mediaId: 'novel-tts:${_item.storageKey}',
        title: _chapter.title,
        album: _item.title,
        artist: _item.author,
        duration: null,
        playing: _tts.speaking && !_tts.paused,
        loading: false,
        buffering: false,
        completed: false,
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        speed: _tts.rate,
        queueIndex: _index,
        canSkipToNext: _index < _chapters.length - 1,
        canSkipToPrevious: _index > 0,
      );
    } catch (_) {}
  }

  /// Headset "next/previous track" while listening: move a
  /// chapter and keep reading there.
  void _ttsSkipChapter(int delta) {
    final target = _index + delta;
    if (target < 0 || target >= _chapters.length) return;
    _stopTts();
    _ttsContinue = true;
    setState(() => _index = target);
    _load();
  }

  void _stopTts() {
    _ttsContinue = false;
    _ttsSleepAfterChapter = false;
    _ttsSleepTimer?.cancel();
    _ttsSleepTimer = null;
    _ttsSleepArmedAt = null;
    _ttsSleepMode = '';
    _tts.stop();
  }

  /// Batch 235 （听书定时关闭 pack): pick a sleep mode
  /// while TTS is running.
  Future<void> _pickTtsSleep() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => Theme(
        data: _chromeTheme,
        child: SimpleDialog(
          title: Text(
            _ttsSleepArmedAt != null &&
                    TtsSleep.minutesOf(_ttsSleepMode) != null
                ? S.f('定时关闭朗读（还剩 {} 分钟）', [
                    TtsSleep.remainingMinutes(
                      _ttsSleepMode,
                      _ttsSleepArmedAt!,
                      DateTime.now(),
                    ),
                  ])
                : S.t('定时关闭朗读'),
          ),
          children: [
            for (final (value, label) in [
              ('off', S.t('关闭定时')),
              ('chapter', S.t('读完本章停')),
              for (final m in TtsSleep.minuteChoices)
                ('$m', S.f('{} 分钟后停', [m])),
              // B393 (#23): custom minutes + extend.
              ('custom', S.t('自定义分钟')),
              if (_ttsSleepTimer != null && _ttsSleepArmedAt != null)
                ('extend', S.t('延长10分钟')),
            ])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, value),
                child: Text(label),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'extend') {
      _extendTtsSleep();
      return;
    }
    var picked = choice;
    if (choice == 'custom') {
      final minutes = await _pickCustomTtsMinutes();
      if (minutes == null || !mounted) return;
      picked = '$minutes';
    }
    final mode = picked == 'off' ? '' : picked;
    // B353 (#19): remember the pick as the default for
    // the next listening session.
    await GStorage.putSetting(SettingsKeys.novelTtsSleepMode, mode);
    if (!mounted) return;
    // B393 (#23): setting the timer before listening
    // only persists it — _armPersistedTtsSleep arms
    // it when reading actually starts, so a preset
    // never fires into a later session mid-chapter.
    if (_tts.speaking) {
      _applyTtsSleep(mode);
    } else {
      _ttsSleepTimer?.cancel();
      _ttsSleepTimer = null;
      _ttsSleepAfterChapter = false;
      _ttsSleepArmedAt = null;
      _ttsSleepMode = mode;
    }
    final minutes = TtsSleep.minutesOf(mode);
    setState(() {});
    AnikumoDialog.showToast(
      message: switch (picked) {
        'off' => S.t('已关闭定时'),
        'chapter' => S.t('将读完本章后停止'),
        _ => S.f('将在 {} 分钟后停止朗读', [minutes]),
      },
    );
  }

  /// B393 (#23): extend the running sleep timer by
  /// ten minutes without changing the remembered mode.
  void _extendTtsSleep() {
    final armedAt = _ttsSleepArmedAt;
    if (armedAt == null || _ttsSleepTimer == null) return;
    _ttsSleepArmedAt = TtsSleep.extendedArmedAt(armedAt, 10);
    final remaining = TtsSleep.remaining(
      _ttsSleepMode,
      _ttsSleepArmedAt!,
      DateTime.now(),
    );
    _ttsSleepTimer?.cancel();
    _ttsSleepTimer = Timer(remaining ?? Duration.zero, () {
      if (mounted) _stopTts();
    });
    setState(() {});
    AnikumoDialog.showToast(message: S.t('延长10分钟'));
  }

  /// B393 (#23): typed minute count for the sleep timer.
  Future<int?> _pickCustomTtsMinutes() async {
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: _chromeTheme,
        child: AlertDialog(
          title: Text(S.t('自定义分钟')),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(hintText: S.t('输入分钟数（1-600）')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(S.t('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(S.t('保存')),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return null;
    return TtsSleep.customMinutes(controller.text);
  }

  String get _cleanChapterUrl => LegadoParse.splitUrlOptions(_chapter.url).$1;

  bool get _chapterWantsWebView =>
      _chapter.webView || _forcedWebViewIndex == _index;

  Future<void> _enterWebView() async {
    // Batch 196: remember when this WebView session exists
    // to pass a verification wall — leaving it harvests
    // cookies (see the native path of _load).
    if (_verificationRequired) _verificationWebView = true;
    final url = _cleanChapterUrl;
    final headers = NovelApi.headersFor(_item);
    _ensureWebView(url, headers);
    setState(() {
      _webViewMode = true;
      _loading = false;
      _errorText = null;
    });
    if (_webController != null) {
      await _webController!.loadUrl(
        urlRequest: URLRequest(url: WebUri(url), headers: headers),
      );
    }
    await NovelLibraryStore.recordProgress(
      NovelProgress(
        item: _item,
        chapterIndex: _index,
        chapterTitle: _chapter.title,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Batch 196: the reader passed the site's check in the
  /// WebView — drop this chapter's forced-WebView pin and
  /// reload natively; _load plants the WebView's cookies
  /// into the engine jar on the way in.
  void _finishVerification() {
    if (_finishingVerification) return;
    _finishingVerification = true;
    setState(() => _forcedWebViewIndex = null);
    AnikumoDialog.showToast(message: S.t('正在用正常模式重新打开本章'));
    _load().whenComplete(() => _finishingVerification = false);
  }

  /// Batch 197: solve the wall's image-code challenge in
  /// place — the dialog fetches the code image under the
  /// engine's session and posts the reader's answer the
  /// same way; this chapter then reloads natively, and
  /// the reload itself says whether the wall cleared.
  Future<void> _promptVerification() async {
    final verification = _verification;
    if (verification == null) return;
    final solved = await showDialog<bool>(
      context: context,
      builder: (_) => Theme(
        data: _chromeTheme,
        child: NovelVerificationDialog(item: _item, verification: verification),
      ),
    );
    if (solved == true && mounted) {
      await _load();
      // Batch 200: say how it turned out. The reload used
      // to be the only feedback, and a wall that quietly
      // came back read as "nothing happened at all".
      if (!mounted) return;
      AnikumoDialog.showToast(
        message: _verificationRequired ? S.t('验证未通过，源站仍要求验证') : S.t('验证已通过'),
      );
    }
  }

  /// Batch 196: copy the WebView's cookies for this
  /// chapter's site into the engine's jar — the same
  /// harvest the login page performs after a sign-in, so
  /// the mechanism (and its host keys) stay identical.
  /// Best-effort: returns how many cookies were planted.
  Future<int> _harvestChapterCookies() async {
    try {
      final manager = PlatformCookieManager(
        const PlatformCookieManagerCreationParams(),
      );
      final urls = <String>{_cleanChapterUrl};
      final current = _webController != null
          ? await _webController!.getUrl()
          : null;
      if (current != null) urls.add(current.toString());
      var total = 0;
      final planted = <String>{};
      for (final url in urls) {
        if (url.isEmpty) continue;
        final cookies = await manager.getCookies(url: WebUri(url));
        for (final cookie in cookies) {
          final name = cookie.name;
          final value = cookie.value?.toString() ?? '';
          if (name.isEmpty || value.isEmpty) continue;
          final domain = (cookie.domain ?? '').replaceFirst(RegExp(r'^\.'), '');
          for (final host in {
            domain,
            ...novelCookieJarHosts(_cleanChapterUrl),
          }) {
            if (host.isEmpty) continue;
            if (!planted.add('$host|$name')) continue;
            await MoyuanHost.instance.setCookie('https://$host/', name, value);
            total++;
          }
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  void _ensureWebView(String url, Map<String, String> headers) {
    if (_webView != null) return;
    final ua = headers.entries
        .where((e) => e.key.toLowerCase() == 'user-agent')
        .map((e) => e.value)
        .firstOrNull;
    _webView = PlatformInAppWebViewWidget(
      PlatformInAppWebViewWidgetCreationParams(
        initialUrlRequest: URLRequest(url: WebUri(url), headers: headers),
        initialSettings: InAppWebViewSettings(
          // Batch 200: a source with no UA of its own used
          // to leave the WebView with an EMPTY user agent —
          // a header anti-bot rules screen for on sight,
          // while the engine's fetches beside it carried
          // the default phone UA and loaded fine. Fall
          // back to that same default.
          userAgent: (ua == null || ua.isEmpty) ? LegadoHttp.defaultUa : ua,
          javaScriptEnabled: true,
          mediaPlaybackRequiresUserGesture: false,
          useWideViewPort: true,
          loadWithOverviewMode: true,
        ),
        onWebViewCreated: (controller) {
          _webController = controller;
          // If the chapter moved on while the widget was
          // being created, land on the current one.
          final current = _cleanChapterUrl;
          if (current != url) {
            controller.loadUrl(
              urlRequest: URLRequest(
                url: WebUri(current),
                headers: NovelApi.headersFor(_item),
              ),
            );
          }
        },
      ),
    );
  }

  NovelChapter get _chapter => _chapters[_index];

  @override
  void initState() {
    super.initState();
    unawaited(_reloadFont());
    // B379: read back the persisted voice preset so its
    // chip shows selected on re-entry (applyPreset always
    // wrote novelTtsPreset, nothing ever read it). An id
    // that no longer exists falls back to no selection.
    try {
      final savedPreset = GStorage.getSetting(SettingsKeys.novelTtsPreset);
      if (ttsPresetById(savedPreset) != null) {
        _ttsPresetId = savedPreset;
      }
    } catch (_) {}
    _statsStamp = DateTime.now();
    _tts.addListener(_onTtsChanged);
    _tts.onQueueFinished = _onTtsQueueFinished;
    _scrollController.addListener(_pokeChrome);
    _load();
    _armChromeTimer();
  }

  Future<void> _load() async {
    // Batch 286: a chapter (or source) switch closes
    // the current reading segment.
    _flushReadingStats();
    _showChrome();
    final ticket = ++_loadTicket;
    _displayText.clear();
    if (_chapterWantsWebView) {
      await _enterWebView();
      return;
    }
    setState(() {
      _webViewMode = false;
      _loading = true;
      _errorText = null;
      _possiblyTruncated = false;
      _verificationRequired = false;
      _verification = null;
    });
    // Batch 196: leaving a verification WebView — plant
    // its cookies in the engine jar before fetching, so
    // this load rides the session the reader just cleared.
    // Best-effort: a failed harvest simply means the wall
    // notice comes back and the reader can retry.
    if (_verificationWebView) {
      _verificationWebView = false;
      await _harvestChapterCookies();
      if (!mounted || ticket != _loadTicket) return;
    }
    try {
      // Batch 31: downloaded chapters read from disk first
      // (offline parity with the manga reader).
      final local = await NovelDownloadStore.loadLocal(_item, _chapter);
      // Batch 184: a cached chapter only counts when it
      // carries readable content — a blank or corrupt
      // cache falls through to the network instead of
      // rendering as a finished, empty chapter.
      if (local != null && novelBlocksHaveContent(local)) {
        if (!mounted || ticket != _loadTicket) return;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
        setState(() {
          _blocks = local;
          _loading = false;
        });
        await NovelLibraryStore.recordProgress(
          NovelProgress(
            item: _item,
            chapterIndex: _index,
            chapterTitle: _chapter.title,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        if (_ttsContinue) {
          _ttsContinue = false;
          if (local.isNotEmpty) _speakChapter();
        }
        return;
      }
      final result = await NovelApi.contentDetailed(_item, _chapter);
      final blocks = result.blocks;
      if (!mounted || ticket != _loadTicket) return;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      setState(() {
        _blocks = blocks;
        _loading = false;
        _possiblyTruncated = result.possiblyTruncated;
        _verificationRequired = result.verificationRequired;
        _verification = result.verification;
        // Batch 184: success means readable content, not
        // merely a non-empty list — whitespace-only blocks
        // land in the same empty state as no blocks.
        // Batch 195: a walled chapter with no readable
        // preview at all says why, in the same empty state
        // (its buttons already offer the web view).
        if (!novelBlocksHaveContent(blocks)) {
          _errorText = result.verificationRequired
              ? S.t('源站要求完成验证后才能阅读全文')
              : S.t('这一章没有取到内容（源站可能需要网页渲染或暂时不可用）');
        }
      });
      await NovelLibraryStore.recordProgress(
        NovelProgress(
          item: _item,
          chapterIndex: _index,
          chapterTitle: _chapter.title,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (_ttsContinue) {
        _ttsContinue = false;
        if (novelBlocksHaveContent(blocks)) _speakChapter();
      }
      // Batch 192: warm the next chapter in the
      // background so flipping to it doesn't pay the
      // full engine + network path again.
      if (_index + 1 < _chapters.length) {
        NovelApi.prefetchContent(_item, _chapters[_index + 1]);
      }
      // Batch 235 （深度预读 pack): warm two more chapters
      // ahead so a long reading run never waits at a
      // chapter boundary.
      if (NovelFeatures.isInstalled(NovelFeatures.deepPrefetchId)) {
        for (var ahead = 2; ahead <= 3; ahead++) {
          if (_index + ahead < _chapters.length) {
            NovelApi.prefetchContent(_item, _chapters[_index + ahead]);
          }
        }
      }
    } catch (e) {
      if (!mounted || ticket != _loadTicket) return;
      // Batch 46: a chapter that dies hard marks its source.
      if (NovelSources.isHardDeadError(e.toString())) {
        NovelSources.recordDead(_item.source);
      }
      setState(() {
        _loading = false;
        _errorText = e is StackOverflowError
            ? S.f('Stack Overflow（Dart 阅读器层）— 源：{}，章节：{}', [
                _item.sourceName,
                _chapter.title,
              ])
            : e.toString();
      });
    }
  }

  /// Batch 46: 换源阅读 — find the same book on another
  /// source (chapters verified non-empty by the API helper),
  /// keep the reading position by chapter title when the
  /// title matches, else by index, and reload in place.
  Future<void> _switchSource() async {
    if (_switchingSource) return;
    _stopTts();
    setState(() => _switchingSource = true);
    try {
      final found = await NovelApi.findReadableEdition(_item);
      if (!mounted) return;
      if (found == null) {
        AnikumoDialog.showToast(message: S.t('没有找到可用的其他书源'));
        return;
      }
      final chapters = await NovelApi.chapters(found);
      if (!mounted) return;
      if (chapters.isEmpty) {
        AnikumoDialog.showToast(message: S.t('没有找到可用的其他书源'));
        return;
      }
      final currentTitle = _chapter.title;
      var nextIndex = chapters.indexWhere((c) => c.title == currentTitle);
      if (nextIndex < 0) {
        nextIndex = _index.clamp(0, chapters.length - 1);
      }
      setState(() {
        _item = found;
        _chapters = chapters;
        _index = nextIndex;
        _forcedWebViewIndex = null;
        _verificationWebView = false;
        _errorText = null;
      });
      AnikumoDialog.showToast(
        message: S.f('已切换到 {} 继续阅读', [NovelApi.sourceFor(found).name]),
      );
      _load();
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('换源失败，请稍后重试'));
      }
    } finally {
      if (mounted) setState(() => _switchingSource = false);
    }
  }

  void _go(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= _chapters.length) return;
    _stopTts();
    setState(() => _index = next);
    _load();
  }

  void _showChapterList() async {
    // B346: opened at chapter 1 every time (a reader at chapter
    // 500 had to scroll the whole list), inherited the app theme
    // over the paper theme, and the last row sat under the
    // gesture bar. ListTile rows are ~56dp; land a little above
    // the current chapter so context is visible. Also reads the
    // live _chapters (post source-switch), not the route args.
    final controller = ScrollController(
      initialScrollOffset: (_index * 56.0 - 112).clamp(0.0, double.infinity),
    );
    await showModalBottomSheet<void>(
      backgroundColor: _chromeTheme.colorScheme.surface,
      context: context,
      builder: (context) => Theme(
        data: _chromeTheme,
        child: ListView.builder(
          controller: controller,
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 8,
          ),
          itemCount: _chapters.length,
          itemBuilder: (context, index) => ListTile(
            title: Text(
              _chapters[index].title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            selected: index == _index,
            trailing: index == _index
                ? const Icon(AnikumoIcons.check_rounded, size: 20)
                : null,
            onTap: () {
              Navigator.pop(context);
              if (index != _index) {
                _stopTts();
                setState(() => _index = index);
                _load();
              }
            },
          ),
        ),
      ),
    );
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final highlights = NovelHighlights.forBook(_item.storageKey);
    // B363 (#60): reader's own font/line-height steps
    // multiply the reader settings.
    final fontSize = readerEffectiveFontSize(
      GStorage.getSetting(SettingsKeys.novelFontSize),
      GStorage.getSetting(SettingsKeys.readerFontScale),
    );
    // Batch 235 （排版主题 pack): the chosen paper theme,
    // only while the pack is installed.
    final readerTheme = _readerTheme;
    // B346: chrome (AppBar/chapter bar/strips/tail/error) follows
    // the paper theme, not just the body text.
    final theme = novelReaderChromeTheme(baseTheme, readerTheme);
    // Batch 289 (#6): line height / paragraph spacing
    // overrides — unset follows the theme preset (or
    // the built-in 1.75 / 14 px), so an untouched
    // install renders exactly as before.
    final lineHeight = readerEffectiveLineHeight(
      effectiveNovelLineHeight(
        override: GStorage.getSetting(SettingsKeys.novelLineHeight),
        preset: readerTheme?.lineHeight ?? 1.75,
      ),
      GStorage.getSetting(SettingsKeys.readerLineHeightScale),
    );
    final paragraphSpacing = effectiveNovelParagraphSpacing(
      GStorage.getSetting(SettingsKeys.novelParagraphSpacing),
    );
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: readerTheme?.background,
        appBar: _chromeVisible
            ? AppBar(
                title: Text(
                  _chapter.title,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                actions: [
                  PopupMenuButton<String>(
                    tooltip: S.t('阅读设置'),
                    onSelected: _readingTools,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'highlights',
                        child: Text(S.t('划线摘抄')),
                      ),
                      PopupMenuItem(value: 'rules', child: Text(S.t('小说净化规则'))),
                      PopupMenuItem(value: 'fonts', child: Text(S.t('小说正文字体'))),
                      PopupMenuItem(value: 'eye', child: Text(S.t('阅读护眼模式'))),
                      PopupMenuItem(value: 'presets', child: Text(S.t('排版预设'))),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(AnikumoIcons.bookmark_outline),
                    tooltip: S.t('书签与批注'),
                    onPressed: _loading ? null : _showBookmarks,
                  ),
                  if (NovelFeatures.isInstalled(NovelFeatures.ttsId))
                    IconButton(
                      icon: Icon(
                        _tts.speaking
                            ? AnikumoIcons.stop_rounded
                            : AnikumoIcons.volume_up_rounded,
                      ),
                      tooltip: _tts.speaking ? S.t('停止朗读') : S.t('朗读本章'),
                      onPressed: _loading
                          ? null
                          : () => _tts.speaking ? _stopTts() : _speakChapter(),
                    ),
                  // Batch 235 （听书定时关闭 pack): the timer button
                  // rides next to the TTS button it extends.
                  if (NovelFeatures.isInstalled(NovelFeatures.ttsId) &&
                      NovelFeatures.isInstalled(NovelFeatures.ttsSleepId))
                    IconButton(
                      icon: Icon(
                        AnikumoIcons.timer_rounded,
                        color: (_ttsSleepAfterChapter || _ttsSleepTimer != null)
                            ? theme.colorScheme.primary
                            : null,
                      ),
                      tooltip: S.t('定时关闭朗读'),
                      onPressed: _pickTtsSleep,
                    ),
                ],
              )
            : null,
        // B408: fit expand — a non-positioned shrink
        // child (EyeCareOverlay inactive) collapsed this
        // Stack to 0x0, zero-sizing the whole reader
        // content (black page, chrome auto-hid).
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _toggleChrome,
                child: _webViewMode && _webView != null
                    ? _webView!.build(context)
                    : _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _errorText != null
                    // B346: scrollable — long errors + 3 actions
                    // overflowed landscape height in a fixed Column.
                    ? LayoutBuilder(
                        builder: (context, constraints) =>
                            SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: constraints.maxHeight,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    NovelErrorState(
                                      message: _errorText!,
                                      onRetry: _load,
                                    ),
                                    // Batch 197: a walled chapter with no
                                    // readable preview offers the
                                    // in-place solve here too.
                                    if (_verification != null)
                                      TextButton.icon(
                                        onPressed: _promptVerification,
                                        icon: const Icon(
                                          AnikumoIcons.password_rounded,
                                          size: 18,
                                        ),
                                        label: Text(S.t('输入验证码')),
                                      ),
                                    TextButton.icon(
                                      onPressed: () {
                                        _forcedWebViewIndex = _index;
                                        _load();
                                      },
                                      icon: const Icon(
                                        AnikumoIcons.public,
                                        size: 18,
                                      ),
                                      label: Text(S.t('用网页模式打开本章（图片章常用）')),
                                    ),
                                    TextButton.icon(
                                      onPressed: _switchingSource
                                          ? null
                                          : _switchSource,
                                      icon: const Icon(
                                        AnikumoIcons.swap_horiz,
                                        size: 18,
                                      ),
                                      label: Text(
                                        _switchingSource
                                            ? S.t('正在换源…')
                                            : S.t('换个书源继续读'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      )
                    // Batch 73: landscape/wide screens cap the
                    // reading column and center it — full-width
                    // lines at ~900dp are hard to track back
                    // across. Portrait phones are narrower than
                    // the cap and see no change.
                    : Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: ListView.builder(
                            // A fresh scrollable per chapter: the new
                            // chapter always starts at the top.
                            key: ValueKey(_index),
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                            // Batch 184: the tail exists only when the
                            // chapter-end state says so (see
                            // novelChapterTail) — never as an
                            // unconditional +1.
                            itemCount:
                                _blocks.length +
                                (novelChapterTail(
                                          hasContent: novelBlocksHaveContent(
                                            _blocks,
                                          ),
                                          possiblyTruncated: _possiblyTruncated,
                                          verificationRequired:
                                              _verificationRequired,
                                        ) ==
                                        NovelChapterTail.none
                                    ? 0
                                    : 1),
                            itemBuilder: (context, index) {
                              if (index == _blocks.length) {
                                final tail = novelChapterTail(
                                  hasContent: novelBlocksHaveContent(_blocks),
                                  possiblyTruncated: _possiblyTruncated,
                                  verificationRequired: _verificationRequired,
                                );
                                // Batch 195: a walled chapter's tail is
                                // an explanation plus the way through —
                                // the web view, where the site's check
                                // can actually be completed.
                                if (tail == NovelChapterTail.verification) {
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 24),
                                    child: Column(
                                      children: [
                                        Text(
                                          S.t('— 源站要求完成验证后才能阅读全文 · 以上只是开头预览 —'),
                                          textAlign: TextAlign.center,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme.colorScheme.error,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        // Batch 197: when the challenge
                                        // has the image-code shape, the
                                        // fastest way through is right
                                        // here — no browser detour.
                                        if (_verification != null)
                                          TextButton.icon(
                                            onPressed: _promptVerification,
                                            icon: const Icon(
                                              AnikumoIcons.password_rounded,
                                              size: 18,
                                            ),
                                            label: Text(S.t('输入验证码')),
                                          ),
                                        TextButton.icon(
                                          onPressed: () {
                                            _forcedWebViewIndex = _index;
                                            _load();
                                          },
                                          icon: const Icon(
                                            AnikumoIcons.public,
                                            size: 18,
                                          ),
                                          label: Text(S.t('在网页中打开本章完成验证')),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                                final truncated =
                                    tail == NovelChapterTail.truncated;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 24),
                                  child: Column(
                                    children: [
                                      Center(
                                        child: Text(
                                          truncated
                                              ? S.t('— 内容可能不完整 · 源站分页未取完 —')
                                              : novelChapterIsImageOnly(_blocks)
                                              ? S.t('— 本章由源站以图片形式提供 —')
                                              : S.t('— 本章完 —'),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: truncated
                                                    ? theme.colorScheme.error
                                                    : theme.colorScheme.outline,
                                              ),
                                        ),
                                      ),
                                      // Batch 200: a short chapter can
                                      // also be a wall the engine could
                                      // not describe (its form matched
                                      // nothing) — give the truncated
                                      // tail the same way through as the
                                      // verification tail: the web view,
                                      // whose cookies sync back on exit.
                                      if (truncated) ...[
                                        const SizedBox(height: 8),
                                        TextButton.icon(
                                          onPressed: () {
                                            _forcedWebViewIndex = _index;
                                            _load();
                                          },
                                          icon: const Icon(
                                            AnikumoIcons.public,
                                            size: 18,
                                          ),
                                          label: Text(S.t('在网页中打开本章')),
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              }
                              final block = _blocks[index];
                              return switch (block) {
                                NovelTextBlock(:final text) => Padding(
                                  padding: EdgeInsets.only(
                                    bottom: paragraphSpacing,
                                  ),
                                  // Only an actively selected paragraph creates an overlay.
                                  child: _paragraph(
                                    index,
                                    text,
                                    theme.textTheme.bodyLarge?.copyWith(
                                      fontSize: fontSize,
                                      height: lineHeight,
                                      color: readerTheme?.foreground,
                                      fontFamily: _fontFamily,
                                    ),
                                    highlights,
                                  ),
                                ),
                                NovelImageBlock(:final url, :final headers) =>
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: paragraphSpacing,
                                    ),
                                    child: url.startsWith('file://')
                                        ? Image.file(
                                            File(
                                              url.substring('file://'.length),
                                            ),
                                            // B376: illustrations
                                            // display column-wide;
                                            // cap the decode at
                                            // screen width x dpr
                                            // (max 1600) instead of
                                            // the source's full size.
                                            cacheWidth: _illustrationCacheWidth(
                                              context,
                                            ),
                                            fit: BoxFit.fitWidth,
                                            errorBuilder: (context, _, _) =>
                                                const SizedBox(
                                                  height: 120,
                                                  child: Center(
                                                    child: Icon(
                                                      AnikumoIcons
                                                          .broken_image_outlined,
                                                    ),
                                                  ),
                                                ),
                                          )
                                        : CachedNetworkImage(
                                            imageUrl: url,
                                            // Batch 252: completed
                                            // headers (UA / chapter
                                            // Referer / jar cookies)
                                            // — see
                                            // novelImageRequestHeaders.
                                            httpHeaders:
                                                novelImageRequestHeaders(
                                                  blockHeaders: headers,
                                                  sourceHeaders:
                                                      NovelApi.headersFor(
                                                        _item,
                                                      ),
                                                  chapterUrl: _chapter.url,
                                                  imageUrl: url,
                                                  cookieHeader:
                                                      novelCookieHeaderFor(url),
                                                ),
                                            fit: BoxFit.fitWidth,
                                            // B376: see the
                                            // file:// branch above.
                                            memCacheWidth:
                                                _illustrationCacheWidth(
                                                  context,
                                                ),
                                            placeholder: (context, _) =>
                                                Container(
                                                  height: 180,
                                                  color: theme
                                                      .colorScheme
                                                      .surfaceContainerHighest,
                                                ),
                                            errorWidget: (context, _, _) =>
                                                Container(
                                                  height: 120,
                                                  color: theme
                                                      .colorScheme
                                                      .surfaceContainerHighest,
                                                  child: const Icon(
                                                    AnikumoIcons
                                                        .broken_image_outlined,
                                                  ),
                                                ),
                                          ),
                                  ),
                              };
                            },
                          ),
                        ),
                      ),
              ),
            ),
            // B359 (#41): eye-care warm/dim overlay.
            const EyeCareOverlay(),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_webViewMode && _verificationWebView)
              _buildVerificationStrip(theme),
            if (_tts.speaking) _buildTtsStrip(theme),
            // B347: with the chapter bar hidden, a strip is
            // the bottom-most bar — keep it clear of the
            // gesture bar (the chapter bar's SafeArea only
            // covers itself).
            if (!_chromeVisible &&
                ((_webViewMode && _verificationWebView) || _tts.speaking))
              SizedBox(height: MediaQuery.viewPaddingOf(context).bottom),
            if (_chromeVisible)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // B346: Flexible + ellipsis — fixed buttons
                      // overflowed at 1.3x font / long translations.
                      Flexible(
                        child: TextButton.icon(
                          onPressed: _index > 0 ? () => _go(-1) : null,
                          icon: const Icon(
                            AnikumoIcons.arrow_back_ios,
                            size: 16,
                          ),
                          label: Text(
                            S.t('上一章'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      Flexible(
                        child: TextButton.icon(
                          onPressed: _showChapterList,
                          icon: const Icon(AnikumoIcons.list, size: 18),
                          label: Text(
                            '${_index + 1}/${_chapters.length}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      Flexible(
                        child: TextButton.icon(
                          onPressed: _index < _chapters.length - 1
                              ? () => _go(1)
                              : null,
                          icon: const Icon(
                            AnikumoIcons.arrow_forward_ios,
                            size: 16,
                          ),
                          label: Text(
                            S.t('下一章'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Batch 196: shown above the chapter bar while a
  /// verification WebView is up — the way back to native
  /// reading once the site's check has been passed there.
  Widget _buildVerificationStrip(ThemeData theme) {
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            const Icon(AnikumoIcons.check_circle, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                S.t('在网页里完成验证后，点右边按钮用正常模式打开'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: _finishingVerification ? null : _finishVerification,
              child: Text(S.t('已完成验证')),
            ),
          ],
        ),
      ),
    );
  }

  /// Batch 158: the read-aloud control strip, shown above
  /// the chapter bar while speech is active.
  Widget _buildTtsStrip(ThemeData theme) {
    const rates = [0.75, 1.0, 1.25, 1.5];
    final at = rates.indexWhere((r) => (r - _tts.rate).abs() < 0.01);
    final nextRate = rates[(at + 1) % rates.length];
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            IconButton(
              icon: Icon(
                _tts.paused
                    ? AnikumoIcons.play_arrow_rounded
                    : AnikumoIcons.pause_rounded,
              ),
              tooltip: _tts.paused ? S.t('继续朗读') : S.t('暂停朗读'),
              onPressed: () => _tts.paused ? _tts.resume() : _tts.pause(),
            ),
            IconButton(
              icon: const Icon(AnikumoIcons.stop_rounded),
              tooltip: S.t('停止朗读'),
              onPressed: _stopTts,
            ),
            Expanded(
              child: Text(
                _tts.paused
                    ? S.t('朗读已暂停')
                    : S.f('朗读中 · 第 {}/{} 段', [
                        _tts.currentChunk + 1,
                        _tts.totalChunks,
                      ]),
                style: theme.textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: () => _tts.setRateForBook(_item.storageKey, nextRate),
              child: Text(S.f('语速 {}x', [_tts.rate])),
            ),
            IconButton(
              icon: const Icon(AnikumoIcons.tune_rounded),
              tooltip: S.t('朗读设置'),
              onPressed: _showTtsSettings,
            ),
          ],
        ),
      ),
    );
  }

  /// Batch 270: TTS tuning sheet — rate + pitch sliders
  /// and the engine voice picker. All values persist.
  void _showTtsSettings() {
    _ttsVoicesFuture = _tts.fetchVoices();
    showModalBottomSheet<void>(
      backgroundColor: _chromeTheme.colorScheme.surface,
      context: context,
      isScrollControlled: true,
      // B346: paper-theme colors; scrollable — sliders+chips+voice
      // list overflowed landscape height.
      builder: (sheetContext) => Theme(
        data: _chromeTheme,
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            void refresh() {
              setSheetState(() {});
              if (mounted) setState(() {});
            }

            return SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.t('朗读设置'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(S.f('语速 {}x', [_tts.rate.toStringAsFixed(2)])),
                      Slider(
                        value: _tts.rate,
                        min: 0.5,
                        max: 2.0,
                        divisions: 30,
                        onChanged: (value) async {
                          await _tts.setRateForBook(_item.storageKey, value);
                          refresh();
                        },
                      ),
                      Text(S.f('音调 {}x', [_tts.pitch.toStringAsFixed(2)])),
                      Slider(
                        value: _tts.pitch,
                        min: 0.5,
                        max: 2.0,
                        divisions: 30,
                        onChanged: (value) async {
                          await _tts.setPitch(value);
                          refresh();
                        },
                      ),
                      // Batch 315 (#35): voice presets + preview.
                      // A preset sets rate/pitch and picks a
                      // matching engine voice when one exists;
                      // otherwise the pitch lane applies and the
                      // note under the chips says so.
                      const SizedBox(height: 4),
                      Text(S.t('音色预设')),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final preset in ttsVoicePresets)
                            ChoiceChip(
                              label: Text(S.t(preset.label)),
                              selected: _ttsPresetId == preset.id,
                              onSelected: (_) async {
                                final matched = await _tts.applyPreset(preset);
                                _ttsPresetId = preset.id;
                                _ttsPresetNote =
                                    matched.isEmpty &&
                                        preset.voiceHints.isNotEmpty
                                    ? S.t('当前引擎没有匹配的音色，已用音调模拟')
                                    : '';
                                refresh();
                              },
                            ),
                          ActionChip(
                            avatar: const Icon(
                              AnikumoIcons.play_arrow_rounded,
                              size: 18,
                            ),
                            label: Text(S.t('试听')),
                            onPressed: _tts.speaking
                                ? null
                                : () => _tts.preview(S.t('这是朗读音色试听，祝你阅读愉快。')),
                          ),
                        ],
                      ),
                      if (_ttsPresetNote.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          _ttsPresetNote,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      // Batch 280 (#14): dialogue in a second
                      // voice (or a shifted pitch when the
                      // engine has only one voice).
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(S.t('对话使用不同音色')),
                        subtitle: Text(S.t('引号内的对话用另一种音色朗读')),
                        value: _tts.multiVoice,
                        onChanged: (value) async {
                          await _tts.setMultiVoice(value);
                          refresh();
                        },
                      ),
                      // B384 (#24): user TTS endpoint with
                      // separate narration/dialogue voices;
                      // empty keeps the system engine.
                      EndpointSectionTitle('朗读引擎（自填端点）'),
                      EndpointField(
                        label: S.t('TTS 端点地址'),
                        settingKey: SettingsKeys.novelTtsEndpoint,
                        allowHttpKey: SettingsKeys.novelTtsAllowHttp,
                        hint: 'https://…/v1/audio/speech',
                      ),
                      EndpointField(
                        label: S.t('TTS 密钥（可选）'),
                        settingKey: SettingsKeys.novelTtsApiKey,
                        secret: true,
                      ),
                      EndpointField(
                        label: S.t('TTS 模型（可选）'),
                        settingKey: SettingsKeys.novelTtsModel,
                      ),
                      EndpointField(
                        label: S.t('旁白音色'),
                        settingKey: SettingsKeys.novelTtsNarrationVoice,
                      ),
                      EndpointField(
                        label: S.t('对话音色'),
                        settingKey: SettingsKeys.novelTtsDialogueVoice,
                      ),
                      Text(
                        S.t('填写端点后朗读改走该服务，旁白与对话可用不同音色；留空使用系统朗读。密钥只存本机。'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      Text(S.t('音色')),
                      FutureBuilder<List<Map<String, String>>>(
                        future: _ttsVoicesFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState !=
                              ConnectionState.done) {
                            return const ListTile(
                              dense: true,
                              title: SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            );
                          }
                          if (snapshot.hasError) {
                            return ListTile(
                              dense: true,
                              title: Text(S.t('默认音色')),
                              subtitle: Text(S.t('当前引擎没有列出可选音色')),
                              trailing: IconButton(
                                tooltip: S.t('重试'),
                                icon: const Icon(Icons.refresh_rounded),
                                onPressed: () {
                                  _ttsVoicesFuture = _tts.fetchVoices();
                                  refresh();
                                },
                              ),
                            );
                          }
                          final voices = snapshot.data ?? const [];
                          if (voices.isEmpty) {
                            return ListTile(
                              dense: true,
                              title: Text(S.t('默认音色')),
                              subtitle: Text(S.t('当前引擎没有列出可选音色')),
                            );
                          }
                          return SizedBox(
                            height: 180,
                            child: ListView(
                              children: [
                                RadioListTile<String>(
                                  dense: true,
                                  value: '',
                                  groupValue: _tts.voiceName,
                                  title: Text(S.t('默认音色')),
                                  onChanged: (value) async {
                                    await _tts.setVoiceForBook(
                                      _item.storageKey,
                                      '',
                                    );
                                    refresh();
                                  },
                                ),
                                for (final voice in voices)
                                  RadioListTile<String>(
                                    dense: true,
                                    value: voice['name']!,
                                    groupValue: _tts.voiceName,
                                    title: Text(
                                      voice['name']!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      voice['locale']!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onChanged: (value) async {
                                      await _tts.setVoiceForBook(
                                        _item.storageKey,
                                        value ?? '',
                                      );
                                      refresh();
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Batch 270: this book's bookmarks + notes. Add the
  /// current chapter, jump, annotate, delete, export.
  void _showBookmarks() {
    showModalBottomSheet<void>(
      backgroundColor: _chromeTheme.colorScheme.surface,
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Theme(
        data: _chromeTheme,
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            final bookmarks = NovelBookmarks.forBook(_item.storageKey);
            final hasCurrent = bookmarks.any((b) => b.chapterIndex == _index);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          S.t('书签与批注'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        if (bookmarks.isNotEmpty)
                          TextButton.icon(
                            icon: const Icon(
                              AnikumoIcons.ios_share_rounded,
                              size: 18,
                            ),
                            label: Text(S.t('导出')),
                            onPressed: _exportBookmarks,
                          ),
                      ],
                    ),
                    ListTile(
                      leading: const Icon(AnikumoIcons.bookmark_outline),
                      title: Text(hasCurrent ? S.t('更新本章书签') : S.t('给本章加书签')),
                      subtitle: Text(
                        _chapter.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () async {
                        final excerpt = _blocks
                            .whereType<NovelTextBlock>()
                            .map((b) => b.text.trim())
                            .where((t) => t.isNotEmpty)
                            .firstOrNull;
                        await NovelBookmarks.add(
                          _item.storageKey,
                          NovelBookmark(
                            chapterIndex: _index,
                            chapterTitle: _chapter.title,
                            excerpt: (excerpt ?? '').length > 80
                                ? '${(excerpt ?? '').substring(0, 80)}…'
                                : excerpt ?? '',
                            note:
                                bookmarks
                                    .where((b) => b.chapterIndex == _index)
                                    .firstOrNull
                                    ?.note ??
                                '',
                            createdAtMs: DateTime.now().millisecondsSinceEpoch,
                          ),
                        );
                        setSheetState(() {});
                      },
                    ),
                    const Divider(height: 1),
                    if (bookmarks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(S.t('还没有书签')),
                      )
                    else
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final bookmark in bookmarks)
                              ListTile(
                                title: Text(
                                  S.f('第 {} 章 · {}', [
                                    bookmark.chapterIndex + 1,
                                    bookmark.chapterTitle,
                                  ]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  [
                                    if (bookmark.note.isNotEmpty) bookmark.note,
                                    if (bookmark.excerpt.isNotEmpty)
                                      bookmark.excerpt,
                                  ].join('\n'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: PopupMenuButton<String>(
                                  onSelected: (value) async {
                                    if (value == 'note') {
                                      await _editBookmarkNote(bookmark);
                                    } else if (value == 'delete') {
                                      await NovelBookmarks.remove(
                                        _item.storageKey,
                                        bookmark.chapterIndex,
                                      );
                                    }
                                    setSheetState(() {});
                                  },
                                  itemBuilder: (context) => [
                                    PopupMenuItem(
                                      value: 'note',
                                      child: Text(S.t('编辑批注')),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text(S.t('删除书签')),
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  if (bookmark.chapterIndex != _index &&
                                      bookmark.chapterIndex >= 0 &&
                                      bookmark.chapterIndex <
                                          _chapters.length) {
                                    _stopTts();
                                    setState(
                                      () => _index = bookmark.chapterIndex,
                                    );
                                    _load();
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _editBookmarkNote(NovelBookmark bookmark) async {
    final controller = TextEditingController(text: bookmark.note);
    final note = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _chromeTheme,
        child: AlertDialog(
          title: Text(S.t('批注')),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 4,
            decoration: InputDecoration(hintText: S.t('写点想法…')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(S.t('取消')),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: Text(S.t('保存')),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (note == null) return;
    await NovelBookmarks.setNote(_item.storageKey, bookmark.chapterIndex, note);
  }

  Future<void> _exportBookmarks() async {
    final bookmarks = NovelBookmarks.forBook(_item.storageKey);
    if (bookmarks.isEmpty) return;
    final markdown = NovelBookmarks.buildExportMarkdown(
      bookTitle: _item.title,
      bookmarks: bookmarks,
    );
    try {
      await FilePicker.platform.saveFile(
        dialogTitle: S.t('导出书签与批注'),
        fileName: '${_item.title}-书签.md',
        bytes: utf8.encode(markdown),
      );
    } catch (_) {
      if (mounted) {
        AnikumoDialog.showToast(message: S.t('导出失败'));
      }
    }
  }
}
