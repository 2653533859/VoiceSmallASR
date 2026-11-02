import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';

/// 记录命令行并按需伪造输出文件的进程替身。
class _RecordingRunner implements FrameProcessRunner {
  _RecordingRunner({this.exitCode = 0, this.writeOutput = true});

  final int? exitCode;
  final bool writeOutput;
  String? executable;
  List<String> arguments = const <String>[];

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    this.executable = executable;
    this.arguments = arguments;
    if (writeOutput && exitCode == 0) {
      await File(arguments.last).writeAsBytes(<int>[0xFF, 0xD8, 0xFF]);
    }
    return exitCode;
  }
}

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('vsasr_cover_test'));
  tearDown(() => root.deleteSync(recursive: true));

  group('coverSeekFor', () {
    test('时长未知或为 0 用默认时刻', () {
      expect(coverSeekFor(null), const Duration(seconds: 10));
      expect(
        coverSeekFor(Duration.zero, preferred: const Duration(seconds: 5)),
        const Duration(seconds: 5),
      );
    });

    test('长片用默认时刻，短片取中点以免越过片尾', () {
      expect(coverSeekFor(const Duration(minutes: 47)), const Duration(seconds: 10));
      expect(coverSeekFor(const Duration(seconds: 8)), const Duration(seconds: 4));
      expect(
        coverSeekFor(const Duration(seconds: 30), preferred: const Duration(seconds: 5)),
        const Duration(seconds: 5),
      );
      expect(
        coverSeekFor(const Duration(seconds: 6), preferred: const Duration(seconds: 5)),
        const Duration(seconds: 3),
      );
    });
  });

  group('FfmpegCoverExtractor', () {
    test('显式路径优先，并按 -ss/-i/-frames:v 1 抽一帧写进 cover.jpg', () async {
      final _RecordingRunner runner = _RecordingRunner();
      final FfmpegCoverExtractor extractor = FfmpegCoverExtractor(
        ffmpegPath: '/opt/tools/ffmpeg',
        runner: runner,
      );

      final String? name = await extractor.extractCover(
        videoPath: '/tmp/片.mp4',
        outputDirectory: root.path,
        seekTo: const Duration(seconds: 7),
      );

      expect(name, 'cover.jpg');
      expect(runner.executable, '/opt/tools/ffmpeg');
      expect(runner.arguments, <String>[
        '-ss',
        '7',
        '-i',
        '/tmp/片.mp4',
        '-frames:v',
        '1',
        '-q:v',
        '2',
        '-y',
        p.join(root.path, 'cover.jpg'),
      ]);
      expect(File(p.join(root.path, 'cover.jpg')).existsSync(), isTrue);
    });

    test('没有显式路径时按常见安装位置解析，而不是裸 ffmpeg', () {
      // 沙盒应用由 Finder 启动时 PATH 里没有 Homebrew，裸命令会静默失败；
      // 解析结果必须与工作室抽帧用的同一套查找链一致。
      final FfmpegCoverExtractor extractor = FfmpegCoverExtractor(
        runner: _RecordingRunner(),
      );
      final String? environment = Platform.environment['VSASR_FFMPEG_PATH'];

      final String resolved = extractor.executable;

      expect(
        resolved,
        resolveFfmpegExecutable(
          environment: environment,
          exists: (String path) => File(path).existsSync(),
        ),
      );
      if ((environment ?? '').isEmpty &&
          kCommonFfmpegPaths.any((String path) => File(path).existsSync())) {
        expect(kCommonFfmpegPaths, contains(resolved));
      }
    });

    test('ffmpeg 失败、起不来或没写出文件都返回 null', () async {
      Future<String?> run(_RecordingRunner runner) =>
          FfmpegCoverExtractor(runner: runner).extractCover(
            videoPath: '/tmp/a.mp4',
            outputDirectory: root.path,
          );

      expect(await run(_RecordingRunner(exitCode: 1)), isNull);
      expect(await run(_RecordingRunner(exitCode: null)), isNull);
      expect(await run(_RecordingRunner(writeOutput: false)), isNull);
    });
  });
}
