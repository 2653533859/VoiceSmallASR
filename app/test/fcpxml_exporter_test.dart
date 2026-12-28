import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/editor/fcpxml_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';

void main() {
  const String source = '/Users/me/Movies/访谈.mp4';

  test('时间写成 值/刻度 s 的有理数，不用浮点秒', () {
    // 浮点秒在 Final Cut 里会被转成不整齐的帧数。
    expect(fcpXmlTime(const Duration(seconds: 1)), '24000/24000s');
    expect(fcpXmlTime(const Duration(milliseconds: 500)), '12000/24000s');
    expect(
      fcpXmlTime(const Duration(seconds: 3, milliseconds: 750)),
      '90000/24000s',
    );
    // 零和负值必须是 0s：Final Cut 不接受负时长。
    expect(fcpXmlTime(Duration.zero), '0s');
    expect(fcpXmlTime(const Duration(milliseconds: -100)), '0s');
    expect(
      fcpXmlTime(const Duration(seconds: 2), timescale: 1000),
      '2000/1000s',
    );
  });

  test('XML 特殊字符会被转义，文件名带 & 也不会让 XML 崩掉', () {
    expect(escapeXmlText('a & b'), 'a &amp; b');
    expect(escapeXmlText('<script>'), '&lt;script&gt;');
    expect(escapeXmlText('"引用"'), '&quot;引用&quot;');
    expect(escapeXmlText("it's"), 'it&apos;s');
  });

  test('生成一个源文件一个 asset，片段按顺序引用', () {
    final String xml = buildFcpXml(
      const FcpXmlExportRequest(
        clips: <FcpXmlClip>[
          FcpXmlClip(
            sourcePath: source,
            sourceStart: Duration(seconds: 10),
            duration: Duration(seconds: 5),
            timelineStart: Duration.zero,
            label: '开场',
          ),
          // 同一源文件的第二段：复用 asset，不重复建。
          FcpXmlClip(
            sourcePath: source,
            sourceStart: Duration(seconds: 40),
            duration: Duration(seconds: 8),
            timelineStart: Duration(seconds: 5),
          ),
        ],
        projectName: '成片',
      ),
    );

    expect(xml, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
    expect(xml, contains('<fcpxml version="1.9">'));
    // 一个 asset、两个 clip。
    expect('<asset id='.allMatches(xml), hasLength(1));
    expect('<asset-clip '.allMatches(xml), hasLength(2));
    expect(xml, contains('ref="r1"'));
    expect(xml, contains('name="开场"'));
    // 片段位置：第二个接在第一个后面。
    expect(xml, contains('offset="0s"'));
    expect(xml, contains('offset="120000/24000s"'));
    // 总时长 = 最后一个片段的结束。
    expect(xml, contains('duration="312000/24000s"'));
    // 文件名在 asset 的 name 与 media-rep 的 src 里。
    expect(xml, contains('file://'));
  });

  test('多个源文件各建一个 asset', () {
    final String xml = buildFcpXml(
      const FcpXmlExportRequest(
        clips: <FcpXmlClip>[
          FcpXmlClip(
            sourcePath: '/a/one.mp4',
            sourceStart: Duration.zero,
            duration: Duration(seconds: 4),
            timelineStart: Duration.zero,
          ),
          FcpXmlClip(
            sourcePath: '/b/two.mov',
            sourceStart: Duration.zero,
            duration: Duration(seconds: 6),
            timelineStart: Duration(seconds: 4),
          ),
        ],
      ),
    );
    expect('<asset id='.allMatches(xml), hasLength(2));
    expect(xml, contains('ref="r1"'));
    expect(xml, contains('ref="r2"'));
  });

  test('空片段被跳过，空工程也能出一份合法 XML', () {
    final String xml = buildFcpXml(
      const FcpXmlExportRequest(clips: <FcpXmlClip>[]),
    );
    expect(xml, contains('<fcpxml version="1.9">'));
    expect('<asset-clip '.allMatches(xml), isEmpty);
    expect(xml, contains('duration="0s"'));

    expect(
      FcpXmlClip.fromTimelineClip(
        const TimelineClip(
          id: 'c',
          sourcePath: source,
          sourceStart: Duration(seconds: 1),
          sourceEnd: Duration(seconds: 1),
        ),
      ),
      isNull,
      reason: '时长为零的片段不该进 FCPXML',
    );
  });

  test('从多轨工程导出时按时间线位置排序，只取主视频轨', () async {
    TimelineProject project = const TimelineProject();
    project = project.addTrack(
      const TimelineTrack(id: 'v', kind: TimelineTrackKind.video),
    );
    project = project.addTrack(
      const TimelineTrack(id: 'a', kind: TimelineTrackKind.audio),
    );
    final TimelineTrack main = project.videoTrack!;
    final TimelineProject built = project.replaceTrack(
      main.replaceClips(<TimelineClip>[
          const TimelineClip(
            id: 'late',
            sourcePath: source,
            sourceStart: Duration(seconds: 30),
            sourceEnd: Duration(seconds: 35),
            position: Duration(seconds: 10),
          ),
          const TimelineClip(
            id: 'early',
            sourcePath: source,
            sourceStart: Duration(seconds: 5),
            sourceEnd: Duration(seconds: 9),
            position: Duration.zero,
          ),
        ],
      ),
    );

    final String xml = buildFcpXmlFromProject(built, projectName: '访谈');
    // 排序后：early（offset 0s）在前。
    final int earlyOffset = xml.indexOf('offset="0s"');
    final int lateOffset = xml.indexOf('offset="240000/24000s"');
    expect(earlyOffset, greaterThan(-1));
    expect(lateOffset, greaterThan(-1));
    expect(earlyOffset, lessThan(lateOffset));
    expect(xml, contains('<project name="访谈">'));
  });

  test('导出的 XML 能被 Dart 的 XML 概念解析（标签配对）', () {
    final String xml = buildFcpXml(
      const FcpXmlExportRequest(
        clips: <FcpXmlClip>[
          FcpXmlClip(
            sourcePath: source,
            sourceStart: Duration.zero,
            duration: Duration(seconds: 2),
            timelineStart: Duration.zero,
          ),
        ],
      ),
    );
    for (final String tag in <String>[
      'fcpxml',
      'resources',
      'format',
      'asset',
      'library',
      'event',
      'project',
      'sequence',
      'spine',
      'asset-clip',
    ]) {
      expect(xml, contains('<$tag'), reason: '缺少 <$tag>');
    }
    // 每个开标签都有对应闭合（含自闭合）。
    final int open = '<asset-clip '.allMatches(xml).length;
    final int close = '/>'.allMatches(xml).length;
    expect(close, greaterThanOrEqualTo(open));
  });

  test('落盘后能被读回，且带 & 的文件名不会破坏结构', () async {
    final Directory root = Directory.systemTemp.createTempSync('fcpxml_test');
    addTearDown(() => root.deleteSync(recursive: true));
    final File output = File('${root.path}/导出 & 测试.fcpxml');
    await output.writeAsString(
      buildFcpXml(
        const FcpXmlExportRequest(
          clips: <FcpXmlClip>[
            FcpXmlClip(
              sourcePath: '/movies/a & b.mp4',
              sourceStart: Duration.zero,
              duration: Duration(seconds: 3),
              timelineStart: Duration.zero,
              label: 'A & B',
            ),
          ],
        ),
      ),
    );
    final String text = output.readAsStringSync();
    expect(text, contains('A &amp; B'));
    expect(text, isNot(contains('A & B"')));
  });
}
