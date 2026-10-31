import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/clip_exporter.dart';
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';

class _FakeRunner implements ClipProcessRunner {
  _FakeRunner({this.exitCode = 0, this.createOutput = true});

  final int exitCode;
  final bool createOutput;
  List<String> lastArguments = const <String>[];
  String? lastExecutable;
  int calls = 0;

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    calls++;
    lastExecutable = executable;
    lastArguments = arguments;
    if (exitCode != 0) return exitCode;
    if (createOutput) {
      final String out = arguments.last;
      await File(out).writeAsString('fake-video-bytes');
    }
    return 0;
  }
}

const LibraryClip _clip = LibraryClip(
  start: Duration(seconds: 12, milliseconds: 300),
  end: Duration(seconds: 34, milliseconds: 500),
  label: '开场白',
);

void main() {
  group('buildClipExportArgs', () {
    test('精确模式重编码并带 faststart', () {
      final List<String> args = buildClipExportArgs(
        const ClipExportRequest(
          videoPath: '/tmp/a.mp4',
          outputPath: '/tmp/out.mp4',
          clip: _clip,
        ),
      );

      expect(args[0], '-ss');
      expect(args[1], '12.300');
      expect(args[2], '-i');
      expect(args[3], '/tmp/a.mp4');
      // 用时长而不是 -to：-ss 前置时 -to 是相对输入原点的
      expect(args[4], '-t');
      expect(args[5], '22.200');
      expect(args, containsAllInOrder(<String>['-c:v', 'libx264']));
      expect(args, contains('aac'));
      expect(args, contains('+faststart'));
      expect(args.last, '/tmp/out.mp4');
    });

    test('快速模式流复制', () {
      final List<String> args = buildClipExportArgs(
        const ClipExportRequest(
          videoPath: '/tmp/a.mp4',
          outputPath: '/tmp/out.mp4',
          clip: _clip,
          mode: ClipExportMode.fast,
        ),
      );
      expect(args, containsAllInOrder(<String>['-c', 'copy']));
      expect(args, isNot(contains('libx264')));
      // 加了 make_zero 会让输出时长翻倍（实测 3.2s 的片段出成 5.62s）
      expect(args, isNot(contains('make_zero')));
    });

    test('起点晚于终点时时长按 0 处理，不产出负值', () {
      final List<String> args = buildClipExportArgs(
        const ClipExportRequest(
          videoPath: '/tmp/a.mp4',
          outputPath: '/tmp/out.mp4',
          clip: LibraryClip(
            start: Duration(seconds: 10),
            end: Duration(seconds: 5),
          ),
        ),
      );
      expect(args[args.indexOf('-t') + 1], '0.000');
    });
  });

  group('clipOutputFileName', () {
    test('带标签时用标签 + 时间戳', () {
      expect(
        clipOutputFileName(sourcePath: '/tmp/讲座.mp4', clip: _clip),
        '开场白 [00-12-00-34].mp4',
      );
    });

    test('没有标签时退回原文件名', () {
      expect(
        clipOutputFileName(
          sourcePath: '/tmp/讲座 第一讲.mp4',
          clip: const LibraryClip(
            start: Duration(seconds: 5),
            end: Duration(seconds: 65),
          ),
        ),
        '讲座 第一讲 [00-05-01-05].mp4',
      );
    });

    test('超过一小时的片段带上小时', () {
      expect(
        clipOutputFileName(
          sourcePath: '/tmp/a.mp4',
          clip: const LibraryClip(
            start: Duration(hours: 1, minutes: 2, seconds: 3),
            end: Duration(hours: 2, minutes: 0, seconds: 0),
          ),
        ),
        'a [01-02-03-02-00-00].mp4',
      );
    });

    test('非法文件名字符被替换', () {
      final String name = clipOutputFileName(
        sourcePath: '/tmp/a.mp4',
        clip: const LibraryClip(
          start: Duration.zero,
          end: Duration(seconds: 3),
          label: 'a/b:c*d?',
        ),
      );
      expect(name.contains('/'), isFalse);
      expect(name.contains(':'), isFalse);
      expect(name.contains('*'), isFalse);
      expect(name.contains('?'), isFalse);
    });
  });

  group('FfmpegClipExporter', () {
    test('成功后返回输出路径', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_clip_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final _FakeRunner runner = _FakeRunner();
      final String out = p.join(root.path, 'out.mp4');

      final String? result = await FfmpegClipExporter(
        ffmpegPath: 'fake-ffmpeg',
        runner: runner,
      ).export(videoPath: video.path, outputPath: out, clip: _clip);

      expect(result, out);
      expect(runner.calls, 1);
      expect(runner.lastExecutable, 'fake-ffmpeg');
      expect(File(out).existsSync(), isTrue);
    });

    test('ffmpeg 失败或没产出文件时返回 null', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_clipf_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');

      expect(
        await FfmpegClipExporter(
          ffmpegPath: 'fake-ffmpeg',
          runner: _FakeRunner(exitCode: 1),
        ).export(
          videoPath: video.path,
          outputPath: p.join(root.path, 'out.mp4'),
          clip: _clip,
        ),
        isNull,
      );

      expect(
        await FfmpegClipExporter(
          ffmpegPath: 'fake-ffmpeg',
          runner: _FakeRunner(createOutput: false),
        ).export(
          videoPath: video.path,
          outputPath: p.join(root.path, 'out2.mp4'),
          clip: _clip,
        ),
        isNull,
      );
    });

    test('区间非法或源文件不存在时直接返回 null', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_clipi_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'a.mp4'))
        ..writeAsStringSync('fake');
      final FfmpegClipExporter exporter = FfmpegClipExporter(
        ffmpegPath: 'fake-ffmpeg',
        runner: _FakeRunner(),
      );

      expect(
        await exporter.export(
          videoPath: video.path,
          outputPath: p.join(root.path, 'x.mp4'),
          clip: const LibraryClip(
            start: Duration(seconds: 5),
            end: Duration(seconds: 5),
          ),
        ),
        isNull,
      );
      expect(
        await exporter.export(
          videoPath: p.join(root.path, 'missing.mp4'),
          outputPath: p.join(root.path, 'y.mp4'),
          clip: _clip,
        ),
        isNull,
      );
    });
  });

  group('真 ffmpeg 集成（没装 ffmpeg 时跳过）', () {
    test('精确模式时长准确，快速模式不会因参数出错而变长', () async {
      final String? ffmpeg = _findTool('ffmpeg');
      final String? ffprobe = _findTool('ffprobe');
      if (ffmpeg == null || ffprobe == null) {
        markTestSkipped('本机没有 ffmpeg/ffprobe，跳过集成测试');
        return;
      }
      final Directory root = Directory.systemTemp.createTempSync('vsasr_clipx_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File video = File(p.join(root.path, 'src.mp4'));

      final ProcessResult generated = await Process.run(ffmpeg, <String>[
        '-f', 'lavfi', '-i', 'testsrc=size=160x90:rate=25:duration=10',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=10',
        '-pix_fmt', 'yuv420p', '-shortest', '-y', video.path,
      ]);
      expect(generated.exitCode, 0, reason: '生成测试视频失败');

      const LibraryClip clip = LibraryClip(
        start: Duration(milliseconds: 2300),
        end: Duration(milliseconds: 5500),
      );
      final FfmpegClipExporter exporter = FfmpegClipExporter(
        ffmpegPath: ffmpeg,
      );

      final String accuratePath = p.join(root.path, 'accurate.mp4');
      expect(
        await exporter.export(
          videoPath: video.path,
          outputPath: accuratePath,
          clip: clip,
        ),
        accuratePath,
      );
      final double accurate = await _durationOf(ffprobe, accuratePath);
      expect(accurate, closeTo(3.2, 0.2));

      final String fastPath = p.join(root.path, 'fast.mp4');
      expect(
        await exporter.export(
          videoPath: video.path,
          outputPath: fastPath,
          clip: clip,
          mode: ClipExportMode.fast,
        ),
        fastPath,
      );
      final double fast = await _durationOf(ffprobe, fastPath);
      // 流复制会多出关键帧对齐的偏差，但不该接近源片长度
      expect(fast, greaterThan(3.0));
      expect(fast, lessThan(4.2));
    });
  });
  group('uniqueOutputPath', () {
    test('不冲突时原样返回', () {
      expect(
        uniqueOutputPath('/tmp', 'a.mp4', exists: (String _) => false),
        '/tmp/a.mp4',
      );
    });

    test('冲突时追加序号', () {
      final Set<String> taken = <String>{'/tmp/a.mp4', '/tmp/a (2).mp4'};
      expect(
        uniqueOutputPath('/tmp', 'a.mp4', exists: taken.contains),
        '/tmp/a (3).mp4',
      );
    });
  });

  group('LibraryController.exportClip', () {
    test('条目缺失或没有媒体路径时报错并返回 null', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_ctr_');
      addTearDown(() => root.deleteSync(recursive: true));
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
        clipExporter: const NoopClipExporter(result: '/tmp/out.mp4'),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));

      expect(
        await controller.exportClip('missing', _clip, outputPath: '/tmp/o.mp4'),
        isNull,
      );
      expect(controller.error, contains('找不到'));

      final LibraryItem orphan = LibraryItem(
        id: LibraryItem.newId('orphan'),
        title: '没有媒体',
      );
      await const MediaLibraryStore().saveItem(controller.library!, orphan);
      await controller.refresh();

      expect(
        await controller.exportClip(orphan.id, _clip, outputPath: '/tmp/o.mp4'),
        isNull,
      );
      expect(controller.error, contains('原媒体缺失'));
    });

    test('导出器返回路径时原样传出', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_ctr2_');
      addTearDown(() => root.deleteSync(recursive: true));
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
        clipExporter: const NoopClipExporter(result: '/tmp/out.mp4'),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo(
        '/tmp/a.mp4',
        title: 'a',
      );

      expect(
        await controller.exportClip(item!.id, _clip, outputPath: '/tmp/o.mp4'),
        '/tmp/out.mp4',
      );
    });
  });
}

String? _findTool(String name) {
  for (final String candidate in <String>[
    '/opt/homebrew/bin/$name',
    '/usr/local/bin/$name',
    '/usr/bin/$name',
  ]) {
    if (File(candidate).existsSync()) return candidate;
  }
  try {
    final ProcessResult which = Process.runSync('which', <String>[name]);
    if (which.exitCode == 0) {
      final String path = (which.stdout as String).trim();
      if (path.isNotEmpty) return path;
    }
  } on Object {
    return null;
  }
  return null;
}

Future<double> _durationOf(String ffprobe, String path) async {
  final ProcessResult result = await Process.run(ffprobe, <String>[
    '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', path,
  ]);
  return double.parse((result.stdout as String).trim());
}
