/// Studio 专属精致主题规范与多配色支持。
library;

import 'package:flutter/material.dart';

/// 全局可选的主题强调色方案（6 种风格对齐现代 macOS 规范）。
enum AppThemeAccent {
  amber('暖曜琥珀', Color(0xFFD97706), Color(0xFFF59E0B)),
  blue('极光冰蓝', Color(0xFF0284C7), Color(0xFF38BDF8)),
  green('翡翠青绿', Color(0xFF059669), Color(0xFF34D399)),
  purple('紫罗星芒', Color(0xFF7C3AED), Color(0xFFA78BFA)),
  rose('赤红玛瑙', Color(0xFFE11D48), Color(0xFFFB7185)),
  mono('钛金极简', Color(0xFF71717A), Color(0xFFA1A1AA));

  const AppThemeAccent(this.label, this.primary, this.highlight);
  final String label;
  final Color primary;
  final Color highlight;

  static AppThemeAccent fromName(String? name) {
    for (final AppThemeAccent a in values) {
      if (a.name == name) return a;
    }
    return AppThemeAccent.amber;
  }
}

abstract final class StudioColors {
  // 背景与表面 (Vimpo 经典黑曜暗色体系)
  static const Color background = Color(0xFF141210); // 深色黑曜底色
  static const Color surface = Color(0xFF1C1917); // 基础表面
  static const Color surfaceElevated = Color(0xFF262320); // 浮层/卡片表面
  static const Color surfaceSubtle = Color(0xFF1F1C1A); // 次级微弱表面

  // 边界与分割线
  static const Color border = Color(0xFF2E2A27); // 深色微弱边框
  static const Color borderSubtle = Color(0xFF24201D);
  static const Color borderActive = Color(0xFFD97706); // 金琥珀激活边框

  // 文字与排版
  static const Color textPrimary = Color(0xFFEDEDED); // 白色高对比文本
  static const Color textSecondary = Color(0xFFA1A1AA); // 次级灰色文本
  static const Color textMuted = Color(0xFF71717A); // 静音灰文本
  static const Color textPlaceholder = Color(0xFF52525B); // 占位符灰

  // 品牌强调色 (Vimpo 暖琥珀金)
  static const Color primary = Color(0xFFD97706); // Amber 600
  static const Color primaryHover = Color(0xFFB45309); // Amber 700
  static const Color primarySubtle = Color(0xFF2D2318); // Amber 深色背景
  static const Color primaryFocus = Color(0xFF382A1C);

  // 播放器指示与高亮
  static const Color activeSegmentBg = Color(0xFF2D2318); // 激活字幕暖琥珀微光
  static const Color activeSegmentBorder = Color(0xFFD97706); // 激活字幕边框
  static const Color timelineTrack = Color(0xFF26211E);
  static const Color timelineBuffer = Color(0xFF38312B);

  // 播放器视口专用色（深色舞台与控制条，播放器组件共用）
  static const Color playerStage = Color(0xFF0D0D0F);
  static const Color playerControlBar = Color(0xFF18181B);
  static const Color playerDivider = Color(0xFF2A2A30);
  static const Color playerText = Color(0xFFE4E4E7);
  static const Color playerTextMuted = Color(0xFF9A9AA2);

  // 状态语义色 (低饱和度)
  static const Color success = Color(0xFF10B981); // Emerald 500
  static const Color successSubtle = Color(0xFF132B20);
  static const Color warning = Color(0xFFF59E0B); // Amber 500
  static const Color warningSubtle = Color(0xFF2D2318);
  static const Color error = Color(0xFFEF4444); // Red 500
  static const Color errorSubtle = Color(0xFF2D1818);

  // 说话人标签色谱 (柔和低饱和度)
  static const List<Color> speakerPills = <Color>[
    Color(0xFFF59E0B), // 琥珀金
    Color(0xFF3B82F6), // 蓝
    Color(0xFF10B981), // 绿
    Color(0xFF8B5CF6), // 紫
    Color(0xFF06B6D4), // 青
    Color(0xFFEC4899), // 粉
  ];
}

class StudioTheme {
  const StudioTheme._();

  static ThemeData get lightTheme =>
      getThemeData(accent: AppThemeAccent.amber, brightness: Brightness.light);

  static ThemeData get darkTheme =>
      getThemeData(accent: AppThemeAccent.amber, brightness: Brightness.dark);

  static ThemeData getThemeData({
    AppThemeAccent accent = AppThemeAccent.amber,
    Brightness brightness = Brightness.dark,
  }) {
    final bool isDark = brightness == Brightness.dark;
    final Color primary = accent.primary;
    final Color highlight = accent.highlight;
    final Color background = isDark ? StudioColors.background : const Color(0xFFF7F6F4);
    final Color surface = isDark ? StudioColors.surface : const Color(0xFFFFFFFF);
    final Color surfaceElevated = isDark ? StudioColors.surfaceElevated : const Color(0xFFFCFBFA);
    final Color border = isDark ? StudioColors.border : const Color(0xFFE4E1DC);
    final Color textPrimary = isDark ? StudioColors.textPrimary : const Color(0xFF181512);
    final Color textSecondary = isDark ? StudioColors.textSecondary : const Color(0xFF71717A);

    final ColorScheme colorScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
    ).copyWith(
      surface: surface,
      surfaceContainerLowest: background,
      surfaceContainerLow: isDark ? StudioColors.surfaceSubtle : const Color(0xFFF0EEE9),
      surfaceContainer: surfaceElevated,
      surfaceContainerHigh: border,
      surfaceContainerHighest: highlight,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      outline: border,
      outlineVariant: isDark ? StudioColors.borderSubtle : const Color(0xFFEBE8E3),
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: isDark
          ? Color.lerp(primary, Colors.black, 0.75)!
          : Color.lerp(primary, Colors.white, 0.85)!,
      onPrimaryContainer: isDark ? Colors.white : primary,
      error: StudioColors.error,
      errorContainer: StudioColors.errorSubtle,
      onErrorContainer: StudioColors.error,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      dividerColor: border,
      dividerTheme: DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: textPrimary,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaceElevated,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: border, width: 1),
          borderRadius: BorderRadius.circular(10),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: BorderSide(color: border, width: 1),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? StudioColors.surface : const Color(0xFFF5F3EF),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
      ),
    );
  }
}
