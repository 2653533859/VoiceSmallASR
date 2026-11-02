/// 媒体资料库网格主视图（对齐 Vimpo WallView 规范）。
library;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/media_library_card.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 影视墙网格的内边距与列间距（与 Vimpo 卡片墙一致）。
const double kWallGridPadding = 20;
const double kWallGridSpacing = 18;

/// 每张卡片的最小宽度：再窄元数据行（标牌 + 行数 + 时长）会右溢，
/// 16/13 比例给的高度也放不下封面加两行文字（真字体探针实测卡片 ≤190 宽开始溢出）。
const double kWallMinCardWidth = 220;

/// 影视墙列数：对齐 Vimpo 的固定 3 列，影视墙不够宽时按卡片最小宽度减列。
/// 宽于约 736px 仍是 3 列，桌面常规窗口的观感不变；手机宽退到 1 列。
int wallColumnCount(double width) {
  if (!width.isFinite) return 3;
  final double usable = width - kWallGridPadding * 2 + kWallGridSpacing;
  final int fit = (usable / (kWallMinCardWidth + kWallGridSpacing)).floor();
  return fit.clamp(1, 3);
}

class WallView extends StatefulWidget {
  const WallView({
    super.key,
    required this.items,
    required this.onOpenMedia,
    required this.onImportMedia,
    required this.onOpenProject,
    required this.onOpenBatch,
    this.onPasteLink,
    this.onDropMedia,
    this.onDeleteMedia,
    this.libraryTitle = '全部影片',
    this.showActions = true,
    this.extraActions,
  });

  final List<MediaItemRecord> items;
  final ValueChanged<MediaItemRecord> onOpenMedia;
  final VoidCallback onImportMedia;
  final VoidCallback onOpenProject;
  final VoidCallback onOpenBatch;
  final ValueChanged<String>? onPasteLink;

  /// 把本地文件拖进影视墙后的回调，参数是拖入的路径列表（未按格式过滤，
  /// 由外层决定哪些能导入）。为空表示不接受拖放。
  final ValueChanged<List<String>>? onDropMedia;

  /// 卡片右键 / 长按菜单里「移到废纸篓」的回调；为空时菜单不出现该项。
  /// 确认、废纸篓与刷新都由外层负责，影视墙只负责转发是哪个条目。
  final ValueChanged<MediaItemRecord>? onDeleteMedia;
  final String libraryTitle;
  final bool showActions;
  final List<Widget>? extraActions;
  @override
  State<WallView> createState() => _WallViewState();
}

class _WallViewState extends State<WallView> {
  late final TextEditingController _linkController = TextEditingController();

  /// 是否有文件正拖在影视墙上方：为真时铺一层「松开导入」的提示。
  bool _dragging = false;

  /// 粘贴快捷键的平台写法：macOS 是 ⌘V，Windows/Linux 是 Ctrl+V，手机没有快捷键。
  static String get _pasteShortcut => switch (defaultTargetPlatform) {
        TargetPlatform.macOS => '⌘V ',
        TargetPlatform.windows || TargetPlatform.linux => 'Ctrl+V ',
        _ => '',
      };

  @override
  void dispose() {
    _linkController.dispose();
    super.dispose();
  }

