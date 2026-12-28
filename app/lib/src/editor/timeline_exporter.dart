/// 多轨时间线导出：把 [TimelineProject] 编译成一条 ffmpeg 命令并跑出来。
///
/// 用 `filter_complex` 一次成型：主轨片段 trim → 统一分辨率 → concat，
/// 叠加轨按时间窗 `overlay`，配音轨 `adelay` + `amix`，可选把字幕烧进去。
///
/// 关于"快速模式"：流复制（`-c copy`）一旦进了 filter_complex 就失效——
/// 滤镜必然要重新编码。所以快速模式只在"主轨只有一段、没有叠加、不烧字幕、
/// 不加水印"时才真的快，其余情况自动退回重编码，并在
/// [TimelineExportPlan.notes] 里写明。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/editor/timeline_output.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart'
    show resolveFfmpegExecutable;

import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/watermark.dart';

export 'package:vsasr_app/src/editor/timeline_project.dart'
    show TimelineExportMode;

/// 一次导出请求。
class TimelineExportRequest {
  const TimelineExportRequest({
    required this.project,
    required this.outputPath,
    this.mode = TimelineExportMode.accurate,
    this.width = 1280,
    this.height = 720,
    this.fps = 30,
    this.protectedPaths = const <String>[],
    this.overlayScale = 0.3,
    this.burnSubtitles,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
    this.strings = const AppStrings(UiLanguage.zhHans),
  });

  final TimelineProject project;
  final String outputPath;
  final TimelineExportMode mode;

  /// 成片分辨率。片段会被等比缩放并居中补边（letterbox），不会被拉伸。
  final int width;
  final int height;
  final num fps;
  final List<String> protectedPaths;

  /// 叠加画面相对成片宽度的比例。
  final double overlayScale;

  /// 要烧进画面的字幕文件路径（SRT/ASS）。为空表示不烧。
  final String? burnSubtitles;

  /// 叠加的用户文字水印。开了就走重编码路径（见 [buildTimelineExportPlan]）。
  final WatermarkSettings watermark;

  /// drawtext 要的字体文件路径；为空表示这个环境叠不了水印。
  final String watermarkFontFile;

  /// 提示语用哪种语言。控制器把当前界面语言塞进来。
  final AppStrings strings;
}

/// 编译结果。参数、滤镜图与说明都可以单独检查，便于测试。
class TimelineExportPlan {
  const TimelineExportPlan({
    required this.arguments,
    required this.inputs,
    required this.filterGraph,
    required this.mode,
    this.notes = const <String>[],
  });

  final List<String> arguments;
  final List<String> inputs;

  /// 传给 `-filter_complex` 的脚本。快速模式下为空字符串。
  final String filterGraph;

  /// 实际采用的模式。可能与请求的不同（见库文档）。
  final TimelineExportMode mode;

  /// 给用户看的说明，例如为什么没能走快速模式。
  final List<String> notes;
}

/// 判断能不能走流复制：主轨只有一段、无叠加、不烧字幕。
bool canUseStreamCopy(TimelineProject project, {String? burnSubtitles}) {
  final TimelineTrack? main = project.videoTrack;
  if (main == null || main.clips.length != 1) return false;
  if (project
      .tracksOfKind(TimelineTrackKind.overlay)
      .any((TimelineTrack track) => track.clips.isNotEmpty)) {
    return false;
  }
  final bool hasOverlayOrAudioTrack = project.tracks.any(
    (TimelineTrack track) =>
        track.kind != TimelineTrackKind.video && track.clips.isNotEmpty,
  );
  if (hasOverlayOrAudioTrack) return false;
  final String? subs = burnSubtitles?.trim();
  return subs == null || subs.isEmpty;
}

/// 编译导出计划。工程本身有问题时抛 [ArgumentError]。
TimelineExportPlan buildTimelineExportPlan(TimelineExportRequest request) =>
    _buildPlan(request, request.project);

