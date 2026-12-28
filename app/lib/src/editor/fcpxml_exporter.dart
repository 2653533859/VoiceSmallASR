/// FCPXML 导出：把多轨工程交给 Final Cut Pro / Premiere 接着剪。
///
/// 只描述"哪段源文件的哪一段时间，放在时间线的什么位置"——不重编码、
/// 不复制媒体，生成的是一个几百字节的 XML，素材仍在原处。这正是
/// 「给 NLE 接着剪」该有的形态：粗剪在这里做完，精修交给专业软件。
///
/// 时间一律写成 FCPXML 的 `值/时间刻度s`（有理数）：浮点秒会在
/// Final Cut 里被转成不整齐的帧数，长片子还会累积误差。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/editor/timeline_project.dart';

/// FCPXML 的时间刻度。24000 能被 24/25/30/48/60/120 整除，够通用。
const int kFcpXmlTimescale = 24000;

/// 时间线里的片段描述：源文件 + 源内区间 + 时间线位置。
class FcpXmlClip {
  const FcpXmlClip({
    required this.sourcePath,
    required this.sourceStart,
    required this.duration,
    required this.timelineStart,
    this.label,
  });

  final String sourcePath;
  final Duration sourceStart;
  final Duration duration;
  final Duration timelineStart;
  final String? label;

  /// 从多轨片段换算。空片段（时长 ≤ 0）返回 null，调用方跳过。
  static FcpXmlClip? fromTimelineClip(TimelineClip clip) {
    if (clip.isEmpty) return null;
    return FcpXmlClip(
      sourcePath: clip.sourcePath,
      sourceStart: clip.sourceStart,
      duration: clip.duration,
      timelineStart: clip.position,
      label: clip.label,
    );
  }
}

/// 一次 FCPXML 导出的内容。
class FcpXmlExportRequest {
  const FcpXmlExportRequest({
    required this.clips,
    this.projectName = '时间线',
    this.eventName = '导出',
    this.timescale = kFcpXmlTimescale,
    this.frameDurationNumerator = 100,
    this.frameDurationTimescale = 2400,
    this.width = 1920,
    this.height = 1080,
  });

  /// 按时间线顺序排列的片段。
  final List<FcpXmlClip> clips;

  final String projectName;
  final String eventName;
  final int timescale;

  /// 单帧时长：默认 100/2400s = 1/24 秒。
  final int frameDurationNumerator;
  final int frameDurationTimescale;

  /// 只写进 `<format>`，给 NLE 一个初始画布；与实际素材不符时以素材为准。
  final int width;
  final int height;
}

/// 把时长写成 FCPXML 的 `值/刻度s`。
String fcpXmlTime(Duration value, {int timescale = kFcpXmlTimescale}) {
  final double seconds = value.inMicroseconds / 1000000;
  final int ticks = (seconds * timescale).round();
  return ticks <= 0 ? '0s' : '$ticks/${timescale}s';
}

