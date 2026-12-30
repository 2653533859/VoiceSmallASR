import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';

void main() {
  testWidgets('只用 Tab、回车、空格和 Shift+Tab 在模型与设置之间操作', (tester) async {
    var opens = 0;
    VimpoNavSection? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoSidebar(
            currentSection: VimpoNavSection.allVideos,
            onSectionChanged: (s) => selected = s,
            libraryName: '影视库',
            videoCount: 12,
            onSwitchLibrary: () {},
            onModels: () => opens++,
          ),
        ),
      ),
    );
    bool focused(String text) =>
        Focus.maybeOf(tester.element(find.text(text)))?.hasPrimaryFocus == true;
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    for (var i = 0; i < 14 && !focused('字幕识别模型'); i++) {
      await press(LogicalKeyboardKey.tab);
    }
    expect(focused('字幕识别模型'), isTrue);
    expect(
      tester.getSemantics(find.byKey(const Key('libraryModels'))),
      isSemantics(
        label: '字幕识别模型',
        isButton: true,
        isFocused: true,
        hasTapAction: true,
      ),
    );
    await press(LogicalKeyboardKey.enter);
    expect(opens, 1);
    await press(LogicalKeyboardKey.tab);
    expect(focused('设置'), isTrue);
    await press(LogicalKeyboardKey.space);
    expect(selected, VimpoNavSection.settings);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(focused('字幕识别模型'), isTrue);
    expect(opens, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('矮窗口的模型和设置入口无需先滚动，窄窗保留读屏名称', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var visits = 0;
    const sizes = [
      Size(701, 394),
      Size(520, 394),
      Size(520, 565),
      Size(520, 480),
      Size(320, 300),
      Size(800, 565),
    ];
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoSidebar(
              currentSection: VimpoNavSection.settings,
              onSectionChanged: (_) {},
              libraryName: '影视库',
              videoCount: 24,
              onSwitchLibrary: () {},
              onFeedback: () {},
              onModels: () => visits++,
              onToggleCollapsed: () {},
              messageCenterAction: const SizedBox.square(dimension: 32),
              collapsed: size.width < 700,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final models = find.byKey(const Key('libraryModels'));
      expect(models.hitTestable(), findsOneWidget, reason: '$size');
      expect(
        tester.getSemantics(models),
        isSemantics(label: '字幕识别模型', hasTapAction: true),
      );
      expect(
        find.byKey(const Key('sidebar-settings')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(models);
      await tester.pump();
    }
    expect(visits, sizes.length);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('从播放器返回时按侧栏实际高度布局，展开和收起都能直接点设置与模型', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    for (final size in const [Size(924, 520), Size(520, 394)]) {
      VimpoNavSection? selected;
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox.fromSize(
              size: size,
              child: Row(
                children: [
                  VimpoSidebar(
                    currentSection: VimpoNavSection.recent,
                    onSectionChanged: (section) => selected = section,
                    collapsed: size.width < 700,
                    onModels: () => opened = true,
                    onToggleCollapsed: () {},
                    messageCenterAction: const SizedBox.square(dimension: 32),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final settings = find.byKey(const Key('sidebar-settings'));
      final models = find.byKey(const Key('libraryModels'));
      for (final item in [settings, models]) {
        expect(item.hitTestable(), findsOneWidget, reason: '$size');
        // 窗口切换时只露出半行也可能命中中心，实际点击靠近下沿处。
        await tester.tapAt(
          tester.getRect(item).bottomCenter - const Offset(0, 6),
        );
        await tester.pump();
      }
      expect(selected, VimpoNavSection.settings, reason: '$size');
      expect(opened, isTrue);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('VimpoSidebar 渲染分类、徽标与选中高亮', (WidgetTester tester) async {
    VimpoNavSection current = VimpoNavSection.settings;
    bool libraryClicked = false;
    bool feedbackClicked = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return VimpoSidebar(
                currentSection: current,
                onSectionChanged: (VimpoNavSection s) {
                  setState(() => current = s);
                },
                libraryName: '影视库',
                videoCount: 36,
                onSwitchLibrary: () => libraryClicked = true,
                onFeedback: () => feedbackClicked = true,
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('影视库'), findsOneWidget);
    expect(find.text('库内 36 项'), findsOneWidget);
    expect(find.text('全部影片'), findsOneWidget);
    expect(find.text('36'), findsNothing);
    for (final (label, section) in [
      ('最近播放', VimpoNavSection.recent),
      ('继续观看', VimpoNavSection.resume),
      ('我的收藏', VimpoNavSection.favorites),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(current, section);
    }
    expect(find.text('本地影片'), findsOneWidget);
    expect(find.text('设置'), findsAtLeastNWidgets(1));
    expect(find.text('反馈问题与建议'), findsOneWidget);

    // 点击切换分类
    await tester.tap(find.text('全部影片'));
    await tester.pumpAndSettle();
    expect(current, VimpoNavSection.allVideos);

    await tester.tap(find.text('影视库'));
    expect(libraryClicked, isTrue);

    await tester.tap(find.text('反馈问题与建议'));
    expect(feedbackClicked, isTrue);
  });

  testWidgets('收起态变为图标导轨：文字隐藏、入口保留且可展开', (WidgetTester tester) async {
    VimpoNavSection current = VimpoNavSection.allVideos;
    bool toggled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return VimpoSidebar(
                currentSection: current,
                onSectionChanged: (VimpoNavSection s) {
                  setState(() => current = s);
                },
                collapsed: true,
                onToggleCollapsed: () => toggled = true,
              );
            },
          ),
        ),
      ),
    );

    // 文字条目一律隐藏。
    expect(find.text('全部影片'), findsNothing);
    expect(find.text('设置'), findsNothing);
    expect(find.text('反馈问题与建议'), findsNothing);

    // 但每个入口都还在（悬浮提示可辨），设置入口可达。
    expect(find.byTooltip('全部影片'), findsOneWidget);
    expect(find.byTooltip('本地影片'), findsOneWidget);
    expect(find.byTooltip('下载'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.byTooltip('反馈问题与建议'), findsOneWidget);
    expect(find.byTooltip('展开边栏'), findsOneWidget);

    // 点导轨条目仍能切换分区。
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(current, VimpoNavSection.settings);

    // 点展开按钮触发回调。
    await tester.tap(find.byTooltip('展开边栏'));
    expect(toggled, isTrue);
  });
}
