/// 使用系统 FFmpeg 将字幕烧录进视频文件。
///
/// 项目不把 FFmpeg 二进制打进安装包：桌面用户需要自行安装 `ffmpeg`，
/// 或通过 `VSASR_FFMPEG_PATH` 指定可执行文件路径。Android 走系统
/// MediaCodec/MediaMuxer，不依赖进程级 FFmpeg。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/video/subtitle_line_split.dart';

typedef HardSubtitleProgress = void Function(double? progress);

class HardSubtitleEncodeException implements Exception {
  const HardSubtitleEncodeException(this.message);

  final String message;

  @override
  String toString() => 'HardSubtitleEncodeException: $message';
}

abstract interface class HardSubtitleEncoder {
  Future<void> encode({
    required String inputPath,
    required String outputPath,
    required TranscriptionResult result,
    required SubtitleStyle style,
    HardSubtitleProgress? onProgress,
  });
}

/// 使用 Android 系统 MediaCodec/MediaMuxer 生成硬字幕视频。
///
/// 输出路径可以是 Android SAF 返回的 `content://` URI；原生侧通过文件描述符
/// 写出，不需要把整段视频读进 Dart 内存。
class AndroidHardSubtitleEncoder implements HardSubtitleEncoder {
  static const MethodChannel _channel = MethodChannel('vsasr/hard_subtitle');

  @override
  Future<void> encode({
    required String inputPath,
    required String outputPath,
    required TranscriptionResult result,
    required SubtitleStyle style,
    HardSubtitleProgress? onProgress,
  }) async {
    if (inputPath.trim().isEmpty || outputPath.trim().isEmpty) {
      throw const HardSubtitleEncodeException('输入和输出视频路径不能为空');
    }
    if (!File(inputPath).existsSync()) {
      throw HardSubtitleEncodeException('输入视频不存在：$inputPath');
    }
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    onProgress?.call(0.0);
    try {
      await _channel.invokeMethod<void>('encode', <String, Object?>{
        'inputPath': inputPath,
        'outputPath': outputPath,
        'segments': result.segments
            .map(
              (Segment segment) => <String, Object?>{
                'start': segment.start,
                'end': segment.end,
                'text': segment.text,
                'translation': segment.translation,
                'speaker': segment.speaker,
              },
            )
            .toList(growable: false),
        'style': style.toJson(),
      });
      onProgress?.call(1.0);
    } on PlatformException catch (error) {
      throw HardSubtitleEncodeException(error.message ?? 'Android 硬字幕编码失败');
    } on MissingPluginException {
      throw const HardSubtitleEncodeException('当前 Android 构建未包含硬字幕编码模块');
    }
  }
}

/// 基于本机 FFmpeg 的桌面硬字幕编码器。
class FfmpegHardSubtitleEncoder implements HardSubtitleEncoder {
  FfmpegHardSubtitleEncoder({String? executable})
    : executable = executable ?? _defaultFfmpegExecutable();

  final String executable;

