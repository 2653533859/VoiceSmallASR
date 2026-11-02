import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/onboarding_page.dart';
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
    // 第一步没有上一步。
    expect(find.byKey(const Key('onboardingBack')), findsNothing);

    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2 步，共 4 步'), findsOneWidget);
    expect(find.byKey(const Key('onboardingBack')), findsOneWidget);

    // 第二步的「跳过，用到时再下载」也是前进。
    await tester.tap(find.byKey(const Key('onboardingSkipAction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3 步，共 4 步'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboardingBack')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2 步，共 4 步'), findsOneWidget);

    await tester.tap(find.byKey(const Key('onboardingSkipAction')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 4 步，共 4 步'), findsOneWidget);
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
    expect(find.text('欢迎使用本应用'), findsOneWidget);

    // 一路走完。
    for (int step = 0; step < 4; step++) {
      await tester.tap(find.byKey(const Key('onboardingNext')));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('onboardingCard')), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
    expect(preferences.bools['settings.onboarding.done'], isTrue);
  });

  testWidgets('引导页在英文界面下全是英文', (tester) async {
    await tester.pumpWidget(
      AppStringsScope(
        strings: const AppStrings(UiLanguage.english),
        child: MaterialApp(home: OnboardingPage(onFinished: () {})),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome'), findsOneWidget);
    expect(find.textContaining('Step 1 of 4'), findsOneWidget);
    // 第一步不是最后一步，按钮是「继续」
    expect(find.text('Continue'), findsOneWidget);

    // 第二步带「跳过」按钮
    await tester.tap(find.byKey(const Key('onboardingNext')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Step 2 of 4'), findsOneWidget);
    expect(find.text('Skip until needed'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);

    // 最后一步是「开始使用」
    for (int step = 0; step < 2; step++) {
      await tester.tap(find.byKey(const Key('onboardingNext')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Get started'), findsOneWidget);

    for (final String zh in <String>[
      '欢迎使用本应用',
      '上一步',
      '开始使用',
      '继续',
      '跳过，用到时再下载',
    ]) {
      expect(find.text(zh), findsNothing, reason: '$zh 还在英文界面里');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('引导已完成时直接进主界面', (tester) async {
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
    expect(find.text('欢迎使用本应用'), findsNothing);
  });
}
