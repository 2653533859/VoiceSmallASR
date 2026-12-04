import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _FakeVimpoVideoBackend implements VideoPlayerBackend {
  Duration currentPosition = const Duration(seconds: 2);
  bool isPlaying = false;
  int playOrPauseCalls = 0;
  final List<Duration> seeks = <Duration>[];
  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => Stream<Duration>.value(currentPosition);

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(minutes: 44, seconds: 23));

  @override
  Stream<bool> get playing => _playingController.stream;

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    isPlaying = !isPlaying;
    _playingController.add(isPlaying);
  }

  @override
  Future<void> seek(Duration position) async {
    currentPosition = position;
    seeks.add(position);
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await _playingController.close();
  }
}

void main() {
  testWidgets('VimpoPlayerView 渲染标题、模式胶囊、右侧文稿/片段/样式抽屉',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
        Segment(
          text: 'ん遅いよー',
          start: 6.0,
          end: 9.0,
          translation: '嗯 好慢哦ー',
          index: 1,
        ),
      ],
    );
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: 'FC2-PPV-3470313 夏樹的极致情感色彩！-720p',
            sourceLanguage: '日本語',
            targetLanguage: '简体中文',
          ),
        ),
      ),
    );

    // 检查标题与模式胶囊
    expect(find.text('FC2-PPV-3470313 夏樹的极致情感色彩！-720p'), findsOneWidget);
    expect(find.text('影院'), findsOneWidget);
    expect(find.text('工作室'), findsOneWidget);

    // 检查右侧抽屉 3-Tab
    expect(find.text('文稿'), findsOneWidget);
    expect(find.text('精彩片段'), findsOneWidget);
    expect(find.text('字幕样式'), findsOneWidget);

    // 检查文稿内容 (双语行)
    expect(find.text('简体中文 · 日本語'), findsOneWidget);
    expect(find.text('嗯'), findsOneWidget);
    expect(find.text('ん'), findsOneWidget);
    expect(find.text('嗯 好慢哦ー'), findsOneWidget);
    expect(find.text('ん遅いよー'), findsOneWidget);

    // 点击切换到「精彩片段」Tab：未接入 AI 时按钮置灰并给出提示。
    await tester.tap(find.text('精彩片段'));
    await tester.pumpAndSettle();
    expect(find.text('AI 挑精彩片段'), findsOneWidget);
    expect(find.textContaining('未接入 AI 服务'), findsOneWidget);

    // 点击切换到「字幕样式」Tab
    await tester.tap(find.text('字幕样式'));
    await tester.pumpAndSettle();
    expect(find.text('字幕排版图层'), findsOneWidget);
    expect(find.text('原文在上'), findsOneWidget);
    expect(find.text('译文在上'), findsOneWidget);

    // 模式切换：点击「工作室」
    await tester.tap(find.text('工作室'));
    await tester.pumpAndSettle();

    controller.dispose();
  });

  testWidgets('打开网络地址：非法协议被拦下，合法地址交给回调', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    final List<String> opened = <String>[];
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '网络片子',
            controller: controller,
            onOpenNetworkStream: opened.add,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('videoOpenStream')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('videoStreamUrl')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('videoStreamUrl')),
      'ftp://example.com/a.mp4',
    );
    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(find.text('暂不支持 ftp:// 地址'), findsOneWidget);
    expect(opened, isEmpty);

    await tester.enterText(
      find.byKey(const Key('videoStreamUrl')),
      'https://example.com/a.m3u8',
    );
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(opened, <String>['https://example.com/a.m3u8']);
  });

  testWidgets('多轨剪辑入口：注入工程后只在工作室模式出现，点开推入编辑页', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Widget buildView(TimelineEditorController? editor) => MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              videoTitle: '剪辑片子',
              controller: controller,
              editor: editor,
            ),
          ),
        );

    // 注入空工程：任何模式都没有入口，也没有独立的「剪辑」胶囊。
    await tester.pumpWidget(buildView(null));
    expect(find.text('剪辑'), findsNothing);
    expect(find.byKey(const Key('playerOpenEditor')), findsNothing);

    final TimelineEditorController editor = TimelineEditorController(
      exporter: const NoopTimelineExporter(),
    );
    addTearDown(editor.dispose);
    await tester.pumpWidget(buildView(editor));
    await tester.pump();

    // 影院模式不显示入口；切到工作室才出现。
    expect(find.text('剪辑'), findsNothing);
    expect(find.byKey(const Key('playerOpenEditor')), findsNothing);
    await tester.tap(find.text('工作室'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('playerOpenEditor')), findsOneWidget);

    // 点开推入的编辑页自带返回栏，播放器本体还在路由栈里。
    await tester.tap(find.byKey(const Key('playerOpenEditor')));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPage), findsOneWidget);
    expect(find.text('多轨剪辑'), findsOneWidget);

    await tester.tap(find.byKey(const Key('multitrackBackButton')));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPage), findsNothing);
  });

  testWidgets('键盘快捷键：空格播放暂停、方向键与 J/L 快进快退、音量倍速与静音', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '快捷键',
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pump();
    // 先把播放位置推到 100 秒，后续按键断言基于它。
    await controller.seek(const Duration(seconds: 100));

    // 空格：播放 / 暂停。
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(backend.playOrPauseCalls, 1);

    // → +5 秒、← -5 秒。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 105));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 100));

    // L +10 秒、J -10 秒。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 110));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 100));

    // ] 逐帧前进：产生一次新的帧级 seek。
    final int beforeFrames = backend.seeks.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
    await tester.pump();
    expect(backend.seeks.length, greaterThan(beforeFrames));

    // < / > 调播放速度：> 升一档、< 降一档。
    // greater / less 是 Shift+period/comma 的组合逻辑键，模拟时要显式给物理键；
    // 默认模拟平台 android 的 keyCode 表里没有它们，还要按 macOS 语义模拟
    // （macOS 不做 keyCode 映射），否则 KeyEventSimulator 两处断言都会失败。
    await tester.sendKeyEvent(
      LogicalKeyboardKey.greater,
      physicalKey: PhysicalKeyboardKey.period,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 1.25);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.less,
      physicalKey: PhysicalKeyboardKey.comma,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 1.0);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.less,
      physicalKey: PhysicalKeyboardKey.comma,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 0.75);

    // M 静音、再按恢复；↑ 已到顶不出界。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(controller.volume, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(controller.volume, 100);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.volume, 100);

    controller.dispose();
  });

  testWidgets('精彩片段面板：AI 挑片段按钮触发回调、渲染建议并可存为片段',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
        Segment(
          text: 'ん遅いよー',
          start: 6.0,
          end: 9.0,
          translation: '嗯 好慢哦ー',
          index: 1,
        ),
      ],
    );
    final List<Duration> askedDurations = <Duration>[];
    final List<LibraryClip> saved = <LibraryClip>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: '挑片段测试',
            onSaveClip: saved.add,
            onSuggestHighlights: (TranscriptionResult r, Duration d) async {
              askedDurations.add(d);
              expect(r.segments, hasLength(2));
              return const HighlightSuggestions(
                source: 'llm',
                items: <HighlightSuggestion>[
                  HighlightSuggestion(
                    start: Duration(seconds: 10),
                    end: Duration(seconds: 40),
                    score: 0.9,
                    reason: '信息密度最高的一段',
                    title: '高能开场',
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('精彩片段'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI 挑精彩片段'));
    await tester.pumpAndSettle();

    // 回调拿到的是播放器总时长（替身后端 44 分 23 秒），不是稿子时长。
    expect(askedDurations, <Duration>[
      const Duration(minutes: 44, seconds: 23),
    ]);
    expect(find.text('高能开场'), findsOneWidget);
    expect(find.textContaining('信息密度最高'), findsOneWidget);

    // 点建议卡跳到片段起点。
    await tester.tap(find.text('高能开场'));
    await tester.pump();
    expect(backend.currentPosition, const Duration(seconds: 10));

    // 书签按钮把建议存成片段。
    await tester.tap(find.byIcon(CupertinoIcons.bookmark));
    await tester.pump();
    expect(saved, hasLength(1));
    expect(saved.single.label, '高能开场');
    expect(saved.single.start, const Duration(seconds: 10));
    expect(saved.single.end, const Duration(seconds: 40));

    // 点卡片触发过跳转，控制器里还挂着 1 秒的 seek 沉降计时器；
    // 收尾要 dispose 掉，否则测试框架会报「Timer still pending」。
    controller.dispose();
  });

  testWidgets('窄窗口自动收起右侧抽屉，回宽自动恢复，也可手动开合', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    await controller.open('/tmp/test.mp4');

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
      ],
    );
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: '窄窗电影',
            sourceLanguage: '日本語',
            targetLanguage: '简体中文',
          ),
        ),
      ),
    );
    await tester.pump();

    // 窄窗：右侧抽屉自动收起，但开关还在，随时能手动展开。
    expect(find.text('文稿'), findsNothing);
    expect(find.byTooltip('展开侧栏'), findsOneWidget);

    // 回到宽窗口自动恢复抽屉。
    tester.view.physicalSize = const Size(1400, 800);
    await tester.pump();
    await tester.pump();
    expect(find.text('文稿'), findsOneWidget);
    expect(find.byTooltip('收起侧栏'), findsOneWidget);

    // 手动收起 / 展开。
    await tester.tap(find.byTooltip('收起侧栏'));
    await tester.pump();
    expect(find.text('文稿'), findsNothing);
    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pump();
    expect(find.text('文稿'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('键盘 I/O 划入出点、⌘B 存为片段', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final List<LibraryClip> saved = <LibraryClip>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '标记',
            controller: controller,
            onSaveClip: saved.add,
          ),
        ),
      ),
    );
    await tester.pump();

    // I / O 在当前位置打进点与出点，提示里带时间戳。
    await controller.seek(const Duration(seconds: 3));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();
    expect(find.textContaining('已设入点'), findsOneWidget);

    await controller.seek(const Duration(seconds: 9));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump();
    expect(find.textContaining('已设出点'), findsOneWidget);

    // ⌘B 把 3s-9s 的区间存成片段并清空标记。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(saved, hasLength(1));
    expect(saved.single.start, const Duration(seconds: 3));
    expect(saved.single.end, const Duration(seconds: 9));
    expect(find.text('已存为片段'), findsOneWidget);

    // 收尾：让 SnackBar 计时器走完，避免「Timer still pending」。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets('样式面板：译文单独样式开关、译文字号滑杆与恢复跟随',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final List<SubtitleStyle> captured = <SubtitleStyle>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            videoTitle: '样式面板',
            onSubtitleStyleChanged: captured.add,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('字幕样式'));
    await tester.pumpAndSettle();

    // 默认没有译文覆盖：开关关闭、没有译文字号滑杆。
    await tester.scrollUntilVisible(
      find.text('译文单独样式'),
      120.0,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsNothing);

    // 打开开关：把当前值显式化成译文样式，出现译文字号滑杆。
    await tester.tap(find.text('译文单独样式'));
    await tester.pump();
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsOneWidget);
    expect(find.textContaining('译文字号'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 450));
    expect(captured, isNotEmpty);
    expect(captured.last.hasSecondaryOverride, isTrue);
    expect(captured.last.secondaryFontSize, captured.last.fontSize);
    expect(captured.last.secondaryTextColor, captured.last.textColor);

    // 拖动滑杆调整译文字号，保存值与滑杆一致且确实变了。
    final double before = captured.last.secondaryFontSize!;
    await tester.drag(
      find.byKey(const Key('subtitleSecondaryFontSize')),
      const Offset(-60, 0),
    );
    await tester.pump(const Duration(milliseconds: 450));
    final double dragged = tester
        .widget<Slider>(find.byKey(const Key('subtitleSecondaryFontSize')))
        .value;
    expect(dragged, isNot(before));
    expect(captured.last.secondaryFontSize, dragged);

    // 关闭开关：覆盖被清空，滑杆消失，恢复跟随原文。
    await tester.tap(find.text('译文单独样式'));
    await tester.pump();
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsNothing);
    await tester.pump(const Duration(milliseconds: 450));
    expect(captured.last.hasSecondaryOverride, isFalse);

    controller.dispose();
  });

  testWidgets('VimpoPlayerView 支持通过 PlayerSessionController 单参数驱动',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/session_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: '会话驱动测试片',
      result: const TranscriptionResult(
        language: 'en',
        duration: 120.0,
        segments: <Segment>[
          Segment(text: 'Hello session', start: 0.0, end: 2.0, index: 0),
        ],
      ),
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('会话驱动测试片'), findsOneWidget);
    expect(find.text('Hello session'), findsOneWidget);
  });

  testWidgets('无字幕且提供识别回调时，舞台底部展示可关闭的边播边生成字幕提示',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/empty_sub.mp4');

    bool transcribeCalled = false;
    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: '无字幕测试片',
      onTranscribe: () => transcribeCalled = true,
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('stageGenerateSubtitles')), findsOneWidget);
    await tester.tap(find.byKey(const Key('stageGenerateSubtitles')));
    expect(transcribeCalled, isTrue);

    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
  });

  testWidgets('无媒体加载时展示 Apple Glass 开播引导卡片并响应快捷操作',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);

    bool openLocalCalled = false;
    bool backCalled = false;
    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      onOpenLocalFile: () => openLocalCalled = true,
      onBack: () => backCalled = true,
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('准备播放'), findsOneWidget);
    await tester.tap(find.byKey(const Key('playerQuickOpenLocal')));
    expect(openLocalCalled, isTrue);

    await tester.tap(find.byKey(const Key('playerQuickOpenLibrary')));
    expect(backCalled, isTrue);
  });

  testWidgets('IINA 风格：文稿搜索过滤台词、按键触发 OSD 反馈胶囊',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/iina_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: 'IINA 交互测试',
      result: const TranscriptionResult(
        language: 'ja',
        duration: 60.0,
        segments: <Segment>[
          Segment(text: 'おはよう', start: 0.0, end: 2.0, translation: '早上好', index: 0),
          Segment(text: 'おやすみ', start: 3.0, end: 5.0, translation: '晚安', index: 1),
        ],
      ),
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    // 台词搜索过滤
    await tester.enterText(find.byKey(const Key('transcriptSearchField')), '晚安');
    await tester.pumpAndSettle();
    expect(find.text('おやすみ'), findsOneWidget);
    expect(find.text('おはよう'), findsNothing);

    // 清空焦点后按方向键快进触发 OSD 胶囊
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('+5s'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 1200));
  });

  testWidgets('IINA 悬浮控制栏：开始播放 2.5s 后自动隐藏，暂停后恢复显示',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/osc_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: 'OSC 自动隐藏测试',
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    final Finder hudOpacityFinder = find.byKey(const Key('playerOscOpacity'));
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 1.0);

    // 按空格开始播放，2.5 秒后控制栏应自动隐藏。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 0.0);

    // 再次按空格暂停，控制栏恢复显示。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 1.0);
  });
}
