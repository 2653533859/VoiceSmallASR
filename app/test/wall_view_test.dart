import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';

void main() {
  testWidgets('WallView 空状态提示与操作按钮正常呈现', (WidgetTester tester) async {
    bool importClicked = false;
    bool projectClicked = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () => importClicked = true,
            onOpenProject: () => projectClicked = true,
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('⌘V 粘贴视频链接下载，或把本地视频拖进来'), findsNWidgets(2)); // 输入框 hint + 空态文案
    expect(find.text('全部影片 · 0 部影片'), findsOneWidget);

    await tester.tap(find.text('导入本地视频'));
    expect(importClicked, isTrue);

    await tester.tap(find.text('打开已有项目'));
    expect(projectClicked, isTrue);
  });

  testWidgets('WallView 正常渲染媒体卡片、时长、分辨率与字幕状态药丸', (WidgetTester tester) async {
    MediaItemRecord? opened;

    final List<MediaItemRecord> testItems = <MediaItemRecord>[
      const MediaItemRecord(
        id: 'item-1',
        title: '测试视频 01',
        mediaPath: '/tmp/test1.mp4',
        duration: Duration(minutes: 50, seconds: 21),
        resolution: '720p',
        subtitleState: SubtitleState.bilingual,
        lineCount: 1384,
      ),
      const MediaItemRecord(
        id: 'item-2',
        title: '测试视频 02',
        mediaPath: '/tmp/test2.mp4',
        duration: Duration(minutes: 12, seconds: 30),
        resolution: '1080p',
        subtitleState: SubtitleState.recognizedOnly,
        taskPhase: MediaTaskPhase.transcribing,
        progress: 0.65,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: testItems,
            onOpenMedia: (MediaItemRecord item) => opened = item,
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('测试视频 01'), findsOneWidget);
    expect(find.text('50:21'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('双语'), findsOneWidget);
    expect(find.text('1384 行'), findsOneWidget);

    expect(find.text('测试视频 02'), findsOneWidget);
    expect(find.text('12:30'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('识别中 65%'), findsOneWidget);

    // 点击打开测试
    await tester.tap(find.text('测试视频 01'));
    expect(opened?.id, 'item-1');
  });
}
