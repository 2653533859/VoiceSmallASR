import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/subtitles/subtitle_editor_page.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

void main() {
  const TranscriptionResult result = TranscriptionResult(
    duration: 3.0,
    segments: <Segment>[
      Segment(text: '第一句', start: 0.0, end: 1.0),
      Segment(text: '第二句', start: 1.0, end: 2.0),
    ],
  );

  testWidgets('编辑文本后可以撤销、重做并保存', (WidgetTester tester) async {
    TranscriptionResult? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(
          initialResult: result,
          onSave: (TranscriptionResult value) => saved = value,
        ),
      ),
    );

    await tester.enterText(find.byKey(const Key('subtitleText_0')), '改好的句子');
    await tester.enterText(find.byKey(const Key('subtitleSpeaker_0')), '主持人');
    await tester.tap(find.byKey(const Key('subtitleApply_0')));
    await tester.pump();
    expect(find.text('改好的句子'), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitleUndo')));
    await tester.pump();
    expect(find.text('第一句'), findsOneWidget);
    await tester.tap(find.byKey(const Key('subtitleRedo')));
    await tester.pump();
    expect(find.text('改好的句子'), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitleSave')));
    await tester.pumpAndSettle();
    expect(saved?.segments.first.text, '改好的句子');
    expect(saved?.segments.first.speaker, '主持人');
  });

  testWidgets('编辑器可以通过播放器定位到字幕开始位置', (WidgetTester tester) async {
    final _FakeVideoBackend backend = _FakeVideoBackend();
    final VideoPlaybackController player = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(player.dispose);
    await player.open('test.mp4');

    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(
          initialResult: result,
          player: player,
          onSave: (_) {},
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('subtitleSeek_1')));
    await tester.pump();
    expect(backend.lastSeek, const Duration(seconds: 1));
    // 测试后端不报告跳转位置，让控制器的确认超时完成。
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('编辑器支持合并和拆分入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    await tester.tap(find.byKey(const Key('subtitleMerge_0')));
    await tester.pump();
    expect(find.byKey(const Key('subtitleText_1')), findsNothing);
    expect(find.text('第一句 第二句'), findsOneWidget);

    await tester.tap(find.byKey(const Key('subtitleUndo')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('subtitleSplit_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('subtitleSplitConfirm')));
    await tester.pump();
    expect(find.byKey(const Key('subtitleText_1')), findsOneWidget);
  });

  testWidgets('编辑器支持批量偏移字幕时间', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    await tester.tap(find.byKey(const Key('subtitleOffset')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('subtitleOffsetSeconds')),
      '0.5',
    );
    await tester.tap(find.byKey(const Key('subtitleOffsetConfirm')));
    await tester.pump();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('subtitleStart_0')))
          .controller
          ?.text,
      '0.500',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('subtitleEnd_1')))
          .controller
          ?.text,
      '2.500',
    );
  });

  testWidgets('编辑器支持按锚点整体校时', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    await tester.tap(find.byKey(const Key('subtitleAnchorAlign')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('subtitleAnchorTime')), '0.5');
    await tester.tap(find.byKey(const Key('subtitleAnchorConfirm')));
    await tester.pump();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('subtitleStart_0')))
          .controller
          ?.text,
      '0.500',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('subtitleStart_1')))
          .controller
          ?.text,
      '1.500',
    );
    expect(find.byKey(const Key('subtitleUndo')), findsOneWidget);
  });

  testWidgets('编辑器支持搜索替换字幕文本', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    await tester.tap(find.byKey(const Key('subtitleReplace')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('subtitleReplaceQuery')), '句');
    await tester.enterText(find.byKey(const Key('subtitleReplaceWith')), '段');
    await tester.tap(find.byKey(const Key('subtitleReplaceConfirm')));
    await tester.pump();

    expect(find.text('第一段'), findsOneWidget);
    expect(find.text('第二段'), findsOneWidget);
  });

  testWidgets('编辑器支持检查阅读速度', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    await tester.tap(find.byKey(const Key('subtitleReadingSpeed')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('subtitleMaxCharactersPerSecond')),
      '2',
    );
    await tester.tap(find.byKey(const Key('subtitleReadingSpeedConfirm')));
    await tester.pumpAndSettle();

    expect(find.text('发现 2 条字幕阅读过快'), findsOneWidget);
    expect(find.text('第 1 条：3.0 字/秒'), findsOneWidget);
  });

  testWidgets('窄窗口下编辑工具栏不会横向溢出', (WidgetTester tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 640));
    await tester.pumpWidget(
      MaterialApp(
        home: SubtitleEditorPage(initialResult: result, onSave: (_) {}),
      ),
    );

    expect(find.byKey(const Key('subtitleReadingSpeed')), findsOneWidget);
    expect(find.byKey(const Key('subtitleSave')), findsOneWidget);
  });

  testWidgets('字幕校对页在英文界面下全是英文', (WidgetTester tester) async {
    await tester.pumpWidget(
      AppStringsScope(
        strings: const AppStrings(UiLanguage.english),
        child: MaterialApp(
          home: SubtitleEditorPage(
            initialResult: result,
            onSave: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Subtitle proofreading'), findsOneWidget);
    expect(find.text('Line 1'), findsOneWidget);
    expect(find.text('Line 2'), findsOneWidget);
    expect(find.text('2 lines'), findsOneWidget);
    expect(find.text('Subtitle text'), findsNWidgets(2));
    expect(find.text('Speaker label (optional)'), findsNWidgets(2));
    expect(find.text('Start (s)'), findsNWidgets(2));
    expect(find.text('Done'), findsOneWidget);

    // 控制器产出的约束报错也跟着语言走
    await tester.enterText(find.byKey(const Key('subtitleText_0')), '');
    await tester.tap(find.byKey(const Key('subtitleApply_0')));
    await tester.pump();
    expect(find.text('Subtitle text cannot be empty'), findsOneWidget);

    for (final String zh in <String>[
      '字幕校对',
      '字幕文本',
      '第 1 条',
      '说话人标签（可选）',
      '完成',
    ]) {
      expect(find.text(zh), findsNothing, reason: '$zh 还在英文界面里');
    }

    // 对话框标题也走查表（弹窗在 Navigator 之上，靠 AppStringsScope 罩住 MaterialApp）
    await tester.tap(find.byKey(const Key('subtitleOffset')));
    await tester.pumpAndSettle();
    expect(find.text('Shift all subtitle times'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _FakeVideoBackend implements VideoPlayerBackend {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );
  Duration? lastSeek;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) => Stack(
    children: <Widget>[
      const SizedBox.expand(),
      if (overlayBuilder != null)
        Positioned.fill(child: overlayBuilder(() async {})),
    ],
  );

  @override
  Stream<Duration> get position => _positions.stream;

  @override
  Stream<Duration> get duration => _durations.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async => lastSeek = position;

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await Future.wait<void>(<Future<void>>[
      _positions.close(),
      _durations.close(),
      _playing.close(),
    ]);
  }
}
