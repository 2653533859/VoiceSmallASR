import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_general_settings_view.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

import 'support/fake_asr.dart';

class _BlockingDecoder implements AudioDecoder {
  _BlockingDecoder(this.waiter);
  final Future<Float32List> waiter;

  @override
  Future<Float32List> decodeFile(String path) => waiter;
}

/// 造一个空闲控制器：本文件不触发解码，只验证界面导航。
TranscribeController _buildIdleController() {
  return TranscribeController(
    decoder: FakeDecoder(),
    models: ModelManager(root: '/tmp/test_models'),
    launch:
        ({
          required AsrConfig config,
          required bool allowDownload,
          required ModelProgress onModelProgress,
        }) async {
          return FakeTranscriber(text: '识别字幕文本');
        },
  );
}

void main() {
  testWidgets('打开媒体后进入 VimpoPlayerView，识别期间保持在放映室不跳回旧界面', (WidgetTester tester) async {
    // 侧栏在窄窗口（<700）会自动收成图标导轨，本用例验证完整侧栏导航，需要宽窗口。
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    writeFakeModel('/tmp/test_models');
    final Completer<Float32List> decoderWait = Completer<Float32List>();
    final _BlockingDecoder decoder = _BlockingDecoder(decoderWait.future);
    final TranscribeController controller = TranscribeController(
      decoder: decoder,
      models: ModelManager(root: '/tmp/test_models'),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async {
        return FakeTranscriber(text: '识别字幕文本');
      },
    );
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          pickFile: () async => '/tmp/sample_movie.mp4',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // 初始状态下应该显示全部影片（WallView）与边栏
    expect(find.text('全部影片'), findsOneWidget);
    expect(find.byType(VimpoSidebar), findsOneWidget);
    expect(find.byType(VimpoPlayerView), findsNothing);
    // 不应有旧款 AppBar
    expect(find.text('文件转写'), findsNothing);

    // 点「添加视频」触发 _openFile
    await tester.tap(find.byKey(const Key('pickAudioFile')));
    await tester.pump();

    // 正在转写中
    expect(controller.busy, isTrue);

    // 此时应当立刻进入现代 VimpoPlayerView，并且显示转写提示，而不是跳回旧款 _Tabs
    expect(find.byType(VimpoPlayerView), findsOneWidget);
    expect(find.text('sample_movie.mp4'), findsWidgets);
    expect(find.textContaining('识别中'), findsOneWidget);
    await tester.tap(find.byTooltip('查看识别进度'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('正在进行离线语音识别'), findsOneWidget);
    expect(find.text('文件转写'), findsNothing);
    expect(find.text('实时字幕'), findsNothing);

    // 影院隐藏片库导航，使用顶栏返回，后台识别继续。
    expect(find.byType(VimpoSidebar), findsNothing);
    await tester.tap(find.byKey(const Key('playerBackButton')));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
    expect(controller.busy, isTrue);

    // 用户点击侧栏「当前播放」，再次无缝切回放映室
    await tester.tap(find.text('当前播放'));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsOneWidget);

    // 完成解码与识别
    decoderWait.complete(Float32List(16000));
    await tester.pumpAndSettle();

    expect(controller.busy, isFalse);
    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pumpAndSettle();
    expect(find.text('识别字幕文本'), findsOneWidget);

    // 点击播放器返回按钮回到影视库
    await tester.tap(find.byTooltip('返回影视库'));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
  });

  testWidgets('窄窗口侧栏收成图标导轨，设置入口仍可达；回宽自动恢复', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    writeFakeModel('/tmp/test_models');
    final TranscribeController controller = _buildIdleController();
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          pickFile: () async => '/tmp/sample_movie.mp4',
          settings: AppSettingsRepository(preferences: _MemoryPrefs()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final Finder sidebarSettingsText = find.descendant(
      of: find.byType(VimpoSidebar),
      matching: find.text('设置'),
    );
    final Finder sidebarSettingsTooltip = find.descendant(
      of: find.byType(VimpoSidebar),
      matching: find.byTooltip('设置'),
    );

    // 侧栏没有消失，只是收成图标导轨：文字条目隐藏、入口带悬浮提示仍在。
    expect(find.byType(VimpoSidebar), findsOneWidget);
    expect(sidebarSettingsText, findsNothing);
    expect(sidebarSettingsTooltip, findsOneWidget);
    expect(find.byTooltip('展开边栏'), findsOneWidget);

    // 设置入口仍然可达：点导轨上的「设置」直接进入设置中心。
    await tester.tap(sidebarSettingsTooltip);
    await tester.pumpAndSettle();
    expect(find.byType(VimpoGeneralSettingsView), findsOneWidget);

    // 回到宽窗口自动恢复完整侧栏。
    tester.view.physicalSize = const Size(1000, 800);
    await tester.pump();
    await tester.pump();
    expect(sidebarSettingsText, findsAtLeastNWidgets(1));
    expect(find.byTooltip('收起边栏'), findsOneWidget);
  });

  testWidgets('宽窗口可手动收起与展开侧栏', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    writeFakeModel('/tmp/test_models');
    final TranscribeController controller = _buildIdleController();
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          pickFile: () async => '/tmp/sample_movie.mp4',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final Finder sidebarSettingsText = find.descendant(
      of: find.byType(VimpoSidebar),
      matching: find.text('设置'),
    );
    final Finder sidebarSettingsTooltip = find.descendant(
      of: find.byType(VimpoSidebar),
      matching: find.byTooltip('设置'),
    );

    expect(sidebarSettingsText, findsAtLeastNWidgets(1));
    expect(find.byTooltip('收起边栏'), findsOneWidget);

    // 手动收起：变成图标导轨，入口还在。
    await tester.tap(find.byTooltip('收起边栏'));
    await tester.pump();
    expect(sidebarSettingsText, findsNothing);
    expect(sidebarSettingsTooltip, findsOneWidget);
    expect(find.byTooltip('展开边栏'), findsOneWidget);

    // 再展开：恢复完整侧栏。
    await tester.tap(find.byTooltip('展开边栏'));
    await tester.pump();
    expect(sidebarSettingsText, findsAtLeastNWidgets(1));
    expect(find.byTooltip('收起边栏'), findsOneWidget);
  });
}

class _MemoryPrefs implements PreferenceStore {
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
