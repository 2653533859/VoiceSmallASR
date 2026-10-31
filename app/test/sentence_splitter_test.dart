import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/sentence_splitter.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

void main() {
  group('splitTextIntoLines 语义边界', () {
    test('短文本不切', () {
      expect(
        splitTextIntoLines('你好世界', maxChars: 16),
        <String>['你好世界'],
      );
    });

    test('优先断在句末标点', () {
      // 软上限 10：第一句 6 字带句号，正好在标点后断开
      final List<String> lines = splitTextIntoLines(
        '今天天气很好。我们出门散步吧。',
        maxChars: 10,
      );
      expect(lines, <String>['今天天气很好。', '我们出门散步吧。']);
    });

    test('没有句末标点时断在逗号', () {
      final List<String> lines = splitTextIntoLines(
        '我们先去吃饭，然后去看电影，最后回家',
        maxChars: 10,
      );
      expect(lines.first.endsWith('，'), isTrue);
      expect(lines.join(), '我们先去吃饭，然后去看电影，最后回家');
    });

    test('标点都没有时断在连接词前', () {
      final List<String> lines = splitTextIntoLines(
        '他迟到了因为路上堵车所以没能赶上',
        maxChars: 8,
      );
      // 断点应落在「因为」或「所以」之前
      expect(
        lines.any((String line) => line.endsWith('了') || line.endsWith('车')),
        isTrue,
      );
      expect(lines.join(), '他迟到了因为路上堵车所以没能赶上');
    });

    test('英文单词不会被劈开', () {
      final List<String> lines = splitTextIntoLines(
        'the quick brown fox jumps over the lazy dog',
        maxChars: 12,
      );
      for (final String line in lines) {
        // 每行要么以空格结尾之外完整，要么是完整单词
        expect(line.trim().contains('  '), isFalse);
      }
      expect(lines.join(' '), 'the quick brown fox jumps over the lazy dog');
    });

    test('拼回去等于原文（除被 trim 的空白）', () {
      const String text = '第一句话在这里。第二句话稍微长一点点，应该会被切开的。第三句结束';
      final List<String> lines = splitTextIntoLines(text, maxChars: 8);
      expect(lines.join(), text);
      expect(lines.length, greaterThan(1));
    });

    test('过短的碎片并回上一行', () {
      final List<String> lines = splitTextIntoLines(
        '前面是一句正常长度的话。啊',
        maxChars: 12,
        minChars: 3,
      );
      expect(lines, <String>['前面是一句正常长度的话。啊']);
    });

    test('空文本返回空列表', () {
      expect(splitTextIntoLines('   ', maxChars: 10), isEmpty);
    });

    test('maxChars 非法时至少切得动，不死循环', () {
      final List<String> lines = splitTextIntoLines(
        '一二三四五六七八九十',
        maxChars: 0,
      );
      expect(lines.join(), '一二三四五六七八九十');
      expect(lines.length, greaterThan(1));
    });
  });

  group('接入字幕导出', () {
    test('长段按语义切开且时间连续不重叠', () {
      const Segment segment = Segment(
        text: '我们今天要去很远的地方。路上会经过一片湖，湖边长满了芦苇。',
        start: 0,
        end: 10,
      );
      final List<Cue> cues = buildCues(
        <Segment>[segment],
        maxChars: 12,
        maxDuration: 100,
      );

      expect(cues.length, greaterThan(1));
      expect(cues.map((Cue cue) => cue.text).join(), segment.text);
      // 时间必须首尾相接，不能有空隙或重叠
      expect(cues.first.start, segment.start);
      expect(cues.last.end, closeTo(segment.end, 0.0001));
      for (int i = 1; i < cues.length; i++) {
        expect(cues[i].start, closeTo(cues[i - 1].end, 0.0001));
      }
    });

    test('maxDuration 仍会把时间压下来', () {
      const Segment segment = Segment(
        text: '这是一段很长的话用来测试时长上限会不会生效并且需要足够多的字符',
        start: 0,
        end: 20,
      );
      final List<Cue> cues = buildCues(
        <Segment>[segment],
        maxChars: 30,
        maxDuration: 4,
      );
      expect(cues.length, greaterThan(1));
      for (final Cue cue in cues) {
        expect(cue.end - cue.start, lessThanOrEqualTo(4.0001));
      }
    });

    test('带译文的段依旧不切分', () {
      const Segment segment = Segment(
        text: '这是一段很长的话用来确认带译文的段落不会被切开导致错位',
        start: 0,
        end: 10,
        translation: 'This is a deliberately long translation that stays intact',
      );
      final List<Cue> cues = buildCues(
        <Segment>[segment],
        maxChars: 10,
        maxDuration: 100,
      );
      expect(cues, hasLength(1));
      expect(cues.single.translation, isNotNull);
    });
  });

  group('硬切点正好落在文本末尾', () {
    test('末尾没有可回退的边界时不会越界', () {
      // maxChars=6 → soft=6、hard=12；文本长 10，窗口内没有任何可断的边界，
      // 硬切点等于文本长度（修之前这里读 source[cut] 直接 RangeError）。
      expect(
        splitTextIntoLines('abcdefghij', maxChars: 6),
        <String>['abcdefghij'],
      );
    });
  });
}
