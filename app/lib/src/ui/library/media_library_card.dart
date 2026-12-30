/// 媒体卡片组件（对齐 Vimpo MediaCard / ThumbnailView 规范）。
library;

import 'dart:io';

import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/ui/library/direct_thumbnail_cache.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/remote_source.dart' show isAudioOnlyFile;
import 'package:vsasr_app/src/video/video_player_widgets.dart'
    show formatVideoDuration;

String watchDate(WatchEntry watch) {
  final date = DateTime.fromMicrosecondsSinceEpoch(watch.playedAt);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  String two(int value) => value.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  if (day == today) return '今天 $time';
  if (day == DateTime(now.year, now.month, now.day - 1)) return '昨天 $time';
  return '${date.year}/${two(date.month)}/${two(date.day)}';
}

String watchRemaining(WatchEntry watch, {bool compact = false}) {
  final seconds = ((watch.duration - watch.position).inMilliseconds / 1000)
      .ceil();
  if (seconds <= 0) return '剩余 0 秒';
  if (compact) return '剩余 ${formatVideoDuration(Duration(seconds: seconds))}';
  if (seconds < 60) return '剩余 $seconds 秒';
  if (seconds < 600) {
    final rest = seconds % 60;
    return '剩余 ${seconds ~/ 60} 分${rest == 0 ? '' : ' $rest 秒'}';
  }
  return '剩余 ${formatVideoDuration(Duration(seconds: seconds))}';
}

String watchSource(WatchEntry watch) => watch.direct ? '直接播放' : '影视库';

String watchSummary(
  WatchEntry watch,
  String path, {
  bool remaining = true,
  bool compact = false,
}) {
  final verb = isAudioOnlyFile(path) ? '已听' : '已看';
  if (watch.progress >= .98) return '$verb完';
  if (!watch.resumable) return formatVideoDuration(watch.duration);
  final elapsed = '$verb ${formatVideoDuration(watch.position)}';
  if (!remaining) return elapsed;
  return '$elapsed · ${watchRemaining(watch, compact: compact)}';
}

class MediaLibraryCard extends StatefulWidget {
  const MediaLibraryCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onOpenStudio,
    this.onRelocate,
    this.onRetry,
    this.onReadSubtitles,
    this.resumeView = false,
    this.onShowInFinder,
    this.onDelete,
    this.selection,
    this.watch = const WatchEntry(),
    this.onFavorite,
    this.onRestart,
    this.listView = false,
    this.featured = false,
    this.historyView = false,
    this.focusNode,
    this.privateTitle,
    this.directThumbnails,
    this.onForget,
    this.onRecognize,
    this.modelReady = true,
  });

  final MediaItemRecord item;
  final VoidCallback onTap;
  final VoidCallback? onOpenStudio;
  final VoidCallback? onRelocate;
  final VoidCallback? onRetry;
  final VoidCallback? onReadSubtitles;
  final bool resumeView;
  final VoidCallback? onShowInFinder;
  final VoidCallback? onDelete;
  final Widget? selection;
  final WatchEntry watch;
  final VoidCallback? onFavorite;
  final VoidCallback? onRestart;
  final bool listView;
  final bool featured;
  final bool historyView;
  final FocusNode? focusNode;
  final Widget? privateTitle;
  final DirectThumbnailCache? directThumbnails;
  final VoidCallback? onForget;
  final VoidCallback? onRecognize;
  final bool modelReady;

  @override
  State<MediaLibraryCard> createState() => _MediaLibraryCardState();
}

class _MediaLibraryCardState extends State<MediaLibraryCard> {
  bool _isHovered = false;
  bool _isPressed = false;
  bool _keyboardFocus = false;
  Future<MemoryImage?>? _directCover;