TimelineExportPlan _buildPlan(
  TimelineExportRequest request,
  TimelineProject project, {
  Set<String> silentSources = const {},
  String? subtitleFile,
}) {
  final AppStrings strings = request.strings;
  final List<String> problems = project.validate(strings: strings);
  if (problems.isNotEmpty) {
    throw ArgumentError(problems.join(strings.listSeparator));
  }

  final List<String> sources = project.sources;
  final Map<String, int> indexOf = <String, int>{
    for (int i = 0; i < sources.length; i++) sources[i]: i,
  };

  final TimelineTrack main = project.videoTrack!;
  final String? subs = subtitleFile ?? request.burnSubtitles?.trim();
  final bool burn = subs != null && subs.isNotEmpty;

  final List<String> notes = <String>[];
  TimelineExportMode mode = request.mode;
  if (mode == TimelineExportMode.fast &&
      !canUseStreamCopy(project, burnSubtitles: subs)) {
    mode = TimelineExportMode.accurate;
    notes.add(strings.ui('当前工程有多段或叠加内容，流复制不可用，已改用重编码'));
  }
  // 水印要画在画面上，同样只能重编码。
  if (mode == TimelineExportMode.fast && request.watermark.active) {
    mode = TimelineExportMode.accurate;
    notes.add(strings.ui('叠加了文字水印，已改用重编码'));
  }

  if (mode == TimelineExportMode.fast) {
    final TimelineClip only = main.clips.single;
    return TimelineExportPlan(
      mode: mode,
      inputs: <String>[only.sourcePath],
      filterGraph: '',
      notes: notes,
      arguments: <String>[
        '-ss',
        _seconds(only.sourceStart),
        '-i',
        only.sourcePath,
        '-t',
        _seconds(only.duration),
        '-c',
        'copy',
        '-y',
        request.outputPath,
      ],
    );
  }

  final rate = timelineRate(request.fps);
  final fps = '${rate.frames}/${rate.seconds}';
  final filters = <String>[];
  final List<String> videoLabels = <String>[];
  int frameIndex(Duration time) =>
      (time.inMicroseconds * rate.frames / (1000000 * rate.seconds)).round();
  var outputFrames = 0;
  for (int i = 0; i < main.clips.length; i++) {
    final TimelineClip clip = main.clips[i];
    final int input = indexOf[clip.sourcePath]!;
    final String label = 'vc$i';
    final frames = frameIndex(clip.duration).clamp(1, 0x7fffffff);
    outputFrames += frames;
    filters.add(
      '[$input:v]'
      'trim=start=${_seconds(clip.sourceStart)}:end=${_seconds(clip.sourceEnd)},'
      'setpts=PTS-STARTPTS,'
      'scale=${request.width}:${request.height}:force_original_aspect_ratio=decrease,'
      'pad=${request.width}:${request.height}:(ow-iw)/2:(oh-ih)/2,'
      'setsar=1,fps=$fps:eof_action=pass,format=yuv420p,'
      'tpad=stop_mode=clone:stop=1,trim=end_frame=$frames[$label]',
    );
    videoLabels.add(label);
  }

  String videoOut = 'vcat';
  if (videoLabels.length == 1) {
    videoOut = videoLabels.single;
  } else {
    filters.add(
      '[${videoLabels.join('][')}]concat=n=${videoLabels.length}:v=1:a=0[$videoOut]',
    );
  }

  if (videoLabels.length > 1) {
    // concat 对仅一帧的段可能算出零时间间隔。按输出帧序号重建连续时间戳。
    filters.add(
      '[$videoOut]settb=expr=${rate.seconds}/${rate.frames},setpts=N[base]',
    );
    videoOut = 'base';
  }

  int overlayIndex = 0;
  for (final TimelineTrack track in project.tracksOfKind(
    TimelineTrackKind.overlay,
  )) {
    for (final TimelineClip clip in track.clips) {
      final int input = indexOf[clip.sourcePath]!;
      final String overlayLabel = 'ov$overlayIndex';
      final String next = 'vx$overlayIndex';
      // 用同一输出帧网格比较起止位置，避免 4/24 被舍入成 0.166667
      // 后，浮点时间比较把叠加画面推迟一帧。
      final start = frameIndex(clip.position);
      final end = start + frameIndex(clip.duration).clamp(1, 0x7fffffff);
      filters.add(
        '[$input:v]'
        'trim=start=${_seconds(clip.sourceStart)}:end=${_seconds(clip.sourceEnd)},'
        'setpts=PTS-STARTPTS,fps=$fps:eof_action=pass,setpts=PTS+$start,'
        "scale=${_scaledWidth(request)}:-1[$overlayLabel]",
      );
      filters.add(
        '[$videoOut][$overlayLabel]'
        "overlay=x=W-w-40:y=H-h-40:eof_action=pass:repeatlast=0:enable='"
        'gte(n,$start)*lt(n,$end)'
        "'[$next]",
      );
      videoOut = next;
      overlayIndex++;
    }
  }

  if (burn) {
    const String next = 'vsub';
    filters.add("[$videoOut]subtitles='${escapeFilterPath(subs)}'[$next]");
    videoOut = next;
    notes.add(strings.ui('字幕已烧进画面（需要系统装有对应字体，否则会改用默认字体）'));
  }

  final String? watermarkFilter = buildWatermarkFilter(
    request.watermark,
    fontFile: request.watermarkFontFile,
  );
  if (watermarkFilter != null) {
    const String next = 'vwm';
    filters.add('[$videoOut]$watermarkFilter[$next]');
    videoOut = next;
    notes.add(strings.ui('已叠加上自定义文字水印'));
  } else if (request.watermark.active) {
    notes.add(strings.ui('没找到可用字体或 ffmpeg 没编译 drawtext，水印没有叠加'));
  }

  final List<TimelineClip> audioClips = _audioClips(project);
  final List<String> audioLabels = <String>[];
  for (int i = 0; i < audioClips.length; i++) {
    final TimelineClip clip = audioClips[i];
    if (silentSources.contains(clip.sourcePath)) continue;
    final int input = indexOf[clip.sourcePath]!;
    final String label = 'au$i';
    // 整秒由 adelay 补静音，余量按源音频的时间基取最近采样点。
    // 只让 aresample 补不足一秒的部分，避免长片在起点分配大量静音。
    final position = clip.position.isNegative ? Duration.zero : clip.position;
    final delayMs = position.inSeconds * Duration.millisecondsPerSecond;
    final rest = position - Duration(seconds: position.inSeconds);
    // 默认时间戳容差会吞掉约 1 ms 的偏移。对齐到最近的采样，不做拉伸。
    final align = rest == Duration.zero
        ? ''
        : '+round(${_seconds(rest)}/TB),'
              'aresample=first_pts=0:min_comp=0:min_hard_comp=0';
    filters.add(
      '[$input:a]'
      'atrim=start=${_seconds(clip.sourceStart)}:end=${_seconds(clip.sourceEnd)},'
      'asetpts=PTS-STARTPTS$align,'
      'adelay=$delayMs:all=1[$label]',
    );
    audioLabels.add(label);
  }
  String? audioOut;
  if (audioLabels.length == 1) {
    audioOut = 'aout';
    filters.add('[${audioLabels.single}]anull[$audioOut]');
  } else if (audioLabels.length > 1) {
    audioOut = 'aout';
    filters.add(
      '[${audioLabels.join('][')}]'
      'amix=inputs=${audioLabels.length}:duration=longest:normalize=0[$audioOut]',
    );
  }

  // 从文件开头解码到小时级入点既慢，也可能让 FFmpeg 提前结束音频分支。
  // 每个素材只定位一次，从所有轨道最早使用处之前解码，滤镜仍用原片时间。
  final firstUse = <String, Duration>{};
  for (final track in project.tracks) {
    for (final clip in track.clips) {
      final previous = firstUse[clip.sourcePath];
      if (previous == null || clip.sourceStart < previous) {
        firstUse[clip.sourcePath] = clip.sourceStart;
      }
    }
  }
  final arguments = <String>[
    if (firstUse.values.any((time) => time.inSeconds > 2)) ...[
      '-copyts',
      '-start_at_zero',
    ],
  ];
  for (final source in sources) {
    final seek = firstUse[source]!.inSeconds - 2;
    if (seek > 0) arguments.addAll(['-ss', '$seek']);
    arguments.addAll(['-i', source]);
  }
  arguments
    ..add('-filter_complex')
    ..add(filters.join(';'))
    ..add('-map')
    ..add('[$videoOut]');
  if (audioOut != null) {
    arguments
      ..add('-map')
      ..add('[$audioOut]');
  }
  arguments
    ..add('-c:v')
    ..add('libx264')
    ..add('-preset')
    ..add('veryfast')
    ..add('-crf')
    ..add('20')
    ..add('-pix_fmt')
    ..add('yuv420p');
  if (audioOut != null) {
    arguments
      ..add('-c:a')
      ..add('aac')
      ..add('-b:a')
      ..add('160k');
  }
  // 兼容默认使用毫秒时间基的 MP4 封装器，保留最后一帧内的音频。
  if (const {
    '.mp4',
    '.mov',
    '.m4v',
  }.contains(p.extension(request.outputPath).toLowerCase())) {
    arguments.addAll(['-movie_timescale', '1000000']);
  }
  arguments
    ..add('-r')
    ..add(fps)
    ..add('-t')
    ..add((outputFrames * rate.seconds / rate.frames).toStringAsFixed(6))
    ..add('-movflags')
    ..add('+faststart')
    ..add('-y')
    ..add(request.outputPath);

  return TimelineExportPlan(
    arguments: arguments,
    inputs: sources,
    filterGraph: filters.join(';'),
    mode: mode,
    notes: notes,
  );
}

