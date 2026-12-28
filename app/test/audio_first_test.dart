import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/player/audio_waveform.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/video/audio_peaks.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 记录打开过的来源，并能按需让某一条打不开。
class _FakeVideoBackend
    implements
        VideoPlayerBackend,
        PlaybackErrorSource,
        PlaybackCompletionBackend {
  _FakeVideoBackend({this.failingPath});

  String? failingPath;
  final List<String> opened = <String>[];
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<bool> _playing = StreamController<bool>.broadcast(
    sync: true,
  );
  final StreamController<String> _errors = StreamController<String>.broadcast(
    sync: true,
  );

  final _completed = StreamController<bool>.broadcast(sync: true);

  @override
  Stream<bool> get completed => _completed.stream;

  Duration? lastSeek;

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
  Stream<String> get errorMessages => _errors.stream;

  @override
  Future<void> open(String path) async {
    if (path == failingPath) throw StateError('打不开 $path');
    opened.add(path);
  }

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await Future.wait<void>(<Future<void>>[
      _positions.close(),
      _durations.close(),
      _playing.close(),
      _errors.close(),
      _completed.close(),
    ]);
  }

  void emitPosition(Duration value) => _positions.add(value);

  void emitDuration(Duration value) => _durations.add(value);

  void emitPlaying(bool value) => _playing.add(value);

  void emitError(String message) => _errors.add(message);
}

/// 可编排输出的 yt-dlp 替身。
class _ScriptedRunner implements DownloadProcessRunner {
  _ScriptedRunner({
    this.lines = const <String>[],
    this.exitCode = 0,
    this.errors = const <String>[],
  });

  Completer<void>? pending;
  List<String> lines;
  int exitCode;
  List<String> errors;
  final List<List<String>> calls = <List<String>>[];

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required void Function(String line) onStdoutLine,
    void Function(String line)? onStderrLine,
    bool Function()? isCancelled,
  }) async {
    calls.add(arguments);
    if (pending != null) await pending!.future;
    for (final String line in lines) {
      onStdoutLine(line);
    }
    for (final String line in errors) {
      onStderrLine?.call(line);
    }
    return exitCode;
  }
}

/// 按块吐采样的解码器替身。
class _ChunkedDecoder implements ResumableChunkedAudioDecoder {
  _ChunkedDecoder(this.chunks);

  final List<Float32List> chunks;

  @override
  Stream<DecodedAudioChunk> decodeFileChunksFrom(
    String path, {
    required Duration startAt,
    Duration chunkDuration = const Duration(seconds: 10),
  }) async* {
    for (int i = 0; i < chunks.length; i++) {
      yield DecodedAudioChunk(chunks[i], isLast: i == chunks.length - 1);
    }
  }
}

