import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/waveform.dart';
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

  testWidgets('StudioTimeline 支持波形数据与字幕分段边缘拖拽微调',
      (WidgetTester tester) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    int? changedIndex;
    double? changedStart;
    double? changedEnd;

    const List<Segment> segments = <Segment>[
      Segment(text: '段落一', start: 0.0, end: 10.0, index: 0),
      Segment(text: '段落二', start: 12.0, end: 20.0, index: 1),
    ];

    final WaveformData wave = WaveformData(
      Float32List.fromList(<double>[0.1, 0.5, 0.8, 0.6, 0.2]),
      120.0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            height: 140,
            child: StudioTimeline(
              controller: controller,
              segments: segments,
              duration: 120.0,
              waveform: wave,
              onSeek: (_) {},
              onTimingChanged: (int idx, double s, double e) {
                changedIndex = idx;
                changedStart = s;
                changedEnd = e;
              },
            ),
          ),
        ),
      ),
    );
    final Finder timelineFinder = find.byType(StudioTimeline);
    final Offset topLeft = tester.getTopLeft(timelineFinder);
    // 视口宽度 600，跨度 30s -> 20 px/s
    // 段落一 end 为 10.0s -> x = 200px
    // 位于 topLeft.dx + 200, topLeft.dy + 36 + 40
    final double targetX = topLeft.dx + 200.0;
    final double targetY = topLeft.dy + 36.0 + 35.0;
    final TestGesture gesture = await tester.startGesture(Offset(targetX, targetY));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(changedIndex, 0);
    expect(changedStart, 0.0);
    expect(changedEnd, isNotNull);
    expect(changedEnd!, greaterThan(10.0));
    controller.dispose();
  });

  testWidgets('StudioTimeline 支持 I/O 快捷按钮标记入点与出点',
      (WidgetTester tester) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    double? inPt;
    double? outPt;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const <Segment>[],
            duration: 100.0,
            onSeek: (_) {},
            onInPointChanged: (double? p) => inPt = p,
            onOutPointChanged: (double? p) => outPt = p,
          ),
        ),
      ),
    );

    // 点击标记入点 (当前位置为 15.0s)
    await tester.tap(find.byKey(const Key('timelineMarkIn')));
    await tester.pumpAndSettle();
    expect(inPt, 15.0);
    expect(find.text('[ I 15.0s'), findsOneWidget);

    // 点击标记出点
    await tester.tap(find.byKey(const Key('timelineMarkOut')));
    await tester.pumpAndSettle();
    expect(outPt, 15.0);
    expect(find.text('15.0s ]'), findsOneWidget);

    // 清空选区
    await tester.tap(find.byTooltip('清除选区'));
    await tester.pumpAndSettle();
    expect(inPt, isNull);
    expect(outPt, isNull);

    controller.dispose();
  });
}