/// 对外简写。
List<String> buildTimelineExportArgs(TimelineExportRequest request) =>
    buildTimelineExportPlan(request).arguments;

/// 成片里用的音轨片段：有配音轨就用配音轨，否则沿用主视频轨自己的声音。
///
/// 后者是必要的——不加这一段，导出的成片会没有原声。
List<TimelineClip> _audioClips(TimelineProject project) {
  final List<TimelineClip> fromAudioTracks = <TimelineClip>[
    for (final TimelineTrack track in project.tracksOfKind(
      TimelineTrackKind.audio,
    ))
      ...track.clips,
  ];
  if (fromAudioTracks.isNotEmpty) return fromAudioTracks;
  final TimelineTrack? main = project.videoTrack;
  if (main == null) return const <TimelineClip>[];
  Duration cursor = Duration.zero;
  final List<TimelineClip> result = <TimelineClip>[];
  for (final TimelineClip clip in main.clips) {
    result.add(clip.copyWith(position: cursor));
    cursor += clip.duration;
  }
  return result;
}

int _scaledWidth(TimelineExportRequest request) =>
    (request.width * request.overlayScale.clamp(0.05, 1.0)).round();

/// 逐帧标记保留微秒，避免边界两侧的帧被误选。
String _seconds(Duration value) {
  final double seconds = value.inMicroseconds / Duration.microsecondsPerSecond;
  final double safe = seconds < 0 ? 0 : seconds;
  return safe.toStringAsFixed(value.inMicroseconds % 1000 == 0 ? 3 : 6);
}

