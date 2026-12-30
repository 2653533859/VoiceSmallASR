import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/onboarding_page.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

import 'support/fake_asr.dart';

/// 测试里不能真的起 media_kit，播放器后端一律用这个空壳。
class _StubVideoBackend implements VideoPlayerBackend {
  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => const Stream<Duration>.empty();

  @override
  Stream<Duration> get duration => const Stream<Duration>.empty();

  @override
  Stream<bool> get playing => const Stream<bool>.empty();

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {}
}

VideoPlaybackController _video() => VideoPlaybackController(
  backend: _StubVideoBackend(),
);

/// 主界面外壳要用到完整的控制器，但一切都不碰真模型与真 isolate。
TranscribeController _controller(String modelRoot) => TranscribeController(
  decoder: FakeDecoder(),
  models: ModelManager(root: modelRoot),
  launch:
      ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async => FakeTranscriber(language: config.language),
);

class _FakePreferenceStore implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<bool?> readBool(String key) async => bools[key];

  @override
  Future<int?> readInt(String key) async => null;

  @override
  Future<double?> readDouble(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async => strings[key] =
      value;

  @override
  Future<void> writeBool(String key, bool value) async => bools[key] = value;

  @override
  Future<void> writeInt(String key, int value) async {}

  @override
  Future<void> writeDouble(String key, double value) async {}
}