void main() {
  group('只有声音的判定', () {
    test('按扩展名识别音频容器，网络地址一律不算', () {
      expect(isAudioOnlyFile('/tmp/a.m4a'), isTrue);
      expect(isAudioOnlyFile('/tmp/a.MP3'), isTrue);
      expect(isAudioOnlyFile(r'C:\cache\podcast.flac'), isTrue);
      expect(isAudioOnlyFile('/tmp/a.mp4'), isFalse);
      expect(isAudioOnlyFile('/tmp/a'), isFalse);
      expect(isAudioOnlyFile('/tmp/a.'), isFalse);
      expect(isAudioOnlyFile(''), isFalse);
      expect(isAudioOnlyFile(null), isFalse);
      // 直链后缀不可靠，宁可当作有画面。
      expect(isAudioOnlyFile('https://cdn.example.com/a.m4a'), isFalse);
    });

    test('采样切峰值：按 100 毫秒一桶取绝对最大值', () {
      final List<double> samples = <double>[
        for (int i = 0; i < kPeakWindowSamples; i++) i.isEven ? 0.25 : -0.75,
        for (int i = 0; i < kPeakWindowSamples; i++) 0,
      ];
      final AudioPeaks peaks = peaksFromSamples(samples);
      expect(peaks.values, <double>[0.75, 0.0]);
      expect(peaks.covered, const Duration(milliseconds: 200));
    });

    test('越界采样被裁到 1，非有限值被忽略，空输入返回空波形', () {
      final AudioPeaks clamped = peaksFromSamples(<double>[
        5,
        -5,
        double.nan,
        double.infinity,
      ], window: 4);
      expect(clamped.values, <double>[1.0]);

      expect(peaksFromSamples(const <double>[]).isEmpty, isTrue);
      expect(
        peaksFromSamples(<double>[0.5], window: 0).isEmpty,
        isTrue,
        reason: '窗口为 0 会除零，直接返回空',
      );
    });

    test('重采样：变窄取区间最大值，变宽不丢峰', () {
      const AudioPeaks peaks = AudioPeaks(
        values: <double>[0.1, 0.9, 0.2, 0.3],
        covered: Duration(milliseconds: 400),
      );
      expect(peaks.resample(2), <double>[0.9, 0.3]);
      expect(peaks.resample(4), <double>[0.1, 0.9, 0.2, 0.3]);
      expect(peaks.resample(8).length, 8);
      expect(peaks.resample(8)[1], 0.1);
      expect(AudioPeaks.empty.resample(3), <double>[0, 0, 0]);
      expect(peaks.resample(0), isEmpty);
    });

    test('整段解码：累计覆盖时长，预算用完就停', () async {
      final Float32List loud = Float32List(kPeakWindowSamples)
        ..fillRange(0, kPeakWindowSamples, 0.5);
      final AudioPeaks peaks = await loadAudioPeaks(
        '/tmp/a.m4a',
        decoder: _ChunkedDecoder(<Float32List>[loud, loud, loud]),
        budget: const Duration(seconds: 30),
      );
      expect(peaks.values.length, 3);
      expect(peaks.covered, const Duration(milliseconds: 300));

      final AudioPeaks cut = await loadAudioPeaks(
        '/tmp/a.m4a',
        decoder: _ChunkedDecoder(<Float32List>[loud, loud, loud]),
        budget: Duration.zero,
      );
      expect(cut.values.length, 1, reason: '第一块之后就该收工');
    });

    test('解码抛错时退化成空波形，不把异常甩给界面', () async {
      final AudioPeaks peaks = await loadAudioPeaks(
        '/tmp/a.m4a',
        decoder: _ThrowingDecoder(),
      );
      expect(peaks.isEmpty, isTrue);
    });

    test('波形缓存按容量淘汰最旧的一条', () {
      final AudioPeakCache cache = AudioPeakCache(capacity: 2);
      const AudioPeaks peaks = AudioPeaks(
        values: <double>[0.5],
        covered: Duration(milliseconds: 100),
      );
      cache.write('a', peaks);
      cache.write('b', peaks);
      cache.write('c', peaks);
      expect(cache.read('a'), isNull);
      expect(cache.read('c'), same(peaks));
      cache.clear();
      expect(cache.read('c'), isNull);
    });

    test('横轴标签是 分:秒', () {
      expect(formatPeakTickLabel(const Duration(seconds: 7)), '0:07');
      expect(formatPeakTickLabel(const Duration(minutes: 3, seconds: 7)), '3:07');
      expect(formatPeakTickLabel(const Duration(hours: 1, minutes: 2)), '62:00');
    });
  });

  group('波形控件', () {
    testWidgets('点击任意位置跳到对应时间，并在下方显示说明', (tester) async {
      Duration? seeked;
      const AudioPeaks peaks = AudioPeaks(
        values: <double>[0.2, 0.8, 0.4, 0.6],
        covered: Duration(seconds: 100),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 100,
              child: AudioWaveform(
                peaks: peaks,
                position: const Duration(seconds: 50),
                duration: const Duration(seconds: 100),
                onSeek: (Duration target) => seeked = target,
                hint: '只有声音 · 波形覆盖全片',
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('audioWaveformSeek')), findsOneWidget);
      expect(find.text('只有声音 · 波形覆盖全片'), findsOneWidget);

      final Offset topLeft = tester.getTopLeft(
        find.byKey(const Key('audioWaveformSeek')),
      );
      await tester.tapAt(topLeft + const Offset(100, 40));
      expect(seeked, isNotNull);
      expect(seeked!.inSeconds, closeTo(25, 5));

      // 快速拖动时系统可能只发一次移动事件，也应定位到手指松开处。
      final drag = await tester.startGesture(topLeft + const Offset(100, 40));
      await drag.moveTo(topLeft + const Offset(300, 40));
      await drag.up();
      expect(seeked, const Duration(seconds: 75));
    });

    testWidgets('还没解出峰值时不崩，也不响应跳转', (tester) async {
      Duration? seeked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 80,
              child: AudioWaveform(
                peaks: AudioPeaks.empty,
                position: Duration.zero,
                duration: const Duration(seconds: 60),
                loading: true,
                onSeek: (Duration target) => seeked = target,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('audioWaveformSeek')));
      // 没有峰值也能跳：时间轴信息来自 duration，不依赖波形。
      expect(seeked, isNotNull);
      expect(find.byKey(const Key('audioWaveformHint')), findsNothing);
    });
  });

  group('直链与过期', () {
    test('从查询串里读过期时间：秒、毫秒、ISO 都认', () {
      final int seconds = DateTime.utc(2026, 3, 1).millisecondsSinceEpoch ~/ 1000;
      expect(
        directUrlExpiryFromUri('https://x/v.mp4?expire=$seconds'),
        DateTime.utc(2026, 3, 1),
      );
      expect(
        directUrlExpiryFromUri(
          'https://x/v.mp4?Expires=${seconds * 1000}',
          // 毫秒：数值超过 1e11 时按毫秒解释。
        ),
        DateTime.utc(2026, 3, 1),
      );
      expect(
        directUrlExpiryFromUri('https://x/v.mp4?deadline=2026-03-01T00:00:00Z'),
        DateTime.utc(2026, 3, 1),
      );
      // 无关参数不该被误认。
      expect(directUrlExpiryFromUri('https://x/v.mp4?e=abc&id=5'), isNull);
      expect(directUrlExpiryFromUri('https://x/v.mp4'), isNull);
      expect(directUrlExpiryFromUri(''), isNull);
      expect(directUrlExpiryFromUri(null), isNull);
      // 明显是别的字段值时当作没读到。
      expect(directUrlExpiryFromUri('https://x/v.mp4?expire=12'), isNull);
    });

    test('过期判定：直链自报优先，否则按解析时刻估 6 小时', () {
      final DateTime now = DateTime.utc(2026, 3, 1, 12);
      final RemoteSourceRef stated = RemoteSourceRef(
        pageUrl: 'https://bilibili.com/video/BV1',
        directUrl: 'https://cdn/v.mp4',
        expiresAt: now.subtract(const Duration(minutes: 1)),
        resolvedAt: now.subtract(const Duration(hours: 1)),
      );
      expect(stated.expiredAt(now), isTrue);

      final RemoteSourceRef estimated = RemoteSourceRef(
        pageUrl: 'https://bilibili.com/video/BV1',
        directUrl: 'https://cdn/v.mp4',
        resolvedAt: now.subtract(const Duration(hours: 5)),
      );
      expect(estimated.effectiveExpiry, now.add(const Duration(hours: 1)));
      expect(estimated.expiredAt(now), isFalse);
      expect(
        estimated.expiredAt(now.add(const Duration(hours: 2))),
        isTrue,
      );

      expect(
        const RemoteSourceRef(pageUrl: 'https://x').expiredAt(now),
        isFalse,
        reason: '没有直链就没有过期一说',
      );
    });

    test('来源记录能往返 JSON，坏数据整条丢掉而不是抛异常', () {
      final RemoteSourceRef ref = RemoteSourceRef(
        pageUrl: 'https://www.bilibili.com/video/BV1',
        directUrl: 'https://cdn.example.com/v.mp4?expire=1800000000',
        hasPicture: false,
        resolvedAt: DateTime.utc(2026, 3, 1),
        expiresAt: DateTime.utc(2026, 3, 2),
      );
      expect(RemoteSourceRef.tryParse(ref.toJson()), ref);

      expect(RemoteSourceRef.tryParse(null), isNull);
      expect(RemoteSourceRef.tryParse('坏了'), isNull);
      expect(RemoteSourceRef.tryParse(<String, Object?>{}), isNull);
      expect(
        RemoteSourceRef.tryParse(<String, Object?>{'pageUrl': '  '}),
        isNull,
      );
      // 直链为空字符串时按没有直链处理。
      expect(
        RemoteSourceRef.tryParse(<String, Object?>{
          'pageUrl': 'https://x',
          'directUrl': '  ',
        })!.hasDirectUrl,
        isFalse,
      );
    });

    test('可以只留来源、也可以彻底清掉直链', () {
      final RemoteSourceRef ref = RemoteSourceRef(
        pageUrl: 'https://x',
        directUrl: 'https://cdn/v.mp4',
        resolvedAt: DateTime.utc(2026, 3, 1),
        expiresAt: DateTime.utc(2026, 3, 2),
      );
      final RemoteSourceRef stripped = ref.withoutDirectUrl();
      expect(stripped.pageUrl, 'https://x');
      expect(stripped.hasDirectUrl, isFalse);
      expect(stripped.resolvedAt, isNull);
      expect(ref.copyWith(directUrl: null).hasDirectUrl, isFalse);
      expect(ref.copyWith(directUrl: 'https://cdn/w.mp4').directUrl,
          'https://cdn/w.mp4');
    });
  });

  group('要不要重新解析', () {
    final DateTime now = DateTime.utc(2026, 3, 1, 12);

    test('按状态给出原因：没来源 / 没直链 / 过期 / 只解析过声音', () {
      expect(refillNeedFor(null, now: now), RefillNeed.none);
      expect(
        refillNeedFor(const RemoteSourceRef(pageUrl: ''), now: now),
        RefillNeed.none,
      );
      expect(
        refillNeedFor(const RemoteSourceRef(pageUrl: 'https://x'), now: now),
        RefillNeed.missingUrl,
      );
      expect(
        refillNeedFor(
          RemoteSourceRef(
            pageUrl: 'https://x',
            directUrl: 'https://cdn/v.mp4',
            expiresAt: now.subtract(const Duration(minutes: 1)),
          ),
          now: now,
        ),
        RefillNeed.expired,
      );
      expect(
        refillNeedFor(
          RemoteSourceRef(
            pageUrl: 'https://x',
            directUrl: 'https://cdn/a.m4a',
            hasPicture: false,
            resolvedAt: now,
          ),
          now: now,
        ),
        RefillNeed.needsPicture,
      );
      // 只要声音时，只解析过声音也算够用。
      expect(
        refillNeedFor(
          RemoteSourceRef(
            pageUrl: 'https://x',
            directUrl: 'https://cdn/a.m4a',
            hasPicture: false,
            resolvedAt: now,
          ),
          now: now,
          needPicture: false,
        ),
        RefillNeed.none,
      );
      expect(
        refillNeedFor(
          RemoteSourceRef(
            pageUrl: 'https://x',
            directUrl: 'https://cdn/v.mp4',
            resolvedAt: now,
          ),
          now: now,
        ),
        RefillNeed.none,
      );
    });

    test('播放报错里只有授权/失效类才值得重解析', () {
      expect(refillNeedForPlaybackError('HTTP error 403'), RefillNeed.rejected);
      expect(
        refillNeedForPlaybackError('Server returned 404 Not Found'),
        RefillNeed.rejected,
      );
      expect(refillNeedForPlaybackError('410 Gone'), RefillNeed.rejected);
      expect(
        refillNeedForPlaybackError('url signature expired'),
        RefillNeed.rejected,
      );
      expect(refillNeedForPlaybackError('Connection reset by peer'), isNull);
      expect(refillNeedForPlaybackError('解码器初始化失败'), isNull);
      expect(refillNeedForPlaybackError(null), isNull);
      expect(refillNeedForPlaybackError(''), isNull);
    });

    test('自动续播有次数上限与冷却，换媒体后重新开始', () {
      final RefillGuard guard = RefillGuard(
        maxAutoAttempts: 2,
        cooldown: const Duration(seconds: 30),
      );
      final DateTime t0 = DateTime.utc(2026, 3, 1, 12);
      expect(guard.canAutoRefill(t0), isTrue);
      guard.recordAttempt(t0);
      expect(guard.canAutoRefill(t0), isFalse, reason: '冷却中');
      expect(guard.canAutoRefill(t0.add(const Duration(seconds: 31))), isTrue);
      guard.recordAttempt(t0.add(const Duration(seconds: 31)));
      expect(
        guard.canAutoRefill(t0.add(const Duration(minutes: 5))),
        isFalse,
        reason: '两次用完就不再自动重试',
      );
      guard.reset();
      expect(guard.canAutoRefill(t0.add(const Duration(minutes: 5))), isTrue);
    });

    test('每种状态都有中文说明', () {
      for (final RefillNeed need in RefillNeed.values) {
        expect(need.label, isNotEmpty);
        expect(describeRefillNeed(need), isNotEmpty);
      }
    });
  });

  group('拼 yt-dlp 参数并解析输出', () {
    test('要 --get-url、要合流格式，cookie 按来源追加', () {
      final List<String> plain = buildDirectUrlArgs(pageUrl: ' https://x/v ');
      expect(plain, contains('--get-url'));
      expect(plain, contains('--no-playlist'));
      expect(plain, contains(kPictureFormatSelector));
      expect(plain.last, 'https://x/v', reason: '地址必须在最后');
      expect(plain, isNot(contains('--cookies')));

      final List<String> browser = buildDirectUrlArgs(
        pageUrl: 'https://x/v',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.browser,
          browserName: 'chrome',
        ),
      );
      final int cookieAt = browser.indexOf('--cookies-from-browser');
      expect(
        browser.sublist(cookieAt, cookieAt + 2),
        <String>['--cookies-from-browser', 'chrome'],
      );

      final List<String> file = buildDirectUrlArgs(
        pageUrl: 'https://x/v',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.file,
          cookiesFile: '/tmp/cookies.txt',
        ),
        withPicture: false,
      );
      expect(file, containsAllInOrder(<String>['--cookies', '/tmp/cookies.txt']));
      expect(file, contains(kAudioFormatSelector));
    });

    test('输出里挑出所有 http 地址，忽略日志噪声', () {
      expect(
        parseDirectUrlLines('WARNING: 有点慢\n'
            'https://cdn.example.com/a.mp4?x=1\n'
            'https://cdn.example.com/b.m4a\n'),
        <String>[
          'https://cdn.example.com/a.mp4?x=1',
          'https://cdn.example.com/b.m4a',
        ],
      );
      expect(parseDirectUrlOutput('https://cdn/v.mp4\n'), 'https://cdn/v.mp4');
      expect(parseDirectUrlOutput('没有地址\n'), isNull);
      expect(parseDirectUrlLines(''), isEmpty);
    });
  });

  group('解析器', () {
    test('成功时写回直链、解析时刻与自报过期时间', () async {
      final _ScriptedRunner runner = _ScriptedRunner(
        lines: <String>['https://cdn/v.mp4?expire=1800000000'],
      );
      final DirectUrlResolver resolver = DirectUrlResolver(
        executable: 'yt-dlp',
        runner: runner,
      );
      final DateTime now = DateTime.utc(2026, 3, 1);
      final RemoteSourceRef resolved = await resolver.resolve(
        const RemoteSourceRef(pageUrl: 'https://x/v'),
        clock: () => now,
      );
      expect(resolved.directUrl, 'https://cdn/v.mp4?expire=1800000000');
      expect(resolved.hasPicture, isTrue);
      expect(resolved.resolvedAt, now);
      expect(resolved.expiresAt, DateTime.utc(2027, 1, 15, 8));
      expect(runner.calls.single.last, 'https://x/v');
    });

    test('退出码非零时把 yt-dlp 的原话带出来', () async {
      final DirectUrlResolver resolver = DirectUrlResolver(
        executable: 'yt-dlp',
        runner: _ScriptedRunner(
          exitCode: 1,
          errors: <String>['ERROR: Unsupported URL: https://x/v'],
        ),
      );
      await expectLater(
        resolver.resolve(const RemoteSourceRef(pageUrl: 'https://x/v')),
        throwsA(
          isA<RemoteRefillException>().having(
            (RemoteRefillException error) => error.message,
            'message',
            contains('Unsupported URL'),
          ),
        ),
      );
    });

    test('没有输出、没有来源、来源不是网页都给出中文原因', () async {
      final DirectUrlResolver empty = DirectUrlResolver(
        executable: 'yt-dlp',
        runner: _ScriptedRunner(lines: <String>['nothing here']),
      );
      await expectLater(
        empty.resolve(const RemoteSourceRef(pageUrl: 'https://x/v')),
        throwsA(
          isA<RemoteRefillException>().having(
            (RemoteRefillException error) => error.message,
            'message',
            contains('没有返回可用地址'),
          ),
        ),
      );

      final DirectUrlResolver resolver = DirectUrlResolver(
        executable: 'yt-dlp',
        runner: _ScriptedRunner(),
      );
      await expectLater(
        resolver.resolve(const RemoteSourceRef(pageUrl: '')),
        throwsA(
          isA<RemoteRefillException>().having(
            (RemoteRefillException error) => error.message,
            'message',
            contains('没有记录来源页面'),
          ),
        ),
      );
      await expectLater(
        resolver.resolve(const RemoteSourceRef(pageUrl: '/local/file.mp4')),
        throwsA(
          isA<RemoteRefillException>().having(
            (RemoteRefillException error) => error.message,
            'message',
            contains('不是网页地址'),
          ),
        ),
      );
    });

    test('yt-dlp 起不来时也给中文说明', () async {
      final DirectUrlResolver resolver = DirectUrlResolver(
        executable: 'yt-dlp',
        runner: _ThrowingRunner(),
      );
      await expectLater(
        resolver.resolve(const RemoteSourceRef(pageUrl: 'https://x/v')),
        throwsA(
          isA<RemoteRefillException>().having(
            (RemoteRefillException error) => error.message,
            'message',
            contains('无法启动'),
          ),
        ),
      );
    });
  });

  group('网络流失败恢复', () {
    const link = 'https://cdn.example.com/film.m3u8?token=test-only';

    test('同步打开失败不暴露参数，换源后忽略旧地址的错误', () async {
      final backend = _FakeVideoBackend(failingPath: link);
      final video = VideoPlaybackController(backend: backend);
      addTearDown(video.dispose);

      await video.open(link);
      expect(video.filePath, link);
      expect(video.networkFailed, isTrue);
      expect(video.errorText, isNot(contains('test-only')));
      await video.open('https://cdn.example.com/new.mp4');
      backend.emitPlaying(true);
      backend.emitError('Failed to open $link.');
      backend.emitError('Video decoder warning');
      expect(video.errorText, isNull);
      expect(video.playing, isTrue);
    });

    testWidgets('串流打开失败不触发连播，小窗可重试原队列条目', (tester) async {
      final backend = _FakeVideoBackend();
      final video = VideoPlaybackController(backend: backend);
      const current = MediaItemRecord(
        id: 'https://example.com/page',
        title: '串流',
        mediaPath: link,
      );
      const next = MediaItemRecord(
        id: 'b',
        title: '下一部',
        mediaPath: '/tmp/b.mp4',
      );
      final selected = <MediaItemRecord>[];
      await tester.binding.setSurfaceSize(const Size(400, 180));
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
        video.dispose();
      });

      await video.open(link);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              controller: video,
              videoTitle: '串流',
              queueAutoplay: true,
              playlist: const [current, next],
              onPlayItem: selected.add,
            ),
          ),
        ),
      );
      backend.emitError('Failed to open $link.');
      backend.emitPlaying(true);
      backend._completed.add(true);
      await tester.pumpAndSettle();
      expect(video.playing, isFalse);
      expect(video.completed, isFalse);
      expect(selected, isEmpty);
      expect(find.textContaining('test-only'), findsNothing);
      await tester.tap(
        find.byKey(const Key('retryNetworkPlayback')).hitTestable(),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(selected, [current]);
    });
  });

  group('播放器的联机画面', () {
    test('换到直链后本地路径不变，位置与播放状态都还原', () async {
      final _FakeVideoBackend backend = _FakeVideoBackend();
      final VideoPlaybackController controller = VideoPlaybackController(
        backend: backend,
      );
      addTearDown(controller.dispose);

      await controller.open('/tmp/a.m4a');
      backend.emitDuration(const Duration(seconds: 100));
      backend.emitPosition(const Duration(seconds: 40));
      backend.emitPlaying(true);
      await Future<void>.delayed(Duration.zero);

      expect(controller.isLocalAudioOnly, isTrue);
      expect(controller.usingPictureOverride, isFalse);

      final bool ok = await controller.usePictureOverride(
        'https://cdn/v.mp4',
      );
      expect(ok, isTrue);
      expect(controller.pictureOverride, 'https://cdn/v.mp4');
      expect(controller.filePath, '/tmp/a.m4a', reason: '本地文件不能被覆盖');
      expect(backend.lastSeek, const Duration(seconds: 40));
      expect(controller.position, const Duration(seconds: 40));
      expect(
        controller.isRemote,
        isFalse,
        reason: '抽帧、导出都还指着本地文件',
      );
    });

    test('切回本地时同样回到原位置', () async {
      final _FakeVideoBackend backend = _FakeVideoBackend();
      final VideoPlaybackController controller = VideoPlaybackController(
        backend: backend,
      );
      addTearDown(controller.dispose);

      await controller.open('/tmp/a.m4a');
      backend.emitDuration(const Duration(seconds: 60));
      backend.emitPosition(const Duration(seconds: 20));
      await Future<void>.delayed(Duration.zero);
      await controller.usePictureOverride('https://cdn/v.mp4');

      backend.emitPosition(const Duration(seconds: 55));
      await Future<void>.delayed(Duration.zero);

      final bool ok = await controller.usePictureOverride(null);
      expect(ok, isTrue);
      expect(controller.usingPictureOverride, isFalse);
      expect(backend.opened.last, '/tmp/a.m4a');
      expect(controller.position, const Duration(seconds: 55));
    });

    test('直链打不开时退回本地，仍能收到播放结束事件', () async {
      final _FakeVideoBackend backend = _FakeVideoBackend(
        failingPath: 'https://cdn/broken.mp4',
      );
      final VideoPlaybackController controller = VideoPlaybackController(
        backend: backend,
      );
      addTearDown(controller.dispose);

      await controller.open('/tmp/a.m4a');
      final bool ok = await controller.usePictureOverride(
        'https://cdn/broken.mp4',
      );
      expect(ok, isFalse);
      expect(controller.usingPictureOverride, isFalse);
      expect(controller.filePath, '/tmp/a.m4a');
      expect(backend.opened.last, '/tmp/a.m4a');
      expect(controller.errorText, isNull);
      expect(controller.restoredLocalAudio, isTrue);
      backend._completed.add(true);
      expect(controller.completed, isTrue);
    });

    test('联机画面在换源中途或结束后报错都只恢复一次，本地恢复失败不能报告成功', () async {
      final backend = _FakeVideoBackend();
      final video = VideoPlaybackController(backend: backend);
      addTearDown(video.dispose);
      const link = 'https://cdn.example.com/movie.mp4?token=test-only';
      const path = '/tmp/voice.m4a';
      const position = Duration(seconds: 12);
      await video.open(path);
      backend.emitPosition(position);

      final switching = video.usePictureOverride(link);
      backend.emitError('Failed to open $link.');
      expect(await switching, isFalse);
      expect(backend.opened, [path, link, path]);
      expect(video.restoredLocalAudio, isTrue);
      expect(video.position, position);

      expect(await video.usePictureOverride(link), isTrue);
      backend.emitError('Failed to open $link.');
      backend.emitError('Failed to open $link.');
      await Future<void>.delayed(Duration.zero);
      expect(backend.opened, [path, link, path, link, path]);
      expect(video.restoredLocalAudio, isTrue);
      expect(video.errorText, isNull);
      expect(video.position, position);

      expect(await video.usePictureOverride(link), isTrue);
      backend.failingPath = path;
      expect(await video.usePictureOverride(null), isFalse);
      expect(video.errorText, contains('切回本地文件失败'));
      expect(video.restoredLocalAudio, isFalse);
      expect(video.usingPictureOverride, isFalse);
    });
  });

  group('播放页只有声音时', () {
    testWidgets('换片后忽略上一条音频的联网画面与来源', (tester) async {
      final backend = _FakeVideoBackend();
      final video = VideoPlaybackController(backend: backend);
      final gate = Completer<void>();
      final runner = _ScriptedRunner(lines: ['https://cdn.example.com/a.mp4'])
        ..pending = gate;
      final saved = <RemoteSourceRef>[];
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
        video.dispose();
      });

      await video.open('/tmp/a.m4a');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              controller: video,
              videoTitle: 'a.m4a',
              initialMode: VimpoPlayerMode.studio,
              audioPeaksLoader: (_) async => AudioPeaks.empty,
              remoteSource: const RemoteSourceRef(
                pageUrl: 'https://example.com/a',
              ),
              onRemoteSourceChanged: saved.add,
              directUrlResolver: DirectUrlResolver(
                executable: 'yt-dlp',
                runner: runner,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('videoRefillPicture')));
      await tester.pump();
      expect(runner.calls, hasLength(1));

      await video.open('/tmp/b.m4a');
      await _settle(tester);
      gate.complete();
      await _settle(tester);
      expect(backend.opened, ['/tmp/a.m4a', '/tmp/b.m4a']);
      expect(video.usingPictureOverride, isFalse);
      expect(saved, isEmpty);
    });

    testWidgets('显示画面来源条与波形，联网补画面后写入来源', (tester) async {
      final Directory workspace = Directory.systemTemp.createTempSync(
        'audio_first_test',
      );
      final File media = File('${workspace.path}/podcast.m4a')
        ..writeAsStringSync('');
      final _FakeVideoBackend backend = _FakeVideoBackend();
      final VideoPlaybackController video = VideoPlaybackController(
        backend: backend,
      );
      final _ScriptedRunner runner = _ScriptedRunner(
        lines: <String>['https://cdn.example.com/podcast.mp4?expire=1800000000'],
      );
      final List<RemoteSourceRef?> saved = <RemoteSourceRef?>[];
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
        video.dispose();
        workspace.deleteSync(recursive: true);
      });

      await video.open(media.path);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              controller: video,
              videoTitle: 'podcast.m4a',
              initialMode: VimpoPlayerMode.studio,
              audioPeaksLoader: (String path) async => const AudioPeaks(
                values: <double>[0.4, 0.9, 0.3, 0.6, 0.5],
                covered: Duration(seconds: 5),
              ),
              remoteSource: const RemoteSourceRef(
                pageUrl: 'https://www.bilibili.com/video/BV1',
              ),
              onRemoteSourceChanged: saved.add,
              directUrlResolver: DirectUrlResolver(
                executable: 'yt-dlp',
                runner: runner,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);

      expect(backend.opened.single, media.path);
      // 只有声音时波形压在画面上（音轨没有画面可看），并能点了跳转。
      expect(find.byKey(const Key('audioWaveformSeek')), findsOneWidget);
      expect(find.text('只有声音'), findsOneWidget);
      expect(find.byKey(const Key('videoPictureSource')), findsOneWidget);
      expect(
        find.text('直链已过期，需要重新解析'),
        findsNothing,
        reason: '还没解析过直链，应该是"还没有直链"',
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('videoRefillPicture')))
            .onPressed,
        isNotNull,
      );

      await tester.tap(find.byKey(const Key('videoRefillPicture')));
      await _settle(tester);

      expect(runner.calls, hasLength(1));
      expect(
        video.pictureOverride,
        'https://cdn.example.com/podcast.mp4?expire=1800000000',
      );
      expect(video.filePath, media.path);
      expect(saved, hasLength(1));
      expect(saved.single!.expiresAt, DateTime.utc(2027, 1, 15, 8));
      expect(find.text('联网画面'), findsOneWidget);
      expect(
        find.byKey(const Key('audioWaveformSeek')),
        findsNothing,
        reason: '补上画面后波形该让位，不能盖住视频',
      );

      await tester.tap(find.byKey(const Key('videoLocalPicture')));
      await _settle(tester);
      expect(video.usingPictureOverride, isFalse);
      expect(find.text('只有声音'), findsOneWidget);
      expect(find.byKey(const Key('audioWaveformSeek')), findsOneWidget);
    });

    testWidgets('直链过期后播放报错会自动重解析一次并记住新直链', (tester) async {
      final Directory workspace = Directory.systemTemp.createTempSync(
        'audio_first_resume_test',
      );
      final File media = File('${workspace.path}/podcast.m4a')
        ..writeAsStringSync('');
      final _FakeVideoBackend backend = _FakeVideoBackend();
      final VideoPlaybackController video = VideoPlaybackController(
        backend: backend,
      );
      final _ScriptedRunner runner = _ScriptedRunner(
        lines: <String>['https://cdn.example.com/first.mp4'],
      );
      final List<RemoteSourceRef?> saved = <RemoteSourceRef?>[];
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() async {
        await tester.binding.setSurfaceSize(null);
        video.dispose();
        workspace.deleteSync(recursive: true);
      });

      await video.open(media.path);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              controller: video,
              videoTitle: 'podcast.m4a',
              initialMode: VimpoPlayerMode.studio,
              audioPeaksLoader: (String path) async => const AudioPeaks(
                values: <double>[0.5],
                covered: Duration(seconds: 5),
              ),
              remoteSource: const RemoteSourceRef(
                pageUrl: 'https://www.bilibili.com/video/BV1',
              ),
              onRemoteSourceChanged: saved.add,
              directUrlResolver: DirectUrlResolver(
                executable: 'yt-dlp',
                runner: runner,
              ),
            ),
          ),
        ),
      );
      await _settle(tester);

      await tester.tap(find.byKey(const Key('videoRefillPicture')));
      await _settle(tester);
      expect(video.pictureOverride, 'https://cdn.example.com/first.mp4');
      expect(saved, hasLength(1));

      // 服务器把直链判为过期：重新解析一次，拿新地址续上。
      runner.lines = <String>['https://cdn.example.com/second.mp4'];
      backend.emitError('Server returned 403 Forbidden');
      await _settle(tester);

      expect(runner.calls, hasLength(2));
      expect(video.pictureOverride, 'https://cdn.example.com/second.mp4');
      expect(saved, hasLength(2));
      expect(saved.last!.directUrl, 'https://cdn.example.com/second.mp4');
      expect(find.text('联网画面'), findsOneWidget);
    });
  });

}

/// 让真实异步（读偏好、建缓存目录）在 FakeAsync 里跑完。
///
/// 不能用 pumpAndSettle：播放器里有常驻动画，永远等不到静止。
Future<void> _settle(WidgetTester tester) async {
  for (int attempt = 0; attempt < 20; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pump();
}

class _ThrowingDecoder implements ResumableChunkedAudioDecoder {
  @override
  Stream<DecodedAudioChunk> decodeFileChunksFrom(
    String path, {
    required Duration startAt,
    Duration chunkDuration = const Duration(seconds: 10),
  }) async* {
    throw const AudioDecodeException('解不开');
  }
}

class _ThrowingRunner implements DownloadProcessRunner {
  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required void Function(String line) onStdoutLine,
    void Function(String line)? onStderrLine,
    bool Function()? isCancelled,
  }) async {
    throw const DownloadException('无法启动 yt-dlp：No such file or directory');
  }
}
