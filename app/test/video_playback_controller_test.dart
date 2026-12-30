import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_timeline.dart';
import 'package:vsasr_app/src/asr/segment.dart';

void main() {
  test('按流顺序定位音轨，连续切换和换片忽略过期回调', () async {
    final backend = _AudioVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('A.mp4', initialAudioTrackIndex: 1);
    expect(video.audioTrackId, '17');
    expect(video.audioStream?.index, 1);
    final first = Completer<void>();
    backend.selection = first;
    final stale = video.selectAudioTrack('3');
    expect(video.switchingAudio, isTrue);
    backend.selection = null;
    await video.selectAudioTrack('17');
    first.complete();
    await stale;
    expect(video.audioTrackId, '17');
    expect(video.audioStream?.index, 1);
    final delayed = Completer<void>();
    backend.selection = delayed;
    final switching = video.selectAudioTrack('17');
    await video.open('B.mp4', initialAudioTrackIndex: 8);
    delayed.complete();
    await switching;
    expect(video.audioTrackId, isNull);
    expect(video.switchingAudio, isFalse);
    expect(video.audioStream?.index, 0);
  });

  test('连按累加目标，串行合并跳转且忽略滞后位置', () async {
    final backend = _FakeVideoBackend()..pendingSeek = Completer<void>();
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 100));
    backend.emitPosition(const Duration(seconds: 20));
    final first = controller.seek(
      controller.position + const Duration(seconds: 10),
    );
    backend.emitPosition(const Duration(seconds: 21));
    expect(controller.position, const Duration(seconds: 30));
    final second = controller.seek(
      controller.position + const Duration(seconds: 10),
    );
    final third = controller.seek(
      controller.position + const Duration(seconds: 10),
    );
    final fourth = controller.seek(
      controller.position - const Duration(seconds: 10),
    );
    expect(controller.position, const Duration(seconds: 40));
    expect(backend.seeks, [const Duration(seconds: 30)]);
    backend.pendingSeek!.complete();
    await Future.wait([first, second, third, fourth]);
    expect(backend.seeks, [
      const Duration(seconds: 30),
      const Duration(seconds: 40),
    ]);
    backend.emitPosition(const Duration(seconds: 30));
    expect(controller.position, const Duration(seconds: 40));
    backend.emitPosition(const Duration(seconds: 40));
    backend.emitPosition(const Duration(seconds: 41));
    expect(controller.position, const Duration(seconds: 41));
  });

  test('暂停音频在采样点附近定位时保留显示时间和连续跳转基准', () async {
    final backend = _FakeVideoBackend();
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/audio.m4a');
    backend.emitDuration(const Duration(minutes: 1));
    const target = Duration(seconds: 15);
    const sampled = Duration(microseconds: 14999937);
    await controller.seek(target);
    backend.emitPosition(target);
    backend.emitPosition(sampled);
    expect(controller.actualPosition, sampled);
    expect(controller.position, target);
    await controller.seek(controller.position - const Duration(seconds: 10));
    expect(backend.lastSeek, const Duration(seconds: 5));
    backend.emitPosition(const Duration(milliseconds: 4960));
    expect(controller.position, controller.actualPosition);
    backend.emitPlaying(true);
    await controller.seek(target);
    backend.emitPosition(sampled);
    expect(controller.position, sampled);
  });

  testWidgets('后端未确认目标时超时恢复真实位置', (tester) async {
    final backend = _FakeVideoBackend();
    final controller = VideoPlaybackController(backend: backend);
    await controller.open('/tmp/movie.mp4');
    backend.emitPosition(const Duration(seconds: 20));
    await controller.seek(const Duration(seconds: 40));
    backend.emitPosition(const Duration(seconds: 21));
    expect(controller.position, const Duration(seconds: 40));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.position, const Duration(seconds: 21));
    controller.dispose();
  });

  test('失败或切换视频后不会留下旧跳转目标', () async {
    final backend = _FakeVideoBackend()..failSeek = true;
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/first.mp4');
    backend.emitPosition(const Duration(seconds: 20));
    await controller.seek(const Duration(seconds: 40));
    expect(controller.position, const Duration(seconds: 20));
    expect(controller.errorText, contains('跳转失败'));
    backend.failSeek = false;
    backend.pendingSeek = Completer<void>();
    final seeking = controller.seek(const Duration(seconds: 40));
    unawaited(controller.seek(const Duration(seconds: 50)));
    await controller.open('/tmp/second.mp4');
    backend.pendingSeek!.complete();
    await seeking;
    expect(backend.seeks.last, const Duration(seconds: 40));
    expect(controller.position, Duration.zero);
  });

  test('播放控制器同步状态、播放暂停和带边界的跳转', () async {
    final _FakeVideoBackend backend = _FakeVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);

    await controller.open('/tmp/movie.mp4');
    expect(controller.filePath, '/tmp/movie.mp4');

    backend.emitDuration(const Duration(seconds: 10));
    backend.emitPosition(const Duration(seconds: 4));
    backend.emitPlaying(true);
    expect(controller.duration, const Duration(seconds: 10));
    expect(controller.position, const Duration(seconds: 4));
    expect(controller.playing, isTrue);

    await controller.playOrPause();
    expect(backend.playOrPauseCalls, 1);
    await controller.pause();
    expect(backend.playOrPauseCalls, 2);
    backend.emitPlaying(false);
    await controller.pause();
    expect(backend.playOrPauseCalls, 2);
    await controller.seek(const Duration(seconds: 99));
    expect(backend.lastSeek, const Duration(seconds: 10));
    await controller.setRate(1.5);
    expect(controller.rate, 1.5);
    expect(backend.lastRate, 1.5);
  });

  test('字幕时间轴在段首包含、段尾切换', () {
    const List<Segment> segments = <Segment>[
      Segment(text: '第一句', start: 0, end: 1, index: 0),
      Segment(text: '第二句', start: 1, end: 2, index: 1),
    ];

    expect(
      activeSegment(segments, const Duration(milliseconds: 500))?.text,
      '第一句',
    );
    expect(activeSegment(segments, const Duration(seconds: 1))?.text, '第二句');
    expect(activeSegment(segments, const Duration(seconds: 2)), isNull);
  });

  test('关闭期间打开操作完成后不访问已销毁的控制器', () async {
    final _FakeVideoBackend backend = _FakeVideoBackend()
      ..pendingOpen = Completer<void>();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    final Future<void> opening = controller.open('/tmp/movie.mp4');
    controller.dispose();
    backend.pendingOpen!.complete();
    await opening;
  });

  test('即使位置更新被节流，首次进入播放末尾窗口仍会通知监听者', () async {
    final _FakeVideoBackend backend = _FakeVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications++);

    await controller.open('/tmp/movie.mp4');
    backend.emitDuration(const Duration(seconds: 10));
    backend.emitPosition(const Duration(milliseconds: 9700));
    final int beforeEndWindow = notifications;

    backend.emitPosition(const Duration(milliseconds: 9890));

    expect(notifications, beforeEndWindow + 1);
    expect(controller.position, const Duration(milliseconds: 9890));
  });

  test('可枚举、选择并关闭视频内嵌字幕轨', () async {
    final backend = _TrackVideoBackend();
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mkv');
    backend.emitTracks(const <VideoSubtitleTrackInfo>[
      VideoSubtitleTrackInfo(id: '2', title: '日本語', language: 'ja'),
    ]);
    expect(controller.embeddedSubtitleTracks.single.language, 'ja');
    await controller.selectEmbeddedSubtitleTrack('2');
    expect(backend.selectedId, '2');
    expect(controller.selectedEmbeddedSubtitleTrackId, '2');
    await controller.selectEmbeddedSubtitleTrack(null);
    expect(backend.selectedId, isNull);
  });

  test('仅本地暂停选轨且缺少当前句时刷新原帧，不打断播放、用户定位或网络流', () async {
    final backend = _TrackVideoBackend();
    final video = _CaptionController(backend: backend);
    addTearDown(video.dispose);
    const frame = Duration(milliseconds: 2125);
    const duration = Duration(seconds: 96);
    await video.open('/tmp/movie.mkv');
    backend.emitDuration(duration);
    backend.emitPosition(frame);
    await video.selectEmbeddedSubtitleTrack('1');
    expect(backend.seeks, [frame]);
    backend.emitPosition(frame);
    await video.selectEmbeddedSubtitleTrack(null);
    video.cue = '已有台词';
    await video.selectEmbeddedSubtitleTrack('1');
    video.cue = '';
    backend.emitPlaying(true);
    await video.selectEmbeddedSubtitleTrack('2');
    expect(backend.seeks, [frame]);
    backend.emitPlaying(false);
    const target = Duration(seconds: 33);
    await video.seek(target);
    await video.selectEmbeddedSubtitleTrack('1');
    expect(video.position, target);
    backend.emitPosition(target);
    await video.open('https://example.org/movie.mkv');
    backend.emitDuration(duration);
    backend.emitPosition(frame);
    await video.selectEmbeddedSubtitleTrack('1');
    expect(backend.seeks, [frame, target]);
    expect(backend.playOrPauseCalls, 0);
  });

  test('切换影片后，上一部影片的字幕轨切换结果不会覆盖新影片', () async {
    final backend = _TrackVideoBackend();
    final controller = VideoPlaybackController(backend: backend);
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mkv');
    final selection = backend.selection = Completer<void>();
    final pending = controller.selectEmbeddedSubtitleTrack('2');
    await controller.open('/tmp/next.mp4');
    selection.complete();
    await pending;
    expect(controller.selectedEmbeddedSubtitleTrackId, isNull);
    expect(controller.errorText, isNull);
  });

  test('音量：夹取范围、静音与恢复回到静音前的音量', () async {
    final _VolumeVideoBackend backend = _VolumeVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);
    await controller.open('/tmp/movie.mp4');

    expect(controller.volume, 100);
    expect(controller.muted, isFalse);

    await controller.setVolume(60);
    expect(controller.volume, 60);
    expect(backend.lastVolume, 60);

    await controller.toggleMute();
    expect(controller.volume, 0);
    expect(controller.muted, isTrue);
    expect(backend.lastVolume, 0);

    await controller.toggleMute();
    expect(controller.volume, 60);
    expect(backend.lastVolume, 60);

    // 超过上限被夹到 100；低于下限被夹到 0。
    await controller.setVolume(120);
    expect(controller.volume, 100);
    await controller.adjustVolume(-5);
    expect(controller.volume, 95);
    await controller.setVolume(-3);
    expect(controller.volume, 0);

    // 静音状态下直接调大：从 0 往上走，不受「静音前音量」影响。
    await controller.adjustVolume(1);
    expect(controller.volume, 1);
    expect(backend.lastVolume, 1);
  });
}

