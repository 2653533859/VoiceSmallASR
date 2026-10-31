import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/ui/library/media_import_dialog.dart';
import 'package:vsasr_app/src/ui/library/create_library_dialog.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('vsasr_media_import_test');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  testWidgets('MediaImportDialog 渲染视频概要、策略卡片并在点击确认时返回选择', (tester) async {
    final String videoPath = p.join(tempDir.path, 'demo_movie.mp4');
    File(videoPath).writeAsBytesSync(List<int>.filled(2048, 0));

    MediaImportChoice? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<MediaImportChoice>(
                  context: ctx,
                  builder: (_) => MediaImportDialog(videoPath: videoPath),
                );
              },
              child: const Text('打开导入弹窗'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开导入弹窗'));
    await tester.pumpAndSettle();

    // 检查弹窗标题与文件名概要
    expect(find.text('导入视频至影视库'), findsOneWidget);
    expect(find.textContaining('demo_movie.mp4'), findsOneWidget);
    expect(find.textContaining('在原位置关联'), findsOneWidget);
    expect(find.textContaining('拷贝迁移至影视库'), findsOneWidget);

    // 切换到拷贝策略
    await tester.tap(find.textContaining('拷贝迁移至影视库'));
    await tester.pumpAndSettle();

    // 点击确认导入
    await tester.tap(find.byKey(const Key('confirmMediaImportButton')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.strategy, MediaImportStrategy.copy);
    expect(result!.autoOpen, isTrue);
  });

  testWidgets('CreateLibraryDialog 支持输入影视库名称并推导规范的 .vimpo 路径', (tester) async {
    dynamic result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog(
                  context: ctx,
                  builder: (_) => CreateLibraryDialog(
                    initialLocation: tempDir.path,
                    initialName: '经典影视',
                  ),
                );
              },
              child: const Text('打开新建弹窗'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开新建弹窗'));
    await tester.pumpAndSettle();

    expect(find.text('新建影视库'), findsOneWidget);
    expect(find.textContaining('经典影视.vimpo'), findsOneWidget);

    await tester.tap(find.byKey(const Key('confirmCreateLibraryButton')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result.name, '经典影视');
    expect(result.targetPath, endsWith('经典影视.vimpo'));

    await tester.runAsync(() async {
      final MediaLibrary library =
          await const MediaLibraryStore().create(result.targetPath, title: result.name);
      expect(File(p.join(library.path, 'library.json')).existsSync(), isTrue);
    });
  });
}