  @override
  Future<void> encode({
    required String inputPath,
    required String outputPath,
    required TranscriptionResult result,
    required SubtitleStyle style,
    HardSubtitleProgress? onProgress,
  }) async {
    _validatePaths(inputPath, outputPath);
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    final Directory subtitleDirectory = await Directory.systemTemp.createTemp(
      'vsasr-hard-subtitles-',
    );
    final File assFile = File(p.join(subtitleDirectory.path, 'subtitles.ass'));
    try {
      await assFile.writeAsString(buildAssSubtitle(result, style));
      onProgress?.call(0.0);
      final List<String> arguments = <String>[
        '-hide_banner',
        '-nostdin',
        '-loglevel',
        'error',
        '-y',
        '-progress',
        'pipe:1',
        '-i',
        inputPath,
        '-map',
        '0:v:0',
        '-map',
        '0:a?',
        '-vf',
        "ass=filename='${_escapeFilterPath(assFile.path)}'",
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '18',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        outputPath,
      ];
      final Process process;
      try {
        process = await Process.start(executable, arguments, runInShell: false);
      } on ProcessException catch (error) {
        throw HardSubtitleEncodeException(
          '找不到 FFmpeg：${error.message}。请安装 ffmpeg，或设置 VSASR_FFMPEG_PATH',
        );
      }

      final Future<String> errorOutput = process.stderr
          .transform(utf8.decoder)
          .join();
      await for (final String line
          in process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        final String value = line.trim();
        if (!value.startsWith('out_time_us=')) continue;
        final int? microseconds = int.tryParse(
          value.substring('out_time_us='.length),
        );
        if (microseconds == null || result.duration <= 0) continue;
        final double progress = (microseconds / 1000000) / result.duration;
        onProgress?.call(progress.clamp(0.0, 1.0));
      }
      final int exitCode = await process.exitCode;
      final String error = (await errorOutput).trim();
      if (exitCode != 0) {
        throw HardSubtitleEncodeException(
          'FFmpeg 编码失败（退出码 $exitCode）：${_formatFfmpegError(error)}',
        );
      }
      onProgress?.call(1.0);
    } finally {
      if (subtitleDirectory.existsSync()) {
        await subtitleDirectory.delete(recursive: true);
      }
    }
  }
}

/// 生成 FFmpeg ASS 滤镜使用的字幕文件。
String buildAssSubtitle(TranscriptionResult result, SubtitleStyle style) {
  final StringBuffer output = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('ScriptType: v4.00+')
    ..writeln('PlayResX: 1920')
    ..writeln('PlayResY: 1080')
    ..writeln('ScaledBorderAndShadow: yes')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, '
      'OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, '
      'ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, '
      'Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    // BorderStyle 3 = 底框（不透明盒），1 = 只有描边+阴影。
    // 底框关掉时必须退回 1，否则 libass 会画一个用户明明关掉的盒子。
    ..writeln(
      'Style: Default,${_assFontName(style.fontFamily)},${style.fontSize},'
      '${_assColor(style.textColor)},${_assColor(style.textColor)},'
      '${_assColor(style.outlineColor)},${_assColor(style.backgroundColor)},'
      '${style.bold ? -1 : 0},0,0,0,100,100,0,0,${style.boxEnabled ? 3 : 1},'
      '${style.outlineWidth.toStringAsFixed(1)},0,'
      '${_assAlignment(style.position)},40,40,'
      '${style.bottomMargin.round()},1',
    );
  // 译文单独样式：加一条 Secondary 样式，译文行用 \rSecondary 切换。
  // 与播放器叠加层同源（effectiveSecondary* 未设置时跟随原文）。
  if (style.hasSecondaryOverride) {
    output.writeln(
      'Style: Secondary,${_assFontName(style.fontFamily)},'
      '${style.effectiveSecondaryFontSize},'
      '${_assColor(style.effectiveSecondaryTextColor)},'
      '${_assColor(style.effectiveSecondaryTextColor)},'
      '${_assColor(style.outlineColor)},${_assColor(style.backgroundColor)},'
      '${style.effectiveSecondaryBold ? -1 : 0},0,0,0,100,100,0,0,${style.boxEnabled ? 3 : 1},'
      '${style.effectiveSecondaryOutlineWidth.toStringAsFixed(1)},0,'
      '${_assAlignment(style.position)},40,40,'
      '${style.bottomMargin.round()},1',
    );
  }
  output
    ..writeln()
    ..writeln('[Events]')
    ..writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, '
      'Effect, Text',
    );

  for (final Segment segment in result.segments) {
    // 行身份（原文/译文）与播放器叠加、工作室监看共用同一函数，
    // 三处不会对「哪一行是译文」产生分歧。
    final List<SubtitleLine> lines = subtitleLinesForSegment(
      segment,
      VideoSubtitleDisplayMode.bilingual,
      order: style.bilingualOrder,
    );
    if (lines.isEmpty) continue;
    final String dialogueText = lines
        .map((SubtitleLine line) {
          // 有译文单独样式时逐行切样式：译文行切到 Secondary，
          // 其他行显式重置回 Default，防止上一行的样式残留到本行。
          final String prefix = !style.hasSecondaryOverride
              ? ''
              : (line.isTranslation ? r'{\rSecondary}' : r'{\r}');
          return '$prefix${_assText(line.text)}';
        })
        .join(r'\N');
    output.writeln(
      'Dialogue: 0,${_assTime(segment.start)},${_assTime(segment.end)},'
      'Default,,0,0,0,,$dialogueText',
    );
  }
  return output.toString();
}

