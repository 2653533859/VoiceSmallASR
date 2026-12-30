import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_general_settings_view.dart';

/// 什么都探测不到的替身：大多数用例只验证偏好读写，不起子进程。
class _NullToolRunner implements ToolProcessRunner {
  const _NullToolRunner();

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async => null;
}

/// 只认自定义 ffmpeg 路径、且只认 `-version` 的替身，记下探测参数。
class _RecordingToolRunner implements ToolProcessRunner {
  List<String>? ffmpegArguments;

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async {
    if (path == '/custom/bin/ffmpeg') {
      ffmpegArguments = arguments;
      return arguments.join(' ') == '-version' ? 'ffmpeg version 8.1.1' : null;
    }
    return null;
  }
}

/// 内存偏好存储：验证设置页真的把选择写进了偏好键，不碰平台通道。
class _FakePreferenceStore implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};
  final Map<String, int> ints = <String, int>{};
  final Map<String, double> doubles = <String, double>{};

  @override
  Future<String?> readString(String key) async => strings[key];
  @override
  Future<bool?> readBool(String key) async => bools[key];
  @override
  Future<int?> readInt(String key) async => ints[key];
  @override
  Future<double?> readDouble(String key) async => doubles[key];
  @override
  Future<void> writeString(String key, String value) async {
    strings[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    bools[key] = value;
  }

  @override
  Future<void> writeInt(String key, int value) async {
    ints[key] = value;
  }

  @override
  Future<void> writeDouble(String key, double value) async {
    doubles[key] = value;
  }
}

