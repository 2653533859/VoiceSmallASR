/// 媒体卡片组件（对齐 Vimpo MediaCard / ThumbnailView 规范）。
library;

import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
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
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final MediaItemRecord item = widget.item;

    return RepaintBoundary(
      child: MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() {
        _isHovered = false;
        _isPressed = false;
      }),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        // 桌面右键、触屏长按都弹同一份菜单（移到废纸篓等）。
        onSecondaryTapDown: (TapDownDetails details) =>
            _showContextMenu(context, details.globalPosition),
        onLongPressStart: (LongPressStartDetails details) =>
            _showContextMenu(context, details.globalPosition),
        child: AnimatedScale(
          scale: _isPressed ? 0.975 : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // 16:9 封面缩略图 (Apple TV / Infuse 风格：柔和圆角 14 + 毛玻璃播放钮)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _isHovered
                          ? StudioColors.primary.withValues(alpha: 0.6)
                          : StudioColors.glassBorder,
                      width: _isHovered ? 1.2 : 0.8,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13.2),
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        AnimatedScale(
                          scale: _isHovered ? 1.03 : 1.0,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: _buildCover(item),
                        ),
                        // 悬停居中毛玻璃播放按钮
                        if (item.taskPhase != MediaTaskPhase.transcribing &&
                            item.taskPhase != MediaTaskPhase.translating &&
                            item.taskPhase != MediaTaskPhase.queued &&
                            item.taskPhase != MediaTaskPhase.missing)
                          Center(
                            child: AnimatedOpacity(
                              opacity: _isHovered ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 160),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.56),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.28),
                                    width: 0.8,
                                  ),
                                ),
                                child: const Icon(
                                  CupertinoIcons.play_fill,
                                  size: 20,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          top: 6,
                          left: 6,
                          child: _buildBadge(item.resolution),
                        ),
                        if (widget.onDelete != null)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: AnimatedOpacity(
                              opacity: _isHovered ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 150),
                              child: Tooltip(
                                message: '移到废纸篓',
                                child: AppleInteractiveSurface(
                                  onTap: widget.onDelete,
                                  borderRadius: BorderRadius.circular(12),
                                  padding: const EdgeInsets.all(4),
                                  hoverColor: Colors.black54,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black45,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    padding: const EdgeInsets.all(4),
                                    child: const Icon(
                                      CupertinoIcons.trash,
                                      size: 12,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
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
                          valueColor: AlwaysStoppedAnimation<Color>(StudioColors.primary),
                        ),
                      ),
                    ],
                    if (item.taskPhase == MediaTaskPhase.missing)
                      _buildMissingOverlay(),
                  ],
                ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            // 元数据行：左侧 🔗 语言标牌（原声 / 译文），右侧行数与时长 (对齐 Vimpo 卡片行)
            Row(
              children: <Widget>[
                Icon(
                  CupertinoIcons.link,
                  size: 13,
                  color: StudioColors.warmTextFaint,
                ),
                const SizedBox(width: 4),
                _buildSubtitlePill(item),
                ..._buildLangBadges(item),
                const Spacer(),
                if (item.lineCount > 0) ...<Widget>[
                  Text(
                    '${item.lineCount} 行',
                    style: TextStyle(
                      fontSize: 11,
                      color: StudioColors.warmTextFaint,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  item.formattedDuration,
                  style: StudioTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: StudioColors.warmTextTertiary,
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
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: StudioColors.textPrimary,
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
        ),
      ),
      ),
    );
  }

  /// 卡片的右键 / 长按菜单：只列出外层接了回调的操作（当前只有「移到废纸篓」），
  /// 一个都没接时不弹空菜单。确认与真正的删除都在外层做，卡片只转发点击。
  Future<void> _showContextMenu(BuildContext context, Offset position) async {
    final List<PopupMenuEntry<VoidCallback>> entries = <PopupMenuEntry<VoidCallback>>[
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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: StudioColors.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(StudioRadius.xs),
        border: Border.all(
          color: StudioColors.primary.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: StudioColors.primary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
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
    if (item.coverPath != null && File(item.coverPath!).existsSync()) {
      return Image.file(
        File(item.coverPath!),
        fit: BoxFit.cover,
        cacheWidth: 480,
        filterQuality: FilterQuality.medium,
      );
    }
    // 默认深黑灰色占位色块 (对齐 Vimpo SONE-614 无封面样式)
    return Container(
      color: StudioColors.chromeFill,
      child: Center(
        child: Icon(
          CupertinoIcons.play_circle,
          size: 32,
          color: StudioColors.chromeHairline,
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
            Icon(CupertinoIcons.exclamationmark_triangle_fill, color: Colors.white, size: 24),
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
