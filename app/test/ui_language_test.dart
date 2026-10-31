import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';

void main() {
  test('wireName 与 parse 往返一致', () {
    for (final UiLanguage language in UiLanguage.values) {
      expect(UiLanguage.parse(language.wireName), language);
    }
  });

  test('parse 兼容历史与地区写法，认不出时跟随系统', () {
    expect(UiLanguage.parse('zh'), UiLanguage.zhHans);
    expect(UiLanguage.parse('zh_CN'), UiLanguage.zhHans);
    expect(UiLanguage.parse('zh-Hans-CN'), UiLanguage.zhHans);
    expect(UiLanguage.parse('en-US'), UiLanguage.english);
    expect(UiLanguage.parse('en_US'), UiLanguage.english);
    expect(UiLanguage.parse('fr'), UiLanguage.system);
    expect(UiLanguage.parse(null), UiLanguage.system);
    expect(UiLanguage.parse(42), UiLanguage.system);
  });

  test('跟随系统按平台语言解析：中文用简体，其余一律英文', () {
    expect(
      resolveUiLanguage(UiLanguage.system, const Locale('zh', 'CN')),
      UiLanguage.zhHans,
    );
    expect(
      resolveUiLanguage(UiLanguage.system, const Locale('ja')),
      UiLanguage.english,
    );
    // 显式选择时不受平台语言影响。
    expect(
      resolveUiLanguage(UiLanguage.english, const Locale('zh')),
      UiLanguage.english,
    );
    expect(
      resolveUiLanguage(UiLanguage.zhHans, const Locale('en')),
      UiLanguage.zhHans,
    );
  });

  test('选项名用该语言自己的写法，切错语言也找得回来', () {
    expect(UiLanguage.system.label, '跟随系统');
    expect(UiLanguage.zhHans.label, '简体中文');
    expect(UiLanguage.english.label, 'English');
    expect(UiLanguage.system.locale, isNull);
    expect(UiLanguage.zhHans.locale, const Locale('zh', 'Hans'));
    expect(UiLanguage.english.locale, const Locale('en'));
  });

  test('AppStrings.of 在没有作用域时退回简体中文', () {
    const AppStrings strings = AppStrings(UiLanguage.zhHans);
    expect(strings.isEnglish, isFalse);
    expect(strings.pick(zh: '资料库', en: 'Library'), '资料库');
    expect(
      const AppStrings(UiLanguage.english).pick(zh: '资料库', en: 'Library'),
      'Library',
    );
  });
}