  void _handleLinkSubmit(String url) {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) return;
    widget.onPasteLink?.call(trimmed);
    _linkController.clear();
  }

  void _handleDrop(DropDoneDetails details) {
    setState(() => _dragging = false);
    final List<String> paths = <String>[
      for (final file in details.files)
        if (file.path.trim().isNotEmpty) file.path,
    ];
    if (paths.isNotEmpty) widget.onDropMedia?.call(paths);
  }

  @override
  Widget build(BuildContext context) {
    final Widget content = _buildContent(context);
    if (widget.onDropMedia == null) return content;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _handleDrop,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          content,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(child: _buildDropOverlay()),
            ),
        ],
      ),
    );
  }

  /// 拖放悬停时的提示层。
  Widget _buildDropOverlay() {
    return Container(
      key: const Key('wallDropOverlay'),
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudioColors.primary.withValues(alpha: 0.10),
        border: Border.all(color: StudioColors.primary, width: 2),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.download_rounded, size: 40, color: StudioColors.primary),
            const SizedBox(height: 10),
            Text(
              '松开即可导入到当前影视库',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: StudioColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    return Column(
      children: <Widget>[
        // 顶部工具栏：链接输入与快速导入 (LinkField + Import Actions)
        // 顶部 Vimpo 胶囊栏 (1:1 像素级复刻 Image #2 真实 Vimpo 规范)
        Container(
          margin: const EdgeInsets.fromLTRB(24, 16, 24, 12),
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: StudioColors.surface,
            borderRadius: BorderRadius.circular(21),
            border: Border.all(color: StudioColors.chromeOutline, width: 0.8),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.link_rounded,
                size: 16,
                color: StudioColors.warmTextFaint,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _linkController,
                  onSubmitted: _handleLinkSubmit,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: StudioColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: '$_pasteShortcut粘贴视频链接下载，或把本地视频拖进来',
                    hintStyle: TextStyle(
                      fontSize: 12,
                      color: StudioColors.warmTextPlaceholder,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (widget.extraActions != null) ...widget.extraActions!,
              const SizedBox(width: 6),
              // [📁 本地文件] 按钮 (对应 Vimpo 规范)
              InkWell(
                key: const Key('pickAudioFile'),
                borderRadius: BorderRadius.circular(14),
                onTap: widget.onImportMedia,
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: StudioColors.chromeFill,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: StudioColors.chromeOutlineStrong, width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.folder_open_outlined, size: 13, color: StudioColors.warmTextSecondary),
                      SizedBox(width: 5),
                      Text(
                        '本地文件',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                      Offstage(child: Text('选择音频/视频')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        // 媒体卡片网格
        Expanded(
          child: widget.items.isEmpty
              ? _buildEmptyState()
              : LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                    return GridView.builder(
                      padding: const EdgeInsets.all(kWallGridPadding),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: wallColumnCount(constraints.maxWidth),
                        childAspectRatio: 16 / 13,
                        crossAxisSpacing: kWallGridSpacing,
                        mainAxisSpacing: 20,
                      ),
                      itemCount: widget.items.length,
                      itemBuilder: (BuildContext context, int index) {
                        final MediaItemRecord item = widget.items[index];
                        return MediaLibraryCard(
                          item: item,
                          onTap: () => widget.onOpenMedia(item),
                          onDelete: widget.onDeleteMedia == null
                              ? null
                              : () => widget.onDeleteMedia!(item),
                        );
                      },
                    );
                  },
                ),
        ),
        // 底部状态栏
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: StudioColors.surface,
            border: Border(
              top: BorderSide(color: StudioColors.border, width: 1),
            ),
          ),
          child: Row(
            children: <Widget>[
              // 库名由用户命名、长度不定，包 Expanded 并省略，窄窗不右溢。
              Expanded(
                child: Text(
                  '${widget.libraryTitle} · ${widget.items.length} 部影片',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: StudioColors.textMuted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: StudioColors.surfaceElevated,
              shape: BoxShape.circle,
              border: Border.all(color: StudioColors.border, width: 1),
            ),
            child: Icon(
              Icons.video_library_outlined,
              size: 40,
              color: StudioColors.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '把本地视频拖到这里导入，或在上方输入框粘贴链接下载',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: StudioColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '选一个音频或视频文件开始',
            style: TextStyle(
              fontSize: 12,
              color: StudioColors.textMuted,
            ),
          ),
          if (widget.showActions) ...<Widget>[
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: widget.onImportMedia,
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('选择音频/视频'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: widget.onImportMedia,
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('导入本地视频'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: const Text('打开项目'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: const Text('打开已有项目'),
                ),
                const SizedBox(width: 8),
                const OutlinedButton(
                  onPressed: null,
                  child: Text('导出字幕'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
