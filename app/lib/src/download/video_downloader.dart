/// 用 yt-dlp 下载在线视频，并把进度解析成界面能显示的形态。
///
/// 进度解析写成纯函数 [parseYtDlpLine]，进程启动通过 [DownloadProcessRunner]
/// 抽象出去，因此整条链路可以在没有 yt-dlp 的机器上单测。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/download/download_models.dart';

/// 解析 yt-dlp 的一行输出。无法识别时返回 null。
///
/// 只认 yt-dlp 的 `[download] 45.2% ... at 1.20MiB/s ETA 00:12` 和后处理
/// 阶段的固定标记，因此换用其它下载器时只要改这一个函数。
DownloadProgressState? parseYtDlpLine(String line) {
  final String text = line.trim();
  if (text.isEmpty) return null;

  if (text.startsWith('[download]')) {
    final RegExpMatch? percent = RegExp(
      r'(\d+(?:\.\d+)?)%',
    ).firstMatch(text);
    if (percent == null) return null;
    final double value = double.tryParse(percent.group(1)!) ?? 0;
    final RegExpMatch? speed = RegExp(
      r'at\s+([0-9][0-9.]*\s*[KMGT]?i?B/s)',
    ).firstMatch(text);
    final RegExpMatch? eta = RegExp(r'ETA\s+(\S+)').firstMatch(text);
    return DownloadProgressState(
      percent: (value / 100).clamp(0.0, 1.0),
      speed: speed?.group(1),
      eta: eta?.group(1),
      phase: '下载',
    );
  }

  const Map<String, (double, String)> phases = <String, (double, String)>{
    '[ExtractAudio]': (0.97, '提取音频'),
    '[VideoRemuxer]': (0.96, '重封装'),
    '[FixupM3u8]': (0.95, '修复容器'),
    '[FixupM4a]': (0.95, '修复容器'),
    '[FixupTimestamp]': (0.95, '修复容器'),
    '[Merger]': (0.98, '合并音视频'),
    '[EmbedSubtitle]': (0.99, '内嵌字幕'),
    '[Metadata]': (0.99, '写入元数据'),
  };
  for (final MapEntry<String, (double, String)> entry in phases.entries) {
    if (text.startsWith(entry.key)) {
      return DownloadProgressState(
        percent: entry.value.$1,
        phase: entry.value.$2,
      );
    }
  }
  return null;
}

/// 从 yt-dlp 输出里抽出错误信息。
String? parseYtDlpError(String line) {
  final String text = line.trim();
  if (text.startsWith('ERROR:')) return text.substring('ERROR:'.length).trim();
  return null;
}

/// 进程启动抽象。测试注入替身，生产走系统进程。
abstract interface class DownloadProcessRunner {
  /// 启动进程并逐行回吐标准输出/错误，返回退出码。
  ///
  /// [isCancelled] 每来一行检查一次，为真时立即杀掉进程。
  Future<int> run(
    String executable,
    List<String> arguments, {
    required void Function(String line) onStdoutLine,
    void Function(String line)? onStderrLine,
    bool Function()? isCancelled,
  });
}

/// 系统进程实现。
class SystemDownloadProcessRunner implements DownloadProcessRunner {
  const SystemDownloadProcessRunner();

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required void Function(String line) onStdoutLine,
    void Function(String line)? onStderrLine,
    bool Function()? isCancelled,
  }) async {
    final Process process;
    try {
      process = await Process.start(executable, arguments);
    } on ProcessException catch (error) {
      throw DownloadException('无法启动 $executable：${error.message}');
    }

    final Future<void> stdoutDone = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((String line) {
          onStdoutLine(line);
          if (isCancelled?.call() ?? false) process.kill();
        });
    final Future<void> stderrDone = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((String line) {
          onStderrLine?.call(line);
        });

    await Future.wait(<Future<void>>[stdoutDone, stderrDone]);
    return process.exitCode;
  }
}

/// 下载失败。
class DownloadException implements Exception {
  const DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 下载器抽象。测试注入替身。
abstract interface class VideoDownloader {
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  });
}

/// yt-dlp 下载器。
class YtDlpDownloader implements VideoDownloader {
  const YtDlpDownloader({
    required this.executable,
    this.runner = const SystemDownloadProcessRunner(),
  });

