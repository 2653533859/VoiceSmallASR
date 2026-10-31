import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _RecordingBackend implements VideoPlayerBackend {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );

  String? openedPath;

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
  Future<void> open(String path) async => openedPath = path;

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {}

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

void main() {
  test('本地路径不算网络来源', () {
    expect(isNetworkMediaSource(null), isFalse);
    expect(isNetworkMediaSource(''), isFalse);
    expect(isNetworkMediaSource('/Users/parado/a b.mp4'), isFalse);
    expect(isNetworkMediaSource(r'C:\Videos\a.mp4'), isFalse);
    expect(isNetworkMediaSource('file:///Users/parado/a.mp4'), isFalse);
    // 只认 http/https，其它协议一律当本地，避免拿去 File() 时判断反了。
    expect(isNetworkMediaSource('ftp://host/a.mp4'), isFalse);
  });

  test('http(s) 地址算网络来源，协议大小写不敏感', () {
    expect(isNetworkMediaSource('https://cdn.test/a.m3u8'), isTrue);
    expect(isNetworkMediaSource('http://cdn.test/a.mp4'), isTrue);
    expect(isNetworkMediaSource('HTTPS://cdn.test/a.mp4'), isTrue);
  });

  test('转 URI：本地路径转义，网络地址原样透传', () {
    final String local = mediaSourceToUri('/Users/parado/a b.mp4');
    expect(local, startsWith('file://'));
    expect(local, isNot(contains(' ')));

    // 查询串与锚点必须保留，否则 HLS 的鉴权地址会被改坏。
    const String url = 'https://cdn.test/live.m3u8?token=abc#t=10';
    expect(mediaSourceToUri(url), url);
  });

  test('展示名：本地取文件名，网络取末段或主机名', () {
    expect(mediaSourceLabel('/Users/parado/a.mp4'), 'a.mp4');
    expect(mediaSourceLabel('https://cdn.test/path/to/live.m3u8'), 'live.m3u8');
    expect(mediaSourceLabel('https://cdn.test/'), 'cdn.test');
  });

  testWidgets('控制器能区分网络串流与本地文件', (tester) async {
    final _RecordingBackend backend = _RecordingBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.dispose);

    expect(controller.isRemote, isFalse);

    await controller.open('https://cdn.test/live.m3u8');
    expect(backend.openedPath, 'https://cdn.test/live.m3u8');
    expect(controller.filePath, 'https://cdn.test/live.m3u8');
    expect(controller.isRemote, isTrue);

    await controller.open('/Users/parado/a.mp4');
    expect(controller.isRemote, isFalse);
  });
}
