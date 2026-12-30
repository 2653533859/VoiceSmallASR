/// 音频解码入口测试：wav 走纯 Dart、其余走原生通道的分发逻辑。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';

import 'support/wav_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace;
  final List<MethodCall> calls = <MethodCall>[];

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('vsasr_decode_test');
    calls.clear();
  });

  tearDown(() {
    workspace.deleteSync(recursive: true);
    _mock(null, calls);
  });

  File writeFile(String name, List<int> bytes) {
    final File file = File('${workspace.path}/$name')..writeAsBytesSync(bytes);
    return file;
  }

  test('wav 走纯 Dart，不碰平台通道', () async {
    _mock((MethodCall call) async => throw StateError('wav 不应走原生通道'), calls);
    final File file = writeFile(
      'a.wav',
      buildWav(
        frames: <List<double>>[
          <double>[0.5],
          <double>[-0.5],
        ],
      ),
    );
    final Float32List samples = await const PlatformAudioDecoder().decodeFile(
      file.path,
    );
    expect(samples.length, 2);
    expect(calls, isEmpty);
  });

  test('扩展名大写同样按 wav 处理', () async {
    final File file = writeFile(
      'B.WAV',
      buildWav(
        frames: <List<double>>[
          <double>[0.25],
        ],
      ),
    );
    expect(
      (await const PlatformAudioDecoder().decodeFile(file.path)).length,
      1,
    );
  });

  test('压缩格式转交原生通道，并带上绝对路径', () async {
    _mock(
      (MethodCall call) async => Float32List.fromList(<double>[0.1, 0.2, 0.3]),
      calls,
    );
    final File file = writeFile('a.mp3', <int>[0, 1, 2, 3]);
    final Float32List samples = await const PlatformAudioDecoder().decodeFile(
      file.path,
    );
    expect(samples.length, 3);
    expect(samples[0], closeTo(0.1, 1e-6));
    expect(samples[1], closeTo(0.2, 1e-6));
    expect(samples[2], closeTo(0.3, 1e-6));
    expect(calls.single.method, 'decodeToPcm16k');
    expect(
      (calls.single.arguments as Map<Object?, Object?>)['path'],
      file.path,
    );
  });

  test('视频容器也走原生（只取音轨）', () async {
    _mock(
      (MethodCall call) async => Float32List.fromList(<double>[0.0]),
      calls,
    );
    final File file = writeFile('movie.mp4', <int>[0, 0, 0, 0]);
    expect(
      (await const PlatformAudioDecoder().decodeFile(file.path)).length,
      1,
    );
    expect(calls.single.method, 'decodeToPcm16k');
  });

  test('视频分块解码逐块请求且在 eof 后停止', () async {
    var index = 0;
    _mock((MethodCall call) async {
      if (call.method == 'openPcm16kStream') return 'session-1';
      if (call.method == 'closePcm16kStream') return null;
      index++;
      return <String, Object>{
        'pcm': Float32List.fromList(<double>[index.toDouble()]),
        'eof': index == 2,
      };
    }, calls);
    final File file = writeFile('movie.mp4', <int>[0, 0, 0, 0]);

    final List<DecodedAudioChunk> chunks = await const PlatformAudioDecoder()
        .decodeFileChunks(file.path, chunkDuration: const Duration(seconds: 3))
        .toList();

    expect(
      chunks.map((DecodedAudioChunk chunk) => chunk.samples.single),
      <double>[1, 2],
    );
    expect(chunks.last.isLast, isTrue);
    if (Platform.isMacOS || Platform.isAndroid || Platform.isWindows) {
      expect(calls.map((MethodCall call) => call.method), <String>[
        'openPcm16kStream',
        'readPcm16kStream',
        'readPcm16kStream',
        'closePcm16kStream',
      ]);
    } else {
      expect(calls.map((MethodCall call) => call.method).toSet(), <String>{
        'decodePcm16kChunk',
      });
      expect(
        calls.map((MethodCall call) => (call.arguments as Map)['startMs']),
        <int>[0, 3000],
      );
    }
  });

  test('连续解码会把检查点位置传给原生会话', () async {
    if (!(Platform.isMacOS || Platform.isAndroid || Platform.isWindows)) {
      return;
    }
    _mock((MethodCall call) async {
      if (call.method == 'openPcm16kStream') return 'session-checkpoint';
      if (call.method == 'closePcm16kStream') return null;
      return <String, Object>{
        'pcm': Float32List.fromList(<double>[0.25]),
        'eof': true,
      };
    }, calls);
    final File file = writeFile('checkpoint.mp4', <int>[0, 0, 0, 0]);

    final List<DecodedAudioChunk> chunks = await const PlatformAudioDecoder()
        .decodeFileChunksFrom(
          file.path,
          startAt: const Duration(seconds: 12),
          chunkDuration: const Duration(seconds: 3),
        )
        .toList();

    expect(chunks.single.samples.single, closeTo(0.25, 1e-6));
    expect((calls.first.arguments as Map<Object?, Object?>)['startMs'], 12000);
  });

  test('WAV 分块续接保持重采样相位和尾块', () async {
    _mock((MethodCall call) async => throw StateError('不应走原生'), calls);
    final File file = writeFile(
      'resume.wav',
      buildWav(
        frames: List<List<double>>.generate(
          10001,
          (int i) => <double>[(i % 37) / 40],
        ),
        sampleRate: 44100,
      ),
    );
    const PlatformAudioDecoder decoder = PlatformAudioDecoder();
    final Float32List expected = await decoder.decodeFile(file.path);
    final List<DecodedAudioChunk> chunks = await decoder
        .decodeFileChunksFrom(
          file.path,
          startAt: const Duration(microseconds: 11111),
          chunkDuration: const Duration(milliseconds: 7),
        )
        .toList();
    expect(
      chunks.expand((DecodedAudioChunk c) => c.samples),
      expected.skip(177),
    );
    expect(chunks.last.isLast, isTrue);
    expect(
      chunks.take(chunks.length - 1).every((DecodedAudioChunk c) => !c.isLast),
      isTrue,
    );
    expect(calls, isEmpty);
  });

  test('压缩 WAV 分块走原生分块 fallback', () async {
    _mock((MethodCall call) async {
      if (call.method == 'openPcm16kStream') return 'compressed-wav';
      if (call.method == 'closePcm16kStream') return null;
      expect(call.method, isNot('decodeToPcm16k'));
      return <String, Object>{
        'pcm': Float32List.fromList(<double>[0.25]),
        'eof': true,
      };
    }, calls);
    final File file = writeFile(
      'adpcm.wav',
      buildWav(
        frames: <List<double>>[
          <double>[0.5],
        ],
        format: 2,
      ),
    );
    final List<DecodedAudioChunk> chunks = await const PlatformAudioDecoder()
        .decodeFileChunks(file.path)
        .toList();
    expect(chunks.single.samples.single, 0.25);
    expect(chunks.single.isLast, isTrue);
  });

  test('原生按字节回传时也能解出 float32', () async {
    final ByteData raw = ByteData(8)
      ..setFloat32(0, 0.5, Endian.little)
      ..setFloat32(4, -0.25, Endian.little);
    _mock((MethodCall call) async => raw.buffer.asUint8List(), calls);
    final File file = writeFile('a.m4a', <int>[1]);
    final Float32List samples = await const PlatformAudioDecoder().decodeFile(
      file.path,
    );
    expect(samples[0], closeTo(0.5, 1e-6));
    expect(samples[1], closeTo(-0.25, 1e-6));
  });

  test('平台未实现原生解码时给出可执行的中文提示', () async {
    // 不注册 mock handler，invokeMethod 会抛 MissingPluginException
    final File file = writeFile('a.flac', <int>[1, 2]);
    await expectLater(
      const PlatformAudioDecoder().decodeFile(file.path),
      throwsA(
        isA<AudioDecodeException>().having(
          (AudioDecodeException e) => e.message,
          'message',
          allOf(contains('flac'), contains('wav')),
        ),
      ),
    );
  });

  test('原生解码报错时转成 AudioDecodeException', () async {
    _mock(
      (MethodCall call) async =>
          throw PlatformException(code: 'DECODE_FAILED', message: '音轨为空'),
      calls,
    );
    final File file = writeFile('a.mp3', <int>[1]);
    await expectLater(
      const PlatformAudioDecoder().decodeFile(file.path),
      throwsA(
        isA<AudioDecodeException>().having(
          (AudioDecodeException e) => e.message,
          'message',
          contains('音轨为空'),
        ),
      ),
    );
  });

  test('原生什么都没返回时报错，而不是回一段空音频', () async {
    _mock((MethodCall call) async => null, calls);
    final File file = writeFile('a.mp3', <int>[1]);
    await expectLater(
      const PlatformAudioDecoder().decodeFile(file.path),
      throwsA(isA<AudioDecodeException>()),
    );
  });

  test('扩展名是 wav 但内容是压缩编码时退回原生', () async {
    _mock(
      (MethodCall call) async => Float32List.fromList(<double>[0.9]),
      calls,
    );
    // format=2（ADPCM）：纯 Dart 解不了，应转交原生而不是直接失败
    final File file = writeFile(
      'weird.wav',
      buildWav(
        frames: <List<double>>[
          <double>[0.5],
        ],
        format: 2,
      ),
    );
    expect(
      (await const PlatformAudioDecoder().decodeFile(file.path)).length,
      1,
    );
    expect(calls.single.method, 'decodeToPcm16k');
  });

  test('文件不存在时立刻报错，不发通道调用', () async {
    _mock((MethodCall call) async => throw StateError('不应调用'), calls);
    await expectLater(
      const PlatformAudioDecoder().decodeFile('${workspace.path}/missing.mp3'),
      throwsA(isA<AudioDecodeException>()),
    );
    expect(calls, isEmpty);
  });

  test('文件选择白名单同时覆盖 wav 与视频容器', () {
    expect(kSupportedAudioExtensions, contains('wav'));
    expect(kSupportedAudioExtensions, contains('mp4'));
    expect(kSupportedAudioExtensions, contains('m4a'));
    expect(
      kSupportedAudioExtensions.toSet().length,
      kSupportedAudioExtensions.length,
    );
  });

  test('macOS 按任务绑定音轨，整片和选区使用相同的序号与源轨 ID', () async {
    if (!Platform.isMacOS) return;
    final file = writeFile('multi.mp4', [1, 2]);
    _mock(
      (call) async => switch (call.method) {
        'decodeToPcm16k' => Float32List(1),
        'openPcm16kStream' => 'track-test',
        'readPcm16kStream' => {'pcm': Float32List(8), 'eof': true},
        _ => null,
      },
      calls,
    );
    const base = PlatformAudioDecoder();
    const choice = AudioStreamSelection(index: 1, sourceId: 7);
    final decoder = choice.bind(base) as PlatformAudioDecoder;
    await decoder.decodeFile(file.path);
    await decoder
        .decodeFileChunksFrom(
          file.path,
          startAt: const Duration(milliseconds: 1800),
        )
        .drain<void>();
    await base.decodeFile(file.path);
    expect((calls.first.arguments as Map)['audioTrackIndex'], 1);
    final open = calls.firstWhere((call) => call.method == 'openPcm16kStream');
    expect(open.arguments, {
      'path': file.path,
      'startMs': 1800,
      'audioTrackIndex': 1,
      'audioTrackSourceId': 7,
    });
    expect(calls.last.arguments, {'path': file.path});
  });

  test('macOS 原生轨道错位时 FFmpeg 按音频序号映射，缺轨不会静默回到第一轨', () async {
    if (!Platform.isMacOS) return;
    _mock(
      (call) async => throw PlatformException(code: 'AUDIO_TRACK_UNAVAILABLE'),
      calls,
    );
    final media = writeFile('multi.mkv', [1, 2]);
    final log = File('${workspace.path}/args');
    final script = File('${workspace.path}/ffmpeg')
      ..writeAsStringSync('''#!/bin/sh
echo "\$@" > "${log.path}"
echo "Stream map '0:a:2' matches no streams" >&2
exit 1
''');
    await Process.run('chmod', ['+x', script.path]);
    final decoder = PlatformAudioDecoder(
      ffmpegExecutable: script.path,
      audioTrack: const AudioStreamSelection(index: 2),
    );
    await expectLater(
      decoder
          .decodeFileChunksFrom(media.path, startAt: const Duration(seconds: 4))
          .drain<void>(),
      throwsA(
        isA<AudioDecodeException>().having(
          (e) => e.message,
          '提示',
          contains('音轨 3'),
        ),
      ),
    );
    expect(await log.readAsString(), contains('-map 0:a:2'));
    expect(await log.readAsString(), contains('-ss 4'));
  });

  test('副轨已经输出采样时，解码失败不回头重送已识别的内容', () async {
    if (!Platform.isMacOS) return;
    final media = writeFile('multi.mp4', [1, 2]);
    var reads = 0;
    _mock((call) async {
      if (call.method == 'openPcm16kStream') return 'audio-2';
      if (call.method == 'closePcm16kStream') return null;
      if (++reads == 1) return {'pcm': Float32List(4), 'eof': false};
      throw PlatformException(code: 'DECODE_FAILED', message: '读取中断');
    }, calls);
    const decoder = PlatformAudioDecoder(
      audioTrack: AudioStreamSelection(index: 1),
      ffmpegExecutable: '/does-not-exist/ffmpeg',
    );
    await expectLater(
      decoder.decodeFileChunks(media.path).drain<void>(),
      throwsA(
        isA<AudioDecodeException>().having(
          (e) => e.message,
          '提示',
          contains('读取中断'),
        ),
      ),
    );
    expect(calls.last.method, 'closePcm16kStream');
  });

  test('macOS 原生报错没有音轨且缺少 FFmpeg 时给出可执行提示', () async {
    _mock(
      (MethodCall call) async => throw PlatformException(
        code: 'DECODE_FAILED',
        message: 'AVAssetReader 初始化失败：没有音轨',
      ),
      calls,
    );
    final File file = writeFile('sample.ts', <int>[1, 2, 3, 4]);
    final PlatformAudioDecoder decoder = PlatformAudioDecoder(
      ffmpegExecutable: '${workspace.path}/non_existent_ffmpeg',
    );
    if (Platform.isMacOS) {
      await expectLater(
        decoder.decodeFile(file.path),
        throwsA(
          isA<AudioDecodeException>().having(
            (AudioDecodeException e) => e.message,
            'message',
            contains('未找到 FFmpeg 兜底解码器'),
          ),
        ),
      );
    } else {
      await expectLater(
        decoder.decodeFile(file.path),
        throwsA(isA<AudioDecodeException>()),
      );
    }
  });

  test('macOS 原生报错没有音轨时可通过 FFmpeg 兜底流式解出音频', () async {
    _mock(
      (MethodCall call) async => throw PlatformException(
        code: 'DECODE_FAILED',
        message: '没有音轨',
      ),
      calls,
    );
    final File file = writeFile('sample.ts', <int>[1, 2, 3, 4]);
    final File fakeFfmpeg = File('${workspace.path}/fake_ffmpeg.sh');
    // 输出 4 个 float32 采样（16 bytes）
    final Float32List expected = Float32List.fromList(<double>[0.1, 0.2, 0.3, 0.4]);
    final File pcmFile = File('${workspace.path}/fake.pcm')
      ..writeAsBytesSync(expected.buffer.asUint8List());
    fakeFfmpeg.writeAsStringSync('''#!/bin/sh
cat "${pcmFile.path}"
''');
    Process.runSync('chmod', <String>['+x', fakeFfmpeg.path]);

    final PlatformAudioDecoder decoder = PlatformAudioDecoder(
      ffmpegExecutable: fakeFfmpeg.path,
    );
    if (Platform.isMacOS) {
      final Float32List samples = await decoder.decodeFile(file.path);
      expect(samples.length, 4);
      expect(samples[0], closeTo(0.1, 1e-6));
      expect(samples[3], closeTo(0.4, 1e-6));
    }
  });
}

/// 注册（或传 null 注销）原生通道的替身，并记录收到的调用。
void _mock(
  Future<Object?> Function(MethodCall call)? handler,
  List<MethodCall> calls,
) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        kAudioDecoderChannel,
        handler == null
            ? null
            : (MethodCall call) {
                calls.add(call);
                return handler(call);
              },
      );
}
