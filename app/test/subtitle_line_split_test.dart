import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/video/subtitle_line_split.dart';

void main() {
  const Segment segment = Segment(
    text: '原文',
    translation: '译文',
    speaker: 'Alice',
    start: 0.0,
    end: 1.0,
    index: 0,
  );

  test('双语默认原文在上：说话人、原文、译文，行身份正确', () {
    final List<SubtitleLine> lines = subtitleLinesForSegment(
      segment,
      VideoSubtitleDisplayMode.bilingual,
    );
    expect(lines.map((SubtitleLine l) => l.text).toList(), <String>[
      '【Alice】',
      '原文',
      '译文',
    ]);
    expect(lines.map((SubtitleLine l) => l.isTranslation).toList(), <bool>[
      false,
      false,
      true,
    ]);
  });

  test('译文在上时顺序翻转，行身份跟着走', () {
    final List<SubtitleLine> lines = subtitleLinesForSegment(
      segment,
      VideoSubtitleDisplayMode.bilingual,
      order: SubtitleBilingualOrder.translationFirst,
    );
    expect(lines.map((SubtitleLine l) => l.text).toList(), <String>[
      '【Alice】',
      '译文',
      '原文',
    ]);
    expect(lines[1].isTranslation, isTrue);
    expect(lines[2].isTranslation, isFalse);
  });

  test('无译文时双语模式只出原文', () {
    const Segment noTranslation = Segment(
      text: 'hello',
      start: 0.0,
      end: 1.0,
      index: 0,
    );
    final List<SubtitleLine> lines = subtitleLinesForSegment(
      noTranslation,
      VideoSubtitleDisplayMode.bilingual,
    );
    expect(lines.map((SubtitleLine l) => l.text).toList(), <String>['hello']);
  });

  test('单语模式：原文、译文与关闭', () {
    expect(
      subtitleLinesForSegment(segment, VideoSubtitleDisplayMode.original)
          .map((SubtitleLine l) => l.text)
          .toList(),
      <String>['【Alice】', '原文'],
    );
    final List<SubtitleLine> translated = subtitleLinesForSegment(
      segment,
      VideoSubtitleDisplayMode.translation,
    );
    expect(translated.single.isTranslation, isTrue);
    expect(translated.single.text, '译文');
    expect(
      subtitleLinesForSegment(segment, VideoSubtitleDisplayMode.off),
      isEmpty,
    );
  });

  test('空文本与空白译文不产生空行', () {
    const Segment blank = Segment(
      text: '',
      translation: '   ',
      start: 0.0,
      end: 1.0,
      index: 0,
    );
    expect(
      subtitleLinesForSegment(blank, VideoSubtitleDisplayMode.bilingual),
      isEmpty,
    );
  });
}
