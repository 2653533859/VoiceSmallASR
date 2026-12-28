import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/player/player_recognition.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

void main() {
  test('自动检测统计分句语种，忽略未定语种，合并同语种别名', () {
    const mixed = TranscriptionResult(
      duration: 5,
      segments: [
        Segment(text: '早', start: 0, end: 1, language: 'zh'),
        Segment(text: '你好', start: 1, end: 2, language: 'cmn'),
        Segment(text: '…', start: 2, end: 3, language: 'und'),
        Segment(text: 'Hello', start: 3, end: 4, language: 'en'),
      ],
    );
    expect(subtitleSourceLabel(mixed), '多种语言');
    expect(subtitleSourceLabel(mixed.copyWith(language: 'ja')), '日语');
    final single = mixed.copyWith(segments: mixed.segments.sublist(0, 3));
    expect(subtitleSourceLabel(single), '中文');
    expect(subtitleSourceLabel(null), '未知语种');
  });

  const partial = TranscriptionResult(
    duration: 40,
    segments: [
      Segment(text: '第一句', start: 0, end: 1),
      Segment(text: '第二', start: 2, end: 4, isFinal: false),
    ],
  );
  const complete = TranscriptionResult(
    duration: 40,
    segments: [
      Segment(text: '第一句', start: 0, end: 1),
      Segment(text: '第二句', start: 2, end: 4),
    ],
  );
  PlayerRecognition start([int seconds = 100]) => PlayerRecognition(
    path: '/test/movie.mp4',
    original: null,
    duration: Duration(seconds: seconds),
  );

  test('识别进度仅统计已处理音频，排队和加载模型不影响预计剩余时间', () {
    final task = start();
    task.update(partial, Duration.zero);
    expect(task.completedLines, 1);
    expect(task.progress, isNull);
    task.update(
      partial,
      const Duration(seconds: 10),
      elapsed: const Duration(seconds: 20),
    );
    expect(task.remaining, isNull);
    task.update(
      complete,
      const Duration(seconds: 20),
      elapsed: const Duration(seconds: 22),
    );
    expect(task.completedLines, 2);
    expect(task.preview!.segments.last.text, '第二句');
    expect(task.progress, closeTo(.2, .001));
    expect(task.remaining, const Duration(seconds: 16));
    expect(task.status, contains('预计还需 00:16'));
    task.update(
      complete,
      const Duration(seconds: 103),
      elapsed: const Duration(seconds: 44),
    );
    expect(task.progress, lessThan(1));
    expect(task.remaining, isNull);
  });

  test('未知时长只显示已处理时间，取消后丢弃迟到的文字和进度', () {
    final task = start(0);
    task.update(partial, const Duration(seconds: 7));
    expect(task.progress, isNull);
    expect(task.status, '已识别 00:07');
    task.cancelled = true;
    task.update(complete, const Duration(seconds: 20));
    expect(task.preview, same(partial));
    expect(task.processed, const Duration(seconds: 7));
  });

  test('新导入或校对的字幕始终优先于识别预览', () {
    final task = start();
    expect(task.canPresent(null), isTrue);
    expect(task.canPresent(complete), isFalse);
    final replace = PlayerRecognition(
      path: task.path,
      original: complete,
      duration: task.duration,
    );
    expect(replace.canPresent(complete), isTrue);
    expect(replace.canPresent(complete.copyWith(language: 'ja')), isFalse);
    expect(replace.canPresent(null), isFalse);
  });

  test('缓存按所选识别模型、语言及 VAD 区分', () {
    final config = AsrConfig();
    final base = localSubtitleCacheScope(config);
    expect(localSubtitleCacheScope(AsrConfig()), base);
    for (final other in [
      config.copyWith(modelId: 'whisper-small'),
      config.copyWith(language: 'ja'),
      config.copyWith(vad: config.vad.copyWith(threshold: .25)),
    ]) {
      expect(localSubtitleCacheScope(other), isNot(base));
    }
  });
}
