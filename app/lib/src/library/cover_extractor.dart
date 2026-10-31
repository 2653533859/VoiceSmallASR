/// 视频封面抽取。
///
/// 桌面端调用本机 ffmpeg 抽一帧；移动端没有可用的 ffmpeg 封装，注入
/// [NoopCoverExtractor] 即可，资料库会退化成占位封面而不是失败。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// 封面抽取器抽象。
abstract interface class CoverExtractor {
  /// 从 [videoPath] 抽一帧写入 [outputDirectory]，成功返回文件名，失败返回 null。
  Future<String?> extractCover({
    required String videoPath,
    required String outputDirectory,
    Duration seekTo,
  });
}

/// 使用本机 ffmpeg 抽帧。
class FfmpegCoverExtractor implements CoverExtractor {
  const FfmpegCoverExtractor({this.ffmpegPath});

  /// 显式指定 ffmpeg 路径；为空时依次用环境变量 `VSASR_FFMPEG_PATH` 与 `ffmpeg`。
  final String? ffmpegPath;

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
      final ProcessResult result = await Process.run(_executable, <String>[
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
      if (result.exitCode != 0) return null;
      if (!await File(output).exists()) return null;
      return coverFileName;
    } on Object {
      return null;
    }
  }

  String get _executable =>
      ffmpegPath ??
      Platform.environment['VSASR_FFMPEG_PATH'] ??
      'ffmpeg';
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
