/// 媒体时长探测。
///
/// 影视墙卡片要显示片长、封面取帧要知道片子够不够长；桌面端用本机 ffmpeg
/// 读一次容器头，移动端没有可用的 ffmpeg，注入 [NoopDurationProbe] 即可，
/// 时长保持 0 而不是失败。
library;

import 'dart:io';

import 'package:vsasr_app/src/player/frame_extractor.dart'
    show resolveFfmpegExecutable;

/// 时长探测器抽象。
abstract interface class MediaDurationProbe {
  /// 返回 [videoPath] 的时长；探测不到（没有 ffmpeg、文件损坏）返回 null。
  Future<Duration?> probe(String videoPath);
}

/// 运行外部进程并带回完整输出；测试注入替身，不必真的装 ffmpeg。
typedef ProcessOutputRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

Future<ProcessResult> _runProcess(String executable, List<String> arguments) =>
    Process.run(executable, arguments);

/// 用本机 ffmpeg 探测。
///
/// `ffmpeg -i <文件>` 不带输出会以非零退出，但 stderr 已经打印了容器信息，
/// 其中的 `Duration: hh:mm:ss.xx` 就是片长；不解码任何帧，大文件也很快。
class FfmpegDurationProbe implements MediaDurationProbe {
  const FfmpegDurationProbe({this.ffmpegPath, this.runner = _runProcess});

  /// 显式指定 ffmpeg 路径；为空时依次用环境变量 `VSASR_FFMPEG_PATH`、
  /// 常见安装位置（Homebrew 等）与 PATH 里的 `ffmpeg`。
  final String? ffmpegPath;

  final ProcessOutputRunner runner;

  @override
  Future<Duration?> probe(String videoPath) async {
    try {
      final ProcessResult result = await runner(executable, <String>[
        '-hide_banner',
        '-i',
        videoPath,
      ]);
      return parseFfmpegDuration('${result.stderr}\n${result.stdout}');
    } on Object {
      return null;
    }
  }

  /// 实际使用的可执行文件。打包后的 macOS 应用由 Finder 启动时 PATH 里没有
  /// Homebrew，裸 `ffmpeg` 会「命令找不到」，必须查常见安装位置。
  String get executable => resolveFfmpegExecutable(
        explicit: ffmpegPath,
        environment: Platform.environment['VSASR_FFMPEG_PATH'],
        exists: (String path) => File(path).existsSync(),
      );
}

/// 不探测的占位实现。移动端与测试用。
class NoopDurationProbe implements MediaDurationProbe {
  const NoopDurationProbe({this.duration});

  /// 测试里可直接指定返回值。
  final Duration? duration;

  @override
  Future<Duration?> probe(String videoPath) async => duration;
}

final RegExp _kDurationLine = RegExp(
  r'Duration:\s*(\d+):(\d{1,2}):(\d{1,2})(?:\.(\d+))?',
);

/// 从 ffmpeg 的输出里解析 `Duration: hh:mm:ss.xx`。
///
/// 写着 `N/A`、没有这一行或解析出 0 都返回 null，调用方据此保持原值。
Duration? parseFfmpegDuration(String output) {
  final RegExpMatch? match = _kDurationLine.firstMatch(output);
  if (match == null) return null;
  final String fraction =
      (match.group(4) ?? '').padRight(3, '0').substring(0, 3);
  final Duration value = Duration(
    hours: int.parse(match.group(1)!),
    minutes: int.parse(match.group(2)!),
    seconds: int.parse(match.group(3)!),
    milliseconds: int.parse(fraction),
  );
  return value <= Duration.zero ? null : value;
}
