/// 片段导出：把条目的入出点导成一个独立视频文件。
///
/// 这是"多轨剪辑"里唯一能在字幕工作台里说得通的部分——用户标记了片段，
/// 总得能把那一段拿出来。真正的多轨拼接、转场、时间线拖拽仍然不做。
///
/// 两种模式：
/// - [ClipExportMode.accurate]：重编码，起止点按帧精确，慢；
/// - [ClipExportMode.fast]：流复制，几乎瞬间完成，但起点会对齐到关键帧（可能偏早）。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/video/watermark.dart';

/// 导出模式。
enum ClipExportMode {
  /// 重编码，帧精确。
  accurate,

  /// 流复制，快但起点可能对齐到关键帧。
  fast,
}

/// 一次导出请求。
class ClipExportRequest {
  const ClipExportRequest({
    required this.videoPath,
    required this.outputPath,
    required this.clip,
    this.mode = ClipExportMode.accurate,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
  });

  final String videoPath;
  final String outputPath;
  final LibraryClip clip;
  final ClipExportMode mode;

  /// 叠加的用户文字。开了就必须重编码（见 [buildClipExportArgs]）。
  final WatermarkSettings watermark;

  /// `drawtext` 要的字体文件路径；为空表示本平台没找到可用字体。
  final String watermarkFontFile;
}

/// 构造 ffmpeg 参数。
///
/// `-ss` 放在 `-i` 之前：先快速跳到附近关键帧再精解码，长短视频都受得住。
/// `-t` 用"时长"而不是 `-to`：`-ss` 前置时 `-to` 是相对输入原点的，容易算错。
List<String> buildClipExportArgs(ClipExportRequest request) {
  final double start = _seconds(request.clip.start);
  final double duration = _seconds(request.clip.end - request.clip.start);
  final String startArg = start.toStringAsFixed(3);
  final String durationArg = (duration <= 0 ? 0 : duration).toStringAsFixed(3);
  // 水印要画在画面上，必然重编码——流复制模式下自动退回重编码路径。
  final bool reencode =
      request.mode == ClipExportMode.accurate || request.watermark.active;
  if (reencode) {
    final List<String> arguments = <String>[
      '-ss',
      startArg,
      '-i',
      request.videoPath,
      '-t',
      durationArg,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '20',
      '-c:a',
      'aac',
      '-b:a',
      '160k',
      '-movflags',
      '+faststart',
    ];
    final String? watermark = buildWatermarkFilter(
      request.watermark,
      fontFile: request.watermarkFontFile,
    );
    if (watermark != null) {
      arguments
        ..add('-vf')
        ..add(watermark);
    }
    arguments
      ..add('-y')
      ..add(request.outputPath);
    return arguments;
  }
  // 注意：这里**不能**加 `-avoid_negative_ts make_zero`。
  // 实测（10s 源、切 2.3s 起 3.2s 长）加了这个参数输出 5.62s，
  // 不加是 3.34s（多出的 0.14s 是流复制对齐到关键帧的正常偏差）。
  return <String>[
    '-ss',
    startArg,
    '-i',
    request.videoPath,
    '-t',
    durationArg,
    '-c',
    'copy',
    '-y',
    request.outputPath,
  ];
}

double _seconds(Duration value) =>
    value.inMicroseconds / Duration.microsecondsPerSecond;

/// 生成导出文件名：`<原名> [00-12-00-34].mp4`。
///
/// 时间里的冒号、斜杠都不能进文件名，统一换成短横。
String clipOutputFileName({
  required String sourcePath,
  required LibraryClip clip,
  String extension = 'mp4',
}) {
  final String base = p.basenameWithoutExtension(sourcePath).trim();
  final String safeBase = base.isEmpty ? '片段' : base;
  final String label = (clip.label ?? '').trim();
  final String stamp =
      '${_clock(clip.start)}-${_clock(clip.end)}';
  final String prefix = label.isEmpty ? safeBase : label;
  return _sanitize('$prefix [$stamp].$extension');
}

