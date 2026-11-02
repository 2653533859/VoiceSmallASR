/// 导入媒体至影视库的选择策略对话框（对齐 Vimpo 规范）。
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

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
    this.autoTranscribe = true,
    this.autoTranslate = true,
  });

  final MediaImportStrategy strategy;
  final bool autoOpen;

  /// 导入后在后台自动识别字幕，并把字幕轨写进影视库条目。
  final bool autoTranscribe;

  /// 识别出的非中文字幕自动翻译为中文后再写入条目。
  final bool autoTranslate;
}

class MediaImportDialog extends StatefulWidget {
  const MediaImportDialog({
    super.key,
    required this.videoPaths,
    this.initialStrategy = MediaImportStrategy.link,
    this.initialAutoOpen = true,
    this.initialAutoTranscribe = true,
    this.initialAutoTranslate = true,
  });

  /// 待导入的媒体文件路径；多于一个即为批量导入。
  final List<String> videoPaths;
  final MediaImportStrategy initialStrategy;
  final bool initialAutoOpen;
  final bool initialAutoTranscribe;
  final bool initialAutoTranslate;

  @override
  State<MediaImportDialog> createState() => _MediaImportDialogState();
}

class _MediaImportDialogState extends State<MediaImportDialog> {
  late MediaImportStrategy _strategy = widget.initialStrategy;
  late bool _autoOpen = widget.initialAutoOpen;
  late bool _autoTranscribe = widget.initialAutoTranscribe;
  late bool _autoTranslate = widget.initialAutoTranslate;

  /// 批量导入不自动打开：一次打开 N 部影片没有意义，识别一律走后台流水线。
  bool get _isBatch => widget.videoPaths.length > 1;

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

  /// 概要行：单文件显示「名称 · 大小」，多文件显示「已选 N 个文件 · 共 X」。
  String _getFileInfo() {
    if (_isBatch) {
      int total = 0;
      for (final String path in widget.videoPaths) {
        try {
          final File file = File(path);
          if (file.existsSync()) total += file.lengthSync();
        } catch (_) {}
      }
      return '已选 ${widget.videoPaths.length} 个文件 · 共 ${_formatFileSize(total)}';
    }
    final String path = widget.videoPaths.first;
    try {
      final File file = File(path);
      if (file.existsSync()) {
        return '${p.basename(path)} · ${_formatFileSize(file.lengthSync())}';
      }
    } catch (_) {}
    return p.basename(path);
  }

  @override
  Widget build(BuildContext context) {
    final String info = _getFileInfo();

    return AlertDialog(
      backgroundColor: StudioColors.chromeCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: StudioColors.chromeOutlineStrong, width: 0.8),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      actionsPadding: EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Row(
        children: <Widget>[
          Icon(Icons.video_library_rounded, color: StudioColors.primary, size: 20),
          SizedBox(width: 8),
          Text(
            _isBatch ? '批量导入视频至影视库' : '导入视频至影视库',
            style: TextStyle(
              color: StudioColors.textPrimary,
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
                color: StudioColors.chromePanel,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: StudioColors.chromeOutline, width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.movie_outlined, size: 16, color: StudioColors.warmTextTertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      info,
                      style: TextStyle(
                        fontSize: 12,
                        color: StudioColors.textPrimary,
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
            Text(
              '请选择导入与存储策略：',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary),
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

            // 单文件才提供「立即打开」；批量导入强制后台识别。
            if (!_isBatch)
              _buildOptionRow(
                key: const Key('importAutoOpen'),
                value: _autoOpen,
                label: '导入后立即打开并开始识别字幕',
                onChanged: (bool val) => setState(() => _autoOpen = val),
              ),
            _buildOptionRow(
              key: const Key('importAutoTranscribe'),
              value: _autoTranscribe,
              label: '导入后自动识别字幕',
              hint: _isBatch ? '批量导入在后台逐个识别，进度显示在影片卡片上' : null,
              onChanged: (bool val) => setState(() => _autoTranscribe = val),
            ),
            _buildOptionRow(
              key: const Key('importAutoTranslate'),
              value: _autoTranslate,
              label: '非中文字幕自动翻译为中文',
              hint: '字幕文本会发送到「翻译」设置中的第三方服务',
              enabled: _autoTranscribe,
              onChanged: (bool val) => setState(() => _autoTranslate = val),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('取消', style: TextStyle(color: StudioColors.warmTextTertiary)),
        ),
        FilledButton(
          key: const Key('confirmMediaImportButton'),
          style: FilledButton.styleFrom(
            backgroundColor: StudioColors.primary,
            foregroundColor: StudioColors.onPrimary,
          ),
          onPressed: () {
            Navigator.pop(
              context,
              MediaImportChoice(
                strategy: _strategy,
                autoOpen: _isBatch ? false : _autoOpen,
                autoTranscribe: _autoTranscribe,
                autoTranslate: _autoTranscribe && _autoTranslate,
              ),
            );
          },
          child: const Text('确认导入', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }

  /// 一条勾选项。自动翻译在未勾选自动识别时禁用（灰态但保留选择）。
  Widget _buildOptionRow({
    required Key key,
    required bool value,
    required String label,
    String? hint,
    bool enabled = true,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(6),
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 20,
              height: 20,
              child: Checkbox(
                value: value,
                activeColor: StudioColors.primary,
                checkColor: StudioColors.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                onChanged: enabled
                    ? (bool? val) {
                        if (val != null) onChanged(val);
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      color: enabled ? StudioColors.textPrimary : StudioColors.warmTextPlaceholder,
                    ),
                  ),
                  if (hint != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      hint,
                      style: TextStyle(fontSize: 10.5, color: StudioColors.warmTextQuaternary),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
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
          color: isSelected ? StudioColors.primarySubtle : StudioColors.chromePanel,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? StudioColors.primary : StudioColors.chromeOutline,
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              icon,
              size: 18,
              color: isSelected ? StudioColors.primary : StudioColors.warmTextTertiary,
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
                      color: isSelected ? StudioColors.textPrimary : StudioColors.warmTextSecondary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: StudioColors.warmTextQuaternary, height: 1.3),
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
                  color: isSelected ? StudioColors.primary : StudioColors.warmTextPlaceholder,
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