void main() {
  testWidgets('四步引导可以前进后退，最后一步是「开始使用」', (tester) async {
    bool finished = false;
    await tester.pumpWidget(
      MaterialApp(home: OnboardingPage(onFinished: () => finished = true)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('onboardingStepIndicator')), findsOneWidget);
    expect(find.textContaining('第 1 步，共 4 步'), findsOneWidget);
    expect(find.byKey(const Key('onboardingTitle-0')), findsOneWidget);
    expect(find.text('直接播放'), findsOneWidget);
    expect(find.textContaining('无需先导入影视库或下载模型'), findsOneWidget);
    // 第一步没有上一步。
    expect(find.byKey(const Key('onboardingBack')), findsNothing);

    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2 步，共 4 步'), findsOneWidget);
    expect(find.text('本地 AI 字幕'), findsOneWidget);
    expect(find.textContaining('本机离线识别'), findsOneWidget);
    expect(find.byKey(const Key('onboardingBack')), findsOneWidget);

    // 第二步的「跳过，用到时再下载」也是前进。
    await tester.tap(find.byKey(const Key('onboardingSkipAction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3 步，共 4 步'), findsOneWidget);
    expect(find.text('字幕翻译'), findsOneWidget);
    expect(find.textContaining('字幕文本会发送给你选择的服务'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboardingBack')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2 步，共 4 步'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboardingSkipAction')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 4 步，共 4 步'), findsOneWidget);
    expect(find.text('影视库与工作室'), findsOneWidget);
    expect(find.text('开始使用'), findsOneWidget);
    expect(finished, isFalse);

    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
  });

  testWidgets('首次启动先引导，走完不再出现且写入完成标记', (tester) async {
    // 侧栏在窄窗口（<840）会自动收起，本用例用宽窗口验证主界面侧栏。
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final Directory root = Directory.systemTemp.createTempSync('vsasr_onboard');
    addTearDown(() => root.deleteSync(recursive: true));
    writeFakeModel(root.path);
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: preferences,
    );
    final TranscribeController controller = _controller(root.path);
    addTearDown(controller.shutdown);

    // 测试环境的系统语言是 en_US，UiLanguage.system 会解析成英文界面；
    // 固定成中文，与产品默认的中文首启流程保持一致。
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(
      VsasrApp(
        controller: controller,
        video: _video(),
        settings: settings,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    // 引导挡在主界面前面。
    expect(find.byKey(const Key('onboardingCard')), findsOneWidget);
    expect(find.text('欢迎使用 VoiceSmallASR'), findsOneWidget);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'VoiceSmallASR · 本地 AI 字幕播放器',
    );

    if (Platform.isMacOS) {
      expect(find.text('直接打开影片也会在本机缓存识别字幕'), findsOneWidget);
      await tester.tap(find.byKey(const Key('onboardingNext')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboardingCaptionGuide')), findsOneWidget);
      expect(find.textContaining('缓存识别字幕和片段标记'), findsOneWidget);
      expect(find.textContaining('字幕文本会发送'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboardingCaptionGuide')), findsNothing);
      expect(preferences.bools['settings.onboarding.done'], isNull);
      await tester.tap(find.byKey(const Key('playerQuickOpenLibrary')));
      await tester.pumpAndSettle();
    } else {
      for (int step = 0; step < 4; step++) {
        await tester.tap(find.byKey(const Key('onboardingNext')));
        await tester.pumpAndSettle();
      }
    }
    expect(find.byKey(const Key('onboardingCard')), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
    expect(preferences.bools['settings.onboarding.done'], isTrue);
  });

  testWidgets('Mac 首启从一页字幕说明可直接打开文件，紧凑英文窗口也能操作', (tester) async {
    tester.view.physicalSize = const Size(415, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opened = 0;
    await tester.pumpWidget(
      AppStringsScope(
        strings: const AppStrings(UiLanguage.english),
        child: MaterialApp(
          home: OnboardingPage(
            onOpenFile: () => opened++,
            onOpenUrl: () => fail('不应打开网址'),
            onFinished: () => fail('不应跳过播放'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    final action = find.byKey(const Key('onboardingGuideOpen'));
    expect(action.hitTestable(), findsOneWidget);
    expect(find.textContaining('without importing'), findsWidgets);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isMacOS);

  testWidgets('首启支持打开快捷键，点浏览片库可跳过教程', (tester) async {
    tester.view.physicalSize = const Size(480, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingPage(
          onOpenFile: () => actions.add('file'),
          onOpenUrl: () => actions.add('url'),
          onFinished: () => actions.add('library'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(
      find.byKey(const Key('playerQuickOpenLibrary')).hitTestable(),
    );
    expect(actions, ['file', 'url', 'library']);
  });

  testWidgets('欢迎页直接回车打开文件，Tab 后回车打开网址', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: OnboardingPage(
        onOpenFile: () => actions.add('file'),
        onOpenUrl: () => actions.add('url'),
        onFinished: () => actions.add('library'),
      ),
    ));
    await tester.pumpAndSettle();
    for (final label in ['打开文件播放', '打开网址']) {
      expect(
        tester.getSemantics(find.text(label)),
        isSemantics(isButton: true, label: label, hasTapAction: true),
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(actions, ['file', 'url']);
  });

  testWidgets('首启挂接文件菜单，网址命令不重叠，取消后回车可重开', (tester) async {
    const channel = MethodChannel('vsasr/file_menu');
    final messenger = tester.binding.defaultBinaryMessenger;
    final root = Directory.systemTemp.createTempSync('vsasr_open_url');
    addTearDown(() => root.deleteSync(recursive: true));
    var attached = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'attach') attached++;
      if (call.method == 'hasOpenFiles') return false;
      if (call.method == 'takeOpenFiles') return <String>[];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final controller = _controller(root.path);
    addTearDown(controller.shutdown);
    await tester.pumpWidget(
      VsasrApp(
        controller: controller,
        video: _video(),
        settings: AppSettingsRepository(preferences: _FakePreferenceStore()),
      ),
    );
    await tester.pumpAndSettle();
    expect(attached, 1);
    Future<void> command() => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('command', 'file.stream'),
      ),
      null,
    );
    await command();
    await command();
    final input = find.byKey(const Key('videoStreamUrl'));
    for (var i = 0; i < 40 && input.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    await command();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, '打开网址');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }, skip: !Platform.isMacOS);

  testWidgets('首启可以直接输入网址，取消后回到播放器首页', (tester) async {
    final root = Directory.systemTemp.createTempSync('vsasr_launch');
    addTearDown(() => root.deleteSync(recursive: true));
    final prefs = _FakePreferenceStore();
    final controller = _controller(root.path);
    addTearDown(controller.shutdown);
    await tester.pumpWidget(
      VsasrApp(
        controller: controller,
        video: _video(),
        settings: AppSettingsRepository(preferences: prefs),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('playerQuickOpenLocal')), findsOneWidget);
    final open = find.byKey(const Key('playerQuickOpenStream'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    // 主窗口先完成异步模型检查和 Finder 文件交接。
    final input = find.byKey(const Key('videoStreamUrl'));
    for (var i = 0; i < 30 && input.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboardingCard')), findsNothing);
    expect(input, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(find.byKey(const Key('playerQuickOpenLocal')), findsOneWidget);
    expect(prefs.bools['settings.onboarding.done'], isTrue);
  });

  testWidgets('引导页在英文界面下全是英文', (tester) async {
    // 在紧凑窗口下检查较长的英文标题、正文和按钮。
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppStringsScope(
        strings: const AppStrings(UiLanguage.english),
        child: MaterialApp(home: OnboardingPage(onFinished: () {})),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to VoiceSmallASR'), findsOneWidget);
    expect(find.text('Play a file'), findsOneWidget);
    expect(find.textContaining('Open a local video'), findsOneWidget);
    expect(find.textContaining('Step 1 of 4'), findsOneWidget);
    // 第一步不是最后一步，按钮是「继续」
    expect(find.text('Continue'), findsOneWidget);

    // 第二步带「跳过」按钮
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 2 of 4'), findsOneWidget);
    expect(find.text('On-device AI subtitles'), findsOneWidget);
    expect(find.textContaining('transcribe offline'), findsOneWidget);
    expect(find.text('Skip until needed'), findsOneWidget);
    expect(find.text('Back').hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('onboardingSkipAction')).hitTestable(),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.text('Subtitle translation'), findsOneWidget);
    expect(find.textContaining('sends subtitle text'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.text('Library and Studio'), findsOneWidget);
    expect(find.textContaining('keep generated subtitles'), findsOneWidget);
    expect(find.text('Get started').hitTestable(), findsOneWidget);

    for (final String zh in <String>[
      '欢迎使用 VoiceSmallASR',
      '上一步',
      '开始使用',
      '继续',
      '跳过，用到时再下载',
    ]) {
      expect(find.text(zh), findsNothing, reason: '$zh 还在英文界面里');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('小窗滚动说明时底部按钮固定，换步后从顶部开始', (tester) async {
    tester.view.physicalSize = const Size(480, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: OnboardingPage(onFinished: () {})),
    );
    await tester.pumpAndSettle();

    final next = find.byKey(const Key('onboardingNext'));
    final welcome = find.byKey(const Key('onboardingWelcome'));
    final buttonPosition = tester.getTopLeft(next);
    final initialTop = tester.getTopLeft(welcome).dy;
    await tester.drag(
      find.byKey(const Key('onboardingContent-0')),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(welcome).dy, lessThan(initialTop));
    expect(tester.getTopLeft(next), buttonPosition);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('本地 AI 字幕'), findsOneWidget);
    expect(tester.getTopLeft(welcome).dy, initialTop);
    expect(next.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Finder 冷启动跳过本次引导，热打开等待对话框关闭并保留文件顺序', (tester) async {
    const channel = MethodChannel('vsasr/file_menu');
    final messenger = tester.binding.defaultBinaryMessenger;
    final root = Directory.systemTemp.createTempSync('vsasr_open_files');
    addTearDown(() => root.deleteSync(recursive: true));
    final preferences = _FakePreferenceStore();
    final controller = _controller(root.path);
    addTearDown(controller.shutdown);
    final video = _video();
    final batches = [
      ['/tmp/A 1.mp4', '/tmp/横屏.MKV', '/tmp/A 1.mp4'],
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hasOpenFiles') return batches.isNotEmpty;
      if (call.method == 'takeOpenFiles') {
        return batches.isEmpty ? <String>[] : batches.removeAt(0);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      VsasrApp(
        controller: controller,
        video: video,
        settings: AppSettingsRepository(preferences: preferences),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 20 && video.filePath == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboardingCard')), findsNothing);
    expect(preferences.bools['settings.onboarding.done'], isNull);
    expect(video.filePath, '/tmp/A 1.mp4');
    final player = find.byType(VimpoPlayerView);
    expect(
      tester.widget<VimpoPlayerView>(player).playlist.map((e) => e.mediaPath),
      ['/tmp/A 1.mp4', '/tmp/横屏.MKV'],
    );
    final context = tester.element(player);
    final dialog = showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('待确认')),
    );
    await tester.pumpAndSettle();
    batches.add(['/tmp/第二次打开.mov']);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('filesAvailable')),
      null,
    );
    await tester.pump();
    expect(video.filePath, '/tmp/A 1.mp4');
    expect(batches, hasLength(1));
    Navigator.of(tester.element(find.text('待确认'))).pop();
    await tester.pumpAndSettle();
    await dialog;
    expect(video.filePath, '/tmp/第二次打开.mov');
    expect(batches, isEmpty);
    expect(controller.filePath, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isMacOS);

  testWidgets('引导已完成时直接进主界面', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    final Directory root = Directory.systemTemp.createTempSync('vsasr_onboard');
    addTearDown(() => root.deleteSync(recursive: true));
    writeFakeModel(root.path);
    final _FakePreferenceStore preferences = _FakePreferenceStore();
    preferences.bools['settings.onboarding.done'] = true;
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: preferences,
    );
    final TranscribeController controller = _controller(root.path);
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      VsasrApp(
        controller: controller,
        video: _video(),
        settings: settings,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('onboardingCard')), findsNothing);
    expect(find.byKey(const Key('onboardingWelcome')), findsNothing);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'VoiceSmallASR · Media Player with On-Device AI Subtitles',
    );
  });
}
