import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _FakeVimpoVideoBackend implements VideoPlayerBackend {
  Duration currentPosition = const Duration(seconds: 2);
  bool isPlaying = false;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => Stream<Duration>.value(currentPosition);

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(minutes: 44, seconds: 23));

  @override
  Stream<bool> get playing => Stream<bool>.value(isPlaying);

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async => isPlaying = !isPlaying;

  @override
  Future<void> seek(Duration position) async => currentPosition = position;

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {}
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

    // 点击切换到「精彩片段」Tab
    await tester.tap(find.text('精彩片段'));
    await tester.pumpAndSettle();
    expect(find.text('精彩片段 1'), findsOneWidget);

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
}
