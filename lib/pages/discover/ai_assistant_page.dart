import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:image_picker/image_picker.dart';

import 'package:anikumo/bean/card/network_img_layer.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/pages/discover/ai_key_sheet.dart';
import 'package:anikumo/pages/liuguang/film_widgets.dart' show openFilmDetail;
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 317: AI recommendation assistant presentation.
///
/// The model returns a structured plan only; every card
/// below a reply was resolved against a real data source
/// (Bangumi / installed manga & novel sources / TMDB or
/// the film sources) and opens that zone's detail page.
/// Images ride to the model for recognition; when the
/// model cannot take images the bubble says so instead
/// of pretending. History is local and clearable.
class AiAssistantPage extends StatefulWidget {
  const AiAssistantPage({super.key});

  @override
  State<AiAssistantPage> createState() => _AiAssistantPageState();
}

class _AiAssistantPageState extends State<AiAssistantPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<AiChatMessage> _messages = const [];
  bool _busy = false;
  bool _hasDraft = false;
  String _preview = '';
  int _waitSeconds = 0;
  Timer? _waitTimer;
  CancelToken? _cancelToken;
  Uint8List? _imageBytes;
  String _imageMime = 'image/jpeg';
  bool _openingFilm = false;

  static const _suggestions = <(String, String, IconData)>[
    ('动漫', '帮我找几个好看的动画', Icons.movie_creation_outlined),
    ('漫画', '推荐几部治愈的漫画', Icons.auto_stories_rounded),
    ('影视', '有什么好看的电影', Icons.local_movies_outlined),
    ('小说', '来本好看的小说', Icons.menu_book_rounded),
    ('随心推荐', '随便推荐点什么都行', Icons.shuffle_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _input.addListener(_handleInputChanged);
    _messages = AiAssistantService.loadHistory();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
  }

  @override
  void dispose() {
    _waitTimer?.cancel();
    _cancelToken?.cancel();
    _input.removeListener(_handleInputChanged);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _handleInputChanged() {
    final hasDraft = _input.text.trim().isNotEmpty;
    if (hasDraft == _hasDraft || !mounted) return;
    setState(() => _hasDraft = hasDraft);
  }

  void _scrollToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      _scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _imageBytes = bytes;
        _imageMime =
            picked.mimeType ??
            (picked.path.toLowerCase().endsWith('.png')
                ? 'image/png'
                : 'image/jpeg');
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(S.t('这张图片读不出来，换一张试试'))));
    }
  }

  Future<void> _attachSheet() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(AnikumoIcons.photo_library_outlined),
              title: Text(S.t('从相册选择')),
              subtitle: Text(S.t('图片会发送给 AI 识别作品与画风')),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(AnikumoIcons.photo_camera_outlined),
              title: Text(S.t('拍照')),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source != null) await _pickImage(source);
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (_busy || (text.isEmpty && _imageBytes == null)) return;
    final history = _messages;
    final userMessage = AiChatMessage(
      role: 'user',
      text: text,
      hasImage: _imageBytes != null,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
    final cancelToken = CancelToken();
    setState(() {
      _messages = [...history, userMessage];
      _busy = true;
      _preview = '';
      _waitSeconds = 0;
      _cancelToken = cancelToken;
      _input.clear();
    });
    _waitTimer?.cancel();
    _waitTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _busy) setState(() => _waitSeconds++);
    });
    final imageBytes = _imageBytes;
    final imageMime = _imageMime;
    setState(() => _imageBytes = null);
    await AiAssistantService.saveHistory(_messages);
    _scrollToEnd();
    try {
      final answer = await AiAssistantService.ask(
        history: history,
        userText: text,
        imageBytes: imageBytes,
        imageMime: imageMime,
        onPreview: (preview) {
          if (mounted && preview.isNotEmpty) {
            setState(() => _preview = preview);
          }
        },
        cancelToken: cancelToken,
      );
      if (!mounted) return;
      setState(() {
        _messages = [
          ..._messages,
          AiChatMessage(
            role: 'assistant',
            text: answer.reply,
            cards: answer.cards,
            notice: answer.notice,
            ts: DateTime.now().millisecondsSinceEpoch,
          ),
        ];
        _busy = false;
        _preview = '';
        _cancelToken = null;
      });
      _waitTimer?.cancel();
    } on AiAssistantException catch (e) {
      if (!mounted) return;
      final message = switch (e.kind) {
        AiAssistantErrorKind.notConfigured => S.t('AI 助手还没配置好，去设置里填自己的 key'),
        AiAssistantErrorKind.imageUnsupported => S.t(
          '当前模型不支持图片识别，这张图没有被看过。去掉图片或换个模型再发。',
        ),
        AiAssistantErrorKind.quota => S.t(
          e.quotaMessageKey ?? kAiQuotaMessageKey,
        ),
        AiAssistantErrorKind.network => S.t('连不上 AI 服务，请检查网络后重试'),
        AiAssistantErrorKind.http => S.f('AI 服务返回错误（{}），请稍后再试', [e.detail]),
        AiAssistantErrorKind.cancelled => S.t('已取消本次请求'),
      };
      setState(() {
        _messages = [
          ..._messages,
          AiChatMessage(
            role: 'assistant',
            text: message,
            ts: DateTime.now().millisecondsSinceEpoch,
          ),
        ];
        _busy = false;
        _preview = '';
        _cancelToken = null;
      });
      _waitTimer?.cancel();
    }
    await AiAssistantService.saveHistory(_messages);
    _scrollToEnd();
  }

  /// Batch 318 waiting state: shown until the first
  /// streamed token lands (the relay's free fallback can
  /// think for 1-2 minutes), with a cancel affordance.
  Widget _waitingRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 39, bottom: 14),
      child: Row(
        children: [
          Flexible(
            child: Text(
              S.f('AI 思考中… 已等待 {} 秒', [_waitSeconds]),
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 6),
          TextButton.icon(
            onPressed: () => _cancelToken?.cancel(),
            icon: const Icon(AnikumoIcons.stop_rounded, size: 15),
            label: Text(S.t('取消请求')),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: scheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(S.t('清空对话')),
        content: Text(S.t('清空全部对话历史？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(S.t('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(S.t('清空')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AiAssistantService.clearHistory();
    if (mounted) setState(() => _messages = const []);
  }

  Future<void> _openCard(AiCard card) async {
    switch (card.zone) {
      case AiZone.anime:
        if (card.bangumiItem != null) {
          context.pushNamed('/info/', arguments: card.bangumiItem);
        }
      case AiZone.manga:
        if (card.mangaItem != null) {
          context.pushNamed('/manga/detail', arguments: card.mangaItem);
        }
      case AiZone.novel:
        if (card.novelItem != null) {
          context.pushNamed('/novel/detail', arguments: card.novelItem);
        }
      case AiZone.film:
        if (_openingFilm) return;
        _openingFilm = true;
        try {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(S.t('正在为你找可用线路…')),
              duration: const Duration(seconds: 2),
            ),
          );
          final item = await AiAssistantService.resolveFilmCard(card);
          if (!mounted) return;
          if (item != null) {
            openFilmDetail(context, item);
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(S.f('已装的源里还没找到《{}》，转到源内搜索看看', [card.title])),
              ),
            );
            context.pushNamed('/film/search', arguments: card.title);
          }
        } finally {
          _openingFilm = false;
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: immersiveHomeTheme(Theme.of(context)),
      child: Builder(builder: _buildScaffold),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          tooltip: S.t('返回'),
          icon: const Icon(AnikumoIcons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              S.t('AI 助手'),
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              '${AiAssistantService.model}  ·  ${S.t(AiAssistantService.channelLabelKey)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: S.t('添加自己的 key'),
            icon: Icon(
              AnikumoIcons.key_rounded,
              color: AiAssistantService.usingUserKey ? scheme.primary : null,
            ),
            onPressed: _busy
                ? null
                : () async {
                    if (await showAiKeySheet(context) && mounted) {
                      setState(() {});
                    }
                  },
          ),
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: S.t('清空对话'),
              icon: const Icon(AnikumoIcons.delete_outline_rounded),
              onPressed: _busy ? null : _clearHistory,
            ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [scheme.surfaceContainerLow, scheme.surface],
                  stops: const [0, 0.72],
                ),
              ),
            ),
          ),
          Positioned(
            top: -150,
            right: -130,
            child: IgnorePointer(
              child: Container(
                width: 330,
                height: 330,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      scheme.primary.withValues(alpha: 0.15),
                      scheme.primary.withValues(alpha: 0.045),
                      Colors.transparent,
                    ],
                    stops: const [0, 0.48, 1],
                  ),
                ),
              ),
            ),
          ),
          Column(
            children: [
              Expanded(
                child: _messages.isEmpty && !_busy
                    ? _emptyState(context)
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                        itemCount: _messages.length + (_busy ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index >= _messages.length) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _bubble(
                                  context,
                                  AiChatMessage(
                                    role: 'assistant',
                                    text: _preview,
                                  ),
                                  loading: true,
                                ),
                                if (_preview.isEmpty) _waitingRow(context),
                              ],
                            );
                          }
                          return _bubble(context, _messages[index]);
                        },
                      ),
              ),
              if (_imageBytes != null) _attachmentPreview(context),
              _composer(context),
            ],
          ),
        ],
      ),
    );
  }

  Widget _attachmentPreview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.76),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                _imageBytes!,
                width: 42,
                height: 42,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                S.t('图片会发送给 AI 识别作品与画风'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            IconButton(
              tooltip: S.t('移除图片'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(AnikumoIcons.close_rounded, size: 19),
              onPressed: () => setState(() => _imageBytes = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _composer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canSend = !_busy && (_hasDraft || _imageBytes != null);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: scheme.onSurface.withValues(alpha: 0.10)),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.22),
                blurRadius: 22,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                tooltip: S.t('添加图片'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(AnikumoIcons.image_outlined, size: 21),
                color: scheme.onSurfaceVariant,
                onPressed: _busy ? null : _attachSheet,
              ),
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: S.t('问问 AI 想看什么…'),
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 11,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              AnimatedScale(
                scale: canSend ? 1 : 0.94,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: canSend ? null : scheme.surfaceContainer,
                    gradient: canSend
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              scheme.primary,
                              scheme.primary.withValues(alpha: 0.78),
                            ],
                          )
                        : null,
                    shape: BoxShape.circle,
                    boxShadow: canSend
                        ? [
                            BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.25),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _busy ? null : () => _send(),
                      child: Tooltip(
                        message: S.t('发送'),
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 22,
                          color: canSend
                              ? scheme.onPrimary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 1),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      children: [
        const SizedBox(height: 4),
        const Center(child: _BreathingAssistantMark()),
        const SizedBox(height: 23),
        Text(
          S.t('说说你想看什么，我来帮你找'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1.2,
            letterSpacing: -0.25,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          S.t('告诉我想看的类型、心情或类似的作品，我会从真实数据源里找给你。也可以发一张图，我来识别画风题材。'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.55,
          ),
        ),
        const SizedBox(height: 25),
        Row(
          children: [
            Expanded(
              child: Divider(color: scheme.onSurface.withValues(alpha: 0.10)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                S.t('从一个方向开始'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Divider(color: scheme.onSurface.withValues(alpha: 0.10)),
            ),
          ],
        ),
        const SizedBox(height: 15),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 9,
          runSpacing: 10,
          children: [
            for (var index = 0; index < _suggestions.length; index++)
              _StaggeredEntrance(
                delay: Duration(milliseconds: 70 * index),
                child: _suggestionChip(context, _suggestions[index]),
              ),
          ],
        ),
      ],
    );
  }

  Widget _suggestionChip(
    BuildContext context,
    (String, String, IconData) suggestion,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final (label, prompt, icon) = suggestion;
    return Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: 0.58),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.10)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _send(prompt),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                S.t(label),
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble(
    BuildContext context,
    AiChatMessage message, {
    bool loading = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isUser = message.isUser;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.80;
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
      decoration: BoxDecoration(
        gradient: isUser
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary,
                  scheme.primary.withValues(alpha: 0.82),
                ],
              )
            : null,
        color: isUser
            ? null
            : scheme.surfaceContainerHigh.withValues(alpha: 0.78),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(19),
          topRight: const Radius.circular(19),
          bottomLeft: Radius.circular(isUser ? 19 : 6),
          bottomRight: Radius.circular(isUser ? 6 : 19),
        ),
        border: isUser
            ? null
            : Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
        boxShadow: isUser
            ? [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.12),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.hasImage)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    AnikumoIcons.image_outlined,
                    size: 15,
                    color: isUser ? scheme.onPrimary : scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    S.t('已附图片'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: isUser
                          ? scheme.onPrimary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          if (message.text.isNotEmpty)
            Text(
              message.text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: isUser ? scheme.onPrimary : scheme.onSurface,
                height: 1.48,
              ),
            ),
          if (loading && message.text.isEmpty) const _TypingIndicator(),
          if (loading && message.text.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(left: 1, top: 1),
              child: _BlinkingCursor(),
            ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Column(
        crossAxisAlignment: isUser
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (isUser)
            Align(alignment: Alignment.centerRight, child: bubble)
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2, right: 9),
                  child: _AssistantAvatar(size: 30),
                ),
                Flexible(child: bubble),
              ],
            ),
          if (message.notice != null)
            Padding(
              padding: EdgeInsets.only(
                top: 7,
                left: isUser ? 0 : 39,
                right: isUser ? 4 : 0,
              ),
              child: Text(
                S.t(message.notice!),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (message.cards.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: 12, left: isUser ? 0 : 39),
              child: SizedBox(
                height: 258,
                child: PageView.builder(
                  pageSnapping: true,
                  controller: PageController(viewportFraction: 0.48),
                  itemCount: message.cards.length,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(right: 11, bottom: 4),
                    child: _StaggeredEntrance(
                      delay: Duration(milliseconds: index * 55),
                      child: _card(context, message.cards[index]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, AiCard card) {
    final scheme = Theme.of(context).colorScheme;
    final zoneColor = switch (card.zone) {
      AiZone.anime => const Color(0xFF9A8CFF),
      AiZone.manga => const Color(0xFF72D4C0),
      AiZone.novel => const Color(0xFFE2AD73),
      AiZone.film => const Color(0xFFF08C91),
    };
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: constraints.maxWidth,
        child: Material(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(17),
          clipBehavior: Clip.antiAlias,
          shadowColor: scheme.shadow.withValues(alpha: 0.5),
          elevation: 4,
          child: InkWell(
            onTap: () => _openCard(card),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    NetworkImgLayer(
                      src: card.coverUrl.isEmpty ? null : card.coverUrl,
                      width: constraints.maxWidth,
                      height: 126,
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: zoneColor.withValues(alpha: 0.91),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          S.t(card.zone.label),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: const Color(0xFF17151A),
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                    ),
                    if (card.score != null && card.score! > 0)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                AnikumoIcons.star_rounded,
                                size: 13,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                card.score!.toStringAsFixed(1),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: scheme.onSurface,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          card.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (card.meta.isNotEmpty)
                              Expanded(
                                child: Text(
                                  card.meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.labelMedium,
                                ),
                              ),
                          ],
                        ),
                        if (card.reason.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            card.reason,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(height: 1.35),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BreathingAssistantMark extends StatefulWidget {
  const _BreathingAssistantMark();

  @override
  State<_BreathingAssistantMark> createState() =>
      _BreathingAssistantMarkState();
}

class _BreathingAssistantMarkState extends State<_BreathingAssistantMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final progress = Curves.easeInOut.transform(_controller.value);
        return Transform.scale(
          scale: 0.97 + progress * 0.035,
          child: Container(
            width: 86,
            height: 86,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary.withValues(alpha: 0.30 + progress * 0.1),
                  scheme.surfaceContainerHigh,
                  scheme.surfaceContainerLow,
                ],
              ),
              border: Border.all(
                color: scheme.primary.withValues(alpha: 0.42 + progress * 0.2),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: scheme.primary.withValues(
                    alpha: 0.12 + progress * 0.12,
                  ),
                  blurRadius: 18 + progress * 8,
                  spreadRadius: progress * 2,
                ),
              ],
            ),
            child: const Center(child: _AssistantAvatar(size: 43)),
          ),
        );
      },
    );
  }
}

