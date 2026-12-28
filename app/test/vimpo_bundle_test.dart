import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/vimpo_bundle.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';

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

  test('双语长句只计一次，重开工程和扫描片库使用同一对时间码', () async {
    const longText =
        'We walked along the shore for a very long time, past the quiet woods, '
        'and could still hear the distant whistle at the end of the bay.';
    const result = TranscriptionResult(
      language: 'zh',
      translationLanguage: 'en',
      duration: 12,
      segments: [
        Segment(text: '第一班车', start: 0, end: 4, translation: 'First bus'),
        Segment(text: '我们沿着岸边走了很久。', start: 4, end: 8, translation: longText),
        Segment(text: '灯塔', start: 8, end: 12, translation: 'Lighthouse'),
      ],
    );
    final dir = await exportVimpoBundle(
      targetParentDir: tempDir,
      bundleName: '双语',
      project: VsasrProject(
        mediaPath: '/tmp/pair.mp4',
        config: AsrConfig(language: 'zh'),
        result: result,
      ),
    );
    final restored = (await loadVimpoBundle(dir)).result;
    expect(restored.translationLanguage, 'en');
    expect(restored.segments[1].translation, longText);
    expect(restored.subtitleCount, '3 句');
    final record = (await scanVimpoLibrary(tempDir.path)).single;
    expect(record.lineCount, 3);
    expect(record.unalignedTranslationCount, isNull);
    expect(record.targetLanguage, 'en');
    final target = File(p.join(dir.path, 'video.en.srt'));
    // 长度相同也可能错位。末条不匹配不能把后面的译文顺次塞给上一句。
    await target.writeAsString(
      renderSubtitleTrack(const [
        Segment(text: 'First bus', start: 0, end: 4),
        Segment(text: 'Lighthouse', start: 8, end: 12),
        Segment(text: 'A different cue', start: 12, end: 16),
      ]),
    );
    final shifted = (await loadVimpoBundle(dir)).result;
    expect(shifted.subtitleCount, '中文 3 句 · 英语 3 句');
    expect(shifted.segments.map((s) => s.translation), [
      'First bus',
      null,
      'Lighthouse',
    ]);
    final json = TranscriptionResult.fromJson(shifted.toJson());
    expect(json.subtitleCount, shifted.subtitleCount);
    expect(
      (await scanVimpoLibrary(tempDir.path)).single.unalignedTranslationCount,
      3,
    );
    await target.writeAsString(
      renderSubtitleTrack(const [Segment(text: 'Only one', start: 4, end: 8)]),
    );
    final partial = (await loadVimpoBundle(dir)).result;
    expect(partial.subtitleCount, '中文 3 句 · 英语 1 句');
    expect(
      (await scanVimpoLibrary(tempDir.path)).single.unalignedTranslationCount,
      1,
    );
    expect(subtitleCountLabel(3, unaligned: 1), '原文 3 句 · 译文 1 句');
    expect(subtitleLanguageName('und'), '未知语种');
    expect(restored.languageAfterPartialTranslation('ja', replacingIndex: 1), 'mul');
    expect(partial.languageAfterPartialTranslation('ja', replacingIndex: 1), 'ja');
    final unknown = restored.copyWith(translationLanguage: '');
    expect(unknown.languageAfterPartialTranslation('en', replacingIndex: 1), isEmpty);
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
  test('原文语言未知时导出 video.auto.srt，而不是 video.ja.srt', () async {
    const TranscriptionResult unknownLang = TranscriptionResult(
      language: '',
      duration: 30.0,
      segments: <Segment>[
        Segment(text: 'Hello world', start: 0.0, end: 2.0, index: 0),
      ],
    );

    final VsasrProject project = VsasrProject(
      mediaPath: null,
      config: AsrConfig(),
      result: unknownLang,
    );

    final Directory bundleDir = await exportVimpoBundle(
      targetParentDir: tempDir,
      bundleName: 'UnknownLang',
      project: project,
    );

    expect(File('${bundleDir.path}/video.auto.srt').existsSync(), isTrue);
    expect(File('${bundleDir.path}/video.ja.srt').existsSync(), isFalse);
  });

  test('item.json 的 duration 短于字幕末条时，载入后按字幕末条补齐', () async {
    // 真实库里 24/86 个条目的 duration 比字幕末条短 0.1～0.9 秒（容器探测值偏短），
    // 照抄会让载入的项目在上限 1e-6 的校验下被判「字幕超出音频时长」，自动保存失败。
    final Directory bundle = Directory(p.join(tempDir.path, 'ShortDuration.vimpo'))
      ..createSync(recursive: true);
    File(p.join(bundle.path, 'video.ja.srt')).writeAsStringSync(
      '1\n'
      '00:00:00,000 --> 00:00:02,000\n'
      'こんにちは\n'
      '\n'
      '2\n'
      '00:00:02,000 --> 00:00:03,500\n'
      '世界\n'
      '\n',
    );
    File(p.join(bundle.path, 'item.json')).writeAsStringSync(
      jsonEncode(<String, Object?>{
        'id': 'FF18A3B0-0000-0000-0000-000000000000',
        'title': 'ShortDuration',
        'duration': 3.0, // 容器探测值比字幕末条（3.5s）短
        'linkedVideo': '',
        'playbackPosition': 0.0,
        'subtitles': <Object?>[
          <String, Object?>{
            'fileName': 'video.ja.srt',
            'isOriginal': true,
            'languageCode': 'ja',
            'lineCount': 2,
            'origin': 'recognized',
            'source': <String, Object?>{},
            'updatedAt': '2026-11-04T00:00:00Z',
          },
        ],
      }),
    );

    final VsasrProject loaded = await loadVimpoBundle(bundle);

    expect(loaded.result.segments.last.end, 3.5);
    expect(loaded.result.duration, 3.5);
    // 载入结果必须能通过自动保存前的同一条校验。
    expect(
      () => ensureValidSubtitleTimeline(
        loaded.result.segments,
        duration: loaded.result.duration,
      ),
      returnsNormally,
    );
  });

  test('导出 bundleName 含路径遍历字符时被清洗并留在目标目录内', () async {
    const TranscriptionResult res = TranscriptionResult(
      language: 'en',
      duration: 5.0,
      segments: <Segment>[
        Segment(text: 'Hi', start: 0.0, end: 1.0, index: 0),
      ],
    );
    final Directory bundleDir = await exportVimpoBundle(
      targetParentDir: tempDir,
      bundleName: '../../evil/name',
      project: VsasrProject(mediaPath: null, config: AsrConfig(), result: res),
    );
    expect(p.isWithin(tempDir.path, bundleDir.path), isTrue);
    expect(p.basename(bundleDir.path).contains('..'), isFalse);
    expect(File(p.join(bundleDir.path, 'item.json')).existsSync(), isTrue);
  });

}
