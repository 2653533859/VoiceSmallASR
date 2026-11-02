/// 放映室逐字稿侧边栏（对齐 Vimpo TranscriptPanel / TranscriptRow 规范）。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';
import 'package:vsasr_app/src/video/video_timeline.dart';

class TranscriptPanel extends StatefulWidget {
  const TranscriptPanel({
    super.key,
    required this.controller,
    required this.result,
    this.displayMode = VideoSubtitleDisplayMode.bilingual,
    this.onEditSegment,
    this.onTranslateSegment,
    this.onRenameSpeaker,
  });

  final VideoPlaybackController controller;
  final TranscriptionResult result;
  final VideoSubtitleDisplayMode displayMode;
  final ValueChanged<Segment>? onEditSegment;
  final ValueChanged<Segment>? onTranslateSegment;
  final void Function(String oldSpeaker, String newSpeaker)? onRenameSpeaker;

  @override
  State<TranscriptPanel> createState() => _TranscriptPanelState();
}

class _TranscriptPanelState extends State<TranscriptPanel> {
  final ScrollController _scrollController = ScrollController();
  int? _lastActiveIndex;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _renameSpeakerDialog(String currentSpeaker) {
    final TextEditingController textController =
        TextEditingController(text: currentSpeaker);
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          title: const Text('重命名说话人'),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '给这位说话人起个名字，全片一起改',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final String newName = textController.text.trim();
                if (newName.isNotEmpty && newName != currentSpeaker) {
                  widget.onRenameSpeaker?.call(currentSpeaker, newName);
                }
                Navigator.of(ctx).pop();
              },
              child: const Text('确认修改'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Segment> segments = widget.result.segments;
    final Segment? current = activeSegment(
      segments,
      widget.controller.position,
    );

    // 自动跟随滚动到当前句
    if (current != null && current.index != _lastActiveIndex) {
      _lastActiveIndex = current.index;
      // 保证在渲染完成后再微调滚动位置
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        final int targetIndex = segments.indexOf(current);
        if (targetIndex >= 0) {
          final double viewport = _scrollController.position.viewportDimension;
          final double targetOffset = ((targetIndex * 64.0) - (viewport / 2) + 32.0)
              .clamp(0.0, _scrollController.position.maxScrollExtent);
          _scrollController.animateTo(
            targetOffset,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
          );
        }
      });
    }

    return Container(
      decoration: BoxDecoration(
        color: StudioColors.surface,
        border: Border(
          left: BorderSide(color: StudioColors.border, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 顶部栏：标题与分段统计
          Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: StudioColors.surfaceElevated,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 0.8),
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.subtitles_outlined,
                  size: 16,
                  color: StudioColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  '字幕文稿',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: StudioColors.textPrimary,
                  ),
                ),
                const Spacer(),
                Text(
                  '${segments.length} 段',
                  style: TextStyle(
                    fontSize: 11,
                    color: StudioColors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          // 逐字稿内容列表
          Expanded(
            child: segments.isEmpty
                ? Center(
                    child: Text(
                      '还没有字幕\n可在上方点击「识别字幕」生成',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: StudioColors.textMuted,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: segments.length,
                    itemBuilder: (BuildContext context, int index) {
                      final Segment segment = segments[index];
                      final bool isSelected = identical(segment, current) ||
                          (current != null &&
                              segment.index == current.index &&
                              segment.start == current.start);
                      return _TranscriptRow(
                        segment: segment,
                        isSelected: isSelected,
                        displayMode: widget.displayMode,
                        onTap: () => unawaited(
                          widget.controller.seek(
                            Duration(
                              microseconds: (segment.start *
                                      Duration.microsecondsPerSecond)
                                  .round(),
                            ),
                          ),
                        ),
                        onRenameSpeaker: segment.speaker != null
                            ? () => _renameSpeakerDialog(segment.speaker!)
                            : null,
                        onTranslate: widget.onTranslateSegment != null
                            ? () => widget.onTranslateSegment!(segment)
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _TranscriptRow extends StatefulWidget {
  const _TranscriptRow({
    required this.segment,
    required this.isSelected,
    required this.displayMode,
    required this.onTap,
    this.onRenameSpeaker,
    this.onTranslate,
  });

  final Segment segment;
  final bool isSelected;
  final VideoSubtitleDisplayMode displayMode;
  final VoidCallback onTap;
  final VoidCallback? onRenameSpeaker;
  final VoidCallback? onTranslate;

  @override
  State<_TranscriptRow> createState() => _TranscriptRowState();
}

class _TranscriptRowState extends State<_TranscriptRow> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final Segment segment = widget.segment;
    final String translation = (segment.translation ?? '').trim();
    final bool showOriginal =
        widget.displayMode == VideoSubtitleDisplayMode.original ||
        widget.displayMode == VideoSubtitleDisplayMode.bilingual;
    final bool showTranslation =
        widget.displayMode == VideoSubtitleDisplayMode.translation ||
        widget.displayMode == VideoSubtitleDisplayMode.bilingual;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: InkWell(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: widget.isSelected
                ? StudioColors.activeSegmentBg
                : (_isHovered
                    ? StudioColors.surfaceElevated
                    : Colors.transparent),
            border: Border(
              left: BorderSide(
                color: widget.isSelected
                    ? StudioColors.activeSegmentBorder
                    : Colors.transparent,
                width: 3,
              ),
              bottom: BorderSide(
                color: StudioColors.borderSubtle,
                width: 0.6,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 标头：时间码 + 说话人标签
              Row(
                children: <Widget>[
                  Text(
                    '${formatVideoDuration(Duration(milliseconds: (segment.start * 1000).round()))} → '
                    '${formatVideoDuration(Duration(milliseconds: (segment.end * 1000).round()))}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      color: StudioColors.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 说话人可改成任意长度，不包 Flexible 会把整行顶出 283～320 宽的面板。
                  if (segment.speaker != null &&
                      segment.speaker!.trim().isNotEmpty)
                    Flexible(
                      child: GestureDetector(
                        onTap: widget.onRenameSpeaker,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: StudioColors.primarySubtle,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            segment.speaker!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: StudioColors.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (_isHovered) ...<Widget>[
                    IconButton(
                      tooltip: '拷贝文本',
                      icon: const Icon(Icons.copy_rounded, size: 13),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(
                            text: translation.isNotEmpty
                                ? '${segment.text}\n$translation'
                                : segment.text,
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 6),
                    if (widget.onTranslate != null)
                      IconButton(
                        tooltip: '单句重新翻译',
                        icon: const Icon(Icons.translate_rounded, size: 13),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: widget.onTranslate,
                      ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              // 原文
              if (showOriginal)
                Text(
                  segment.text,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: widget.isSelected
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: StudioColors.textPrimary,
                    height: 1.35,
                  ),
                ),
              // 译文
              if (showTranslation && translation.isNotEmpty) ...<Widget>[
                const SizedBox(height: 3),
                Text(
                  translation,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: StudioColors.primary,
                    height: 1.3,
                  ),
                ),
              ] else if (showTranslation && !showOriginal) ...<Widget>[
                const SizedBox(height: 3),
                Text(
                  '暂无译文',
                  style: TextStyle(
                    fontSize: 12,
                    color: StudioColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 对齐 Vimpo 逐字稿侧栏抽屉过渡动画（从右边缘向左滑入 + 淡入，200ms easeOut）。
class TranscriptDrawer extends StatelessWidget {
  const TranscriptDrawer({
    super.key,
    required this.visible,
    required this.child,
    this.width = 320,
  });

  final bool visible;
  final Widget child;
  final double width;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (Widget child, Animation<double> animation) {
        final Animation<Offset> offsetAnimation = Tween<Offset>(
          begin: const Offset(1.0, 0.0),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeIn,
        ));

        return SlideTransition(
          position: offsetAnimation,
          child: FadeTransition(
            opacity: animation,
            child: child,
          ),
        );
      },
      child: visible
          ? SizedBox(
              key: const ValueKey<String>('transcript_drawer_open'),
              width: width,
              child: child,
            )
          : const SizedBox.shrink(
              key: ValueKey<String>('transcript_drawer_closed'),
            ),
    );
  }
}
