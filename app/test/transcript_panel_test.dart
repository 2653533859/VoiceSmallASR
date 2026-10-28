import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/player/transcript_panel.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _FakeVideoBackend implements VideoPlayerBackend {
  Duration currentPosition = Duration.zero;
  Duration? lastSeek;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => Stream<Duration>.value(currentPosition);

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(minutes: 5));

  @override
  Stream<bool> get playing => Stream<bool>.value(false);

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    currentPosition = position;
  }

  @override
  Future<void> setRate(double rate) async {}


  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('TranscriptPanel 呈现说话人、双语行并在点击时跳转 seek', (WidgetTester tester) async {
    final _FakeVideoBackend backend = _FakeVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    const TranscriptionResult testResult = TranscriptionResult(
      segments: <Segment>[
        Segment(
          index: 0,
          start: 0.5,
          end: 2.5,
          text: 'Hello world',
          translation: '你好世界',
          speaker: 'Speaker A',
        ),
        Segment(
          index: 1,
          start: 3.0,
          end: 5.0,
          text: 'Second sentence',
          translation: '第二句话',
          speaker: 'Speaker B',
        ),
      ],
      language: 'en',
    );

    String? renamedOld;
    String? renamedNew;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: TranscriptPanel(
              controller: controller,
              result: testResult,
              displayMode: VideoSubtitleDisplayMode.bilingual,
              onRenameSpeaker: (String oldSpeaker, String newSpeaker) {
                renamedOld = oldSpeaker;
                renamedNew = newSpeaker;
              },
            ),
          ),
        ),
      ),
    );

    expect(find.text('字幕文稿'), findsOneWidget);
    expect(find.text('2 段'), findsOneWidget);
    expect(find.text('Speaker A'), findsOneWidget);
    expect(find.text('Hello world'), findsOneWidget);
    expect(find.text('你好世界'), findsOneWidget);

    // 点击第二段触发 seek
    await tester.tap(find.text('Second sentence'));
    expect(backend.lastSeek?.inMilliseconds, 3000);

    // 点击说话人触发重命名对话框
    await tester.tap(find.text('Speaker A'));
    await tester.pumpAndSettle();
    expect(find.text('重命名说话人'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Alice');
    await tester.tap(find.text('确认修改'));
    await tester.pumpAndSettle();

    expect(renamedOld, 'Speaker A');
    expect(renamedNew, 'Alice');

    controller.dispose();
  });

  testWidgets('TranscriptDrawer 展开与收起带有过渡', (WidgetTester tester) async {
    bool visible = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return Column(
                children: <Widget>[
                  TextButton(
                    onPressed: () => setState(() => visible = !visible),
                    child: const Text('toggle'),
                  ),
                  TranscriptDrawer(
                    visible: visible,
                    child: const Text('drawer_content'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('drawer_content'), findsNothing);

    await tester.tap(find.text('toggle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100)); // halfway in animation
    expect(find.text('drawer_content'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('drawer_content'), findsOneWidget);

    await tester.tap(find.text('toggle'));
    await tester.pumpAndSettle();
    expect(find.text('drawer_content'), findsNothing);
  });
}
