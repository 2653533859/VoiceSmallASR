import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/navigation/mode_switch_bar.dart';

void main() {
  testWidgets('ModeSwitchBar 呈现工作室与放映室双模式及原生兼容标签', (WidgetTester tester) async {
    int selectedIndex = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DefaultTabController(
            length: 3,
            child: Builder(
              builder: (BuildContext context) {
                final TabController controller = DefaultTabController.of(context);
                controller.addListener(() {
                  selectedIndex = controller.index;
                });
                return Column(
                  children: const <Widget>[
                    ModeSwitchBar(hasLive: true, hasVideo: true),
                    Expanded(
                      child: TabBarView(
                        children: <Widget>[
                          Text('Page 0: Studio'),
                          Text('Page 1: Live'),
                          Text('Page 2: Watch'),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );

    // 验证 Vimpo 模式名称与原有标签同时呈现
    expect(find.text('工作室'), findsOneWidget);
    expect(find.text('文件转写'), findsOneWidget);
    expect(find.text('实时字幕'), findsOneWidget);
    expect(find.text('放映室'), findsOneWidget);
    expect(find.text('视频播放'), findsOneWidget);

    // 点击放映室 / 视频播放
    await tester.tap(find.text('放映室'));
    await tester.pumpAndSettle();
    expect(selectedIndex, 2);
    expect(find.text('Page 2: Watch'), findsOneWidget);

    // 点击文件转写标签
    await tester.tap(find.text('文件转写'));
    await tester.pumpAndSettle();
    expect(selectedIndex, 0);
    expect(find.text('Page 0: Studio'), findsOneWidget);
  });

  testWidgets('缺少 live 或 video 时自适应 Tab 数量', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DefaultTabController(
            length: 1,
            child: ModeSwitchBar(hasLive: false, hasVideo: false),
          ),
        ),
      ),
    );

    expect(find.text('工作室'), findsOneWidget);
    expect(find.text('实时字幕'), findsNothing);
    expect(find.text('放映室'), findsNothing);
  });
}
