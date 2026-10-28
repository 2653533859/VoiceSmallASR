/// 基于系统 FFmpeg 的视频快速无损切片导出。
library;

import 'dart:io';
import 'package:path/path.dart' as p;

class VideoClipResult {
  const VideoClipResult({
    required this.outputPath,
    required this.startSeconds,
    required this.endSeconds,
    required this.bytes,
  });

  final String outputPath;
  final double startSeconds;
  final double endSeconds;
  final int bytes;
}

class VideoClipExporter {
  const VideoClipExporter({this.ffmpegExecutable});

  final String? ffmpegExecutable;

  /// 检测系统中可用的 ffmpeg 执行路径。
  Future<String?> resolveFfmpeg() async {
    if (ffmpegExecutable != null && await File(ffmpegExecutable!).exists()) {
      return ffmpegExecutable;
    }
    final List<String> candidates = <String>[
      'ffmpeg',
      '/opt/homebrew/bin/ffmpeg',
      '/usr/local/bin/ffmpeg',
      '/usr/bin/ffmpeg',
    ];
    for (final String path in candidates) {
      try {
        final ProcessResult result = await Process.run(path, const <String>['-version']);
        if (result.exitCode == 0) {
          return path;
        }
      } on Object catch (_) {}
    }
    return null;
  }

  /// 无损截取选区视频（stream copy，毫秒级快速导出）。
  Future<VideoClipResult> cutClip({
    required String inputPath,
    required String outputDirectory,
    required double startSeconds,
    required double endSeconds,
    String? customBaseName,
  }) async {
    if (startSeconds < 0 || endSeconds <= startSeconds) {
      throw ArgumentError('切片起止时间无效: start=$startSeconds, end=$endSeconds');
    }
    if (!await File(inputPath).exists()) {
      throw FileSystemException('源视频文件不存在: $inputPath');
    }

    final String? ffmpeg = await resolveFfmpeg();
    if (ffmpeg == null) {
      throw const FileSystemException('系统中未检测到 ffmpeg，请先安装 ffmpeg 后导出视频切片');
    }

    final Directory outDir = Directory(outputDirectory);
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }

    final String ext = p.extension(inputPath);
    final String base = customBaseName ?? p.basenameWithoutExtension(inputPath);
    final String clipName = '${base}_clip_${startSeconds.toStringAsFixed(1)}s-${endSeconds.toStringAsFixed(1)}s$ext';
    final String outputPath = p.join(outDir.path, clipName);

    // 参数：-ss 起点 -to 终点 -c copy (无损复用编解码流) -avoid_negative_ts make_zero (重置时间戳为0)
    final List<String> args = <String>[
      '-y',
      '-ss',
      startSeconds.toStringAsFixed(3),
      '-to',
      endSeconds.toStringAsFixed(3),
      '-i',
      inputPath,
      '-c',
      'copy',
      '-avoid_negative_ts',
      'make_zero',
      outputPath,
    ];

    final ProcessResult result = await Process.run(ffmpeg, args);
    if (result.exitCode != 0) {
      throw ProcessException(
        ffmpeg,
        args,
        '视频切片失败：${result.stderr}',
        result.exitCode,
      );
    }

    final File outFile = File(outputPath);
    final int bytes = await outFile.length();

    return VideoClipResult(
      outputPath: outputPath,
      startSeconds: startSeconds,
      endSeconds: endSeconds,
      bytes: bytes,
    );
  }
}
