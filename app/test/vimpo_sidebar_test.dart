import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';

void main() {
  testWidgets('VimpoSidebar 渲染分类、徽标与选中高亮', (WidgetTester tester) async {
    VimpoNavSection current = VimpoNavSection.generalSettings;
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
    expect(find.text('36 部影片'), findsOneWidget);
    expect(find.text('全部影片'), findsOneWidget);
    expect(find.text('36'), findsOneWidget);
    expect(find.text('本地导入'), findsOneWidget);
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('语音识别'), findsOneWidget);
    expect(find.text('AI 服务'), findsOneWidget);
    expect(find.text('翻译'), findsOneWidget);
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
    expect(find.text('通用'), findsNothing);
    expect(find.text('语音识别'), findsNothing);
    expect(find.text('反馈问题与建议'), findsNothing);

    // 但每个入口都还在（悬浮提示可辨），设置分组一个不少。
    expect(find.byTooltip('全部影片'), findsOneWidget);
    expect(find.byTooltip('本地导入'), findsOneWidget);
    expect(find.byTooltip('下载'), findsOneWidget);
    expect(find.byTooltip('通用'), findsOneWidget);
    expect(find.byTooltip('语音识别'), findsOneWidget);
    expect(find.byTooltip('AI 服务'), findsOneWidget);
    expect(find.byTooltip('翻译'), findsOneWidget);
    expect(find.byTooltip('反馈问题与建议'), findsOneWidget);
    expect(find.byTooltip('展开边栏'), findsOneWidget);

    // 点导轨条目仍能切换分区。
    await tester.tap(find.byTooltip('通用'));
    await tester.pumpAndSettle();
    expect(current, VimpoNavSection.generalSettings);

    // 点展开按钮触发回调。
    await tester.tap(find.byTooltip('展开边栏'));
    expect(toggled, isTrue);
  });
}