class _AudioVideoBackend extends _FakeVideoBackend
    implements AudioTrackBackend {
  final _audio = StreamController<Map<String, String>>.broadcast(sync: true);
  Completer<void>? selection;

  @override
  Stream<Map<String, String>> get audioTracks => _audio.stream;
  @override
  Future<void> open(String path) async {
    _audio.add({'3': '中文', '17': '英语'});
  }

  @override
  Future<void> selectAudioTrack(String? id) async {
    await selection?.future;
  }

  @override
  Future<void> dispose() async {
    await _audio.close();
    await super.dispose();
  }
}

class _CaptionController extends VideoPlaybackController {
  _CaptionController({required super.backend});
  String cue = '';

  @override
  String? get embeddedSubtitleText =>
      selectedEmbeddedSubtitleTrackId == null ? null : cue;
}

class _TrackVideoBackend extends _FakeVideoBackend
    implements EmbeddedSubtitleTrackBackend {
  final _tracks = StreamController<List<VideoSubtitleTrackInfo>>.broadcast(
    sync: true,
  );
  String? selectedId;
  Completer<void>? selection;

  @override
  Stream<List<VideoSubtitleTrackInfo>> get embeddedSubtitleTracks =>
      _tracks.stream;

  @override
  Future<void> selectEmbeddedSubtitleTrack(String? id) async {
    await selection?.future;
    selectedId = id;
  }

  void emitTracks(List<VideoSubtitleTrackInfo> tracks) => _tracks.add(tracks);

  @override
  Future<void> dispose() async {
    await _tracks.close();
    await super.dispose();
  }
}

