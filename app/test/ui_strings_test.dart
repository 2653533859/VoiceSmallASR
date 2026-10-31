import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';

const AppStrings _zh = AppStrings(UiLanguage.zhHans);
const AppStrings _en = AppStrings(UiLanguage.english);

final RegExp _han = RegExp(r'[一-鿿]');
// 允许 `.ui(` 和字符串之间换行（调用点为了行宽常常折行写），
// 也允许相邻字面量拼接（Dart 里 `'a' 'b'` 就是一个参数，值为 'ab'）。
final RegExp _call = RegExp(r"\.ui\(\s*((?:'(?:[^'\\]|\\.)*'\s*)+)");
final RegExp _literal = RegExp(r"'((?:[^'\\]|\\.)*)'");
final RegExp _slot = RegExp(r'%[1-9]');

/// 源码里所有 `context.ui('…')` 的中文原文。注释里举的例子不算。
Set<String> _keysUsedInSources() {
  final Set<String> keys = <String>{};
  for (final FileSystemEntity entity
      in Directory('lib/src').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    // 按行扫会把折行的调用漏掉，所以先抹掉整行注释再整体匹配。
    final StringBuffer source = StringBuffer();
    for (final String line in entity.readAsLinesSync()) {
      source.writeln(line.trimLeft().startsWith('//') ? '' : line);
    }
    for (final RegExpMatch match in _call.allMatches(source.toString())) {
      final String joined = _literal
          .allMatches(match.group(1)!)
          .map((RegExpMatch m) => m.group(1)!)
          .join();
      // 源码里是转义写法，比较前要按 Dart 的规则还原成真实字符。
      keys.add(joined.replaceAll(r'\n', '\n').replaceAll(r'\t', '\t'));
    }
  }
  return keys;
}

void main() {
  group('译文表的覆盖率', () {
    test('每个键都有英文，且英文里不出现汉字', () {
      expect(kEnglishUiStrings, isNotEmpty);
      for (final MapEntry<String, String> entry in kEnglishUiStrings.entries) {
        expect(entry.value.trim(), isNotEmpty, reason: '${entry.key} 译文为空');
        expect(
          _han.hasMatch(entry.value),
          isFalse,
          reason: '${entry.key} 的英文里还有汉字：${entry.value}',
        );
        expect(
          _han.hasMatch(entry.key),
          isTrue,
          reason: '键必须是中文原文：${entry.key}',
        );
      }
    });

    test('源码里用到的每一句都收录了', () {
      final List<String> missing = <String>[
        for (final String key in _keysUsedInSources())
          if (!kEnglishUiStrings.containsKey(key)) key,
      ]..sort();
      expect(missing, isEmpty, reason: '这些句子没有英文：$missing');
    });

    test('占位符两边一一对应', () {
      for (final MapEntry<String, String> entry in kEnglishUiStrings.entries) {
        final Set<String> zhSlots = _slot
            .allMatches(entry.key)
            .map((RegExpMatch m) => m.group(0)!)
            .toSet();
        final Set<String> enSlots = _slot
            .allMatches(entry.value)
            .map((RegExpMatch m) => m.group(0)!)
            .toSet();
        expect(
          enSlots,
          zhSlots,
          reason: '${entry.key} 的占位符不一致（中文 $zhSlots / 英文 $enSlots）',
        );
      }
    });
  });

  group('查表翻译本身', () {
    test('中文语境原样返回，英文语境给出译文', () {
      expect(_zh.ui('关闭'), '关闭');
      expect(_en.ui('关闭'), 'Close');
      expect(_en.ui('影院模式'), 'Cinema mode');
    });

    test('参数按顺序替换，中文结果与原来的字符串插值一致', () {
      expect(_zh.ui('已加载字幕：%1', <Object>['a.srt']), '已加载字幕：a.srt');
      expect(_en.ui('已加载字幕：%1', <Object>['a.srt']), 'Subtitles loaded: a.srt');
      // 原文里本来就有一个百分号的情况不能多吃字符。
      expect(
        _zh.ui('正在生成硬字幕视频… %1%', <Object>[42]),
        '正在生成硬字幕视频… 42%',
      );
      expect(
        _en.ui('正在生成硬字幕视频… %1%', <Object>[42]),
        'Burning in subtitles… 42%',
      );
    });

    test('没收录的句子退回中文，而不是显示 key 或空白', () {
      expect(_en.ui('这句还没翻译'), '这句还没翻译');
    });

    test('引号与分隔符按语言给', () {
      expect(_zh.quote('abc'), '「abc」');
      expect(_en.quote('abc'), '“abc”');
      expect(_zh.listSeparator, '；');
      expect(_en.listSeparator, '; ');
    });
  });
}