Future<void> _pumpView(
  WidgetTester tester, {
  required AppSettingsRepository repository,
  UiLanguage uiLanguage = UiLanguage.system,
  ValueChanged<UiLanguage>? onUiLanguageChanged,
  ToolProcessRunner toolRunner = const _NullToolRunner(),
}) async {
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
          repository: repository,
          uiLanguage: uiLanguage,
          onUiLanguageChanged: onUiLanguageChanged,
          // 组件探测用替身，不起子进程；工具目录指向临时目录，不碰应用支持目录。
          toolRunner: toolRunner,
          toolsDirectory: tools,
        ),
      ),
    ),
  );
  // 让偏好读取与首帧后的 setState 完成。
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('窄窗显示资料库名称和操作，直开缩略图偏好在重新打开设置后仍保留', (tester) async {
    final store = _FakePreferenceStore();
    final repository = AppSettingsRepository(preferences: store);
    await _pumpView(tester, repository: repository);
    final name = find.byKey(const Key('currentLibraryName'));
    final toggle = find.byKey(const Key('showDirectThumbnails'));
    for (final width in [415.0, 350.0, 295.0, 256.0]) {
      tester.view.physicalSize = Size(width, 960);
      await tester.pump();
      expect(tester.widget<Text>(name).data, '影视库');
      expect(tester.getSize(name).width, greaterThan(38));
      expect(
        tester.getBottomLeft(name).dy,
        lessThan(tester.getTopLeft(find.text('新建…')).dy),
      );
      expect(find.text('切换…').hitTestable(), findsOneWidget);
    }
    expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(store.bools['library.directThumbnails'], isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpView(
      tester,
      repository: AppSettingsRepository(preferences: store),
    );
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(store.bools['library.directThumbnails'], isTrue);
  }, skip: !Platform.isMacOS);

  testWidgets('打开设置页时从偏好读回开关、浏览器与组件路径', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    store.bools['settings.update.auto_check'] = false;
    store.bools['settings.video.fullscreen_on_open'] = true;
    store.strings['settings.download.cookies_source'] = 'browser';
    store.strings['settings.download.cookies_browser'] = 'Chrome';
    store.strings['settings.tool.yt-dlp.path'] = '/opt/custom/yt-dlp';
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    await _pumpView(tester, repository: repository);

    final Switch auto = tester.widget<Switch>(find.byType(Switch).first);
    expect(auto.value, isFalse, reason: '自动检查更新应读回「关」');
    final Switch fullscreen = tester.widget<Switch>(find.byType(Switch).at(1));
    expect(fullscreen.value, isTrue, reason: '打开影片时全屏应读回「开」');

    // 页面里的输入框各自带一个内部 Scrollable，滚动的应是最外层列表。
    await tester.scrollUntilVisible(
      find.text('使用浏览器登录信息'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Chrome'), findsOneWidget);
  });

  testWidgets('开关改动写入偏好键', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    await _pumpView(tester, repository: repository);

    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    expect(store.bools['settings.update.auto_check'], isFalse);

    await tester.tap(find.byType(Switch).at(1));
    await tester.pump();
    expect(store.bools['settings.video.fullscreen_on_open'], isTrue);
  });

  testWidgets('界面语言下拉把选择交给外壳回调', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    UiLanguage? changed;
    await _pumpView(
      tester,
      repository: repository,
      onUiLanguageChanged: (UiLanguage value) => changed = value,
    );

    await tester.tap(find.byType(DropdownButton<UiLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(changed, UiLanguage.english);
  });

  testWidgets('浏览器登录信息写入偏好', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    await _pumpView(tester, repository: repository);

    await tester.scrollUntilVisible(
      find.byType(DropdownButton<String>),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chrome').last);
    await tester.pumpAndSettle();
    expect(store.strings['settings.download.cookies_source'], 'browser');
    expect(store.strings['settings.download.cookies_browser'], 'Chrome');
  });

  testWidgets('组件探测结果写回面板，自定义 ffmpeg 路径按 -version 探测', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    store.strings['settings.tool.ffmpeg.path'] = '/custom/bin/ffmpeg';
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    final _RecordingToolRunner runner = _RecordingToolRunner();
    await _pumpView(tester, repository: repository, toolRunner: runner);

    await tester.scrollUntilVisible(
      find.text('组件'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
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
    expect(find.text('已就绪 · 自定义 · ffmpeg version 8.1.1'), findsOneWidget);
    expect(find.textContaining('未找到 yt-dlp'), findsOneWidget);
    expect(find.text(kToolStatusDetecting), findsNothing);
    expect(runner.ffmpegArguments, <String>['-version']);
  });

  testWidgets('组件自定义路径对话框写入偏好', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    await _pumpView(tester, repository: repository);

    await tester.scrollUntilVisible(
      find.text('重新检测'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('更多').first);
    await tester.pumpAndSettle();
    // 页面背后还有若干输入框，这里只输入对话框里的那一个。
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '/opt/custom/yt-dlp',
    );
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(store.strings['settings.tool.yt-dlp.path'], '/opt/custom/yt-dlp');
  });

  testWidgets('反馈窗口的诊断开关按已保存偏好播种', (WidgetTester tester) async {
    final _FakePreferenceStore store = _FakePreferenceStore();
    store.strings['feedback.endpoint'] = 'https://example.com/api/feedback';
    store.bools['feedback.include_diagnostics'] = false;
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: store,
    );
    await _pumpView(tester, repository: repository);

    await tester.scrollUntilVisible(
      find.text('写反馈'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('写反馈'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 页面自己也有一个同名开关，这里只取对话框里的那个。
    final SwitchListTile toggle = tester.widget<SwitchListTile>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byKey(const Key('feedbackIncludeDiagnostics')),
      ),
    );
    expect(toggle.value, isFalse, reason: '应播种已保存的「不附带诊断信息」');
  });

  testWidgets('版本号读不到时显示「未知」，检查更新直接说明而不拿假版本去比',
      (WidgetTester tester) async {
    final AppSettingsRepository repository = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
    );
    // _pumpView 不传 currentVersion，走默认的空串，等同 PackageInfo 读取失败。
    await _pumpView(tester, repository: repository);

    await tester.scrollUntilVisible(
      find.text('检查更新…'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('当前版本 未知'), findsOneWidget);
    expect(find.textContaining('1.7.5'), findsNothing,
        reason: '不能再出现 Vimpo 原版的版本号');

    await tester.tap(find.text('检查更新…'));
    await tester.pump();
    expect(find.textContaining('无法读取当前版本号'), findsOneWidget);
    expect(find.textContaining('已是最新版本'), findsNothing);
    expect(find.textContaining('发现新版本'), findsNothing);
  });
}