  @override
  void didUpdateWidget(MediaLibraryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.directThumbnails != widget.directThumbnails ||
        oldWidget.item.mediaPath != widget.item.mediaPath ||
        oldWidget.item.mediaSignature != widget.item.mediaSignature ||
        oldWidget.item.missing != widget.item.missing ||
        oldWidget.watch.direct != widget.watch.direct ||
        (oldWidget.privateTitle == null) != (widget.privateTitle == null)) {
      _directCover = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final MediaItemRecord item = widget.item;

    return Semantics(
      container: true,
      button: true,
      hint: _missing
          ? '找回文件'
          : widget.watch.resumable
          ? '继续播放'
          : '播放',
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        onShowFocusHighlight: (value) => setState(() => _keyboardFocus = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: _keyboardFocus
                ? Border.all(color: StudioColors.primary, width: 2)
                : null,
          ),
          child: _card(item),
        ),
      ),
    );
  }

  Widget _card(MediaItemRecord item) => RepaintBoundary(
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() {
            _isHovered = false;
            _isPressed = false;
          }),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onTapDown: (_) => setState(() => _isPressed = true),
            onTapUp: (_) => setState(() => _isPressed = false),
            onTapCancel: () => setState(() => _isPressed = false),
            // 桌面右键、触屏长按都弹同一份菜单（移到废纸篓等）。
            onSecondaryTapUp: (TapUpDetails details) =>
                _showContextMenu(context, details.globalPosition),
            onLongPressStart: (LongPressStartDetails details) =>
                _showContextMenu(context, details.globalPosition),
            child: widget.featured
                ? _featured(item)
                : widget.listView
                ? _listRow(item)
                : AnimatedScale(
                    scale: _isPressed ? .98 : 1,
                    duration: const Duration(milliseconds: 100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _poster(item),
                        const SizedBox(height: 8),
                        _title(item),
                        const SizedBox(height: 4),
                        if (_missing)
                          _caption(
                            widget.historyView && widget.watch.playedAt > 0
                                ? '文件失效 · $_historyTime'
                                : '文件失效 · 点按找回',
                            lines: 2,
                          )
                        else if (widget.historyView)
                          _historyCaption(showTime: true, wrap: true)
                        else
                          _metadata(item),
                      ],
                    ),
                  ),
          ),
        ),
      );

  bool get _processing => switch (widget.item.taskPhase) {
    MediaTaskPhase.queued ||
    MediaTaskPhase.transcribing ||
    MediaTaskPhase.translating => true,
    _ => false,
  };

  bool get _missing => widget.item.missing;
  String get _historyTime => widget.resumeView && widget.watch.resumable
      ? watchRemaining(widget.watch)
      : watchDate(widget.watch);

  String _historyDetail({required bool showTime, required bool wrap}) {
    final watch = widget.watch;
    final info = [
      if (watch.playedAt > 0 && watch.duration > Duration.zero)
        watchSummary(
          watch,
          widget.item.mediaPath,
          remaining: !widget.resumeView,
        ),
      watchSource(watch),
    ].join(' · ');
    final extra = [
      if (showTime && watch.playedAt > 0) _historyTime,
      if (widget.item.availability != null) _captionSummary,
    ];
    if (extra.isEmpty) return info;
    return [info, extra.join(' · ')].join(wrap ? '\n' : '  ·  ');
  }

  Widget _historyCaption({required bool showTime, required bool wrap}) =>
      LayoutBuilder(
        builder: (context, box) {
          final full = _historyDetail(showTime: showTime, wrap: wrap);
          final watch = widget.watch;
          if (!Platform.isMacOS || box.maxWidth >= 210 || !watch.resumable) {
            return _caption(full, lines: 2);
          }
          // 窄窗中让时码和来源各占一行，避免拆开“直接播放”或把字幕状态挤掉。
          final item = widget.item;
          final secondLine = [
            watchSource(watch),
            if (item.availability != null &&
                item.availability!.source != SubtitleSource.none &&
                item.availability!.source != SubtitleSource.unknown)
              _captionSummary
            else if (showTime && !widget.resumeView)
              watchDate(watch),
          ].join(' · ');
          return Tooltip(
            message: full,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _caption(watchSummary(watch, item.mediaPath, compact: true)),
                _caption(secondLine),
              ],
            ),
          );
        },
      );

  String get _recognizeLabel => widget.modelReady ? '识别字幕' : '设置本地字幕模型';

  Widget _recognizeButton({bool overlay = true}) => IconButton(
    key: ValueKey('recognize-${widget.item.id}'),
    tooltip: _recognizeLabel,
    onPressed: widget.onRecognize,
    style: IconButton.styleFrom(
      backgroundColor: overlay ? Colors.black54 : Colors.transparent,
      minimumSize: const Size.square(30),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(
      CupertinoIcons.waveform,
      size: 17,
      color: overlay ? Colors.white : StudioColors.textSecondary,
      semanticLabel: _recognizeLabel,
    ),
  );

  Widget _poster(MediaItemRecord item) {
    final showResume =
        !widget.featured &&
        !widget.historyView &&
        !_missing &&
        widget.watch.resumable;
    final showRecognition =
        _isHovered &&
        !widget.featured &&
        widget.onRecognize != null &&
        !_processing &&
        !_missing;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedScale(
              scale: _isHovered ? 1.03 : 1,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: _buildCover(item),
            ),
            if (!_processing && !_missing && _isHovered) ...[
              const ColoredBox(color: Color(0x1A000000)),
              Center(
                child: IconButton.filled(
                  key: ValueKey('play-${item.id}'),
                  tooltip: widget.watch.resumable ? '继续播放' : '播放',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(
                    CupertinoIcons.play_fill,
                    size: 20,
                    semanticLabel: widget.watch.resumable ? '继续播放' : '播放',
                  ),
                  onPressed: widget.onTap,
                ),
              ),
            ],
            if (showRecognition)
              Positioned(top: 6, left: 6, child: _recognizeButton())
            else if (widget.selection == null && item.resolution.isNotEmpty)
              Positioned(top: 8, left: 8, child: _buildBadge(item.resolution)),
            if (item.duration > Duration.zero &&
                !_missing &&
                !(Platform.isAndroid && showResume))
              Positioned(
                bottom: 8,
                right: 8,
                child: _buildBadge(item.formattedDuration),
              ),
            if (showResume)
              Positioned(
                bottom: 8,
                left: 8,
                child: _buildBadge('续播 ${_elapsed()}'),
              ),
            if (_processing) _buildTaskOverlay(item),
            if (_missing) _buildMissingOverlay(),
            if (widget.selection != null)
              Positioned(top: 4, left: 4, child: widget.selection!),
            if (_missing && widget.onRelocate != null && !widget.featured)
              Positioned(bottom: 4, right: 4, child: _more(overlay: true)),
            if (widget.onFavorite != null &&
                (_isHovered ||
                    widget.featured ||
                    widget.watch.favorite ||
                    Platform.isIOS ||
                    Platform.isAndroid))
              Positioned(top: 6, right: 6, child: _favoriteButton()),
            if (_processing)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  value: item.progress > 0 ? item.progress.clamp(0, 1) : null,
                  minHeight: 3,
                  color: StudioColors.primary,
                ),
              )
            else if (!widget.featured && widget.watch.playedAt > 0)
              Positioned(bottom: 0, left: 0, right: 0, child: _progress()),
          ],
        ),
      ),
    );
  }

  // 单部影片与最近的续播项共用一个版式，保留封面、字幕状态和右键操作。
  Widget _featured(MediaItemRecord item) => LayoutBuilder(
    builder: (context, box) {
      final stacked = box.maxWidth < 370;
      final resume = widget.watch.resumable;
      final details = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (resume && widget.onRecognize != null && !_processing && !_missing)
            Row(
              children: [
                Expanded(child: widget.privateTitle ?? _title(item)),
                _recognizeButton(overlay: false),
              ],
            )
          else
            widget.privateTitle ?? _title(item),
          const SizedBox(height: 6),
          if (widget.privateTitle == null || item.availability != null)
            _metadata(item),
          if (resume) ...[
            const SizedBox(height: 10),
            Text(
              '${watchSummary(widget.watch, item.mediaPath)} · ${watchSource(widget.watch)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: _progress(),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_missing)
                _relocateButton()
              else
                FilledButton.icon(
                  key: resume
                      ? const Key('continueLatest')
                      : const Key('playFeatured'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                  ),
                  onPressed: widget.onTap,
                  icon: const Icon(CupertinoIcons.play_fill, size: 13),
                  label: Text(resume ? '继续播放' : '播放'),
                ),
              if (!_missing && resume && widget.onRestart != null)
                TextButton(
                  onPressed: widget.onRestart,
                  child: const Text('从头播放'),
                ),
              if (!resume &&
                  widget.onRecognize != null &&
                  !_processing &&
                  !_missing)
                TextButton.icon(
                  key: ValueKey('recognize-${item.id}'),
                  onPressed: widget.onRecognize,
                  icon: const Icon(CupertinoIcons.waveform, size: 16),
                  label: Text(_recognizeLabel),
                ),
              if (widget.onForget != null || _missing) _more(),
            ],
          ),
        ],
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          color: StudioColors.surfaceSubtle,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: StudioColors.glassBorder),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 134),
                      child: _poster(item),
                    ),
                    const SizedBox(height: 10),
                    details,
                  ],
                )
              : Row(
                  children: [
                    SizedBox(
                      width: (box.maxWidth * .37).clamp(138, 254),
                      child: _poster(item),
                    ),
                    const SizedBox(width: 15),
                    Expanded(child: details),
                    const SizedBox(width: 8),
                  ],
                ),
        ),
      );
    },
  );

  String _elapsed() => formatVideoDuration(widget.watch.position);

  Widget _progress() => LinearProgressIndicator(
    semanticsLabel: '播放进度',
    value: widget.watch.progress,
    minHeight: 3,
    backgroundColor: StudioColors.border,
    color: StudioColors.primary,
  );

  Widget _title(MediaItemRecord item) => Tooltip(
    // 鼠标悬停仍显示完整片名，长按交给卡片菜单。
    triggerMode: TooltipTriggerMode.manual,
    message: item.title,
    child: Text(
      item.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: widget.featured ? 18 : 14,
        fontWeight: FontWeight.w600,
        color: StudioColors.textPrimary,
      ),
    ),
  );

  String get _captionSummary {
    final item = widget.item;
    final summary = item.subtitleSummary(off: widget.watch.subtitles.isOff);
    final info = item.availability;
    if (widget.historyView &&
        !widget.watch.direct &&
        info?.source == SubtitleSource.library) {
      return summary.replaceFirst('${info!.sourceName} · ', '');
    }
    return summary;
  }

  Widget _metadata(MediaItemRecord item) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSubtitlePill(item),
        if (item.availability?.source == SubtitleSource.library)
          _caption(' · 库内'),
        if (widget.watch.subtitles.isOff &&
            item.subtitleState != SubtitleState.none)
          _caption(' · 已关闭'),
        if (item.unalignedTranslationCount == null) ..._buildLangBadges(item),
        if (item.lineCount > 0) ...[
          const SizedBox(width: 8),
          Text(
            subtitleCountLabel(
              item.lineCount,
              source: item.spokenLanguage,
              target: item.targetLanguage,
              unaligned: item.unalignedTranslationCount,
            ),
            style: TextStyle(fontSize: 11, color: StudioColors.textMuted),
          ),
        ],
      ],
    ),
  );

  Widget _caption(String text, {bool primary = false, int lines = 1}) => Text(
    text,
    maxLines: lines,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: primary ? 12 : 11.5,
      height: lines == 2 ? 1.25 : null,
      fontWeight: primary ? FontWeight.w500 : null,
      color: primary ? StudioColors.textPrimary : StudioColors.textSecondary,
    ),
  );

  Widget _relocateButton() => TextButton.icon(
    key: ValueKey('relink-${widget.item.id}'),
    onPressed: widget.onRelocate ?? widget.onTap,
    icon: const Icon(CupertinoIcons.folder, size: 15),
    label: const Text('重新定位'),
  );

  Widget _favoriteButton() => IconButton(
    key: ValueKey('favorite-${widget.item.id}'),
    tooltip: widget.watch.favorite ? '取消收藏' : '加入收藏',
    onPressed: widget.onFavorite,
    style: IconButton.styleFrom(
      backgroundColor: widget.listView ? Colors.transparent : Colors.black54,
      minimumSize: Size.square(Platform.isAndroid ? 42 : 30),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Semantics(
      label: widget.watch.favorite ? '取消收藏' : '加入收藏',
      hint: Platform.isAndroid ? null : '按回车键切换收藏',
      child: Icon(
        widget.watch.favorite
            ? CupertinoIcons.heart_fill
            : CupertinoIcons.heart,
        size: Platform.isAndroid ? 19 : 17,
        color: widget.watch.favorite
            ? const Color(0xFFFF6961)
            : widget.listView
            ? StudioColors.textSecondary
            : Colors.white,
      ),
    ),
  );

  Widget _listRow(MediaItemRecord item) => LayoutBuilder(
    builder: (context, box) {
      final slim = box.maxWidth < 465;
      final showTime = widget.watch.playedAt > 0 && widget.historyView;
      final time = widget.watch.resumable
          ? '${_elapsed()} / ${item.formattedDuration}'
          : item.duration > Duration.zero
          ? item.formattedDuration
          : '';
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: _isHovered ? StudioColors.surfaceSubtle : null,
          border: Border(bottom: BorderSide(color: StudioColors.border)),
        ),
        child: Row(
          children: [
            ?widget.selection,
            if (box.maxWidth >= 265) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: slim ? 70 : 96,
                  height: slim ? 44 : 54,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildCover(item),
                      if (_missing)
                        _buildMissingOverlay()
                      else if (_processing)
                        _buildTaskOverlay(item)
                      else if (_isHovered)
                        const ColoredBox(
                          color: Colors.black38,
                          child: Icon(
                            CupertinoIcons.play_fill,
                            color: Colors.white,
                            size: 19,
                          ),
                        ),
                      if (widget.watch.playedAt > 0)
                        Positioned(
                          bottom: 0,
                          left: 0,
                          right: 0,
                          child: _progress(),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _title(item),
                  const SizedBox(height: 5),
                  if (_missing)
                    _caption(
                      showTime
                          ? '文件失效 · $_historyTime'
                          : widget.onReadSubtitles == null
                          ? '文件失效'
                          : '文件失效 · 可查看字幕',
                    )
                  else if (widget.historyView)
                    _historyCaption(showTime: slim, wrap: box.maxWidth < 620)
                  else if (slim && widget.watch.resumable)
                    _caption(
                      item.availability == null
                          ? time
                          : '$time · $_captionSummary',
                      lines: 2,
                    )
                  else
                    _metadata(item),
                ],
              ),
            ),
            if (_missing && !slim && widget.onRelocate != null)
              _relocateButton()
            else if (!slim && !_missing) ...[
              const SizedBox(width: 8),
              _caption(showTime ? _historyTime : time, primary: showTime),
              const SizedBox(width: 8),
            ],
            if (widget.resumeView && !_missing && box.maxWidth >= 355)
              IconButton(
                key: ValueKey('resume-${item.id}'),
                tooltip: '继续播放',
                onPressed: widget.onTap,
                icon: Icon(
                  CupertinoIcons.play_circle_fill,
                  semanticLabel: '继续播放',
                  size: 24,
                  color: StudioColors.primaryBright,
                ),
              ),
            if (!showTime &&
                widget.onRecognize != null &&
                !_processing &&
                !_missing &&
                (box.maxWidth > 340 || _isHovered))
              _recognizeButton(overlay: false),
            if (widget.onFavorite != null) _favoriteButton(),
            if (widget.onForget != null || _missing || widget.onDelete != null)
              _more(),
          ],
        ),
      );
    },
  );

  Widget _more({bool overlay = false}) => Builder(
    builder: (context) => IconButton(
      key: ValueKey('more-${widget.item.id}'),
      tooltip: '更多操作',
      icon: Semantics(
        label: '更多操作',
        hint: '按回车键打开菜单',
        child: Icon(
          CupertinoIcons.ellipsis,
          size: 17,
          color: overlay ? Colors.white : null,
        ),
      ),
      visualDensity: VisualDensity.compact,
      onPressed: () {
        final box = context.findRenderObject()! as RenderBox;
        _showContextMenu(
          context,
          box.localToGlobal(Offset(0, box.size.height)),
        );
      },
    ),
  );

  /// 卡片的右键 / 长按菜单：只列出外层接了回调的操作，
  /// 一个都没接时不弹空菜单。确认与真正的删除都在外层做，卡片只转发点击。
  Future<void> _showContextMenu(BuildContext context, Offset position) async {
    final List<PopupMenuEntry<VoidCallback>> entries =
        <PopupMenuEntry<VoidCallback>>[
          if (!_missing && widget.item.availability != null)
            PopupMenuItem<VoidCallback>(
              enabled: false,
              child: Text(
                '字幕  ·  ${widget.item.subtitleSummary(off: widget.watch.subtitles.isOff)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (_missing && widget.onRelocate != null)
            PopupMenuItem<VoidCallback>(
              value: widget.onRelocate,
              child: const Text('重新定位'),
            ),
          if (_missing && widget.onRetry != null)
            PopupMenuItem<VoidCallback>(
              value: widget.onRetry,
              child: const Text('重试'),
            ),
          if (_missing && widget.onReadSubtitles != null)
            PopupMenuItem<VoidCallback>(
              value: widget.onReadSubtitles,
              child: const Text('查看字幕'),
            ),
          if (!_missing && widget.onRestart != null && widget.watch.resumable)
            PopupMenuItem<VoidCallback>(
              value: widget.onRestart,
              child: const Text('从头播放'),
            ),
          if (widget.onFavorite != null)
            PopupMenuItem<VoidCallback>(
              value: widget.onFavorite,
              child: Text(widget.watch.favorite ? '取消收藏' : '加入收藏'),
            ),
          if (widget.onRecognize != null && !_processing && !_missing)
            PopupMenuItem<VoidCallback>(
              value: widget.onRecognize,
              child: Text(_recognizeLabel),
            ),
          if (widget.onForget != null)
            PopupMenuItem<VoidCallback>(
              value: widget.onForget,
              child: const Text('移除播放记录'),
            ),
          if (widget.onDelete != null)
            PopupMenuItem<VoidCallback>(
              key: const Key('mediaCardDelete'),
              value: widget.onDelete,
              height: 36,
              child: Text(
                '移到废纸篓',
                style: TextStyle(fontSize: 13, color: StudioColors.error),
              ),
            ),
        ];
    if (entries.isEmpty) return;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final VoidCallback? action = await showMenu<VoidCallback>(
      context: context,
      color: StudioColors.chromeCard,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: entries,
    );
    action?.call();
  }

  Widget _buildBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(StudioRadius.xs),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTaskOverlay(MediaItemRecord item) {
    final String label = switch (item.taskPhase) {
      MediaTaskPhase.transcribing =>
        item.progress > 0 ? '识别中 ${(item.progress * 100).toInt()}%' : '正在识别字幕',
      MediaTaskPhase.translating => '翻译中 ${(item.progress * 100).toInt()}%',
      MediaTaskPhase.queued => '排队中',
      _ => '处理中',
    };
    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildSubtitlePill(MediaItemRecord item) {
    final String text = switch (item.taskPhase) {
      MediaTaskPhase.transcribing => '本地识别中',
      MediaTaskPhase.translating => '正在翻译',
      MediaTaskPhase.queued => '等待处理',
      _ =>
        item.availability?.source == SubtitleSource.library
            ? (item.subtitleState == SubtitleState.bilingual ? '双语' : '原文字幕')
            : item.subtitleLabel,
    };
    final color = item.subtitleState == SubtitleState.none && !_processing
        ? StudioColors.textMuted
        : StudioColors.primaryBright;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(CupertinoIcons.captions_bubble, size: 13, color: color),
        const SizedBox(width: 5),
        Text(text, style: TextStyle(color: color, fontSize: 11)),
      ],
    );
  }

  Widget _buildLangBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: StudioColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(StudioRadius.xs),
        border: Border.all(color: StudioColors.glassBorder, width: 0.8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: StudioColors.warmTextTertiary,
        ),
      ),
    );
  }

  /// 语言标牌按条目真实数据显示：原声在前、译文在后（之前写死成「日」「中」）。
  /// 原声仍是「自动检测」或还没有译文时，对应标牌不出现；间距沿用 4 / 3。
  List<Widget> _buildLangBadges(MediaItemRecord item) {
    final List<String> labels = <String>[];
    final String? spoken = _shortLanguageLabel(item.spokenLanguage);
    if (spoken != null) labels.add(spoken);
    final String? target = _shortLanguageLabel(item.targetLanguage);
    if (target != null && target != spoken) labels.add(target);
    return <Widget>[
      for (int i = 0; i < labels.length; i++) ...<Widget>[
        SizedBox(width: i == 0 ? 4 : 3),
        _buildLangBadge(labels[i]),
      ],
    ];
  }

  /// 语言代码 → 单字标牌：取 [kLanguageLabels] 里「日文」「中文」的首字。
  /// 'auto'、空与不认识的代码返回 null；译文语言来自翻译设置，可能写成
  /// 'zh-CN' 或「简体中文」，按主语言前缀与关键字兜底。
  static String? _shortLanguageLabel(String? code) {
    final String value = code?.trim().toLowerCase() ?? '';
    if (value.isEmpty || value == 'auto') return null;
    final String base = value.replaceAll('_', '-').split('-').first;
    final String? label = kLanguageLabels[base == 'cmn' ? 'zh' : base];
    if (label != null) return label.substring(0, 1);
    for (final String ch in const <String>['中', '日', '英', '粤', '韩']) {
      if (value.contains(ch)) return ch;
    }
    return null;
  }

  Widget _buildCover(MediaItemRecord item) {
    // 首页收起文件名时也不能泄露画面，包括已关联到库内条目的旧直开记录。
    if (widget.privateTitle != null) return _placeholder(item);
    if (widget.watch.direct) {
      final cache = widget.directThumbnails;
      if (cache == null || _missing || isAudioOnlyFile(item.mediaPath)) {
        return _placeholder(item);
      }
      _directCover ??= cache.load(
        item.mediaPath,
        item.duration,
        item.mediaSignature,
        visible: () =>
            mounted &&
            widget.directThumbnails == cache &&
            widget.item.mediaPath == item.mediaPath &&
            widget.privateTitle == null &&
            !_missing,
      );
      return FutureBuilder<MemoryImage?>(
        key: ObjectKey(_directCover),
        future: _directCover,
        builder: (_, snapshot) {
          final image = snapshot.data;
          if (image == null) return _placeholder(item);
          return Image(
            key: ValueKey('direct-thumbnail-${item.watchKey}'),
            image: image,
            excludeFromSemantics: true,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => _placeholder(item),
          );
        },
      );
    }
    if (item.coverPath != null && File(item.coverPath!).existsSync()) {
      return Image.file(
        File(item.coverPath!),
        excludeFromSemantics: true,
        fit: BoxFit.cover,
        cacheWidth: 480,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _placeholder(item),
      );
    }
    return _placeholder(item);
  }

  Widget _placeholder(MediaItemRecord item) {
    final audio = isAudioOnlyFile(item.mediaPath);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              StudioColors.primary.withValues(alpha: .20),
              StudioColors.surfaceSubtle,
            ),
            StudioColors.surfaceElevated,
          ],
        ),
      ),
      child: _processing || _isHovered || _missing
          ? null
          : Center(
              child: Icon(
                audio ? CupertinoIcons.waveform : CupertinoIcons.film,
                size: widget.listView && !widget.featured ? 22 : 34,
                color: StudioColors.textMuted,
              ),
            ),
    );
  }

  Widget _buildMissingOverlay() => ColoredBox(
    color: Colors.black54,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_circle,
            color: Colors.white,
            size: widget.listView ? 19 : 24,
          ),
          if (!widget.listView) ...[
            const SizedBox(height: 4),
            const Text(
              '找回文件',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