/// 滤镜图里的路径转义。
///
/// 反斜杠、冒号、单引号在 filter_complex 里都是特殊字符。Windows 的
/// `C:\subs\a.srt` 不转义会被当成 ` drive=` 参数分隔符 cut 掉。
String escapeFilterPath(String path) {
  final StringBuffer buffer = StringBuffer();
  for (final int unit in path.codeUnits) {
    final String ch = String.fromCharCode(unit);
    if (ch == '\\' || ch == ':' || ch == "'") {
      buffer.write('\\');
    }
    buffer.write(ch);
  }
  return buffer.toString();
}

/// 导出结果。
class TimelineExportResult {
  const TimelineExportResult({
    required this.success,
    this.outputPath,
    this.videoDuration,
    this.message,
  });

  final bool success;
  final String? outputPath;
  final Duration? videoDuration;
  final String? message;

  /// 取消是个固定结果，文案跟着界面语言走，所以是方法而不是常量。
  static TimelineExportResult cancelledIn(AppStrings strings) =>
      TimelineExportResult(success: false, message: strings.ui('导出已取消'));
}

/// 进程抽象：测试注入替身，生产跑真实 ffmpeg。
abstract interface class TimelineProcessRunner {
  Future<int?> run(String executable, List<String> arguments);

  /// 跑一条命令并取标准输出，用于探测 ffmpeg 编了哪些滤镜。
  Future<String?> runForOutput(
    String executable,
    List<String> arguments,
  ) async => null;
}

