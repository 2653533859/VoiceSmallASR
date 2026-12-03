/// 基于系统 yt-dlp 的音视频下载与字幕提取管线。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class YtDlpProgress {
  const YtDlpProgress({
    required this.percentage,
    required this.speed,
    required this.eta,
    required this.statusText,
  });

  final double percentage;
  final String speed;
  final String eta;
  final String statusText;
}

class YtDlpDownloadResult {
  const YtDlpDownloadResult({
    required this.mediaPath,
    this.subtitlePaths = const <String>[],
  });

  final String mediaPath;
  final List<String> subtitlePaths;
}

class YtDlpDownloader {
  const YtDlpDownloader({this.customExecutablePath});

  final String? customExecutablePath;

  /// 检测系统中是否存在可用的 yt-dlp 二进制。
  Future<String?> resolveExecutable() async {
    if (customExecutablePath != null && await File(customExecutablePath!).exists()) {
      return customExecutablePath;
    }
    final List<String> candidates = <String>[
      'yt-dlp',
      '/opt/homebrew/bin/yt-dlp',
      '/usr/local/bin/yt-dlp',
      '/usr/bin/yt-dlp',
    ];
    for (final String path in candidates) {
      try {
        final ProcessResult result = await Process.run(path, const <String>['--version']);
        if (result.exitCode == 0) {
          return path;
        }
      } on Object catch (_) {}
    }
    return null;
  }

  /// 检查当前是否可用。
  Future<bool> isAvailable() async {
    final String? exe = await resolveExecutable();
    return exe != null;
  }

  /// 下载视频与字幕。
  Future<YtDlpDownloadResult> download({
    required String url,
    required Directory outputDirectory,
    void Function(YtDlpProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final String trimmedUrl = url.trim();
    final Uri? parsedUri = Uri.tryParse(trimmedUrl);
    if (parsedUri == null ||
        (parsedUri.scheme != 'http' && parsedUri.scheme != 'https') ||
        parsedUri.host.isEmpty) {
      throw ArgumentError.value(url, 'url', '仅支持 http/https 视频链接');
    }
    final String? exe = await resolveExecutable();
    if (exe == null) {
      throw const FileSystemException('系统中未安装 yt-dlp，请使用 brew install yt-dlp 或配置路径');
    }

    if (!await outputDirectory.exists()) {
      await outputDirectory.create(recursive: true);
    }

    // 格式优先：mp4 容器优先，写入所有原声字幕
    final List<String> args = <String>[
      '--no-playlist',
      '-f',
      'bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/best',
      '--write-sub',
      '--write-auto-sub',
      '--sub-lang',
      'all',
      '--sub-format',
      'srt/vtt',
      '-o',
      p.join(outputDirectory.path, '%(title)s.%(ext)s'),
      '--newline',
      '--',
      trimmedUrl,
    ];

    final Process process = await Process.start(exe, args);

    final RegExp progressRegex = RegExp(
      r'\[download\]\s+(\d+(?:\.\d+)?)%\s+of\s+~?\s*([\d\.]+\w+)\s+at\s+([\d\.]+\w+\/s)\s+ETA\s+([\d:]+)',
    );

    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) {
      final Match? match = progressRegex.firstMatch(line);
      if (match != null) {
        final double percent =
            (double.tryParse(match.group(1) ?? '0') ?? 0.0) / 100.0;
        final String speed = match.group(3) ?? '';
        final String eta = match.group(4) ?? '';
        onProgress?.call(
          YtDlpProgress(
            percentage: percent,
            speed: speed,
            eta: eta,
            statusText:
                '正在下载… ${(percent * 100).toStringAsFixed(1)}% ($speed, ETA $eta)',
          ),
        );
      }
    });

    final Timer cancelTimer = Timer.periodic(
      const Duration(milliseconds: 200),
      (Timer timer) {
        if (isCancelled?.call() ?? false) {
          process.kill();
          timer.cancel();
        }
      },
    );

    final int exitCode = await process.exitCode;
    cancelTimer.cancel();

    if (exitCode != 0 && (isCancelled?.call() ?? false)) {
      throw const YtDlpCancellationException('下载已被用户取消');
    }
    if (exitCode != 0) {
      throw ProcessException(exe, args, 'yt-dlp 执行失败，退出码：$exitCode', exitCode);
    }

    // 扫描下载的文件
    final List<FileSystemEntity> files = await outputDirectory.list().toList();
    String? mediaPath;
    final List<String> subPaths = <String>[];

    for (final FileSystemEntity entity in files) {
      if (entity is File) {
        final String ext = p.extension(entity.path).toLowerCase();
        if (<String>[
          '.mp4',
          '.mkv',
          '.webm',
          '.ts',
          '.m4a',
          '.mp3',
          '.wav'
        ].contains(ext)) {
          mediaPath = entity.path;
        } else if (<String>['.srt', '.vtt'].contains(ext)) {
          subPaths.add(entity.path);
        }
      }
    }

    if (mediaPath == null) {
      throw const FileSystemException('下载完成，但在输出目录中未找到媒体文件');
    }

    return YtDlpDownloadResult(mediaPath: mediaPath, subtitlePaths: subPaths);
  }
}

class YtDlpCancellationException implements Exception {
  const YtDlpCancellationException(this.message);
  final String message;
  @override
  String toString() => message;
}
