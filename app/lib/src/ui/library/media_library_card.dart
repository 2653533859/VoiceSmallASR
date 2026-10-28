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
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // 16:9 封面缩略图 (带圆角与悬浮微缩放)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    AnimatedScale(
                      scale: _isHovered ? 1.03 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                      child: _buildCover(item),
                    ),
                      Positioned(
                        top: 6,
                        left: 6,
                        child: _buildBadge(item.resolution),
                      ),
                    // 如果正在识别/处理，在底部显示水平进度条与状态
                    if (item.taskPhase == MediaTaskPhase.transcribing ||
                        item.taskPhase == MediaTaskPhase.translating ||
                        item.taskPhase == MediaTaskPhase.queued) ...<Widget>[
                      _buildTaskOverlay(item),
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          value: item.progress > 0 ? item.progress : null,
                          minHeight: 3.5,
                          backgroundColor: Colors.black38,
                          valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFD97706)),
                        ),
                      ),
                    ],
                    if (item.taskPhase == MediaTaskPhase.missing)
                      _buildMissingOverlay(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            // 元数据行：左侧 🔗 [日] [中] 标牌，右侧时长 (对齐 Vimpo 卡片行)
            Row(
              children: <Widget>[
                const Icon(
                  Icons.link_rounded,
                  size: 13,
                  color: Color(0xFF7A7269),
                ),
                _buildSubtitlePill(item),
                const SizedBox(width: 4),
                _buildLangBadge('日'),
                const SizedBox(width: 3),
                _buildLangBadge('中'),
                const Spacer(),
                if (item.lineCount > 0) ...<Widget>[
                  Text(
                    '${item.lineCount} 行',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF7A7269),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  item.formattedDuration,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF9E968F),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // 标题行：粗白字单行截断
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFFEDEDED),
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTaskOverlay(MediaItemRecord item) {
    final String label = switch (item.taskPhase) {
      MediaTaskPhase.transcribing => '识别中 ${(item.progress * 100).toInt()}%',
      MediaTaskPhase.translating => '翻译中 ${(item.progress * 100).toInt()}%',
      MediaTaskPhase.queued => '排队中',
      _ => '处理中',
    };
    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      child: Center(
        child: Text(
          label,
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
    final String text = switch (item.subtitleState) {
      SubtitleState.bilingual => '双语',
      SubtitleState.recognizedOnly => '原声 · 语音识别',
      SubtitleState.embeddedOnly => '原声 · 视频自带',
      SubtitleState.none => '还没有字幕',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: const Color(0xFF26211E),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF38312B), width: 0.8),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Color(0xFFD97706),
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildLangBadge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1B18),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: const Color(0xFF4A423A), width: 0.8),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFFB5ACA2),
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
    // 默认深黑灰色占位色块 (对齐 Vimpo SONE-614 无封面样式)
    return Container(
      color: const Color(0xFF26221E),
      child: const Center(
        child: Icon(
          Icons.play_circle_outline_rounded,
          size: 32,
          color: Color(0xFF4A423A),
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

}