class _AssistantAvatar extends StatelessWidget {
  const _AssistantAvatar({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primary, scheme.primary.withValues(alpha: 0.68)],
        ),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.62)),
      ),
      child: Icon(
        AnikumoIcons.auto_awesome_outlined,
        size: size * 0.53,
        color: scheme.onPrimary,
      ),
    );
  }
}

class _StaggeredEntrance extends StatefulWidget {
  const _StaggeredEntrance({required this.child, required this.delay});

  final Widget child;
  final Duration delay;

  @override
  State<_StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<_StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final progress = Curves.easeOutCubic.transform(_controller.value);
        return Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, 12 * (1 - progress)),
            child: child,
          ),
        );
      },
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator();

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 18,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var index = 0; index < 3; index++)
              Padding(
                padding: EdgeInsets.only(right: index == 2 ? 0 : 5),
                child: Transform.translate(
                  offset: Offset(
                    0,
                    -3 *
                        math
                            .sin(
                              (_controller.value * math.pi * 2) - index * 0.85,
                            )
                            .abs(),
                  ),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.58 + index * 0.12),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BlinkingCursor extends StatefulWidget {
  const _BlinkingCursor();

  @override
  State<_BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<_BlinkingCursor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.28, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
      ),
      child: Container(
        width: 2,
        height: 17,
        margin: const EdgeInsets.only(left: 2, top: 4),
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}
