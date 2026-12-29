import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_general_settings_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 探测替身：PATH 里有 ffmpeg（只认 `-version`），没有 yt-dlp。
class _FakeToolRunner implements ToolProcessRunner {
  const _FakeToolRunner();

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async {
    if (path == 'ffmpeg') {
      return arguments.join(' ') == '-version' ? 'ffmpeg version 8.1.1' : null;
    }
    return null;
  }
}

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
    final Directory tools = Directory.systemTemp.createTempSync('vsasr_tools');
    addTearDown(() => tools.deleteSync(recursive: true));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoGeneralSettingsView(
            currentLibraryPath: '/Volumes/EAGET/VV/影视库.vimpo',
            currentVersion: '1.7.5+100',
            onSwitchLibrary: () => switchClicked = true,
            onCreateLibrary: () => createClicked = true,
            onCheckUpdate: () => updateClicked = true,
            onRedetectComponents: () => redetectClicked = true,
            toolRunner: const _FakeToolRunner(),
            toolsDirectory: tools,
          ),
        ),
      ),
    );

    // 检查外观与全局主题分组
    expect(find.text('外观与全局主题'), findsOneWidget);
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('石墨蓝'), findsOneWidget);
    expect(find.byTooltip('暖曜琥珀'), findsOneWidget);
    expect(find.byTooltip('极光冰蓝'), findsOneWidget);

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
    // 探测里有多步真实文件 IO（已部署目录、Homebrew 目录的存在检查），
    // 每一步都要回到真实事件循环，所以分多轮等到占位文案消失。
    for (int i = 0;
        i < 40 && find.text(kToolStatusDetecting).evaluate().isNotEmpty;
        i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    // 探测结果真实写回：ffmpeg 来自 PATH 并带版本，yt-dlp 给出中文指引，不再是写死的「已就绪」。
    expect(find.text('已就绪 · PATH · ffmpeg version 8.1.1'), findsOneWidget);
    expect(find.textContaining('未找到 yt-dlp'), findsOneWidget);
    expect(find.textContaining('由用户管理'), findsNothing);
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

    expect(find.text('当前版本 1.7.5 (100)'), findsOneWidget);
    await tester.tap(find.text('检查更新…'));
    expect(updateClicked, isTrue);

    await tester.tap(find.text('重新检测'));
    expect(redetectClicked, isTrue);
  });

  testWidgets('窄屏所有强调色完整可点，末项不会挤出卡片', (tester) async {
    tester.view.devicePixelRatio = 1;
    // 桌面测试宿主左右各留 28，卡片内可用宽度小于七个色块的总宽。
    tester.view.physicalSize = const Size(380, 800);
    addTearDown(tester.view.reset);
    final picked = <AppThemeAccent>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppThemeScope(
            themeMode: ThemeMode.dark,
            themeAccent: AppThemeAccent.graphite,
            setTheme: (_, accent) => picked.add(accent),
            child: const VimpoGeneralSettingsView(currentLibraryPath: ''),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final left = tester.getTopLeft(find.text('主题强调色')).dx;
    for (final accent in AppThemeAccent.values) {
      final swatch = find.byKey(Key('themeAccent_${accent.name}'));
      final target = tester.getRect(swatch);
      expect(target.left, greaterThanOrEqualTo(left - 0.1));
      expect(target.right, lessThanOrEqualTo(380 - left + 0.1));
      expect(target.height, greaterThanOrEqualTo(44));
      await tester.tap(swatch);
    }
    expect(picked, AppThemeAccent.values);
  });

  testWidgets('点击外观模式卡片与强调色圆点回调 AppThemeScope.setTheme', (
    WidgetTester tester,
  ) async {
    ThemeMode mode = ThemeMode.dark;
    AppThemeAccent accent = AppThemeAccent.amber;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return AppThemeScope(
                themeMode: mode,
                themeAccent: accent,
                setTheme: (ThemeMode nextMode, AppThemeAccent nextAccent) {
                  setState(() {
                    mode = nextMode;
                    accent = nextAccent;
                  });
                },
                child: const VimpoGeneralSettingsView(
                  currentLibraryPath: '',
                  currentVersion: '1.0.0',
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('themeMode_light')));
    await tester.pumpAndSettle();
    expect(mode, ThemeMode.light);

    await tester.tap(find.byKey(const Key('themeAccent_blue')));
    await tester.pumpAndSettle();
    expect(accent, AppThemeAccent.blue);
    expect(
      tester.getSemantics(find.byKey(const Key('themeAccent_blue'))),
      isSemantics(
        isButton: true,
        isSelected: true,
        label: '强调色，${accent.label}',
      ),
    );
  });
}
