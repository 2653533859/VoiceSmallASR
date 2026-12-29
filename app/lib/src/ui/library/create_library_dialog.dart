/// 新建影视库目录包的对话框（对齐 Vimpo 规范）。
library;

import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class CreateLibraryDialog extends StatefulWidget {
  const CreateLibraryDialog({
    super.key,
    this.initialLocation,
    this.initialName = '影视库',
  });

  final String? initialLocation;
  final String initialName;

  @override
  State<CreateLibraryDialog> createState() => _CreateLibraryDialogState();
}

class _CreateLibraryDialogState extends State<CreateLibraryDialog> {
  late final TextEditingController _nameController =
      TextEditingController(text: widget.initialName);
  late final TextEditingController _locationController;

  @override
  void initState() {
    super.initState();
    String location = widget.initialLocation ?? '';
    if (location.isEmpty) {
      final String home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        location = p.join(home, 'Movies');
      } else {
        location = Directory.current.path;
      }
    }
    _locationController = TextEditingController(text: location);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _locationController.dispose();
    super.dispose();
  }

  Future<void> _pickLocation() async {
    final String? picked = await FilePicker.getDirectoryPath(
      dialogTitle: '选择影视库保存的上级文件夹',
    );
    if (picked != null && mounted) {
      _locationController.text = picked;
    }
  }

  String get _resolvedPackagePath {
    final String name = _nameController.text.trim();
    final String baseName = name.isEmpty ? '影视库' : name;
    final String dirName =
        baseName.toLowerCase().endsWith('.vimpo') || baseName.toLowerCase().endsWith('.vlib')
            ? baseName
            : '$baseName.vimpo';
    return p.join(_locationController.text.trim(), dirName);
  }

  @override
  Widget build(BuildContext context) {
    final name = _nameController.text.trim();
    final invalidName = Platform.isAndroid &&
        (name.isEmpty || name == '.' || name == '..' ||
            name.contains('/') || name.contains('\\'));
    return AlertDialog(
      scrollable: Platform.isAndroid,
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      actionsPadding: EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Row(
        children: <Widget>[
          Icon(CupertinoIcons.folder_open, color: StudioColors.primary, size: 20),
          SizedBox(width: 8),
          Text(
            '新建影视库',
            style: TextStyle(
              color: StudioColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              Platform.isAndroid
                  ? '影视库保存在应用内。卸载应用时会删除资料库和拷贝入库的影片。'
                  : '影视库是一个包含全部影片、封面、字幕与 library.json 的目录包。',
              style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextQuaternary),
            ),
            const SizedBox(height: 16),
            Text(
              '影视库名称',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: StudioColors.textPrimary),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _nameController,
              onChanged: (_) => setState(() {}),
              style: TextStyle(fontSize: 12.5, color: StudioColors.textPrimary),
              decoration: InputDecoration(
                hintText: '例如 我的影视库',
                errorText: invalidName ? '请填写名称，不要使用路径' : null,
                filled: true,
                fillColor: StudioColors.chromePanel,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            if (!Platform.isAndroid) ...[
              const SizedBox(height: 14),
              Text(
                '保存位置 (上级目录)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: StudioColors.textPrimary),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _locationController,
                      onChanged: (_) => setState(() {}),
                      style: TextStyle(fontSize: 12, color: StudioColors.textPrimary, fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        hintText: '如 /Users/xxx/Movies',
                        filled: true,
                        fillColor: StudioColors.chromePanel,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: StudioColors.inputBorder),
                    ),
                    onPressed: _pickLocation,
                    child: Text('选择位置…', style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary)),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: StudioColors.chromePanel,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: StudioColors.chromeOutline, width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  Icon(CupertinoIcons.info_circle, size: 14, color: StudioColors.warmTextTertiary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      Platform.isAndroid
                          ? '应用内存储 · ${p.basename(_resolvedPackagePath)}'
                          : '即将生成：$_resolvedPackagePath',
                      style: TextStyle(fontSize: 10.5, color: StudioColors.warmTextTertiary, fontFamily: 'monospace'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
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
          key: const Key('confirmCreateLibraryButton'),
          style: FilledButton.styleFrom(
            backgroundColor: StudioColors.primary,
            foregroundColor: StudioColors.onPrimary,
          ),
          onPressed: invalidName ? null : () {
            final String name = _nameController.text.trim();
            final String location = _locationController.text.trim();
            if (name.isEmpty || location.isEmpty) return;
            Navigator.pop(
              context,
              (
                name: name,
                location: location,
                targetPath: _resolvedPackagePath,
              ),
            );
          },
          child: const Text('立即创建', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
