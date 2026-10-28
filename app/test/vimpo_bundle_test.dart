import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/vimpo_bundle.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('vimpo_bundle_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('VimpoBundle 导出并重新读入保留原文、译文与媒体关联', () async {
    const TranscriptionResult sourceResult = TranscriptionResult(
      language: 'ja',
      duration: 120.5,
      segments: <Segment>[
        Segment(
          text: 'こんにちは世界',
          start: 0.0,
          end: 2.5,
          translation: '你好世界',
          index: 0,
        ),
        Segment(
          text: '今日は良い天気ですね',
          start: 3.0,
          end: 6.0,
          translation: '今天天气真好呢',
          index: 1,
        ),
      ],
    );

    final VsasrProject originalProject = VsasrProject(
      mediaPath: '/tmp/sample_video.mp4',
      config: AsrConfig(language: 'ja'),
      result: sourceResult,
    );

    // 1. 导出为 .vimpo Bundle
    final Directory bundleDir = await exportVimpoBundle(
      targetParentDir: tempDir,
      bundleName: 'MyMovie',
      project: originalProject,
      targetLanguage: 'zh-Hans',
      translationProvider: 'gemini',
      translationModel: 'gemini-3.5-flash-lite',
    );

    expect(bundleDir.existsSync(), isTrue);
    expect(File('${bundleDir.path}/item.json').existsSync(), isTrue);
    expect(File('${bundleDir.path}/library.json').existsSync(), isTrue);
    expect(File('${bundleDir.path}/video.ja.srt').existsSync(), isTrue);
    expect(File('${bundleDir.path}/video.zh-Hans.srt').existsSync(), isTrue);

    // 2. 重新加载
    final VsasrProject restored = await loadVimpoBundle(bundleDir);

    expect(restored.mediaPath, '/tmp/sample_video.mp4');
    expect(restored.result.language, 'ja');
    expect(restored.result.duration, 120.5);
    expect(restored.result.segments.length, 2);

    expect(restored.result.segments[0].text, 'こんにちは世界');
    expect(restored.result.segments[0].translation, '你好世界');
    expect(restored.result.segments[0].start, 0.0);
    expect(restored.result.segments[0].end, 2.5);

    expect(restored.result.segments[1].text, '今日は良い天気ですね');
    expect(restored.result.segments[1].translation, '今天天气真好呢');
    expect(restored.result.segments[1].start, 3.0);
    expect(restored.result.segments[1].end, 6.0);
  });

  test('如果存在真实 Vimpo 归档，可以无缝解析 item.json 与多语字幕', () async {
    const String realPath =
        '/Volumes/EAGET/VV/影视库.vimpo/PPV-2712358-720p [F6DF1D39]';
    if (!Directory(realPath).existsSync()) return;

    final VsasrProject loaded = await loadVimpoBundle(Directory(realPath));
    expect(loaded.mediaPath, contains('PPV-2712358-720p.ts'));
    expect(loaded.result.segments.length, 1384);
    expect(loaded.result.segments.first.text, isNotEmpty);
    expect(loaded.result.segments.first.translation, isNotEmpty);
  });
}
