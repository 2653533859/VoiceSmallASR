import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 会把全屏句柄回传给播放器的假后端：真实 media_kit 在 overlay 构建时回传，
/// 这里照做，并记下句柄被调用了几次。
class _OverlayBackend implements VideoPlayerBackend {
  int fullscreenToggles = 0;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) => Stack(
        children: <Widget>[
          const SizedBox.expand(),
          if (overlayBuilder != null)
            Positioned.fill(
              child: overlayBuilder(() async => fullscreenToggles++),
            ),
        ],
      );

  @override
  Stream<Duration> get position =>
      Stream<Duration>.value(const Duration(seconds: 1));

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(minutes: 3));

  @override
  Stream<bool> get playing => Stream<bool>.value(false);

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {}
}

Future<void> _pumpPlayer(
  WidgetTester tester, {
  required VideoPlaybackController controller,
  required Future<bool> Function(String mediaPath)? shouldFullscreenOnOpen,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VimpoPlayerView(
          controller: controller,
          videoTitle: 'movie.mp4',
          shouldFullscreenOnOpen: shouldFullscreenOnOpen,
        ),
      ),
    ),
  );
  // 第一帧回传全屏句柄，随后外层的决定落地，再一帧执行切换。
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('外层点头时新媒体打开即进全屏，已在全屏就不再切',
      (WidgetTester tester) async {
    final _OverlayBackend backend = _OverlayBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    final List<String> asked = <String>[];

    await _pumpPlayer(
      tester,
      controller: controller,
      shouldFullscreenOnOpen: (String path) async {
        asked.add(path);
        return true;
      },
    );

    expect(asked, <String>['/tmp/movie.mp4']);
    expect(backend.fullscreenToggles, 1);

    // 换媒体会再问一次；此时已经在全屏里，不会把全屏切掉。
    await controller.open('/tmp/other.mp4');
    await tester.pump();
    await tester.pump();
    expect(asked, <String>['/tmp/movie.mp4', '/tmp/other.mp4']);
    expect(backend.fullscreenToggles, 1);
  });

  testWidgets('外层拒绝或没接回调时不自动进全屏', (WidgetTester tester) async {
    final _OverlayBackend backend = _OverlayBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');

    await _pumpPlayer(
      tester,
      controller: controller,
      shouldFullscreenOnOpen: (String _) async => false,
    );
    expect(backend.fullscreenToggles, 0);

    await tester.pumpWidget(const SizedBox());
    await _pumpPlayer(
      tester,
      controller: controller,
      shouldFullscreenOnOpen: null,
    );
    expect(backend.fullscreenToggles, 0);
  });

  testWidgets('只有声音的文件不进全屏，也不问外层', (WidgetTester tester) async {
    final _OverlayBackend backend = _OverlayBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/podcast.m4a');
    final List<String> asked = <String>[];

    await _pumpPlayer(
      tester,
      controller: controller,
      shouldFullscreenOnOpen: (String path) async {
        asked.add(path);
        return true;
      },
    );

    // 音频模式会在右侧抽屉里铺「画面来源条」，它在 340 宽的抽屉里必须放得下。
    expect(tester.takeException(), isNull);

    expect(asked, isEmpty);
    expect(backend.fullscreenToggles, 0);
  });
}
