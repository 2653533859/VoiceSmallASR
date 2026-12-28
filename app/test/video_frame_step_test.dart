import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 替身后端：记录暂停/跳转调用，并按需报告帧率。
class _FakeBackend implements VideoPlayerBackend, FrameRateBackend {
  _FakeBackend({this.fps});

  final double? fps;
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );
  final List<Duration> seeks = <Duration>[];
  int playOrPauseCalls = 0;
  int probeCalls = 0;
  bool isPlaying = false;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => _positions.stream;

  @override
  Stream<Duration> get duration => _durations.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    isPlaying = !isPlaying;
    _playing.add(isPlaying);
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    _positions.add(position);
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<double?> probeFrameRate() async {
    probeCalls++;
    return fps;
  }

  @override
  Future<void> dispose() async {
    await Future.wait<void>(<Future<void>>[
      _positions.close(),
      _durations.close(),
      _playing.close(),
    ]);
  }

  void emitDuration(Duration value) => _durations.add(value);

  void emitPosition(Duration value) => _positions.add(value);

  void emitPlaying(bool value) {
    isPlaying = value;
    _playing.add(value);
  }
}

void main() {
  test('播放中连按只暂停、探测一次，正反步数合并到正确帧', () async {
    final backend = _FakeBackend(fps: 24);
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('film.mp4');
    backend.emitDuration(const Duration(hours: 3));
    backend.emitPosition(const Duration(hours: 2));
    backend.emitPlaying(true);
    await Future.wait([
      controller.stepFrames(1),
      controller.stepFrames(1),
      controller.stepFrames(-1),
      controller.stepFrames(2),
    ]);
    expect(backend.playOrPauseCalls, 1);
    expect(backend.probeCalls, 1);
    expect(backend.seeks.single, const Duration(hours: 2, milliseconds: 125));
    expect(controller.playing, isFalse);
  });

  test('音频按 10 毫秒微调，新的显式跳转优先于未完成的逐帧请求', () async {
    final backend = _FakeBackend(fps: 50);
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('sound.wav');
    backend.emitDuration(const Duration(seconds: 20));
    backend.emitPosition(const Duration(seconds: 1));
    await controller.stepFrames(-1);
    expect(backend.seeks.single, const Duration(milliseconds: 990));
    expect(backend.probeCalls, 0);
    final pending = controller.stepFrames(1);
    await controller.seek(const Duration(seconds: 4));
    await pending;
    expect(backend.seeks.last, const Duration(seconds: 4));
  });

  test('逐帧步进先暂停，再按后端报告的帧率跳转', () async {
    final _FakeBackend backend = _FakeBackend(fps: 25);
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 100));
    backend.emitPosition(const Duration(seconds: 10));
    backend.emitPlaying(true);

    await controller.stepFrames(1);

    expect(backend.playOrPauseCalls, 1, reason: '播放中步进必须先暂停');
    expect(controller.frameRate, 25);
    expect(backend.seeks, <Duration>[
      const Duration(seconds: 10, milliseconds: 40),
    ]);

    await controller.stepFrames(-1);
    expect(backend.probeCalls, 1, reason: '同一媒体的帧率只问一次');
    expect(backend.seeks.last, const Duration(seconds: 10));
    expect(backend.playOrPauseCalls, 1, reason: '已暂停就不再切换播放状态');
  });

  test('后端报不出帧率时退回默认帧率且不报错', () async {
    final _FakeBackend backend = _FakeBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 100));
    backend.emitPosition(const Duration(seconds: 10));

    await controller.stepFrames(1);

    expect(controller.frameRate, isNull);
    expect(backend.playOrPauseCalls, 0, reason: '没在播放就不该碰播放状态');
    // 30fps 下 10s 不在 33333µs 的帧网格上，期望值直接问同一个 stepper，
    // 断言的是「用了默认帧率」而不是某个具体的取整结果。
    expect(
      backend.seeks.single,
      const FrameStepper().step(
        current: const Duration(seconds: 10),
        frames: 1,
      ),
    );
  });

  test('换媒体后帧率重新探测', () async {
    final _FakeBackend backend = _FakeBackend(fps: 24);
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/a.mp4');
    backend.emitDuration(const Duration(seconds: 100));
    await controller.stepFrames(1);
    expect(controller.frameRate, 24);

    await controller.open('/tmp/b.mp4');
    expect(controller.frameRate, isNull, reason: '换媒体必须清掉旧帧率');
    backend.emitDuration(const Duration(seconds: 100));
    await controller.stepFrames(1);
    expect(backend.probeCalls, 2);
  });
}