class _FakeVideoBackend implements VideoPlayerBackend {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );

  String? openedPath;
  Duration? lastSeek;
  int playOrPauseCalls = 0;
  double? lastRate;
  Completer<void>? pendingOpen;
  Completer<void>? pendingSeek;
  final List<Duration> seeks = [];
  bool failSeek = false;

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
  Future<void> open(String path) async {
    openedPath = path;
    final Completer<void>? pending = pendingOpen;
    if (pending != null) await pending.future;
  }

  @override
  Future<void> playOrPause() async => playOrPauseCalls++;

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    seeks.add(position);
    if (pendingSeek != null) await pendingSeek!.future;
    if (failSeek) throw StateError('seek failed');
  }

  @override
  Future<void> setRate(double rate) async => lastRate = rate;

  @override
  Future<void> dispose() async {
    await Future.wait<void>(<Future<void>>[
      _positions.close(),
      _durations.close(),
      _playing.close(),
    ]);
  }

  void emitPosition(Duration value) => _positions.add(value);

  void emitDuration(Duration value) => _durations.add(value);

  void emitPlaying(bool value) => _playing.add(value);
}

class _VolumeVideoBackend extends _FakeVideoBackend implements VolumeBackend {
  double? lastVolume;

  @override
  Future<void> setVolume(double volume) async => lastVolume = volume;
}
