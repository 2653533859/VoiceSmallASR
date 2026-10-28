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
}