/// 真实进程。
class SystemTimelineProcessRunner implements TimelineProcessRunner {
  const SystemTimelineProcessRunner();

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    try {
      final ProcessResult result = await Process.run(executable, arguments);
      return result.exitCode;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> runForOutput(
    String executable,
    List<String> arguments,
  ) async {
    try {
      final ProcessResult result = await Process.run(executable, arguments);
      if (result.exitCode != 0) return null;
      final Object? stdout = result.stdout;
      return stdout is String ? stdout : stdout?.toString();
    } on Object {
      return null;
    }
  }
}

/// 时间线导出器。
abstract interface class TimelineExporter {
  Future<TimelineExportResult> export(TimelineExportRequest request);
}

/// 用本机 ffmpeg 导出。
class FfmpegTimelineExporter implements TimelineExporter {
  const FfmpegTimelineExporter({
    this.ffmpegPath,
    this.loadFfmpegPath,
    this.runner = const SystemTimelineProcessRunner(),
  });

  final String? ffmpegPath;
  final Future<String> Function()? loadFfmpegPath;
  final TimelineProcessRunner runner;

  @override
  Future<TimelineExportResult> export(TimelineExportRequest request) async {
    final AppStrings strings = request.strings;
    final List<String> problems = request.project.validate(strings: strings);
    if (problems.isNotEmpty) {
      return TimelineExportResult(
        success: false,
        message: problems.join(strings.listSeparator),
      );
    }
    final configured = ffmpegPath ?? await loadFfmpegPath?.call();
    final override = Platform.environment['VSASR_FFMPEG_PATH'];
    final subs = request.burnSubtitles?.trim();
    final burn = subs != null && subs.isNotEmpty;
    final executable = resolveFfmpegExecutable(
      explicit: configured,
      environment: override ?? (burn && Platform.isMacOS ? _fullBuild() : null),
      exists: (path) => File(path).existsSync(),
    );
    if (burn) {
      final bool? supported = await _subtitleFilterSupported(executable);
      if (supported == false) {
        return TimelineExportResult(
          success: false,
          message: strings.ui(
            '当前 ffmpeg 没有编译 libass（subtitles 滤镜不可用），无法烧字幕。'
            '换一个带 libass 的 ffmpeg 构建，或取消"烧字幕"再导出。',
          ),
        );
      }
    }
    Directory? temp;
    try {
      final inputs = await _checkInputs(executable, request.project);
      String? subtitle;
      if (burn) {
        // 仅把固定名称交给滤镜，原路径可能包含引号、方括号和冒号。
        final ext = p.extension(subs).toLowerCase();
        if (!const ['.srt', '.vtt', '.ass', '.ssa'].contains(ext)) {
          throw FormatException(strings.ui('不支持的字幕格式'));
        }
        temp = await Directory.systemTemp.createTemp('vsasr-sub-');
        subtitle = (await File(subs).copy(p.join(temp.path, 'captions$ext')))
            .path;
      }
      final plan = _buildPlan(
        request,
        inputs.project,
        silentSources: inputs.silent,
        subtitleFile: subtitle,
      );
      Duration? videoDuration;
      await writeTimelineOutput(
        request.outputPath,
        extension: 'mp4',
        protected: [
          ...request.project.sources,
          ...request.protectedPaths,
          ?request.project.subtitlePath,
          if (burn) subs,
        ],
        write: (pending) async {
          // 仅有容器头或音轨时，不能让 FFmpeg 把旧成片替换为无画面文件。
          final args = ['-abort_on', 'empty_output_stream', ...plan.arguments]
            ..last = pending.path;
          final exitCode = await runner.run(executable, args);
          if (exitCode != 0) {
            throw StateError(
              exitCode == null
                  ? strings.ui('找不到 ffmpeg')
                  : strings.ui('ffmpeg 退出码 %1', <Object>[exitCode]),
            );
          }
          if (inputs.probe case final probe?) {
            // 播放后端的总时长可能包含 AAC 边距。提交前核对实际视频流。
            final text = await runner.runForOutput(probe, [
              '-v',
              'error',
              '-select_streams',
              'v:0',
              '-show_entries',
              'stream=duration',
              '-of',
              'default=nw=1:nk=1',
              pending.path,
            ]);
            final seconds = double.tryParse(text?.trim() ?? '');
            if (seconds == null || !seconds.isFinite || seconds <= 0) {
              throw StateError(strings.ui('无法确认成片的视频时长，请检查素材和片段范围'));
            }
            videoDuration = Duration(microseconds: (seconds * 1e6).round());
          }
        },
      );
      return TimelineExportResult(
        success: true,
        videoDuration: videoDuration,
        outputPath: request.outputPath,
        message: plan.notes.isEmpty
            ? null
            : plan.notes.join(strings.listSeparator),
      );
    } on Object catch (error) {
      return TimelineExportResult(
        success: false,
        message: error is StateError ? error.message : error.toString(),
      );
    } finally {
      try {
        await temp?.delete(recursive: true);
      } on FileSystemException {
        // 字幕临时副本清理失败不改变已完成的导出结果。
      }
    }
  }

