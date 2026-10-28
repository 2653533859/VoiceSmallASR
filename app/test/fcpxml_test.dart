import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/fcpxml.dart';

void main() {
  test('exportFcpxml 生成标准的 Final Cut Pro XML 1.9 交换工程', () {
    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 65.0,
      segments: <Segment>[
        Segment(
          text: 'こんにちは世界',
          start: 1.0,
          end: 3.5,
          translation: '你好世界',
          index: 0,
        ),
        Segment(
          text: 'テスト字幕',
          start: 5.0,
          end: 8.0,
          translation: '测试字幕',
          index: 1,
        ),
      ],
    );

    final String xml = exportFcpxml(
      result: result,
      projectTitle: 'My Project <Special>',
      fps: 30,
      width: 1920,
      height: 1080,
      bilingual: true,
    );

    expect(xml, contains('<?xml version="1.0" encoding="UTF-8"?>'));
    expect(xml, contains('<fcpxml version="1.9">'));
    expect(xml, contains('FFVideoFormat1080p30'));
    expect(xml, contains('project name="My Project &lt;Special&gt;"'));
    expect(xml, contains('こんにちは世界\n你好世界'));
    expect(xml, contains('offset="1.00s" duration="2.50s"'));
    expect(xml, contains('テスト字幕\n测试字幕'));
    expect(xml, contains('offset="5.00s" duration="3.00s"'));
  });
}
