import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/manga/panel_narration_bar.dart';
import 'package:anikumo/pages/manga/panel_narration_controller.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/manga/manga_image_pipeline.dart';
import 'package:anikumo/services/manga/manga_page_cache.dart';
import 'package:anikumo/services/manga/panel_detection.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 315 (#34): panel-by-panel reading for one page.
///
/// The page image is analyzed once (downscaled luminance
/// XY-cut, see panel_detection.dart); tapping the right
/// third zooms smoothly to the next panel, the left
/// third goes back, the middle toggles reader chrome.
/// Past the last panel the reader turns the page (and
/// before the first, back). When no gutters are found
/// the half/quadrant fallback is used and labelled.
class MangaPanelView extends StatefulWidget {
  const MangaPanelView({
    super.key,
    required this.url,
    required this.headers,
    required this.rtl,
    required this.onNextPage,
    required this.onPrevPage,
    required this.onTapMiddle,
  });

  final String url;
  final Map<String, String> headers;
  final bool rtl;
  final VoidCallback onNextPage;
  final VoidCallback onPrevPage;
  final VoidCallback onTapMiddle;

  @override
  State<MangaPanelView> createState() => _MangaPanelViewState();
}

class _MangaPanelViewState extends State<MangaPanelView> {
  PanelDetection? _detection;
  double _aspectH = 1.4; // height / width until decoded
  int _panel = 0;
  bool _failed = false;
  File? _pageFile;

  // B336 (#36): panel narration (OCR + TTS queue).
  late final PanelNarrationController _narration = PanelNarrationController(
    pageFile: () async => _pageFile,
    panels: () => _detection?.panels ?? const [],
    rtl: widget.rtl,
    onShowPanel: (panel) {
      if (mounted) setState(() => _panel = panel);
    },
  );

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  @override
  void dispose() {
    _narration.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MangaPanelView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _detection = null;
      _panel = 0;
      _failed = false;
      _pageFile = null;
      _narration.reset();
      _analyze();
    }
  }

  Future<void> _analyze() async {
    final url = widget.url;
    try {
      // B407: inline data: pages have no cache file.
      final inline = decodeMangaDataUri(url);
      final Uint8List bytes;
      if (inline != null) {
        bytes = inline;
      } else {
        final file = await mangaPageCacheManager.getSingleFile(
          url,
          headers: widget.headers,
        );
        _pageFile = file;
        bytes = await file.readAsBytes();
      }
      final grid = await luminanceGridFromBytes(bytes);
      if (!mounted || widget.url != url) return;
      if (grid == null || grid.isEmpty || grid.first.isEmpty) {
        setState(() {
          _failed = true;
          _detection = PanelDetection(
            fallbackPanels(rtl: widget.rtl),
            detected: false,
          );
        });
        return;
      }
      setState(() {
        _aspectH = grid.length / grid.first.length;
        _detection = detectPanels(grid, rtl: widget.rtl);
      });
    } catch (_) {
      if (!mounted || widget.url != url) return;
      setState(() {
        _failed = true;
        _detection = PanelDetection(
          fallbackPanels(rtl: widget.rtl),
          detected: false,
        );
      });
    }
  }

  void _step(int delta) {
    final detection = _detection;
    if (detection == null) return;
    final next = _panel + delta;
    if (next >= detection.panels.length) {
      widget.onNextPage();
    } else if (next < 0) {
      widget.onPrevPage();
    } else {
      setState(() => _panel = next);
    }
  }

  Widget _panelImage(BoxFit fit) {
    final inline = decodeMangaDataUri(widget.url);
    if (inline != null) {
      return Image.memory(
        inline,
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(
            AnikumoIcons.broken_image_outlined,
            color: Colors.white54,
            size: 48,
          ),
        ),
      );
    }
    return CachedNetworkImage(
      imageUrl: widget.url,
      httpHeaders: widget.headers,
      cacheManager: mangaPageCacheManager,
      fit: fit,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      useOldImageOnUrlChange: true,
      placeholder: (_, _) => const Center(
        child: CircularProgressIndicator(color: Colors.white54),
      ),
      // B407: was SizedBox.shrink — panel mode failed
      // as a pure black screen with no reason shown.
      errorWidget: (_, _, _) => const Center(
        child: Icon(
          AnikumoIcons.broken_image_outlined,
          color: Colors.white54,
          size: 48,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detection = _detection;
    return LayoutBuilder(
      builder: (context, constraints) {
        final vw = constraints.maxWidth;
        final vh = constraints.maxHeight;
        Widget image;
        if (detection == null) {
          image = Center(child: _panelImage(BoxFit.contain));
        } else {
          final panel =
              detection.panels[_panel.clamp(0, detection.panels.length - 1)];
          // Page unit: width 1, height _aspectH.
          final scaleW = vw / panel.width;
          final scaleH = vh / (panel.height * _aspectH);
          final scale = scaleW < scaleH ? scaleW : scaleH;
          final imgW = scale;
          final imgH = scale * _aspectH;
          final left = -panel.left * scale + (vw - panel.width * scale) / 2;
          final top = -panel.top * imgH + (vh - panel.height * imgH) / 2;
          image = Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutCubic,
                left: left,
                top: top,
                width: imgW,
                height: imgH,
                child: _panelImage(BoxFit.fill),
              ),
            ],
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final x = details.localPosition.dx / vw;
            if (x < 1 / 3) {
              _step(widget.rtl ? 1 : -1);
            } else if (x > 2 / 3) {
              _step(widget.rtl ? -1 : 1);
            } else {
              widget.onTapMiddle();
            }
          },
          child: Stack(
            children: [
              Positioned.fill(child: image),
              if (detection != null)
                Positioned(
                  bottom: MediaQuery.paddingOf(context).bottom + 128,
                  left: 16,
                  right: 16,
                  child: Center(
                    child: PanelNarrationBar(
                      controller: _narration,
                      currentPanel: _panel,
                    ),
                  ),
                ),
              if (detection != null)
                Positioned(
                  bottom: MediaQuery.paddingOf(context).bottom + 88,
                  left: 16,
                  right: 16,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        [
                          S.f('分镜 {} / {}', [
                            _panel + 1,
                            detection.panels.length,
                          ]),
                          if (!detection.detected)
                            _failed
                                ? S.t('未能分析本页，已按半页分屏')
                                : S.t('未检测到格框，已按半页分屏'),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ImmersivePalette.ink,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
