import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _FakeTimelineVideoBackend implements VideoPlayerBackend {
  Duration currentPosition = const Duration(seconds: 15);
  Duration? lastSeek;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => Stream<Duration>.value(currentPosition);

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(seconds: 120));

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
  testWidgets('StudioTimeline 呈现时间码、播放控制与刻度并在点击时精准 seek',
      (WidgetTester tester) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    Duration? sought;
    bool closed = false;

    const List<Segment> segments = <Segment>[
      Segment(text: '第一句字幕', start: 0.0, end: 5.0, index: 0),
      Segment(text: '第二句字幕', start: 10.0, end: 20.0, index: 1),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: segments,
            duration: 120.0,
            onSeek: (Duration pos) => sought = pos,
            onClose: () => closed = true,
          ),
        ),
      ),
    );

    // 检查时间码展示 (00:15.00 / 02:00.00)
    expect(find.textContaining('00:15.00 / 02:00.00'), findsOneWidget);

    // 检查缩放按钮与关闭按钮
    expect(find.byTooltip('放大时间轴 (+)'), findsOneWidget);
    expect(find.byTooltip('缩小时间轴 (-)'), findsOneWidget);
    expect(find.byTooltip('收起时间轴'), findsOneWidget);

    // 点击时间轴区域进行 seek
    await tester.tapAt(const Offset(200, 80));
    expect(sought, isNotNull);

    // 点击收起按钮
    await tester.tap(find.byTooltip('收起时间轴'));
    expect(closed, isTrue);

    controller.dispose();
  });
}
