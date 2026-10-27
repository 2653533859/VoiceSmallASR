/// 媒体卡片组件（对齐 Vimpo MediaCard / ThumbnailView 规范）。
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class MediaLibraryCard extends StatefulWidget {
  const MediaLibraryCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onOpenStudio,
    this.onRelocate,
    this.onShowInFinder,
    this.onDelete,
  });

  final MediaItemRecord item;
  final VoidCallback onTap;
  final VoidCallback? onOpenStudio;
  final VoidCallback? onRelocate;
  final VoidCallback? onShowInFinder;
  final VoidCallback? onDelete;

  @override
  State<MediaLibraryCard> createState() => _MediaLibraryCardState();
}

class _MediaLibraryCardState extends State<MediaLibraryCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final MediaItemRecord item = widget.item;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: StudioColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isHovered ? StudioColors.primary : StudioColors.border,
              width: _isHovered ? 1.5 : 1.0,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: _isHovered
                    ? StudioColors.primary.withValues(alpha: 0.08)
                    : const Color(0x08000000),
                blurRadius: _isHovered ? 12 : 4,
                offset: Offset(0, _isHovered ? 4 : 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 封面图与状态覆盖
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(9),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _buildCover(item),
                      // 顶部渐变与画质标牌
                      Positioned(
                        top: 8,
                        left: 8,
                        child: _buildBadge(item.resolution),
                      ),
                      // 底部时长标牌
                      Positioned(
                        bottom: 8,
                        right: 8,
                        child: _buildBadge(item.formattedDuration),
                      ),
                      // 正在处理状态蒙层
                      if (item.taskPhase == MediaTaskPhase.transcribing ||
                          item.taskPhase == MediaTaskPhase.translating ||
                          item.taskPhase == MediaTaskPhase.queued)
                        _buildTaskOverlay(item),
                      // 原文件丢失警告蒙层
                      if (item.taskPhase == MediaTaskPhase.missing)
                        _buildMissingOverlay(),
                    ],
                  ),
                ),
              ),
              // 下方标题与字幕药丸
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: StudioColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        _buildSubtitlePill(item),
                        const Spacer(),
                        if (item.lineCount > 0)
                          Text(
                            '${item.lineCount} 行',
                            style: const TextStyle(
                              fontSize: 11,
                              color: StudioColors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover(MediaItemRecord item) {
    if (item.coverPath != null && File(item.coverPath!).existsSync()) {
      return Image.file(
        File(item.coverPath!),
        fit: BoxFit.cover,
      );
    }
    // 默认音频/视频占位色块
    return Container(
      color: StudioColors.surfaceElevated,
      child: Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          size: 32,
          color: StudioColors.borderActive,
        ),
      ),
    );
  }

  Widget _buildBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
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
        '识别中 ${(item.progress * 100).toInt()}%',
      MediaTaskPhase.translating =>
        '翻译中 ${(item.progress * 100).toInt()}%',
      MediaTaskPhase.queued => '排队中',
      _ => '处理中',
    };

    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMissingOverlay() {
    return Container(
      color: StudioColors.error.withValues(alpha: 0.7),
      padding: const EdgeInsets.all(8),
      child: const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.warning_amber_rounded, color: Colors.white, size: 24),
            SizedBox(height: 4),
            Text(
              '原文件已丢失',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSubtitlePill(MediaItemRecord item) {
    final (String text, Color bg, Color fg) = switch (item.subtitleState) {
      SubtitleState.bilingual => (
        '双语',
        StudioColors.primarySubtle,
        StudioColors.primary
      ),
      SubtitleState.recognizedOnly => (
        '原声 · 语音识别',
        StudioColors.successSubtle,
        StudioColors.success
      ),
      SubtitleState.embeddedOnly => (
        '原声 · 视频自带',
        StudioColors.surfaceElevated,
        StudioColors.textSecondary
      ),
      SubtitleState.none => (
        '还没有字幕',
        StudioColors.surfaceElevated,
        StudioColors.textMuted
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
