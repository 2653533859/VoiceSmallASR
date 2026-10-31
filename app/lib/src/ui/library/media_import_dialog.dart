/// 导入媒体至影视库的选择策略对话框（对齐 Vimpo 规范）。
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

/// 媒体导入策略。
enum MediaImportStrategy {
  /// 在原位置关联 (Reference)：不复制视频，记录绝对路径，零耗时零空间。
  link,

  /// 拷贝迁移至资料库 (Copy to Library)：将视频复制进资料库条目目录，完全自包含。
  copy,
}

/// 用户的导入选择结果。
class MediaImportChoice {
  const MediaImportChoice({
    required this.strategy,
    required this.autoOpen,
  });

  final MediaImportStrategy strategy;
  final bool autoOpen;
}

class MediaImportDialog extends StatefulWidget {
  const MediaImportDialog({
    super.key,
    required this.videoPath,
    this.initialStrategy = MediaImportStrategy.link,
    this.initialAutoOpen = true,
  });

  final String videoPath;
  final MediaImportStrategy initialStrategy;
  final bool initialAutoOpen;

  @override
  State<MediaImportDialog> createState() => _MediaImportDialogState();
}

class _MediaImportDialogState extends State<MediaImportDialog> {
  late MediaImportStrategy _strategy = widget.initialStrategy;
  late bool _autoOpen = widget.initialAutoOpen;

  String _formatFileSize(int bytes) {
    if (bytes <= 0) return '0 B';
    const List<String> units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    int digitGroups = 0;
    double size = bytes.toDouble();
    while (size >= 1024 && digitGroups < units.length - 1) {
      size /= 1024;
      digitGroups++;
    }
    return '${size.toStringAsFixed(1)} ${units[digitGroups]}';
  }

  String _getFileInfo() {
    try {
      final File file = File(widget.videoPath);
      if (file.existsSync()) {
        final int length = file.lengthSync();
        return '${p.basename(widget.videoPath)} · ${_formatFileSize(length)}';
      }
    } catch (_) {}
    return p.basename(widget.videoPath);
  }

  @override
  Widget build(BuildContext context) {
    final String info = _getFileInfo();

    return AlertDialog(
      backgroundColor: const Color(0xFF211D1A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF332D29), width: 0.8),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Row(
        children: const <Widget>[
          Icon(Icons.video_library_rounded, color: Color(0xFFD97706), size: 20),
          SizedBox(width: 8),
          Text(
            '导入视频至影视库',
            style: TextStyle(
              color: Color(0xFFEDEDED),
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 待导入视频概要
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF171412),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.movie_outlined, size: 16, color: Color(0xFF9E968F)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      info,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFEDEDED),
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              '请选择导入与存储策略：',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFD4CDC5)),
            ),
            const SizedBox(height: 8),

            // 选项 1: 在原位置关联 (Reference)
            _buildStrategyCard(
              strategy: MediaImportStrategy.link,
              icon: Icons.link_rounded,
              title: '在原位置关联 (Reference) · 推荐',
              subtitle: '不复制视频文件，仅在影视库条目中记录路径。极速导入且零硬盘占用；移动或删除原视频需重新定位。',
            ),
            const SizedBox(height: 8),

            // 选项 2: 拷贝迁移至资料库 (Copy to Library)
            _buildStrategyCard(
              strategy: MediaImportStrategy.copy,
              icon: Icons.content_copy_rounded,
              title: '拷贝迁移至影视库 (Copy to Library)',
              subtitle: '将视频完整复制到影视库条目文件夹中。影视库自包含，移动整个资料库包时不丢失视频。',
            ),
            const SizedBox(height: 12),

            // 立即打开并识别复选框
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => setState(() => _autoOpen = !_autoOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: _autoOpen,
                        activeColor: const Color(0xFFD97706),
                        checkColor: const Color(0xFF141210),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        onChanged: (bool? val) {
                          if (val != null) setState(() => _autoOpen = val);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      '导入后立即打开并开始识别字幕',
                      style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消', style: TextStyle(color: Color(0xFF9E968F))),
        ),
        FilledButton(
          key: const Key('confirmMediaImportButton'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFD97706),
            foregroundColor: const Color(0xFF141210),
          ),
          onPressed: () {
            Navigator.pop(
              context,
              MediaImportChoice(
                strategy: _strategy,
                autoOpen: _autoOpen,
              ),
            );
          },
          child: const Text('确认导入', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  Widget _buildStrategyCard({
    required MediaImportStrategy strategy,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final bool isSelected = _strategy == strategy;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => setState(() => _strategy = strategy),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2D2318) : const Color(0xFF191614),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFFD97706) : const Color(0xFF2E2824),
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              icon,
              size: 18,
              color: isSelected ? const Color(0xFFD97706) : const Color(0xFF9E968F),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? const Color(0xFFEDEDED) : const Color(0xFFD4CDC5),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 11, color: Color(0xFF8A827A), height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 18,
              height: 18,
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? const Color(0xFFD97706) : const Color(0xFF6B635B),
                  width: isSelected ? 5.5 : 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