  String? _fullBuild() {
    for (final root in ['/opt/homebrew', '/usr/local']) {
      final path = '$root/opt/ffmpeg-full/bin/ffmpeg';
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  /// 静音影片不能引用不存在的 a 流。没有 ffprobe 时沿用原有的 ffmpeg 路径。
  Future<({TimelineProject project, Set<String> silent, String? probe})>
  _checkInputs(String executable, TimelineProject project) async {
    final silent = <String>{};
    final clipped = <TimelineClip, TimelineClip>{};
    final folder = p.dirname(executable);
    final name = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
    final probe = folder == '.' ? name : p.join(folder, name);
    String? availableProbe;
    for (final source in project.sources) {
      if (!await File(source).exists()) {
        throw StateError('找不到素材：${p.basename(source)}');
      }
      final data = await runner.runForOutput(probe, [
        '-v',
        'error',
        '-show_entries',
        'stream=codec_type,duration',
        '-of',
        'json',
        source,
      ]);
      if (data == null) continue;
      availableProbe = probe;
      final streams = (jsonDecode(data) as Map)['streams'] as List;
      if (!streams.any((s) => s['codec_type'] == 'audio')) silent.add(source);
      for (final track in project.tracks) {
        final type = track.kind == TimelineTrackKind.audio ? 'audio' : 'video';
        final stream = streams
            .where((s) => s['codec_type'] == type)
            .firstOrNull;
        for (final clip in track.clips.where((c) => c.sourcePath == source)) {
          if (stream == null) {
            throw StateError(
              '${p.basename(source)} 缺少${type == "audio" ? "音频" : "视频"}流',
            );
          }
          final length = double.tryParse('${stream['duration']}');
          if (length == null || !length.isFinite || length <= 0) continue;
          final end = Duration(microseconds: (length * 1e6).round());
          // 播放后端可能把音频编码的边距计入总时长。只在导出副本中
          // 收回片尾的小误差，避免误判越界或把末帧重复到边距里。
          if (clip.sourceStart >= end ||
              clip.sourceEnd - end > const Duration(milliseconds: 50)) {
            throw StateError('片段超出素材时长：${p.basename(source)}');
          }
          if (clip.sourceEnd > end) {
            clipped[clip] = clip.copyWith(sourceEnd: end);
          }
        }
      }
    }
    var adjusted = project;
    if (clipped.isNotEmpty) {
      for (final track in project.tracks) {
        if (!track.clips.any(clipped.containsKey)) continue;
        adjusted = adjusted.replaceTrack(
          track.arrangeClips([
            for (final clip in track.clips) clipped[clip] ?? clip,
          ]),
        );
      }
    }
    return (project: adjusted, silent: silent, probe: availableProbe);
  }

  Future<bool?> _subtitleFilterSupported(String executable) async {
    final String? output = await runner.runForOutput(executable, <String>[
      '-hide_banner',
      '-filters',
    ]);
    if (output == null) return null;
    return _subtitleFilterPattern.hasMatch(output);
  }

  static final RegExp _subtitleFilterPattern = RegExp(
    r'^\s*[A-Z.>|\-]+\s+subtitles\s',
    multiLine: true,
  );
}

/// 不落盘的占位实现。移动端与测试用。
class NoopTimelineExporter implements TimelineExporter {
  const NoopTimelineExporter({this.result});

  final TimelineExportResult? result;

  @override
  Future<TimelineExportResult> export(TimelineExportRequest request) async =>
      result ??
      TimelineExportResult(success: true, outputPath: request.outputPath);
}
