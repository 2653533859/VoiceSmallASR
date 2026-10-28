/// 媒体资料库网格主视图（对齐 Vimpo WallView 规范）。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/media_library_card.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class WallView extends StatefulWidget {
  const WallView({
    super.key,
    required this.items,
    required this.onOpenMedia,
    required this.onImportMedia,
    required this.onOpenProject,
    required this.onOpenBatch,
    this.onPasteLink,
    this.libraryTitle = '全部影片',
    this.showActions = true,
  });

  final List<MediaItemRecord> items;
  final ValueChanged<MediaItemRecord> onOpenMedia;
  final VoidCallback onImportMedia;
  final VoidCallback onOpenProject;
  final VoidCallback onOpenBatch;
  final ValueChanged<String>? onPasteLink;
  final String libraryTitle;
  final bool showActions;

  @override
  State<WallView> createState() => _WallViewState();
}

class _WallViewState extends State<WallView> {
  late final TextEditingController _linkController = TextEditingController();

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

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        // 顶部工具栏：链接输入与快速导入 (LinkField + Import Actions)
        if (widget.showActions)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: const BoxDecoration(
              color: StudioColors.surface,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 1),
              ),
            ),
            child: Row(
              children: <Widget>[
                // 模拟 Vimpo 链接解析输入框
              // 模拟 Vimpo 链接解析输入框
              Expanded(
                child: Container(
                  height: 38,
                  decoration: BoxDecoration(
                    color: StudioColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: StudioColors.border, width: 0.8),
                  ),
                  child: TextField(
                    controller: _linkController,
                    onSubmitted: _handleLinkSubmit,
                    style: const TextStyle(
                      fontSize: 13,
                      color: StudioColors.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      hintText: '⌘V 粘贴视频链接下载，或把本地视频拖进来',
                      hintStyle: TextStyle(
                        fontSize: 12.5,
                        color: StudioColors.textMuted,
                      ),
                      prefixIcon: Icon(
                        Icons.link_rounded,
                        size: 18,
                        color: StudioColors.textMuted,
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 9),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // 导入本地音视频
              FilledButton.tonalIcon(
                key: const Key('pickAudioFile'),
                onPressed: widget.onImportMedia,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('选择音频/视频'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 批量处理
              OutlinedButton.icon(
                key: const Key('openBatchProcessing'),
                onPressed: widget.onOpenBatch,
                icon: const Icon(Icons.queue_rounded, size: 16),
                label: const Text('批量处理'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 打开项目
              OutlinedButton.icon(
                onPressed: widget.onOpenProject,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: const Text('打开项目'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              ],
            ),
          )
        else
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            decoration: const BoxDecoration(
              color: StudioColors.surface,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 0.8),
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: StudioColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioColors.border, width: 0.8),
              ),
              child: TextField(
                controller: _linkController,
                onSubmitted: _handleLinkSubmit,
                style: const TextStyle(
                  fontSize: 13,
                  color: StudioColors.textPrimary,
                ),
                decoration: const InputDecoration(
                  hintText: '⌘V 粘贴视频链接下载，或把本地音视频拖进来',
                  hintStyle: TextStyle(
                    fontSize: 12.5,
                    color: StudioColors.textMuted,
                  ),
                  prefixIcon: Icon(
                    Icons.link_rounded,
                    size: 18,
                    color: StudioColors.textMuted,
                  ),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
          ),
        // 媒体卡片网格
        Expanded(
          child: widget.items.isEmpty
              ? _buildEmptyState()
              : GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    childAspectRatio: 1.15,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: widget.items.length,
                  itemBuilder: (BuildContext context, int index) {
                    final MediaItemRecord item = widget.items[index];
                    return MediaLibraryCard(
                      item: item,
                      onTap: () => widget.onOpenMedia(item),
                    );
                  },
                ),
        ),
        // 底部状态栏
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: const BoxDecoration(
            color: StudioColors.surface,
            border: Border(
              top: BorderSide(color: StudioColors.border, width: 1),
            ),
          ),
          child: Row(
            children: <Widget>[
              Text(
                '${widget.libraryTitle} · ${widget.items.length} 部影片',
                style: const TextStyle(
                  fontSize: 11,
                  color: StudioColors.textMuted,
                  fontWeight: FontWeight.w500,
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
            child: const Icon(
              Icons.video_library_outlined,
              size: 40,
              color: StudioColors.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '⌘V 粘贴视频链接下载，或把本地视频拖进来',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: StudioColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '选一个音频或视频文件开始',
            style: TextStyle(
              fontSize: 12,
              color: StudioColors.textMuted,
            ),
          ),
          if (widget.showActions) ...<Widget>[
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                FilledButton.icon(
                  onPressed: widget.onImportMedia,
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('导入本地视频'),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: widget.onOpenProject,
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: const Text('打开已有项目'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