  final String executable;
  final DownloadProcessRunner runner;

  /// 构造一次下载所需的完整参数，暴露出来便于单测。
  static List<String> buildArguments({
    required String url,
    required DownloadOptions options,
    required String outputTemplate,
  }) {
    return <String>[
      '--newline',
      '--no-color',
      if (!options.allowPlaylist) '--no-playlist',
      '-f',
      options.format.selector,
      '-o',
      outputTemplate,
      if (options.withSubtitles) ...<String>[
        '--write-subs',
        '--write-auto-subs',
        '--sub-langs',
        options.subtitleLanguages.join(','),
      ],
      if (options.cookiesSource == CookiesSource.browser &&
          options.browserName != null)
        ...<String>['--cookies-from-browser', options.browserName!],
      if (options.cookiesSource == CookiesSource.file &&
          options.cookiesFile != null)
        ...<String>['--cookies', options.cookiesFile!],
      '--',
      url,
    ];
  }

  /// 输出文件名模板，沿用 Vimpo 的「标题 [ID 前段]」风格。
  static String outputTemplate(String outputDirectory) =>
      p.join(outputDirectory, '%(title).80B [%(id)s].%(ext)s');

  @override
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final String trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) {
      throw const DownloadException('链接不能为空');
    }
    final Uri? parsedUri = Uri.tryParse(trimmedUrl);
    if (parsedUri == null ||
        (parsedUri.scheme != 'http' && parsedUri.scheme != 'https') ||
        parsedUri.host.isEmpty) {
      throw const DownloadException('仅支持 http/https 视频链接');
    }
    final String template = outputTemplate(outputDirectory);
    final List<String> arguments = buildArguments(
      url: trimmedUrl,
      options: options,
      outputTemplate: template,
    );

    final List<String> errors = <String>[];
    final int exitCode = await runner.run(
      executable,
      arguments,
      onStdoutLine: (String line) {
        final String? error = parseYtDlpError(line);
        if (error != null) {
          errors.add(error);
          return;
        }
        final DownloadProgressState? state = parseYtDlpLine(line);
        if (state != null) onProgress?.call(state);
      },
      onStderrLine: (String line) {
        final String? error = parseYtDlpError(line);
        if (error != null) errors.add(error);
      },
      isCancelled: isCancelled,
    );

    if (isCancelled?.call() ?? false) {
      throw const DownloadException('已取消');
    }
    if (exitCode != 0) {
      throw DownloadException(
        errors.isEmpty
            ? 'yt-dlp 下载失败（退出码 $exitCode）'
            : 'yt-dlp 下载失败：${errors.join('；')}',
      );
    }
    return collectResult(outputDirectory);
  }

  /// 从输出目录里挑出媒体文件与字幕文件。
  ///
  /// 不用 yt-dlp 的 `--print` 是为了兼容老版本：直接按扩展名分拣更稳。
  static Future<DownloadResult> collectResult(String outputDirectory) async {
    final Directory directory = Directory(outputDirectory);
    if (!await directory.exists()) {
      throw const DownloadException('下载完成但没有找到输出目录');
    }
    final List<String> media = <String>[];
    final List<String> subtitles = <String>[];
    await for (final FileSystemEntity entry
        in directory.list(recursive: true)) {
      if (entry is! File) continue;
      final String name = p.basename(entry.path);
      if (name.endsWith('.part') ||
          name.endsWith('.ytdl') ||
          name.endsWith('.tmp') ||
          name.endsWith('.json')) {
        continue;
      }
      if (isSubtitleFileName(name)) {
        subtitles.add(entry.path);
      } else if (isMediaFileName(name)) {
        media.add(entry.path);
      }
    }
    if (media.isEmpty) {
      throw const DownloadException('下载完成但没有找到视频或音频文件');
    }
    media.sort(
      (String a, String b) =>
          File(b).lengthSync().compareTo(File(a).lengthSync()),
    );
    subtitles.sort();
    final String filePath = media.first;
    return DownloadResult(
      filePath: filePath,
      title: p.basenameWithoutExtension(filePath),
      subtitlePaths: subtitles,
    );
  }
}
