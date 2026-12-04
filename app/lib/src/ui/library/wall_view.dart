/// 媒体资料库网格主视图（对齐 Vimpo WallView 规范）。
library;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/media_library_card.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 影视墙网格的内边距与列间距（与 Vimpo 卡片墙一致）。
const double kWallGridPadding = StudioSpacing.xl;
const double kWallGridSpacing = StudioSpacing.xl;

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

enum _WallSubtitleFilter {
  all('全部'),
  none('待识别'),
  original('原文字幕'),
  bilingual('双语字幕');

  const _WallSubtitleFilter(this.label);
  final String label;
}

enum WallSortOrder {
  newestFirst('最新添加'),
  oldestFirst('最早添加'),
  titleAsc('名称 A-Z'),
  durationDesc('时长最长');

  const WallSortOrder(this.label);
  final String label;
}

class _WallViewState extends State<WallView> {
  late final TextEditingController _linkController = TextEditingController();
  late final TextEditingController _searchController = TextEditingController();
  _WallSubtitleFilter _filter = _WallSubtitleFilter.all;
  WallSortOrder _sortOrder = WallSortOrder.newestFirst;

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
    _searchController.dispose();
    super.dispose();
  }

  List<MediaItemRecord> get _filteredItems {
    final String q = _searchController.text.trim().toLowerCase();
    final List<MediaItemRecord> filtered = widget.items.where((MediaItemRecord item) {
      if (q.isNotEmpty && !item.title.toLowerCase().contains(q)) {
        return false;
      }
      return switch (_filter) {
        _WallSubtitleFilter.all => true,
        _WallSubtitleFilter.none => item.subtitleState == SubtitleState.none,
        _WallSubtitleFilter.original =>
          item.subtitleState == SubtitleState.recognizedOnly ||
              item.subtitleState == SubtitleState.embeddedOnly,
        _WallSubtitleFilter.bilingual =>
          item.subtitleState == SubtitleState.bilingual,
      };
    }).toList();

    filtered.sort((MediaItemRecord a, MediaItemRecord b) {
      switch (_sortOrder) {
        case WallSortOrder.newestFirst:
          final DateTime? left = a.createdAt;
          final DateTime? right = b.createdAt;
          if (left == null && right == null) return 0;
          if (left == null) return 1;
          if (right == null) return -1;
          return right.compareTo(left);
        case WallSortOrder.oldestFirst:
          final DateTime? left = a.createdAt;
          final DateTime? right = b.createdAt;
          if (left == null && right == null) return 0;
          if (left == null) return 1;
          if (right == null) return -1;
          return left.compareTo(right);
        case WallSortOrder.titleAsc:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case WallSortOrder.durationDesc:
          return b.duration.compareTo(a.duration);
      }
    });
    return filtered;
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
    AppThemeScope.maybeOf(context);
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
            Icon(CupertinoIcons.arrow_down_circle, size: 40, color: StudioColors.primary),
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
    final List<MediaItemRecord> visible = _filteredItems;
    return Column(
      children: <Widget>[
        // 顶部工具栏：链接输入与快速导入 (Apple Glass 悬浮胶囊)
        AppleGlassSurface(
          margin: const EdgeInsets.fromLTRB(kWallGridPadding, 16, kWallGridPadding, 12),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          borderRadius: BorderRadius.circular(21),
          blurSigma: 20,
          child: SizedBox(
            height: 42,
            child: Row(
            children: <Widget>[
              Icon(
                CupertinoIcons.link,
                size: 15,
                color: StudioColors.warmTextFaint,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _linkController,
                  onSubmitted: _handleLinkSubmit,
                  style: TextStyle(
                    fontSize: 13,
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
              // [+ 添加视频 / 本地文件] Apple 风格弹性胶囊按钮
              AppleInteractiveSurface(
                key: const Key('pickAudioFile'),
                borderRadius: BorderRadius.circular(StudioRadius.lg),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                hoverColor: StudioColors.primary.withValues(alpha: 0.16),
                border: Border.all(
                  color: StudioColors.primary.withValues(alpha: 0.35),
                  width: 0.8,
                ),
                onTap: widget.onImportMedia,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.plus, size: 14, color: StudioColors.primary),
                    const SizedBox(width: 4),
                    Text(
                      '添加视频',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: StudioColors.textPrimary,
                      ),
                    ),
                    const Offstage(child: Text('本地文件')),
                    const Offstage(child: Text('选择音频/视频')),
                  ],
                ),
              ),
            ],
            ),
          ),
        ),
        // 搜索与状态筛选栏（Apple Glass 分段胶囊）
        if (widget.items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(kWallGridPadding, 0, kWallGridPadding, 12),
            child: Row(
              children: <Widget>[
                AppleGlassSurface(
                  borderRadius: BorderRadius.circular(StudioRadius.xl),
                  blurSigma: 14,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox(
                    width: 196,
                    height: 32,
                    child: Row(
                      children: <Widget>[
                        Icon(
                          CupertinoIcons.search,
                          size: 14,
                          color: StudioColors.warmTextFaint,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            key: const Key('wallSearchField'),
                            controller: _searchController,
                            onChanged: (_) => setState(() {}),
                            style: TextStyle(
                              fontSize: 12,
                              color: StudioColors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: '搜索影片标题…',
                              hintStyle: TextStyle(
                                fontSize: 12,
                                color: StudioColors.warmTextPlaceholder,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                        if (_searchController.text.isNotEmpty)
                          GestureDetector(
                            onTap: () {
                              _searchController.clear();
                              setState(() {});
                            },
                            child: Icon(
                              CupertinoIcons.clear_circled_solid,
                              size: 14,
                              color: StudioColors.warmTextFaint,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: AppleGlassSurface(
                      borderRadius: BorderRadius.circular(StudioRadius.xl),
                      blurSigma: 14,
                      padding: const EdgeInsets.all(3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _WallSubtitleFilter.values.map((_WallSubtitleFilter f) {
                          final bool selected = _filter == f;
                          return AppleInteractiveSurface(
                            borderRadius: BorderRadius.circular(StudioRadius.md),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            selected: selected,
                            selectedColor:
                                StudioColors.primary.withValues(alpha: 0.16),
                            selectedBorder: Border.all(
                              color: StudioColors.primary.withValues(alpha: 0.28),
                              width: 0.8,
                            ),
                            onTap: () => setState(() => _filter = f),
                            child: Text(
                              f.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight:
                                    selected ? FontWeight.w700 : FontWeight.w500,
                                color: selected
                                    ? StudioColors.primary
                                    : StudioColors.textSecondary,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<WallSortOrder>(
                  key: const Key('wallSortButton'),
                  tooltip: '排序方式',
                  initialValue: _sortOrder,
                  onSelected: (WallSortOrder order) {
                    setState(() => _sortOrder = order);
                  },
                  itemBuilder: (BuildContext context) {
                    return WallSortOrder.values.map((WallSortOrder order) {
                      return PopupMenuItem<WallSortOrder>(
                        value: order,
                        height: 34,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              _sortOrder == order
                                  ? CupertinoIcons.checkmark_alt
                                  : CupertinoIcons.arrow_up_arrow_down,
                              size: 13,
                              color: _sortOrder == order
                                  ? StudioColors.primary
                                  : StudioColors.warmTextTertiary,
                            ),
                            const SizedBox(width: 8),
                            Text(order.label, style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      );
                    }).toList();
                  },
                  child: AppleGlassSurface(
                    borderRadius: BorderRadius.circular(StudioRadius.xl),
                    blurSigma: 14,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          CupertinoIcons.arrow_up_arrow_down,
                          size: 13,
                          color: StudioColors.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _sortOrder.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        // 媒体卡片网格（状态切换平滑过渡）
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            reverseDuration: Duration.zero,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: widget.items.isEmpty
                ? KeyedSubtree(
                    key: const ValueKey<String>('empty'),
                    child: _buildEmptyState(),
                  )
                : visible.isEmpty
                    ? KeyedSubtree(
                        key: const ValueKey<String>('no_match'),
                        child: _buildNoMatchState(),
                      )
                    : LayoutBuilder(
                        key: const ValueKey<String>('grid'),
                        builder: (BuildContext context, BoxConstraints constraints) {
                          return GridView.builder(
                            padding: const EdgeInsets.all(kWallGridPadding),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: wallColumnCount(constraints.maxWidth),
                              childAspectRatio: 16 / 13,
                              crossAxisSpacing: kWallGridSpacing,
                              mainAxisSpacing: 20,
                            ),
                            itemCount: visible.length,
                            itemBuilder: (BuildContext context, int index) {
                              final MediaItemRecord item = visible[index];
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
        ),
        // 底部状态栏
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: StudioColors.glassSurface,
            border: Border(
              top: BorderSide(color: StudioColors.glassBorder, width: 0.8),
            ),
          ),
          child: Row(
            children: <Widget>[
              // 库名由用户命名、长度不定，包 Expanded 并省略，窄窗不右溢。
              Expanded(
                child: Text(
                  visible.length == widget.items.length
                      ? '${widget.libraryTitle} · ${widget.items.length} 部影片'
                      : '${widget.libraryTitle} · ${visible.length} / ${widget.items.length} 部影片',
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

  Widget _buildNoMatchState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(CupertinoIcons.line_horizontal_3_decrease_circle, size: 36, color: StudioColors.textMuted),
          const SizedBox(height: 10),
          Text(
            '没有符合当前筛选条件的影片',
            style: TextStyle(fontSize: 13, color: StudioColors.textSecondary),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () {
              _searchController.clear();
              setState(() => _filter = _WallSubtitleFilter.all);
            },
            child: const Text('清除筛选'),
          ),
        ],
      ),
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
              CupertinoIcons.film,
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
                  icon: const Icon(CupertinoIcons.arrow_up_doc, size: 16),
                  label: const Text('选择音频/视频'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onImportMedia,
                  icon: const Icon(CupertinoIcons.arrow_up_doc, size: 16),
                  label: const Text('导入本地视频'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(CupertinoIcons.folder_open, size: 16),
                  label: const Text('打开项目'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(CupertinoIcons.folder_open, size: 16),
                  label: const Text('打开已有项目'),
                ),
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
