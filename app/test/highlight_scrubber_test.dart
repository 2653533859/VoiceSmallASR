import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/player/cinema_scrubber.dart';
import 'package:vsasr_app/src/ui/player/highlight_scrubber.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: SizedBox(width: 400, child: child))),
);

HighlightScrubberPainter _painterOf(WidgetTester tester) {
  final CustomPaint paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(HighlightScrubber),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as HighlightScrubberPainter;
}

void main() {
  testWidgets('影院拖动只在松手时提交，向上精调且取消不跳转', (tester) async {
    final seeks = <Duration>[];
    final dragging = <bool>[];
    await tester.pumpWidget(_host(CinemaScrubber(
      duration: const Duration(seconds: 100),
      position: Duration.zero,
      clips: const [],
      onSeek: seeks.add,
      onPreview: dragging.add,
    )));
    final center = tester.getCenter(find.byType(CinemaScrubber));
    final drag = await tester.startGesture(center);
    await drag.moveBy(const Offset(98, -80));
    await tester.pump();
    expect(find.text('0:00:55'), findsOneWidget);
    expect(seeks, isEmpty);
    await drag.up();
    expect(seeks, [const Duration(seconds: 55)]);
    final cancel = await tester.startGesture(center);
    await cancel.moveBy(const Offset(300, 0));
    await cancel.cancel();
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(dragging, [true, false, true, false]);
    expect(find.byKey(const Key('cinemaPreviewTime')), findsNothing);
  });

  group('HighlightScrubber', () {
    testWidgets('已播放比例按位置换算', (tester) async {
      await tester.pumpWidget(
        _host(
          const HighlightScrubber(
            duration: Duration(seconds: 100),
            position: Duration(seconds: 25),
          ),
        ),
      );
      expect(_painterOf(tester).progress, closeTo(0.25, 0.0001));
    });

    testWidgets('时长未知时比例为 0，且点击不触发定位', (tester) async {
      final List<Duration> seeks = <Duration>[];
      await tester.pumpWidget(
        _host(
          HighlightScrubber(
            duration: Duration.zero,
            position: Duration.zero,
            onSeek: seeks.add,
          ),
        ),
      );
      expect(_painterOf(tester).progress, 0);
      await tester.tapAt(tester.getCenter(find.byType(HighlightScrubber)));
      expect(seeks, isEmpty);
    });

    testWidgets('片段被归一化成区间传给画笔', (tester) async {
      await tester.pumpWidget(
        _host(
          HighlightScrubber(
            duration: const Duration(seconds: 100),
            position: Duration.zero,
            clips: <LibraryClip>[
              const LibraryClip(
                start: Duration(seconds: 10),
                end: Duration(seconds: 30),
              ),
              const LibraryClip(
                start: Duration(seconds: 50),
                end: Duration(seconds: 100),
              ),
            ],
          ),
        ),
      );

      final List<({double start, double end})> bands = _painterOf(tester).clips;
      expect(bands.length, 2);
      expect(bands[0].start, closeTo(0.1, 0.0001));
      expect(bands[0].end, closeTo(0.3, 0.0001));
      expect(bands[1].start, closeTo(0.5, 0.0001));
      expect(bands[1].end, closeTo(1.0, 0.0001));
    });

    testWidgets('点击按比例定位，左右内边距要扣掉', (tester) async {
      final List<Duration> seeks = <Duration>[];
      await tester.pumpWidget(
        _host(
          HighlightScrubber(
            duration: const Duration(seconds: 100),
            position: Duration.zero,
            onSeek: seeks.add,
          ),
        ),
      );

      final Rect rect = tester.getRect(find.byType(HighlightScrubber));
      // 宽度 400，左右各留 24 → 轨道 352
      await tester.tapAt(Offset(rect.left + 24, rect.center.dy));
      expect(seeks.single.inSeconds, 0);

      seeks.clear();
      await tester.tapAt(Offset(rect.center.dx, rect.center.dy));
      expect(seeks.length, 1);
      expect(seeks.single.inSeconds, closeTo(50, 1));
    });

    testWidgets('禁用时不响应点击', (tester) async {
      final List<Duration> seeks = <Duration>[];
      await tester.pumpWidget(
        _host(
          HighlightScrubber(
            duration: const Duration(seconds: 100),
            position: Duration.zero,
            enabled: false,
            onSeek: seeks.add,
          ),
        ),
      );

      await tester.tapAt(tester.getCenter(find.byType(HighlightScrubber)));
      expect(seeks, isEmpty);
    });

    testWidgets('拖动持续更新', (tester) async {
      final List<Duration> seeks = <Duration>[];
      await tester.pumpWidget(
        _host(
          HighlightScrubber(
            duration: const Duration(seconds: 100),
            position: Duration.zero,
            onSeek: seeks.add,
          ),
        ),
      );

      final Rect rect = tester.getRect(find.byType(HighlightScrubber));
      final TestGesture gesture = await tester.startGesture(
        Offset(rect.left + 30, rect.center.dy),
      );
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      await gesture.up();

      expect(seeks.length, greaterThan(1));
      expect(seeks.last, greaterThan(seeks.first));
    });
  });

  group('播放器控件的进度条接入', () {
    testWidgets('注入自定义进度条后不再出现 Slider', (tester) async {
      final _FakeBackend backend = _FakeBackend();
      final VideoPlaybackController controller = VideoPlaybackController(
        backend: backend,
      );
      addTearDown(controller.dispose);
      await controller.open('/tmp/movie.mp4');
      backend.emitDuration(const Duration(seconds: 100));
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => VideoPlaybackControlsScope(
                toggleFullscreen: () async {},
                child: VideoPlaybackControls(
                  controller: controller,
                  hasSubtitles: false,
                  subtitleDisplayMode: VideoSubtitleDisplayMode.off,
                  onSubtitleDisplayModeChanged: (_) {},
                  translationEnabled: false,
                  onTranslationEnabledChanged: (_) {},
                  progressOverride: HighlightScrubber(
                    duration: controller.duration,
                    position: controller.position,
                    onSeek: (Duration target) {
                      controller.seek(target);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(Slider), findsNothing);
      expect(find.byType(HighlightScrubber), findsOneWidget);
    });
  });
}

class _FakeBackend implements VideoPlayerBackend {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );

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
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await _positions.close();
    await _durations.close();
    await _playing.close();
  }

  void emitDuration(Duration value) => _durations.add(value);
}
