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
    this.extraActions,
  });

  final List<MediaItemRecord> items;
  final ValueChanged<MediaItemRecord> onOpenMedia;
  final VoidCallback onImportMedia;
  final VoidCallback onOpenProject;
  final VoidCallback onOpenBatch;
  final ValueChanged<String>? onPasteLink;
  final String libraryTitle;
  final bool showActions;
  final List<Widget>? extraActions;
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
        // 顶部 Vimpo 胶囊栏 (1:1 像素级复刻 Image #2 真实 Vimpo 规范)
        Container(
          margin: const EdgeInsets.fromLTRB(24, 16, 24, 12),
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1917),
            borderRadius: BorderRadius.circular(21),
            border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
          ),
          child: Row(
            children: <Widget>[
              const Icon(
                Icons.link_rounded,
                size: 16,
                color: Color(0xFF7A7269),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _linkController,
                  onSubmitted: _handleLinkSubmit,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFEDEDED),
                  ),
                  decoration: const InputDecoration(
                    hintText: '⌘V 粘贴视频链接下载，或把本地视频拖进来',
                    hintStyle: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF6B635B),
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
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF26211E),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF332D29), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const <Widget>[
                      Icon(Icons.folder_open_outlined, size: 13, color: Color(0xFFD4CDC5)),
                      SizedBox(width: 5),
                      Text(
                        '本地文件',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFEDEDED),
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
              : GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 16 / 13,
                    crossAxisSpacing: 18,
                    mainAxisSpacing: 20,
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
