import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/player/frame_extractor.dart';

/// 替身：记录调用并按需伪造输出文件。
class _FakeRunner implements FrameProcessRunner {
  _FakeRunner({this.exitCode = 0, this.produced = -1});

  final int exitCode;
  final int produced;
  List<String> lastArguments = const <String>[];
  int calls = 0;

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    calls++;
    lastArguments = arguments;
    if (exitCode != 0) return exitCode;
    // 从 -frames:v 推断请求张数，按 produced 决定实际写几个文件。
    final int index = arguments.indexOf('-frames:v');
    final int requested =
        index >= 0 ? int.tryParse(arguments[index + 1]) ?? 0 : 0;
    final int count = produced < 0 ? requested : produced;
    final int outIndex = arguments.length - 1;
    final String pattern = arguments[outIndex];
    final String dir = p.dirname(pattern);
    for (int i = 0; i < count; i++) {
      final String name = frameFileName(i);
      await File(p.join(dir, name)).writeAsString('fake-jpeg-$i');
    }
    return 0;
  }
}

Directory _tempDir(String name) =>
    Directory.systemTemp.createTempSync('vsasr_frames_$name');

void main() {
  group('frameFileName', () {
    test('补零到三位', () {
      expect(frameFileName(0), 'f000.jpg');
      expect(frameFileName(9), 'f009.jpg');
      expect(frameFileName(15), 'f015.jpg');
    });
  });

  group('frameIntervalSeconds', () {
    test('按时长均分', () {
      expect(
        frameIntervalSeconds(const Duration(seconds: 100), 10),
        closeTo(10, 0.0001),
      );
    });

    test('时长未知时退化为 1 秒而不是 0', () {
      expect(frameIntervalSeconds(Duration.zero, 16), 1);
      expect(frameIntervalSeconds(const Duration(seconds: -5), 16), 1);
    });

    test('张数被裁剪到上限', () {
      expect(
        frameIntervalSeconds(const Duration(seconds: 600), 1000),
        closeTo(600 / kMaxFrameCount, 0.0001),
      );
    });
  });

  group('targetFrameCount', () {
    test('按可见宽度除以帧宽向上取整', () {
      expect(
        targetFrameCount(viewportWidth: 800, frameWidth: 160),
        5,
      );
    });

    test('不超过上限', () {
      expect(
        targetFrameCount(viewportWidth: 100000, frameWidth: 40, max: 20),
        20,
      );
    });

    test('非法宽度回落到默认值', () {
      expect(targetFrameCount(viewportWidth: 0, frameWidth: 160), kDefaultFrameCount);
      expect(targetFrameCount(viewportWidth: 800, frameWidth: 0), kDefaultFrameCount);
    });
  });

  group('buildFrameExtractionArgs', () {
    test('等间隔采样 + 限宽 + 限张数', () {
      final List<String> args = buildFrameExtractionArgs(
        videoPath: '/tmp/a.mp4',
        outputPattern: '/tmp/frames/f%03d.jpg',
        intervalSeconds: 12.5,
        frameCount: 8,
        width: 160,
      );

      expect(args.first, '-i');
      expect(args[1], '/tmp/a.mp4');
      expect(args.contains('-vf'), isTrue);
      expect(args[args.indexOf('-vf') + 1], 'fps=1/12.500,scale=160:-2');
      expect(args[args.indexOf('-frames:v') + 1], '8');
      expect(args[args.indexOf('-q:v') + 1], '4');
      // image2 默认从 1 开始编号，必须显式归零才能和 frameFileName(0) 对齐
      expect(args[args.indexOf('-start_number') + 1], '0');
      expect(args.last, '/tmp/frames/f%03d.jpg');
    });

    test('非法参数被兜底', () {
      final List<String> args = buildFrameExtractionArgs(
        videoPath: '/tmp/a.mp4',
        outputPattern: '/tmp/frames/f%03d.jpg',
        intervalSeconds: 0,
        frameCount: 0,
        width: 2,
      );

      expect(args[args.indexOf('-vf') + 1], contains('fps=1/1.000'));
      expect(args[args.indexOf('-vf') + 1], contains('scale=16:-2'));
      expect(args[args.indexOf('-frames:v') + 1], '1');
    });
  });

  group('resolveFfmpegExecutable', () {
    test('显式路径与环境变量最优先', () {
      expect(
        resolveFfmpegExecutable(
          explicit: '/custom/ffmpeg',
          environment: '/env/ffmpeg',
          exists: (String path) => false,
        ),
        '/custom/ffmpeg',
      );
      expect(
        resolveFfmpegExecutable(
          explicit: '',
          environment: '/env/ffmpeg',
          exists: (String path) => false,
        ),
        '/env/ffmpeg',
      );
    });

    test('没有显式配置时按常见安装位置依次查找', () {
      expect(
        resolveFfmpegExecutable(
          exists: (String path) => path == '/opt/homebrew/bin/ffmpeg',
        ),
        '/opt/homebrew/bin/ffmpeg',
      );
      expect(
        resolveFfmpegExecutable(
          exists: (String path) => path == '/usr/local/bin/ffmpeg',
        ),
        '/usr/local/bin/ffmpeg',
      );
    });

    test('都找不到就退回 PATH 里的 ffmpeg', () {
      expect(
        resolveFfmpegExecutable(exists: (String path) => false),
        'ffmpeg',
      );
    });
  });

  group('FrameSetMeta', () {
    final FrameSetMeta meta = FrameSetMeta(
      frameCount: 3,
      intervalSeconds: 4.5,
      width: 160,
      height: 90,
      sourceFingerprint: 'fp-1',
      generatedAt: DateTime.utc(2026, 10, 29),
    );

    test('JSON 往返一致', () {
      final FrameSetMeta? back =
          FrameSetMeta.fromJson(jsonDecode(jsonEncode(meta.toJson())));
      expect(back, isNotNull);
      expect(back!.frameCount, 3);
      expect(back.intervalSeconds, closeTo(4.5, 0.0001));
      expect(back.width, 160);
      expect(back.height, 90);
      expect(back.sourceFingerprint, 'fp-1');
      expect(back.fileNames, <String>['f000.jpg', 'f001.jpg', 'f002.jpg']);
    });

    test('缺字段或类型不对返回 null 而不抛', () {
      expect(FrameSetMeta.fromJson(<String, Object?>{}), isNull);
      expect(FrameSetMeta.fromJson(<String, Object?>{'frameCount': '3'}), isNull);
      expect(FrameSetMeta.fromJson('nope'), isNull);
    });

    test('版本不一致判为失效', () {
      expect(
        FrameSetMeta.fromJson(<String, Object?>{
          'version': 999,
          'frameCount': 3,
          'width': 160,
          'sourceFingerprint': 'fp-1',
        }),
        isNull,
      );
    });

    test('isUsableFor 要求指纹、张数、宽度全对', () {
      expect(
        meta.isUsableFor(fingerprint: 'fp-1', frameCount: 3, width: 160),
        isTrue,
      );
      expect(
        meta.isUsableFor(fingerprint: '', frameCount: 3, width: 160),
        isFalse,
      );
      expect(
        meta.isUsableFor(fingerprint: 'fp-2', frameCount: 3, width: 160),
        isFalse,
      );
      expect(
        meta.isUsableFor(fingerprint: 'fp-1', frameCount: 8, width: 160),
        isFalse,
      );
      expect(
        meta.isUsableFor(fingerprint: 'fp-1', frameCount: 3, width: 320),
        isFalse,
      );
    });
  });

  group('FfmpegFrameExtractor', () {
    test('抽帧成功时写元数据并统计实际帧数', () async {
      final Directory root = _tempDir('ok');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final _FakeRunner runner = _FakeRunner();

      final FrameSetMeta? meta = await FfmpegFrameExtractor(
        ffmpegPath: 'fake-ffmpeg',
        runner: runner,
      ).extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: const Duration(seconds: 80),
        frameCount: 8,
        width: 160,
      );

      expect(meta, isNotNull);
      expect(meta!.frameCount, 8);
      expect(meta.intervalSeconds, closeTo(10, 0.0001));
      expect(runner.calls, 1);
      expect(runner.lastArguments[0], '-i');
      expect(runner.lastArguments[1], video.path);
      expect(
        await File(p.join(root.path, kFramesDirectoryName, 'f000.jpg')).exists(),
        isTrue,
      );
      expect(await readFrameMeta(root.path), isNotNull);
    });

    test('ffmpeg 少输出几帧时以实际文件数为准', () async {
      final Directory root = _tempDir('few');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');

      final FrameSetMeta? meta = await FfmpegFrameExtractor(
        ffmpegPath: 'fake-ffmpeg',
        runner: _FakeRunner(produced: 5),
      ).extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: const Duration(seconds: 80),
        frameCount: 8,
      );

      expect(meta, isNotNull);
      expect(meta!.frameCount, 5);
      expect(meta.fileNames.length, 5);
    });

    test('ffmpeg 失败或源文件不存在时返回 null', () async {
      final Directory root = _tempDir('fail');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final FfmpegFrameExtractor extractor = FfmpegFrameExtractor(
        ffmpegPath: 'fake-ffmpeg',
        runner: _FakeRunner(exitCode: 1),
      );

      expect(
        await extractor.extractFrames(
          videoPath: video.path,
          outputDirectory: root.path,
          duration: const Duration(seconds: 80),
        ),
        isNull,
      );
      expect(
        await extractor.extractFrames(
          videoPath: p.join(root.path, 'missing.mp4'),
          outputDirectory: root.path,
          duration: const Duration(seconds: 80),
        ),
        isNull,
      );
    });
  });

  group('usableCachedFrames', () {
    test('参数一致且文件齐全时复用，否则返回 null', () async {
      final Directory root = _tempDir('cache');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');

      final FrameSetMeta? first = await FfmpegFrameExtractor(
        ffmpegPath: 'fake-ffmpeg',
        runner: _FakeRunner(),
      ).extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: const Duration(seconds: 80),
        frameCount: 8,
      );
      expect(first, isNotNull);

      expect(
        await usableCachedFrames(
          outputDirectory: root.path,
          videoPath: video.path,
          frameCount: 8,
          width: kDefaultFrameWidth,
        ),
        isNotNull,
      );

      // 张数变了 → 失效
      expect(
        await usableCachedFrames(
          outputDirectory: root.path,
          videoPath: video.path,
          frameCount: 16,
          width: kDefaultFrameWidth,
        ),
        isNull,
      );

      // 删掉一帧 → 失效
      await File(
        p.join(root.path, kFramesDirectoryName, 'f003.jpg'),
      ).delete();
      expect(
        await usableCachedFrames(
          outputDirectory: root.path,
          videoPath: video.path,
          frameCount: 8,
          width: kDefaultFrameWidth,
        ),
        isNull,
      );
    });
  });

  group('NoopFrameExtractor', () {
    test('默认不产出，注入结果时写元数据', () async {
      final Directory root = _tempDir('noop');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');

      expect(
        await const NoopFrameExtractor().extractFrames(
          videoPath: video.path,
          outputDirectory: root.path,
          duration: const Duration(seconds: 10),
        ),
        isNull,
      );

      final FrameSetMeta? written = await NoopFrameExtractor(
        result: FrameSetMeta(
          frameCount: 2,
          intervalSeconds: 5,
          width: 160,
          sourceFingerprint: 'fp',
          generatedAt: DateTime.utc(2026, 10, 29),
        ),
      ).extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: const Duration(seconds: 10),
      );
      expect(written, isNotNull);
      expect(await readFrameMeta(root.path), isNotNull);
    });
  });

  group('TimelineFrameLoader', () {
    test('未命中缓存时抽帧，命中后不再调用抽帧器', () async {
      final Directory root = _tempDir('loader');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final _FakeRunner runner = _FakeRunner();
      final TimelineFrameLoader loader = TimelineFrameLoader(
        extractor: FfmpegFrameExtractor(
          ffmpegPath: 'fake-ffmpeg',
          runner: runner,
        ),
        frameCount: 8,
      );

      final FrameSetMeta? first = await loader.load(
        itemDirectory: root.path,
        videoPath: video.path,
        duration: const Duration(seconds: 80),
      );
      expect(first, isNotNull);
      expect(first!.frameCount, 8);
      expect(runner.calls, 1);

      final FrameSetMeta? second = await loader.load(
        itemDirectory: root.path,
        videoPath: video.path,
        duration: const Duration(seconds: 80),
      );
      expect(second, isNotNull);
      expect(second!.frameCount, 8);
      // 第二次命中磁盘缓存，不该再跑 ffmpeg
      expect(runner.calls, 1);
    });

    test('没有抽帧器且无缓存时返回 null', () async {
      final Directory root = _tempDir('loader_none');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');

      expect(
        await const TimelineFrameLoader().load(
          itemDirectory: root.path,
          videoPath: video.path,
          duration: const Duration(seconds: 80),
        ),
        isNull,
      );
    });
  });

  group('时长未知时的缓存防护', () {
    test('isUsableFor 传入间隔时要求与缓存一致', () {
      final FrameSetMeta meta = FrameSetMeta(
        frameCount: 8,
        intervalSeconds: 10,
        width: 160,
        sourceFingerprint: 'fp-1',
        generatedAt: DateTime.utc(2026),
      );
      expect(
        meta.isUsableFor(
          fingerprint: 'fp-1',
          frameCount: 8,
          width: 160,
          intervalSeconds: 10,
        ),
        isTrue,
      );
      expect(
        meta.isUsableFor(
          fingerprint: 'fp-1',
          frameCount: 8,
          width: 160,
          intervalSeconds: 1,
        ),
        isFalse,
      );
    });

    test('时长为 0 时不抽帧也不落缓存', () async {
      final Directory root = _tempDir('loader_zero');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final _FakeRunner runner = _FakeRunner();
      final TimelineFrameLoader loader = TimelineFrameLoader(
        extractor: FfmpegFrameExtractor(
          ffmpegPath: 'fake-ffmpeg',
          runner: runner,
        ),
        frameCount: 8,
      );

      expect(
        await loader.load(
          itemDirectory: root.path,
          videoPath: video.path,
          duration: Duration.zero,
        ),
        isNull,
      );
      expect(runner.calls, 0);
      expect(await readFrameMeta(root.path), isNull);
    });

    test('按未知时长抽出的旧缓存在时长已知后被重抽', () async {
      final Directory root = _tempDir('loader_stale');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final _FakeRunner runner = _FakeRunner();
      final FfmpegFrameExtractor extractor = FfmpegFrameExtractor(
        ffmpegPath: 'fake-ffmpeg',
        runner: runner,
      );
      // 模拟旧版本按 duration=0 抽出来的缓存：间隔退化成 1 秒，只覆盖片头。
      final FrameSetMeta? stale = await extractor.extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: Duration.zero,
        frameCount: 8,
      );
      expect(stale, isNotNull);
      expect(stale!.intervalSeconds, closeTo(1, 0.0001));
      expect(runner.calls, 1);

      final TimelineFrameLoader loader = TimelineFrameLoader(
        extractor: extractor,
        frameCount: 8,
      );
      final FrameSetMeta? fresh = await loader.load(
        itemDirectory: root.path,
        videoPath: video.path,
        duration: const Duration(seconds: 80),
      );
      expect(fresh, isNotNull);
      expect(fresh!.intervalSeconds, closeTo(10, 0.0001));
      expect(runner.calls, 2, reason: '间隔对不上必须重抽，不能复用片头那几帧');
    });
  });

  group('真 ffmpeg 集成（没装 ffmpeg 时跳过）', () {
    test('抽出的帧数与文件名从 f000 开始', () async {
      final String? ffmpeg = _findFfmpeg();
      if (ffmpeg == null) {
        markTestSkipped('本机没有 ffmpeg，跳过集成测试');
        return;
      }
      final Directory root = _tempDir('real');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'src.mp4'));

      // 造一个 6 秒的纯色测试视频
      final ProcessResult generated = await Process.run(ffmpeg, <String>[
        '-f', 'lavfi', '-i', 'testsrc=size=160x90:rate=25:duration=6',
        '-pix_fmt', 'yuv420p', '-y', video.path,
      ]);
      expect(generated.exitCode, 0, reason: '生成测试视频失败');

      final FrameSetMeta? meta = await FfmpegFrameExtractor(
        ffmpegPath: ffmpeg,
      ).extractFrames(
        videoPath: video.path,
        outputDirectory: root.path,
        duration: const Duration(seconds: 6),
        frameCount: 4,
        width: 80,
      );

      expect(meta, isNotNull);
      expect(meta!.frameCount, 4);
      final Directory framesDir = Directory(
        p.join(root.path, kFramesDirectoryName),
      );
      // 关键约束：image2 默认从 1 编号，必须靠 -start_number 0 对齐到 f000
      expect(File(p.join(framesDir.path, 'f000.jpg')).existsSync(), isTrue);
      expect(File(p.join(framesDir.path, 'f003.jpg')).existsSync(), isTrue);
      expect(File(p.join(framesDir.path, 'f004.jpg')).existsSync(), isFalse);

      // 再跑一次应命中缓存，不重新抽帧
      final FrameSetMeta? cached = await usableCachedFrames(
        outputDirectory: root.path,
        videoPath: video.path,
        frameCount: 4,
        width: 80,
      );
      expect(cached, isNotNull);
      expect(cached!.frameCount, 4);
    });
  });
}

/// 找可用的 ffmpeg：先看环境变量，再看 PATH。
String? _findFfmpeg() {
  final String? configured = Platform.environment['VSASR_FFMPEG_PATH'];
  if (configured != null && configured.isNotEmpty) return configured;
  for (final String candidate in kCommonFfmpegPaths) {
    if (File(candidate).existsSync()) return candidate;
  }
  try {
    final ProcessResult which = Process.runSync('which', <String>['ffmpeg']);
    if (which.exitCode == 0) {
      final String path = (which.stdout as String).trim();
      if (path.isNotEmpty) return path;
    }
  } on Object {
    return null;
  }
  return null;
}
