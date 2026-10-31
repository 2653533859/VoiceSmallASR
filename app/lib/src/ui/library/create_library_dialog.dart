/// 新建影视库目录包的对话框（对齐 Vimpo 规范）。
library;

import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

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
          Icon(Icons.create_new_folder_outlined, color: Color(0xFFD97706), size: 20),
          SizedBox(width: 8),
          Text(
            '新建影视库',
            style: TextStyle(
              color: Color(0xFFEDEDED),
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
            const Text(
              '影视库是一个包含全部影片、封面、字幕与 library.json 的目录包。',
              style: TextStyle(fontSize: 11.5, color: Color(0xFF8A827A)),
            ),
            const SizedBox(height: 16),
            const Text(
              '影视库名称',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFEDEDED)),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _nameController,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFEDEDED)),
              decoration: InputDecoration(
                hintText: '例如 我的影视库',
                filled: true,
                fillColor: const Color(0xFF191614),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              '保存位置 (上级目录)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFEDEDED)),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _locationController,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED), fontFamily: 'monospace'),
                    decoration: InputDecoration(
                      hintText: '如 /Users/xxx/Movies',
                      filled: true,
                      fillColor: const Color(0xFF191614),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: const BorderSide(color: Color(0xFF38322D)),
                  ),
                  onPressed: _pickLocation,
                  child: const Text('选择位置…', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF191614),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.info_outline_rounded, size: 14, color: Color(0xFF9E968F)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '即将生成：$_resolvedPackagePath',
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF9E968F), fontFamily: 'monospace'),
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
          child: const Text('取消', style: TextStyle(color: Color(0xFF9E968F))),
        ),
        FilledButton(
          key: const Key('confirmCreateLibraryButton'),
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFD97706),
            foregroundColor: const Color(0xFF141210),
          ),
          onPressed: () {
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
