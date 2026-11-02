/// 视频封面抽取。
///
/// 桌面端调用本机 ffmpeg 抽一帧；移动端没有可用的 ffmpeg 封装，注入
/// [NoopCoverExtractor] 即可，资料库会退化成占位封面而不是失败。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/player/frame_extractor.dart'
    show FrameProcessRunner, SystemFrameProcessRunner, resolveFfmpegExecutable;

/// 封面抽取器抽象。
abstract interface class CoverExtractor {
  /// 从 [videoPath] 抽一帧写入 [outputDirectory]，成功返回文件名，失败返回 null。
  Future<String?> extractCover({
    required String videoPath,
    required String outputDirectory,
    Duration seekTo,
  });
}

/// 封面取帧时刻：默认 [preferred]；时长已知但不够长时取中点，
/// 否则 `-ss` 越过片尾抽不到帧，短片永远没封面。
Duration coverSeekFor(
  Duration? duration, {
  Duration preferred = const Duration(seconds: 10),
}) {
  if (duration == null || duration <= Duration.zero) return preferred;
  if (duration > preferred * 2) return preferred;
  return duration ~/ 2;
}

/// 使用本机 ffmpeg 抽帧。
class FfmpegCoverExtractor implements CoverExtractor {
  const FfmpegCoverExtractor({
    this.ffmpegPath,
    this.runner = const SystemFrameProcessRunner(),
  });

  /// 显式指定 ffmpeg 路径；为空时依次用环境变量 `VSASR_FFMPEG_PATH`、
  /// 常见安装位置（Homebrew 等）与 PATH 里的 `ffmpeg`。
  final String? ffmpegPath;

  /// 进程入口；测试注入替身，不必真的装 ffmpeg。
  final FrameProcessRunner runner;

  static const String coverFileName = 'cover.jpg';

  @override
  Future<String?> extractCover({
    required String videoPath,
    required String outputDirectory,
    Duration seekTo = const Duration(seconds: 10),
  }) async {
    final String output = p.join(outputDirectory, coverFileName);
    final int seconds = seekTo.inSeconds < 0 ? 0 : seekTo.inSeconds;
    try {
      final int? exitCode = await runner.run(executable, <String>[
        '-ss',
        '$seconds',
        '-i',
        videoPath,
        '-frames:v',
        '1',
        '-q:v',
        '2',
        '-y',
        output,
      ]);
      if (exitCode != 0) return null;
      if (!await File(output).exists()) return null;
      return coverFileName;
    } on Object {
      return null;
    }
  }

  /// 实际使用的可执行文件。打包后的 macOS 应用由 Finder 启动时 PATH 里没有
  /// Homebrew，裸 `ffmpeg` 会「命令找不到」而静默没封面，必须查常见安装位置
  /// （工作室抽帧早已这么做，封面这条路之前漏了）。
  String get executable => resolveFfmpegExecutable(
        explicit: ffmpegPath,
        environment: Platform.environment['VSASR_FFMPEG_PATH'],
        exists: (String path) => File(path).existsSync(),
      );
}

/// 不抽帧的占位实现。移动端与测试用。
class NoopCoverExtractor implements CoverExtractor {
  const NoopCoverExtractor({this.resultFileName});

  /// 测试里可直接指定返回的文件名。
  final String? resultFileName;

  @override
  Future<String?> extractCover({
    required String videoPath,
    required String outputDirectory,
    Duration seekTo = const Duration(seconds: 10),
  }) async {
    final String? name = resultFileName;
    if (name == null) return null;
    await File(p.join(outputDirectory, name)).writeAsString('');
    return name;
  }
}
