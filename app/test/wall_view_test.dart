import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';

/// 把平台层的拖放消息灌进 desktop_drop 的通道，模拟真实拖放。
Future<void> _sendDropMessage(
  WidgetTester tester,
  String method,
  Object? arguments,
) {
  return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'desktop_drop',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (ByteData? _) {},
  );
}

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

    // 输入框 hint 按平台写快捷键；空态正文指向上方输入框，不暗示全局快捷键。
    expect(find.text('⌘V 粘贴视频链接下载，或把本地视频拖进来'), findsOneWidget);
    expect(find.text('把本地视频拖到这里导入，或在上方输入框粘贴链接下载'), findsOneWidget);
    expect(find.text('全部影片 · 0 部影片'), findsOneWidget);
    // 没传 onDropMedia 就不挂拖放目标。
    expect(find.byType(DropTarget), findsNothing);

    await tester.tap(find.text('导入本地视频'));
    expect(importClicked, isTrue);

    await tester.tap(find.text('打开已有项目'));
    expect(projectClicked, isTrue);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.macOS}));

  testWidgets('Windows 上粘贴快捷键写成 Ctrl+V', (WidgetTester tester) async {

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('Ctrl+V 粘贴视频链接下载，或把本地视频拖进来'), findsOneWidget);
    expect(find.textContaining('⌘V'), findsNothing);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.windows}));

  testWidgets('拖入文件：悬停时铺提示层，松开后把路径交给 onDropMedia',
      (WidgetTester tester) async {
    final List<List<String>> dropped = <List<String>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDropMedia: dropped.add,
          ),
        ),
      ),
    );

    expect(find.byType(DropTarget), findsOneWidget);
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
    final Offset center = tester.getCenter(find.byType(DropTarget));

    await _sendDropMessage(tester, 'entered', <double>[center.dx, center.dy]);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsOneWidget);
    expect(find.text('松开即可导入到当前影视库'), findsOneWidget);

    await _sendDropMessage(
      tester,
      'performOperation',
      <String>['/tmp/a.mp4', '/tmp/b.mkv'],
    );
    await tester.pump();
    expect(dropped, <List<String>>[
      <String>['/tmp/a.mp4', '/tmp/b.mkv'],
    ]);
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
  });

  testWidgets('拖到一半离开：提示层收起且不触发导入', (WidgetTester tester) async {
    final List<List<String>> dropped = <List<String>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDropMedia: dropped.add,
          ),
        ),
      ),
    );
    final Offset center = tester.getCenter(find.byType(DropTarget));

    await _sendDropMessage(tester, 'entered', <double>[center.dx, center.dy]);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsOneWidget);

    await _sendDropMessage(tester, 'exited', null);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
    expect(dropped, isEmpty);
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

  testWidgets('语言标牌按条目数据显示，底栏长库名省略不溢出', (WidgetTester tester) async {
    const List<MediaItemRecord> items = <MediaItemRecord>[
      // 日语原声 + 中文译文：两枚标牌
      MediaItemRecord(
        id: 'ja-zh',
        title: '日剧',
        mediaPath: '/tmp/ja.mp4',
        spokenLanguage: 'ja',
        targetLanguage: 'zh-CN',
        subtitleState: SubtitleState.bilingual,
      ),
      // 自动检测且未翻译：不显示任何标牌（之前写死成「日」「中」）
      MediaItemRecord(id: 'auto', title: '未识别', mediaPath: '/tmp/auto.mp4'),
      // 英语原声，译文语言写成中文名
      MediaItemRecord(
        id: 'en',
        title: '英剧',
        mediaPath: '/tmp/en.mp4',
        spokenLanguage: 'en',
        targetLanguage: '简体中文',
        subtitleState: SubtitleState.bilingual,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: items,
            libraryTitle: '为了验证底栏省略而刻意起得非常非常长的影视库名字' * 4,
            onOpenMedia: (MediaItemRecord _) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('日'), findsOneWidget);
    expect(find.text('英'), findsOneWidget);
    expect(find.text('中'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('右键 / 长按卡片弹出菜单，「移到废纸篓」把条目交给 onDeleteMedia',
      (WidgetTester tester) async {
    const MediaItemRecord item = MediaItemRecord(
      id: 'item-1',
      title: '待删影片',
      mediaPath: '/tmp/a.mp4',
    );
    final List<String> deleted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[item],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDeleteMedia: (MediaItemRecord it) => deleted.add(it.id),
          ),
        ),
      ),
    );

    // 桌面右键。
    await tester.tap(find.text('待删影片'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsOneWidget);
    await tester.tap(find.text('移到废纸篓'));
    await tester.pumpAndSettle();
    expect(deleted, <String>['item-1']);

    // 触屏长按弹同一份菜单；点菜单外关闭不触发回调。
    await tester.longPress(find.text('待删影片'));
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsNothing);
    expect(deleted, hasLength(1));
  });

  testWidgets('没接 onDeleteMedia 时右键不弹菜单', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[
              MediaItemRecord(id: 'item-1', title: '待删影片', mediaPath: '/tmp/a.mp4'),
            ],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('待删影片'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsNothing);
    expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);
  });

  testWidgets('WallView 默认按最新添加排序，并支持切换最早/名称/时长排序',
      (WidgetTester tester) async {
    final List<MediaItemRecord> items = <MediaItemRecord>[
      MediaItemRecord(
        id: 'old',
        title: 'B_旧视频',
        mediaPath: '/tmp/old.mp4',
        duration: const Duration(minutes: 30),
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      MediaItemRecord(
        id: 'new',
        title: 'C_新视频',
        mediaPath: '/tmp/new.mp4',
        duration: const Duration(minutes: 5),
        createdAt: DateTime.utc(2026, 12, 3),
      ),
      MediaItemRecord(
        id: 'mid',
        title: 'A_中视频',
        mediaPath: '/tmp/mid.mp4',
        duration: const Duration(minutes: 10),
        createdAt: DateTime.utc(2026, 6, 1),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: items,
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 默认最新添加排第一（C_新视频 在 B_旧视频 左边）
    expect(
      tester.getTopLeft(find.text('C_新视频')).dx <
          tester.getTopLeft(find.text('B_旧视频')).dx,
      isTrue,
    );

    // 切换为「最早添加」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最早添加'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('B_旧视频')).dx <
          tester.getTopLeft(find.text('C_新视频')).dx,
      isTrue,
    );

    // 切换为「名称 A-Z」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名称 A-Z'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('A_中视频')).dx <
          tester.getTopLeft(find.text('B_旧视频')).dx,
      isTrue,
    );

    // 切换为「时长最长」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('时长最长'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('B_旧视频')).dx <
          tester.getTopLeft(find.text('A_中视频')).dx,
      isTrue,
    );
  });
}
