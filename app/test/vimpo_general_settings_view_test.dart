import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_general_settings_view.dart';

void main() {
  testWidgets('VimpoGeneralSettingsView 渲染资料库路径、更新、组件与网络分组',
      (WidgetTester tester) async {
    bool switchClicked = false;
    bool createClicked = false;
    bool updateClicked = false;
    bool redetectClicked = false;
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoGeneralSettingsView(
            currentLibraryPath: '/Volumes/EAGET/VV/影视库.vimpo',
            currentVersion: '1.7.5 (100)',
            onSwitchLibrary: () => switchClicked = true,
            onCreateLibrary: () => createClicked = true,
            onCheckUpdate: () => updateClicked = true,
            onRedetectComponents: () => redetectClicked = true,
          ),
        ),
      ),
    );

    // 检查外观与全局主题分组
    expect(find.text('外观与全局主题'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('暖曜琥珀'), findsOneWidget);
    expect(find.text('极光冰蓝'), findsOneWidget);

    // 检查资料库分组
    expect(find.text('资料库'), findsOneWidget);
    expect(find.text('/Volumes/EAGET/VV/影视库.vimpo'), findsOneWidget);
    expect(find.text('新建…'), findsOneWidget);
    expect(find.text('切换…'), findsOneWidget);
    // 滚动检查组件分组；页面里输入框自带内部 Scrollable，滚动最外层列表。
    await tester.scrollUntilVisible(
      find.text('组件'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('组件'), findsOneWidget);
    expect(find.text('yt-dlp'), findsOneWidget);
    expect(find.text('FFmpeg'), findsOneWidget);
    expect(find.textContaining('由用户管理'), findsWidgets);
    expect(find.text('重新检测'), findsOneWidget);

    // 滚动检查网络分组
    await tester.scrollUntilVisible(
      find.text('网络'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('网络'), findsOneWidget);
    expect(find.text('使用浏览器登录信息'), findsOneWidget);
    expect(find.text('不使用'), findsOneWidget);
    // 交互点击
    await tester.tap(find.text('新建…'));
    expect(createClicked, isTrue);

    await tester.tap(find.text('切换…'));
    expect(switchClicked, isTrue);

    await tester.tap(find.text('检查更新…'));
    expect(updateClicked, isTrue);

    await tester.tap(find.text('重新检测'));
    expect(redetectClicked, isTrue);
  });
}
