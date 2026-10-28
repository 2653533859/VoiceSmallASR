/// Final Cut Pro XML (FCPXML) 导出器。
///
/// 生成兼容 Apple Final Cut Pro、DaVinci Resolve 及主流剪辑软件的 FCPXML v1.9 交换工程。
library;

import 'package:vsasr_app/src/asr/segment.dart';

/// 将识别结果导出为 FCPXML v1.9 格式。
String exportFcpxml({
  required TranscriptionResult result,
  required String projectTitle,
  double fps = 30.0,
  int width = 1920,
  int height = 1080,
  bool bilingual = true,
}) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln('<?xml version="1.0" encoding="UTF-8"?>');
  buffer.writeln('<!DOCTYPE fcpxml>');
  buffer.writeln('<fcpxml version="1.9">');

  // 1. 资源定义 (Resources)
  final String frameDuration = '1/${fps.toInt()}s';
  buffer.writeln('    <resources>');
  buffer.writeln('        <format id="r1" name="FFVideoFormat${height}p${fps.toInt()}" frameDuration="$frameDuration" width="$width" height="$height"/>');
  buffer.writeln('        <effect id="r2" name="基本字幕" uid=".../Titles.localized/Build In:Out.localized/Basic.localized/Basic.moti"/>');
  buffer.writeln('    </resources>');

  // 2. 资料库与项目事件 (Library & Event)
  buffer.writeln('    <library>');
  buffer.writeln('        <event name="VoiceSmallASR Export">');
  buffer.writeln('            <project name="${_escapeXml(projectTitle)}">');

  final double totalDuration = result.duration > 0 ? result.duration : (result.segments.isNotEmpty ? result.segments.last.end : 60.0);
  final String sequenceDuration = '${totalDuration.toStringAsFixed(2)}s';

  buffer.writeln('                <sequence format="r1" duration="$sequenceDuration">');
  buffer.writeln('                    <spine>');
  buffer.writeln('                        <gap name="主轨道" offset="0s" duration="$sequenceDuration" start="0s">');

  // 3. 字幕分段片段 (Title Clips)
  int styleIndex = 1;
  for (int i = 0; i < result.segments.length; i++) {
    final Segment s = result.segments[i];
    final double start = s.start;
    final double dur = s.end > start ? s.end - start : 0.5;

    final String textToExport = (bilingual && s.translation != null && s.translation!.trim().isNotEmpty)
        ? '${s.text}\n${s.translation}'
        : s.text;

    if (textToExport.trim().isEmpty) continue;

    final String offsetStr = '${start.toStringAsFixed(2)}s';
    final String durationStr = '${dur.toStringAsFixed(2)}s';
    final String tsId = 'ts$styleIndex';

    buffer.writeln('                            <title name="字幕 ${i + 1}" lane="1" offset="$offsetStr" duration="$durationStr" ref="r2">');
    buffer.writeln('                                <text>');
    buffer.writeln('                                    <text-style ref="$tsId">${_escapeXml(textToExport)}</text-style>');
    buffer.writeln('                                </text>');
    buffer.writeln('                                <text-style-def id="$tsId">');
    buffer.writeln('                                    <text-style font="PingFang SC" fontSize="48" fontColor="1 1 1 1" bold="1" alignment="center"/>');
    buffer.writeln('                                </text-style-def>');
    buffer.writeln('                            </title>');
    styleIndex++;
  }

  buffer.writeln('                        </gap>');
  buffer.writeln('                    </spine>');
  buffer.writeln('                </sequence>');
  buffer.writeln('            </project>');
  buffer.writeln('        </event>');
  buffer.writeln('    </library>');
  buffer.writeln('</fcpxml>');

  return buffer.toString();
}

String _escapeXml(String input) {
  return input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