/// 默认 ffmpeg：环境变量 → 常见安装位置（Finder 启动的 App PATH 里
/// 没有 Homebrew）→ PATH 里的 `ffmpeg`，与抽帧共用同一套解析。
String _defaultFfmpegExecutable() => resolveFfmpegExecutable(
  environment: Platform.environment['VSASR_FFMPEG_PATH']?.trim(),
  exists: (String path) => File(path).existsSync(),
);

void _validatePaths(String inputPath, String outputPath) {
  final String input = p.normalize(p.absolute(inputPath));
  final String output = p.normalize(p.absolute(outputPath));
  if (inputPath.trim().isEmpty || outputPath.trim().isEmpty) {
    throw const HardSubtitleEncodeException('输入和输出视频路径不能为空');
  }
  if (!File(input).existsSync()) {
    throw HardSubtitleEncodeException('输入视频不存在：$inputPath');
  }
  if (input == output) {
    throw const HardSubtitleEncodeException('输出视频不能覆盖输入视频，请选择新文件名');
  }
  if (p.extension(output).toLowerCase() != '.mp4') {
    throw const HardSubtitleEncodeException('硬字幕输出目前只支持 .mp4 文件');
  }
}

String _assTime(double seconds) {
  final int centiseconds = (seconds.clamp(0.0, double.infinity) * 100).round();
  final int hours = centiseconds ~/ 360000;
  final int minutes = (centiseconds % 360000) ~/ 6000;
  final int remainingSeconds = (centiseconds % 6000) ~/ 100;
  final int fraction = centiseconds % 100;
  return '$hours:${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}.${fraction.toString().padLeft(2, '0')}';
}

String _assText(String value) => value
    .replaceAll('\\', r'\\')
    .replaceAll('{', r'\{')
    .replaceAll('}', r'\}')
    .replaceAll('\r', '')
    .replaceAll('\n', r'\N');

String _escapeFilterPath(String path) =>
    path.replaceAll('\\', '/').replaceAll(':', r'\:').replaceAll("'", r"\'");

String _assColor(int argb) {
  final int alpha = 255 - ((argb >> 24) & 0xFF);
  final int red = (argb >> 16) & 0xFF;
  final int green = (argb >> 8) & 0xFF;
  final int blue = argb & 0xFF;
  return '&H${alpha.toRadixString(16).padLeft(2, '0')}'
      '${blue.toRadixString(16).padLeft(2, '0')}'
      '${green.toRadixString(16).padLeft(2, '0')}'
      '${red.toRadixString(16).padLeft(2, '0')}';
}

/// ASS 的字体名里逗号是分隔符，带逗号的字体名会整行错位，直接回退 Arial。
String _assFontName(String? family) {
  if (family == null || family.isEmpty || family.contains(',')) {
    return 'Arial';
  }
  return family;
}

int _assAlignment(SubtitlePosition position) {
  switch (position) {
    case SubtitlePosition.top:
      return 8;
    case SubtitlePosition.center:
      return 5;
    case SubtitlePosition.bottom:
      return 2;
  }
}

String _truncate(String value) {
  const int limit = 800;
  if (value.length <= limit) return value;
  return '${value.substring(value.length - limit)}…';
}

String _formatFfmpegError(String error) {
  if (error.contains("No such filter: 'ass'") ||
      error.contains('No such filter: ass')) {
    return '当前 FFmpeg 未包含 libass/ass 字幕滤镜，请安装带 libass 的完整构建（如 ffmpeg-full）';
  }
  final String value = _truncate(error);
  return value.isEmpty ? '未返回错误详情' : value;
}
