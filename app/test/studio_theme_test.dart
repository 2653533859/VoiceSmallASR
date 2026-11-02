/// StudioColors.applyTheme 的明暗/强调色切换与暗色像素回归。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

void main() {
  setUp(() {
    // 全局取色表是进程级的，其它用例可能改过，先恢复默认暗色 + 琥珀。
    StudioColors.applyTheme(
      brightness: Brightness.dark,
      accent: AppThemeAccent.amber,
    );
  });

  test('暗色 + 琥珀：历史像素保持不变', () {
    StudioColors.applyTheme(
      brightness: Brightness.dark,
      accent: AppThemeAccent.amber,
    );
    expect(StudioColors.background, const Color(0xFF141210));
    expect(StudioColors.surface, const Color(0xFF1C1917));
    expect(StudioColors.textPrimary, const Color(0xFFEDEDED));
    expect(StudioColors.primary, const Color(0xFFD97706));
    expect(StudioColors.primaryHover, const Color(0xFFB45309));
    expect(StudioColors.primaryBright, const Color(0xFFF59E0B));
    expect(StudioColors.primaryWash.toARGB32(), 0x60D97706);
    expect(StudioColors.selectionWash.toARGB32(), 0x30F59E0B);
    expect(StudioColors.primarySubtle, const Color(0xFF2D2318));
    expect(StudioColors.primaryFocus, const Color(0xFF382A1C));
    expect(StudioColors.chromePanel, const Color(0xFF191614));
    expect(StudioColors.warmTextSecondary, const Color(0xFFD4CDC5));
    // 播放器舞台是固定色，与主题无关。
    expect(StudioColors.playerStage, const Color(0xFF0D0D0F));
  });

  test('切亮色：底色换成浅色基准，强调色与舞台不变', () {
    StudioColors.applyTheme(
      brightness: Brightness.light,
      accent: AppThemeAccent.amber,
    );
    expect(StudioColors.background, const Color(0xFFF7F6F4));
    expect(StudioColors.surface, const Color(0xFFFFFFFF));
    expect(StudioColors.textPrimary, const Color(0xFF181512));
    expect(StudioColors.chromePanel, const Color(0xFFEFEBE5));
    expect(StudioColors.primary, const Color(0xFFD97706));
    expect(StudioColors.successText, const Color(0xFF047857));
    expect(StudioColors.primaryWash.a, closeTo(0.5, 0.001));
    expect(StudioColors.playerStage, const Color(0xFF0D0D0F));
  });

  test('切强调色：主色与派生色跟着走', () {
    StudioColors.applyTheme(
      brightness: Brightness.dark,
      accent: AppThemeAccent.blue,
    );
    expect(StudioColors.primary, AppThemeAccent.blue.primary);
    expect(StudioColors.primaryHover, isNot(const Color(0xFFB45309)));
    expect(StudioColors.primaryBright, AppThemeAccent.blue.highlight);
    expect(StudioColors.borderActive, AppThemeAccent.blue.primary);
    expect(StudioColors.activeSegmentBorder, AppThemeAccent.blue.primary);
    expect(StudioColors.primaryWash.toARGB32() & 0xFFFFFF, 0x0284C7);

    StudioColors.applyTheme(
      brightness: Brightness.light,
      accent: AppThemeAccent.rose,
    );
    expect(StudioColors.primary, AppThemeAccent.rose.primary);
    // 亮色下高亮前景退回主色，保证对比度。
    expect(StudioColors.primaryBright, AppThemeAccent.rose.primary);
  });

  test('getThemeData 不依赖全局可变状态', () {
    // 故意先把全局取色表刷成亮色，再取暗色主题，两者必须互不影响。
    StudioColors.applyTheme(
      brightness: Brightness.light,
      accent: AppThemeAccent.amber,
    );
    final ThemeData dark = StudioTheme.getThemeData(
      accent: AppThemeAccent.amber,
      brightness: Brightness.dark,
    );
    final ThemeData light = StudioTheme.getThemeData(
      accent: AppThemeAccent.amber,
      brightness: Brightness.light,
    );
    expect(dark.brightness, Brightness.dark);
    expect(dark.scaffoldBackgroundColor, const Color(0xFF141210));
    expect(light.scaffoldBackgroundColor, const Color(0xFFF7F6F4));
    final ThemeData blue = StudioTheme.getThemeData(
      accent: AppThemeAccent.blue,
      brightness: Brightness.dark,
    );
    expect(blue.colorScheme.primary, AppThemeAccent.blue.primary);
  });

  test('AppThemeAccent.fromName 无法识别时回退琥珀', () {
    expect(AppThemeAccent.fromName('blue'), AppThemeAccent.blue);
    expect(AppThemeAccent.fromName(null), AppThemeAccent.amber);
    expect(AppThemeAccent.fromName('不存在'), AppThemeAccent.amber);
  });
}