/// `mm-ss` 形式，小时存在时补上 `hh-`。
String _clock(Duration value) {
  final int total = value.inSeconds < 0 ? 0 : value.inSeconds;
  final int hours = total ~/ 3600;
  final int minutes = (total % 3600) ~/ 60;
  final int seconds = total % 60;
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) return '${hours.toString().padLeft(2, '0')}-$mm-$ss';
  return '$mm-$ss';
}

/// 去掉文件名里操作系统不接受的字符。
String _sanitize(String name) {
  final StringBuffer buffer = StringBuffer();
  for (final int unit in name.codeUnits) {
    final String ch = String.fromCharCode(unit);
    final bool illegal =
        ch == '/' ||
        ch == '\\' ||
        ch == ':' ||
        ch == '*' ||
        ch == '?' ||
        ch == '"' ||
        ch == '<' ||
        ch == '>' ||
        ch == '|' ||
        ch == '\n' ||
        ch == '\r';
    buffer.write(illegal ? '_' : ch);
  }
  final String result = buffer.toString().trim();
  return result.isEmpty ? '片段.mp4' : result;
}

/// 在 [directory] 里挑一个不冲突的路径：重名时追加 `(2)`、`(3)`…
///
/// [exists] 由调用方注入（真实文件系统或测试里的内存集合）。
String uniqueOutputPath(
  String directory,
  String fileName, {
  required bool Function(String path) exists,
}) {
  final String first = p.join(directory, fileName);
  if (!exists(first)) return first;
  final String base = p.basenameWithoutExtension(fileName);
  final String extension = p.extension(fileName);
  for (int index = 2; index < 1000; index++) {
    final String next = p.join(directory, '$base ($index)$extension');
    if (!exists(next)) return next;
  }
  return first;
}

/// 导出进程抽象。测试注入替身，生产跑真实 ffmpeg。
abstract interface class ClipProcessRunner {
  Future<int?> run(String executable, List<String> arguments);
}

/// 真实进程实现。
class SystemClipProcessRunner implements ClipProcessRunner {
  const SystemClipProcessRunner();

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    try {
      final ProcessResult result = await Process.run(executable, arguments);
      return result.exitCode;
    } on Object {
      return null;
    }
  }
}

/// 片段导出器。
abstract interface class ClipExporter {
  /// 成功返回输出文件路径，失败返回 null。
  Future<String?> export({
    required String videoPath,
    required String outputPath,
    required LibraryClip clip,
    ClipExportMode mode,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  });
}

/// 用本机 ffmpeg 导出。
class FfmpegClipExporter implements ClipExporter {
  const FfmpegClipExporter({
    this.ffmpegPath,
    this.runner = const SystemClipProcessRunner(),
  });

  final String? ffmpegPath;
  final ClipProcessRunner runner;

  @override
  Future<String?> export({
    required String videoPath,
    required String outputPath,
    required LibraryClip clip,
    ClipExportMode mode = ClipExportMode.accurate,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  }) async {
    if (clip.end <= clip.start) return null;
    if (!await File(videoPath).exists()) return null;
    final Directory parent = Directory(p.dirname(outputPath));
    try {
      await parent.create(recursive: true);
    } on Object {
      return null;
    }
    final int? exitCode = await runner.run(
      _executable,
      buildClipExportArgs(
        ClipExportRequest(
          videoPath: videoPath,
          outputPath: outputPath,
          clip: clip,
          mode: mode,
          watermark: watermark,
          watermarkFontFile: watermarkFontFile,
        ),
      ),
    );
    if (exitCode != 0) return null;
    final File output = File(outputPath);
    if (!await output.exists()) return null;
    // 0 字节说明 ffmpeg 报错前先建了文件，同样算失败。
    if (await output.length() <= 0) return null;
    return outputPath;
  }

  String get _executable =>
      ffmpegPath ?? Platform.environment['VSASR_FFMPEG_PATH'] ?? 'ffmpeg';
}

/// 不导出的占位实现。移动端与测试用。
class NoopClipExporter implements ClipExporter {
  const NoopClipExporter({this.result});

  /// 测试里可直接指定返回的输出路径。
  final String? result;

  @override
  Future<String?> export({
    required String videoPath,
    required String outputPath,
    required LibraryClip clip,
    ClipExportMode mode = ClipExportMode.accurate,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  }) async => result;
}
