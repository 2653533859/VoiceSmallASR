import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/waveform.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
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
  testWidgets('触控板捏合按累计倍率缩放，时间锚点与平移量稳定', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    addTearDown(controller.dispose);
    await controller.open('film.mp4');
    Duration? time;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const [],
            duration: 120,
            onSeek: (value) => time = value,
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    final point = rect.topLeft + Offset(rect.width * .6, 10);
    final trackpad = await tester.startGesture(
      point,
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomUpdate(point, scale: 1.5);
    await tester.pump();
    await trackpad.panZoomUpdate(point, scale: 2);
    await tester.pump();
    expect(find.text('15 s'), findsOneWidget);
    await trackpad.panZoomEnd();
    await tester.tapAt(point);
    expect(time, const Duration(seconds: 18));
    final pan = await tester.startGesture(
      point,
      kind: PointerDeviceKind.trackpad,
    );
    await pan.panZoomUpdate(point, pan: Offset(-rect.width / 5, 0));
    await pan.panZoomEnd();
    await tester.pump();
    await tester.tapAt(point);
    expect(time, const Duration(seconds: 21));
  });

  testWidgets('精剪拖选、取消、临时解除吸附及已存片段轨道点击', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    addTearDown(controller.dispose);
    await controller.open('film.mp4');
    const clip = LibraryClip(
      start: Duration(seconds: 9),
      end: Duration(seconds: 12),
    );
    LibraryClip? played;
    Duration? time;
    (Duration, Duration)? range;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const [],
            duration: 120,
            clips: const [clip],
            onPlayClip: (value) => played = value,
            onSeek: (value) => time = value,
            onRangeChanged: (a, b) => range = (a, b),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    Offset at(double x) => rect.topLeft + Offset(rect.width * x / 30, 10);
    await tester.tapAt(at(9.1));
    expect(time, clip.start);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.tapAt(at(9.1));
    expect(time, const Duration(milliseconds: 9100));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final cancelled = await tester.startGesture(at(9));
    await cancelled.moveTo(at(12));
    await cancelled.cancel();
    expect(range, isNull);
    final select = await tester.startGesture(at(9.1));
    await select.moveTo(at(11.9));
    await select.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(range, (clip.start, clip.end));
    await tester.tapAt(Offset(at(10).dx, rect.bottom - 8));
    expect(played, same(clip));
  });

  testWidgets('StudioTimeline 呈现时间码、播放控制与刻度并在点击时精准 seek', (
    WidgetTester tester,
  ) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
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

  testWidgets('StudioTimeline 支持波形数据与字幕分段边缘拖拽微调', (WidgetTester tester) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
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
    final TestGesture gesture = await tester.startGesture(
      Offset(targetX, targetY),
    );
    await gesture.moveBy(const Offset(40, 0));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(changedIndex, 0);
    expect(changedStart, 0.0);
    expect(changedEnd, isNotNull);
    expect(changedEnd!, greaterThan(10.0));
    controller.dispose();
  });

  testWidgets('StudioTimeline 支持 I/O 快捷按钮标记入点与出点', (WidgetTester tester) async {
    final _FakeTimelineVideoBackend backend = _FakeTimelineVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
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
    expect(find.text('00:15.00'), findsOneWidget);

    await controller.seek(const Duration(seconds: 18));
    await tester.tap(find.byKey(const Key('timelineMarkOut')));
    await tester.pumpAndSettle();
    expect(outPt, 18.0);
    expect(find.text('00:18.00'), findsOneWidget);

    // 清空选区
    await tester.tap(find.byTooltip('清除选区'));
    await tester.pumpAndSettle();
    expect(inPt, isNull);
    expect(outPt, isNull);

    controller.dispose();
  });

  testWidgets('窄窗缩放以播放头为锚点，点击刻度不会误改字幕', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend()
        ..currentPosition = const Duration(seconds: 85),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    Duration? target;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: StudioTimeline(
              controller: controller,
              duration: 120,
              segments: const [Segment(text: '边界', start: 85, end: 90)],
              onTimingChanged: (_, _, _) => fail('点击刻度不应修改字幕'),
              onSaveClip: () {},
              onSeek: (value) => target = value,
            ),
          ),
        ),
      ),
    );
    final ruler = find.byKey(const Key('studioRuler'));
    final rect = tester.getRect(ruler);
    await tester.tap(find.byTooltip('放大时间轴 (+)'));
    await tester.pump();
    await tester.tapAt(rect.topLeft + Offset(rect.width / 4, 8));
    expect(target, const Duration(seconds: 85));
    await tester.tap(find.byTooltip('显示全片'));
    await tester.pump();
    await tester.tapAt(rect.center);
    expect(target, const Duration(seconds: 60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('两小时全片定位不会吸附到几十秒外的片头或字幕', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    addTearDown(controller.dispose);
    Duration? target;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: StudioTimeline(
              controller: controller,
              duration: 7200,
              segments: const [
                Segment(text: '局部', start: 10, end: 12),
                Segment(text: '中点', start: 3600, end: 3605),
              ],
              onSeek: (value) => target = value,
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    await tester.tapAt(rect.topLeft + Offset(rect.width * 10.3 / 30, 8));
    expect(target, const Duration(seconds: 10));
    await tester.tap(find.byTooltip('显示全片'));
    await tester.pump();
    for (final seconds in [40, 3560, 7160]) {
      await tester.tapAt(rect.topLeft + Offset(rect.width * seconds / 7200, 8));
      expect(target, Duration(seconds: seconds));
    }
  });

  testWidgets('窄窗字幕边缘能微调，接近邻句时才吸附', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    addTearDown(controller.dispose);
    double? end;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 440,
            child: StudioTimeline(
              controller: controller,
              duration: 60,
              segments: const [
                Segment(text: '拖动', start: 13, end: 16),
                Segment(text: '下一句', start: 17, end: 20),
              ],
              onTimingChanged: (_, _, value) => end = value,
              onSeek: (_) {},
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    for (final delta in [.1, .5, .9]) {
      await tester.dragFrom(
        rect.topLeft + Offset(rect.width * 16 / 30, 44),
        Offset(rect.width * delta / 30, 0),
      );
      expect(end, closeTo(delta == .9 ? 17 : 16 + delta, .001));
    }
  });

  testWidgets('选区手柄只修改自身且不能穿过另一端', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    double? start;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const [],
            duration: 120,
            controlled: true,
            inPoint: 10,
            outPoint: 15,
            onInPointChanged: (v) => start = v,
            onOutPointChanged: (_) => fail('不应移动出点'),
            onSeek: (_) {},
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    final drag = await tester.startGesture(
      rect.bottomLeft + Offset(rect.width / 3, -10),
    );
    await drag.moveBy(Offset(rect.width / 30, 0));
    expect(start, closeTo(11, .001));
    await drag.moveBy(Offset(rect.width / 3, 0));
    expect(start, closeTo(11, .001));
    await drag.cancel();
    expect(start, 10);
  });

  testWidgets('自由拖动到出点前不足一毫秒时不会被对齐到同一帧', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    controller.frameRate = 24;
    double? start;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const [],
            duration: 120,
            controlled: true,
            inPoint: 10,
            outPoint: 15,
            onInPointChanged: (v) => start = v,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final drag = await tester.startGesture(
      rect.bottomLeft + Offset(rect.width / 3, -10),
    );
    await drag.moveBy(Offset(rect.width * 4.998 / 30, 0));
    expect(start, closeTo(14.998, .000001));
    await drag.moveBy(Offset(rect.width * .0015 / 30, 0));
    expect(start, closeTo(14.998, .000001));
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  });

  testWidgets('片尾单帧不越界，出点可以微调至毫秒截断的末端', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend()
        ..currentPosition = const Duration(seconds: 120),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    controller.frameRate = 24;
    (Duration, Duration)? range;
    Duration? seek;
    double? end;
    Future<void> mount(double duration) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: StudioTimeline(
              controller: controller,
              segments: const [],
              duration: duration,
              controlled: true,
              onRangeChanged: (a, b) => range = (a, b),
              onSeek: (value) => seek = value,
              inPoint: 119,
              outPoint: 120,
              onOutPointChanged: (v) => end = v,
            ),
          ),
        ),
      ),
    );
    await mount(120);
    await tester.tap(find.byKey(const Key('studioSelectFrame')));
    await tester.pump();
    expect(range!.$1.inMicroseconds, 119958333);
    expect(range!.$2, const Duration(seconds: 120));
    expect(seek, range!.$1);
    await mount(120.041);
    await tester.tap(find.byKey(const Key('studioSelectFrame')));
    await tester.pump();
    expect(range!.$1, const Duration(seconds: 120));
    expect(range!.$2.inMicroseconds, 120041000);
    await tester.tap(find.byKey(const Key('timelineOutMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('出点延后一帧'));
    await tester.pumpAndSettle();
    expect(end, 120.041);
    expect(seek, range!.$2);
  });

  testWidgets('纯音频在窄窗保留 10 毫秒微调和撤销，不提供选视频帧操作', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/audio.m4a');
    addTearDown(controller.dispose);
    Duration? seek;
    double? end;
    var undone = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: StudioTimeline(
              controller: controller,
              segments: const [],
              duration: 120,
              controlled: true,
              inPoint: 10,
              outPoint: 15,
              onSeek: (value) => seek = value,
              onOutPointChanged: (value) => end = value,
              onRangeChanged: (_, _) => fail('不能按视频帧重设音频选区'),
              onUndo: () => undone = true,
            ),
          ),
        ),
      ),
    );
    expect(find.byTooltip('前进 10 毫秒 (])'), findsOneWidget);
    await tester.tap(find.byKey(const Key('studioPrecisionMenu')));
    await tester.pumpAndSettle();
    expect(find.textContaining('选中当前帧'), findsNothing);
    await tester.tap(find.text('撤销时间修改'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    await tester.tap(find.byKey(const Key('timelineOutMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('出点延后10 毫秒'));
    await tester.pumpAndSettle();
    expect(end, 15.01);
    expect(seek, const Duration(milliseconds: 15010));
  });

  testWidgets('字幕偏移只改变轨道显示和预览位置，写回原时间基准', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    double? end;
    Duration? preview;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const [Segment(text: '台词', start: 5, end: 8)],
            duration: 120,
            subtitleOffset: const Duration(seconds: 2),
            onTimingChanged: (_, _, value) => end = value,
            onSeek: (value) => preview = value,
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    await tester.dragFrom(
      rect.topLeft + Offset(rect.width / 3, 44),
      Offset(rect.width / 30, 0),
    );
    expect(end, closeTo(9, .001));
    expect(preview, const Duration(seconds: 11));
  });

  testWidgets('工作室选区循环按钮切换回调', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    bool looped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioTimeline(
            controller: controller,
            segments: const <Segment>[],
            duration: 120,
            inPoint: 10,
            outPoint: 20,
            onSeek: (_) {},
            onLoopSelection: () => looped = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('studioLoopSelection')));
    expect(looped, isTrue);
    expect(find.text('循环预览'), findsOneWidget);
  });

  testWidgets('片头单帧两个手柄都可命中，窄窗口的微调不能穿越另一个端点', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend()..currentPosition = Duration.zero,
    );
    await controller.open('/tmp/test.mp4');
    controller.frameRate = 24;
    addTearDown(controller.dispose);
    Duration? target;
    double? mark;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: StudioTimeline(
              controller: controller,
              duration: 120,
              segments: const [],
              controlled: true,
              inPoint: 0,
              outPoint: 1 / 24,
              onSeek: (value) => target = value,
              onInPointChanged: (_) => fail('不应改动入点'),
              onOutPointChanged: (value) => mark = value,
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(const Key('studioRuler')));
    await tester.tapAt(rect.bottomLeft + const Offset(10, -8));
    expect(target, Duration.zero);
    await tester.tapAt(rect.bottomLeft + const Offset(34, -8));
    expect(target?.inMicroseconds, 41667);
    expect(mark, isNull);
    await tester.tap(find.byKey(const Key('timelineOutMenu')));
    await tester.pumpAndSettle();
    final earlier = tester.widget<PopupMenuItem<int>>(
      find.ancestor(
        of: find.text('出点提前一帧'),
        matching: find.byType(PopupMenuItem<int>),
      ),
    );
    expect(earlier.enabled, isFalse);
    await tester.tap(find.text('出点延后一帧'));
    await tester.pumpAndSettle();
    expect(mark, closeTo(2 / 24, .000001));
    expect(target?.inMicroseconds, 83333);
  });

  testWidgets('工作室完整选区在不同宽度保留预览、循环、保存和入轨操作', (tester) async {
    final controller = VideoPlaybackController(
      backend: _FakeTimelineVideoBackend(),
    );
    await controller.open('/tmp/test.mp4');
    addTearDown(controller.dispose);
    controller.frameRate = 30000 / 1001;
    await tester.binding.setSurfaceSize(const Size(1100, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var inserted = 0;
    for (final width in [
      320.0,
      360.0,
      520.0,
      550.0,
      600.0,
      660.0,
      710.0,
      720.0,
      760.0,
      780.0,
      840.0,
      912.0,
      940.0,
      1080.0,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: StudioTimeline(
                controller: controller,
                segments: const [],
                duration: 7200,
                inPoint: width > 840 ? 3610 : 10,
                outPoint: width > 840 ? 3620 : 20,
                controlled: true,
                onSeek: (_) {},
                onPreviewSelection: () {},
                onLoopSelection: () {},
                onSaveClip: () {},
                onAddToEditor: () => inserted++,
                onToggleSubtitles: () {},
                feedback: width == 520 ? null : '已设出点 01:00:20.000',
                onUndo: () {},
                onRedo: () {},
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: '宽度 $width');
      if (width == 520) {
        expect(find.textContaining('00:15.000  ·  帧  450'), findsOneWidget);
        expect(find.bySemanticsLabel('跳到或微调入点'), findsOneWidget);
      }
      for (final label in [
        '上一帧 ([)',
        '下一帧 (])',
        '放大时间轴 (+)',
        '预览选区',
        '循环预览',
        '保存片段',
        '加入剪辑',
      ]) {
        expect(
          find.bySemanticsLabel(label),
          findsOneWidget,
          reason: '宽度 $width',
        );
      }
      for (final key in [
        'studioPreviewSelection',
        'studioLoopSelection',
        'studioSaveClip',
        'studioAddToEditor',
      ]) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
      }
      final before = inserted;
      await tester.tap(find.byKey(const Key('studioAddToEditor')));
      expect(inserted, before + 1);
    }
  });
}
