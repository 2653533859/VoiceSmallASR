import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';
import 'package:vsasr_app/src/ui/player/player_timeline_section.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _FakeBackend implements VideoPlayerBackend {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );

  final List<Duration> seeks = <Duration>[];

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.shrink();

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
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await _positions.close();
    await _durations.close();
    await _playing.close();
  }

  void emitDuration(Duration value) => _durations.add(value);

  void emitPosition(Duration value) => _positions.add(value);
}

class _FakeLoader implements FrameLoader {
  _FakeLoader(this.meta);

  final FrameSetMeta? meta;
  int calls = 0;
  String? lastDirectory;
  Duration? lastDuration;

  @override
  Future<FrameSetMeta?> load({
    required String itemDirectory,
    required String videoPath,
    required Duration duration,
  }) async {
    calls++;
    lastDirectory = itemDirectory;
    lastDuration = duration;
    return meta;
  }
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('没有资料库目录时显示占位，逐帧仍可用', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));
    await tester.pump();

    await tester.pumpWidget(_host(PlayerTimelineSection(controller: controller)));

    expect(find.text('还没有缩略图帧'), findsOneWidget);

    await tester.tap(find.byTooltip('下一帧'));
    await tester.pump();
    // 默认 30fps，一帧约 33ms
    expect(backend.seeks.single.inMilliseconds, closeTo(33, 1));
    // 让控制器的 seek 沉降定时器走完，否则测试结束时会报 Timer 未清理
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('拿到帧数据后渲染帧轨道', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));

    final _FakeLoader loader = _FakeLoader(
      FrameSetMeta(
        frameCount: 3,
        intervalSeconds: 13.3,
        width: 160,
        sourceFingerprint: 'fp-test',
        generatedAt: DateTime.utc(2026, 10, 29),
      ),
    );

    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          itemDirectory: '/tmp/library/item',
          frameLoader: loader,
        ),
      ),
    );
    await tester.pump();

    expect(loader.calls, 1);
    expect(loader.lastDirectory, '/tmp/library/item');
    expect(loader.lastDuration, const Duration(seconds: 40));
    expect(find.text('还没有缩略图帧'), findsNothing);
    expect(find.byType(Image), findsNWidgets(3));
  });

  testWidgets('取帧失败时给出提示而不是静默空白', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));

    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          itemDirectory: '/tmp/library/item',
          frameLoader: _FakeLoader(null),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('缩略图帧抽取失败，时间线仅有刻度'), findsOneWidget);
    expect(find.text('还没有缩略图帧'), findsOneWidget);
  });

  testWidgets('存为片段把区间交给回调并清空标记', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 60));
    backend.emitPosition(const Duration(seconds: 10));
    await tester.pump();

    final List<LibraryClip> saved = <LibraryClip>[];
    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          onSaveClip: saved.add,
        ),
      ),
    );

    await tester.tap(find.text('入点 —'));
    await tester.pump();
    backend.emitPosition(const Duration(seconds: 20));
    await tester.pump();
    await tester.tap(find.textContaining('出点'));
    await tester.pump();

    expect(find.textContaining('区间'), findsOneWidget);
    await tester.tap(find.text('存为片段'));
    await tester.pump();

    expect(saved.single.start, const Duration(seconds: 10));
    expect(saved.single.end, const Duration(seconds: 20));
    // 标记被清空后按钮文案回到占位
    expect(find.text('入点 —'), findsOneWidget);
  });

  testWidgets('已存片段会画在轨道上', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));
    await tester.pump();

    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          clips: <LibraryClip>[
            const LibraryClip(
              start: Duration(seconds: 4),
              end: Duration(seconds: 12),
            ),
          ],
        ),
      ),
    );

    final FrameTimeline timeline = tester.widget<FrameTimeline>(
      find.byType(FrameTimeline),
    );
    expect(timeline.clips.single.start, const Duration(seconds: 4));
    expect(timeline.duration, const Duration(seconds: 40));
  });

  testWidgets('点片段导出会带上该片段，并提示落地路径', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));
    await tester.pump();

    final List<LibraryClip> exported = <LibraryClip>[];
    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          clips: <LibraryClip>[
            const LibraryClip(
              start: Duration(seconds: 4),
              end: Duration(seconds: 12),
              label: '开场',
            ),
          ],
          onExportClip: (LibraryClip clip) async {
            exported.add(clip);
            return '/tmp/开场 [00-04-00-12].mp4';
          },
        ),
      ),
    );

    expect(find.textContaining('开场'), findsOneWidget);
    await tester.tap(find.byKey(const Key('exportClip-4000')));
    await tester.pump();
    await tester.pump();

    expect(exported.single.start, const Duration(seconds: 4));
    expect(find.textContaining('已导出片段'), findsOneWidget);
  });

  testWidgets('没有导出回调时片段只是只读展示', (tester) async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 40));
    await tester.pump();

    await tester.pumpWidget(
      _host(
        PlayerTimelineSection(
          controller: controller,
          clips: <LibraryClip>[
            const LibraryClip(
              start: Duration(seconds: 4),
              end: Duration(seconds: 12),
            ),
          ],
        ),
      ),
    );

    final InputChip chip = tester.widget<InputChip>(
      find.byKey(const Key('exportClip-4000')),
    );
    expect(chip.onPressed, isNull);
  });
}