/// XML 文本转义。文件名里出现 `&` `<` 会直接让 XML 解析失败。
String escapeXmlText(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// 生成 FCPXML（1.9）。
///
/// 每个不同源文件一个 `<asset>`，片段用 `<asset-clip>` 引用；
/// 叠加轨/配音轨在 FCPXML 里对应 `<video>`/`<audio>` 子角色，本工程不做
/// 轨道角色映射——粗剪的定位工作已经完成，交给 NLE 由剪辑师自己摆。
String buildFcpXml(FcpXmlExportRequest request) {
  final Map<String, String> assetIds = <String, String>{};
  final List<String> assets = <String>[];
  final List<String> spine = <String>[];
  int assetIndex = 0;
  final sourceEnds = <String, Duration>{};
  for (final clip in request.clips) {
    final end = clip.sourceStart + clip.duration;
    if (end > (sourceEnds[clip.sourcePath] ?? Duration.zero)) {
      sourceEnds[clip.sourcePath] = end;
    }
  }

  for (final FcpXmlClip clip in request.clips) {
    final String id = assetIds.putIfAbsent(clip.sourcePath, () {
      final String assetId = 'r${++assetIndex}';
      final String name = p.basename(clip.sourcePath);
      final String src = _fileUrl(clip.sourcePath);
      assets.add(
        '<asset id="$assetId" name="${escapeXmlText(name)}" '
        'start="0s" duration="${fcpXmlTime(sourceEnds[clip.sourcePath]!, timescale: request.timescale)}" '
        'hasVideo="1" hasAudio="1" format="r0">'
        '<media-rep kind="original-media" src="${escapeXmlText(src)}"/>'
        '</asset>',
      );
      return assetId;
    });
    final String name = clip.label?.trim().isNotEmpty == true
        ? clip.label!.trim()
        : p.basename(clip.sourcePath);
    spine.add(
      '<asset-clip name="${escapeXmlText(name)}" ref="$id" '
      'offset="${fcpXmlTime(clip.timelineStart, timescale: request.timescale)}" '
      'start="${fcpXmlTime(clip.sourceStart, timescale: request.timescale)}" '
      'duration="${fcpXmlTime(clip.duration, timescale: request.timescale)}" '
      'format="r0"/>',
    );
  }

  final Duration total = request.clips.isEmpty
      ? Duration.zero
      : request.clips
            .map((FcpXmlClip clip) => clip.timelineStart + clip.duration)
            .reduce((Duration a, Duration b) => a > b ? a : b);

  final StringBuffer buffer = StringBuffer();
  buffer.writeln('<?xml version="1.0" encoding="UTF-8"?>');
  buffer.writeln('<!DOCTYPE fcpxml>');
  buffer.writeln('<fcpxml version="1.9">');
  buffer.writeln('  <resources>');
  buffer.writeln(
    '    <format id="r0" name="FFVideoFormatRateUndefined" '
    'frameDuration="${request.frameDurationNumerator}/${request.frameDurationTimescale}s" '
    'width="${request.width}" height="${request.height}"/>',
  );
  for (final String asset in assets) {
    buffer.writeln('    $asset');
  }
  buffer.writeln('  </resources>');
  buffer.writeln('  <library>');
  buffer.writeln('    <event name="${escapeXmlText(request.eventName)}">');
  buffer.writeln(
    '      <project name="${escapeXmlText(request.projectName)}">',
  );
  buffer.writeln(
    '        <sequence format="r0" '
    'duration="${fcpXmlTime(total, timescale: request.timescale)}" '
    'tcStart="0s" tcFormat="NDF">',
  );
  buffer.writeln('          <spine>');
  for (final String item in spine) {
    buffer.writeln('            $item');
  }
  buffer.writeln('          </spine>');
  buffer.writeln('        </sequence>');
  buffer.writeln('      </project>');
  buffer.writeln('    </event>');
  buffer.writeln('  </library>');
  buffer.writeln('</fcpxml>');
  return buffer.toString();
}

/// 从多轨工程生成 FCPXML：只取主视频轨，按时间线位置排序。
String buildFcpXmlFromProject(
  TimelineProject project, {
  String projectName = '时间线',
}) {
  final List<FcpXmlClip> clips =
      <FcpXmlClip>[
        for (final TimelineClip clip in _mainTrackClips(project))
          if (FcpXmlClip.fromTimelineClip(clip) case final FcpXmlClip mapped)
            mapped,
      ]..sort(
        (FcpXmlClip a, FcpXmlClip b) =>
            a.timelineStart.compareTo(b.timelineStart),
      );
  final size = project.outputSize.split('x');
  final rate = timelineRate(project.firstVideo?.frameRate ?? 24);
  return buildFcpXml(
    FcpXmlExportRequest(
      clips: clips,
      projectName: projectName,
      width: int.parse(size.first),
      height: int.parse(size.last),
      timescale: kFcpXmlTimescale % rate.frames == 0
          ? kFcpXmlTimescale
          : rate.frames,
      frameDurationNumerator: rate.seconds,
      frameDurationTimescale: rate.frames,
    ),
  );
}

List<TimelineClip> _mainTrackClips(TimelineProject project) {
  final TimelineTrack? main = project.videoTrack;
  if (main == null) return const <TimelineClip>[];
  return main.clips;
}

/// 本地文件的 `file://` URL。Windows 盘符里的 `:` 也要编码。
String _fileUrl(String path) =>
    Uri.file(path, windows: Platform.isWindows).toString();
