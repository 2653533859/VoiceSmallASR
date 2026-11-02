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

  /// 打开导入对话框并在点确认后回收结果。
  Future<void> pumpDialog(
    WidgetTester tester,
    List<String> paths,
    void Function(MediaImportChoice?) onResult,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext ctx) => ElevatedButton(
              onPressed: () async {
                onResult(
                  await showDialog<MediaImportChoice>(
                    context: ctx,
                    builder: (_) => MediaImportDialog(videoPaths: paths),
                  ),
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
  }

  testWidgets('MediaImportDialog 渲染视频概要、策略卡片并在点击确认时返回选择', (tester) async {
    final String videoPath = p.join(tempDir.path, 'demo_movie.mp4');
    File(videoPath).writeAsBytesSync(List<int>.filled(2048, 0));

    MediaImportChoice? result;
    await pumpDialog(tester, <String>[videoPath], (MediaImportChoice? value) {
      result = value;
    });

    // 检查弹窗标题与文件名概要
    expect(find.text('导入视频至影视库'), findsOneWidget);
    expect(find.textContaining('demo_movie.mp4'), findsOneWidget);
    expect(find.textContaining('在原位置关联'), findsOneWidget);
    expect(find.textContaining('拷贝迁移至影视库'), findsOneWidget);

    // 自动处理选项默认全部开启
    expect(find.text('导入后立即打开并开始识别字幕'), findsOneWidget);
    expect(find.text('导入后自动识别字幕'), findsOneWidget);
    expect(find.text('非中文字幕自动翻译为中文'), findsOneWidget);

    // 切换到拷贝策略，关掉自动翻译后确认
    await tester.tap(find.textContaining('拷贝迁移至影视库'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('importAutoTranslate')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('confirmMediaImportButton')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.strategy, MediaImportStrategy.copy);
    expect(result!.autoOpen, isTrue);
    expect(result!.autoTranscribe, isTrue);
    expect(result!.autoTranslate, isFalse);
  });

  testWidgets('MediaImportDialog 批量导入：隐藏立即打开、默认后台识别，关掉识别时翻译一并置空', (tester) async {
    final List<String> paths = <String>[
      for (int i = 0; i < 3; i++)
        p.join(tempDir.path, 'episode_$i.mp4'),
    ];
    for (final String path in paths) {
      File(path).writeAsBytesSync(List<int>.filled(1024, 0));
    }

    MediaImportChoice? result;
    await pumpDialog(tester, paths, (MediaImportChoice? value) {
      result = value;
    });

    // 批量标题、多文件概要；没有「立即打开」这一项。
    expect(find.text('批量导入视频至影视库'), findsOneWidget);
    expect(find.textContaining('已选 3 个文件'), findsOneWidget);
    expect(find.byKey(const Key('importAutoOpen')), findsNothing);

    // 关掉自动识别：自动翻译随之禁用（点了也不生效）。
    await tester.tap(find.byKey(const Key('importAutoTranscribe')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('importAutoTranslate')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('confirmMediaImportButton')));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.autoOpen, isFalse);
    expect(result!.autoTranscribe, isFalse);
    expect(result!.autoTranslate, isFalse);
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
