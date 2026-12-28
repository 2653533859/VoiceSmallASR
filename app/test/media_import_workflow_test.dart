import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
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
    void Function(MediaImportChoice?) onResult, {
    bool? requestFocus,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext ctx) => ElevatedButton(
              onPressed: () async {
                onResult(
                  await showDialog<MediaImportChoice>(
                    context: ctx,
                    requestFocus: requestFocus,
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

  testWidgets('导入窗口接回焦点，按 Esc 取消且不导入', (tester) async {
    final media = File(p.join(tempDir.path, '港湾.mp4'))..writeAsBytesSync([1]);
    final decisions = <MediaImportChoice?>[];
    // 模拟系统选取器返回后，路由已显示但未取得焦点。
    await pumpDialog(tester, [media.path], decisions.add, requestFocus: false);
    final dialog = find.byType(MediaImportDialog);
    expect(dialog, findsOneWidget);
    expect(FocusScope.of(tester.element(dialog)).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(decisions, [null]);
    expect(dialog, findsNothing);
    expect(find.text('打开导入弹窗').hitTestable(), findsOneWidget);
    expect(media.existsSync(), isTrue);
  });

  testWidgets('系统面板返回后再次失焦，导入框首个 Tab 或 Esc 仍有效', (tester) async {
    final media = File(p.join(tempDir.path, '港湾.mp4'))..writeAsBytesSync([1]);
    final decisions = <MediaImportChoice?>[];
    final manager = FocusManager.instance;
    for (final tabFirst in [false, true]) {
      await pumpDialog(tester, [media.path], decisions.add);
      final dialog = find.byType(MediaImportDialog);
      final scope = FocusScope.of(tester.element(dialog));
      expect(scope.hasFocus, isTrue);
      // 真实窗口在首帧之后还可能暂时失活，首个按键先于 resumed 到达。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        expect(manager.primaryFocus, manager.rootScope);
        if (tabFirst) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(scope.hasFocus, isTrue);
          expect(scope.focusedChild, isNotNull);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(find.text('打开导入弹窗').hitTestable(), findsOneWidget);
    }
    expect(decisions, [null, null]);
    expect(media.existsSync(), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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

    // 打开与本机识别独立，翻译默认关闭
    expect(find.text('导入后立即打开'), findsOneWidget);
    expect(find.text('在本机自动识别字幕'), findsOneWidget);
    expect(find.text('将非中文字幕翻译为中文（可选）'), findsOneWidget);

    // 切换导入方式不会悄悄勾选翻译。
    await tester.tap(find.textContaining('拷贝迁移至影视库'));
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

    final option = find.byKey(const Key('importAutoTranslate'));
    final checkbox = find.descendant(of: option, matching: find.byType(Checkbox));
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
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
