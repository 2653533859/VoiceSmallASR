/// Studio 专属精致主题规范与多配色支持。
library;

import 'package:flutter/material.dart';

/// 全局可选的主题强调色方案。
enum AppThemeAccent {
  graphite('石墨蓝', Color(0xFF096DDF), Color(0xFF62ADFF), Color(0xFFFFFFFF)),
  amber('暖曜琥珀', Color(0xFFD97706), Color(0xFFF59E0B), Color(0xFF141210)),
  blue('极光冰蓝', Color(0xFF0284C7), Color(0xFF38BDF8), Color(0xFFFFFFFF)),
  green('翡翠青绿', Color(0xFF059669), Color(0xFF34D399), Color(0xFFFFFFFF)),
  purple('紫罗星芒', Color(0xFF7C3AED), Color(0xFFA78BFA), Color(0xFFFFFFFF)),
  rose('赤红玛瑙', Color(0xFFE11D48), Color(0xFFFB7185), Color(0xFFFFFFFF)),
  mono('钛金极简', Color(0xFF71717A), Color(0xFFA1A1AA), Color(0xFFFFFFFF));

  const AppThemeAccent(this.label, this.primary, this.highlight, this.onPrimary);
  final String label;
  final Color primary;
  final Color highlight;
  final Color onPrimary;

  static AppThemeAccent fromName(String? name) {
    for (final AppThemeAccent a in values) {
      if (a.name == name) return a;
    }
    return AppThemeAccent.graphite;
  }
}

/// 统一圆角阶梯（Apple Liquid Glass 桌面规范：柔和但有清晰主次梯度）。
abstract final class StudioRadius {
  static const double xs = 6; // 微型角标 / 语种标牌
  static const double sm = 8; // 标准按钮 / 输入框
  static const double md = 12; // 设置卡 / 导航条 / 内嵌分段按钮 / 弹窗
  static const double lg = 14; // 玻璃表面 / 媒体封面 / 弹出菜单 / HUD
  static const double xl = 16; // 悬浮顶栏 / 分段容器 / 玻璃弹窗
  static const double panel = 18; // 悬浮侧边栏外框
  static const double pill = 999; // 全圆角胶囊
}

/// 4px 基准间距标尺。
abstract final class StudioSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
}

/// 排印辅助工具：等宽数字锁定（防止时码/倒计时跳动）。
abstract final class StudioTypography {
  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle mono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) =>
      TextStyle(
        fontFamily: 'monospace',
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        fontFeatures: tabularFigures,
      );
}

/// 语义颜色表。
///
/// 字段分两类：
/// - `_dark*` / `_light*` 常量：两种明暗各自的基准值。暗色基准保持历史像素不变，
///   不要在重构时"顺手统一"；
/// - 公开字段：当前生效值。默认等于暗色基准，随后由 [applyTheme] 在根组件 build
///   前按明暗与强调色整体刷新。需要随主题变化的界面一律引用公开字段，不要写死字面量。
abstract final class StudioColors {
  // ── 固定色：不随明暗主题变化 ──

  /// 播放器视口专用色：播放舞台与控制条恒为深色，切到浅色主题也不变。
  static const Color playerStage = Color(0xFF0D0D0F);
  static const Color playerControlBar = Color(0xFF18181B);
  static const Color playerDivider = Color(0xFF2A2A30);
  static const Color playerText = Color(0xFFE4E4E7);
  static const Color playerTextMuted = Color(0xFF9A9AA2);

  /// 强调色填充上的文字/图标前景，随当前强调色切换以保证可读对比度
  /// （如暖曜琥珀配深黑曜字 #141210，深饱和强调色配纯白字 #FFFFFF）。
  static Color onPrimary = const Color(0xFF141210);

  /// 说话人标签色谱（柔和低饱和度，两种主题共用）。
  static const List<Color> speakerPills = <Color>[
    Color(0xFFF59E0B), // 琥珀金
    Color(0xFF3B82F6), // 蓝
    Color(0xFF10B981), // 绿
    Color(0xFF8B5CF6), // 紫
    Color(0xFF06B6D4), // 青
    Color(0xFFEC4899), // 粉
  ];

  // ── 暗色基准（历史像素值，保持不变）──
  static const Color _darkBackground = Color(0xFF141210); // 深色黑曜底色
  static const Color _darkSurface = Color(0xFF1C1917); // 基础表面
  static const Color _darkSurfaceElevated = Color(0xFF262320); // 浮层/卡片表面
  static const Color _darkSurfaceSubtle = Color(0xFF1F1C1A); // 次级微弱表面
  static const Color _darkBorder = Color(0xFF2E2A27); // 深色微弱边框
  static const Color _darkBorderSubtle = Color(0xFF24201D);
  static const Color _darkTextPrimary = Color(0xFFEDEDED); // 白色高对比文本
  static const Color _darkTextSecondary = Color(0xFFA1A1AA); // 次级灰色文本
  static const Color _darkTextMuted = Color(0xFF71717A); // 静音灰文本
  static const Color _darkTextPlaceholder = Color(0xFF52525B); // 占位符灰
  static const Color _darkTimelineTrack = Color(0xFF26211E);
  static const Color _darkTimelineBuffer = Color(0xFF38312B);
  static const Color _darkSuccessSubtle = Color(0xFF132B20);
  static const Color _darkWarningSubtle = Color(0xFF2D2318);
  static const Color _darkErrorSubtle = Color(0xFF2D1818);

  // 温暖灰阶层（Vimpo 设置页、侧栏与播放器侧栏大量使用）
  static const Color _darkChromePanel = Color(0xFF191614); // 侧栏/面板底色
  static const Color _darkChromeCard = Color(0xFF211D1A); // 对话框/卡片底色
  static const Color _darkChromeFill = Color(0xFF26211E); // 填充块与分割线
  static const Color _darkChromeOutline = Color(0xFF2E2824); // 常规轮廓
  static const Color _darkChromeOutlineStrong = Color(0xFF332D29); // 图标底板轮廓
  static const Color _darkChromeHairline = Color(0xFF4A423A); // 轻描边
  static const Color _darkInputBorder = Color(0xFF38322D); // 输入框/按钮描边
  static const Color _darkWarmTextSecondary = Color(0xFFD4CDC5);
  static const Color _darkWarmTextTertiary = Color(0xFF9E968F);
  static const Color _darkWarmTextQuaternary = Color(0xFF8A827A);
  static const Color _darkWarmTextFaint = Color(0xFF7A7269);
  static const Color _darkWarmTextPlaceholder = Color(0xFF6B635B);
  static const Color _darkSuccessText = Color(0xFF34D399);
  static const Color _darkWarningText = Color(0xFFFBBF24);
  static const Color _darkErrorText = Color(0xFFF87171);
  static const Color _darkInfo = Color(0xFF3B82F6);
  static const Color _darkOnPrimarySubtle = Color(0xFFFFFBEB); // 强调色淡底上的文字

  // ── 亮色基准 ──
  static const Color _lightBackground = Color(0xFFF7F6F4);
  static const Color _lightSurface = Color(0xFFFFFFFF);
  static const Color _lightSurfaceElevated = Color(0xFFFCFBFA);
  static const Color _lightSurfaceSubtle = Color(0xFFF0EEE9);
  static const Color _lightBorder = Color(0xFFE4E1DC);
  static const Color _lightBorderSubtle = Color(0xFFEBE8E3);
  static const Color _lightTextPrimary = Color(0xFF181512);
  static const Color _lightTextSecondary = Color(0xFF71717A);
  static const Color _lightTextMuted = Color(0xFF8A8480);
  static const Color _lightTextPlaceholder = Color(0xFFB0A9A1);
  static const Color _lightTimelineTrack = Color(0xFFE9E5DF);
  static const Color _lightTimelineBuffer = Color(0xFFDBD5CD);
  static const Color _lightSuccessSubtle = Color(0xFFDFF3EA);
  static const Color _lightWarningSubtle = Color(0xFFFCEFD8);
  static const Color _lightErrorSubtle = Color(0xFFFBE4E4);
  static const Color _lightChromePanel = Color(0xFFEFEBE5);
  static const Color _lightChromeCard = Color(0xFFFFFFFF);
  static const Color _lightChromeFill = Color(0xFFEAE6E0);
  static const Color _lightChromeOutline = Color(0xFFE3DED7);
  static const Color _lightChromeOutlineStrong = Color(0xFFDCD5CD);
  static const Color _lightChromeHairline = Color(0xFFCCC4BB);
  static const Color _lightInputBorder = Color(0xFFD6CFC7);
  static const Color _lightWarmTextSecondary = Color(0xFF3F3933);
  static const Color _lightWarmTextTertiary = Color(0xFF6F675F);
  static const Color _lightWarmTextQuaternary = Color(0xFF857D74);
  static const Color _lightWarmTextFaint = Color(0xFF958C83);
  static const Color _lightWarmTextPlaceholder = Color(0xFFA69D93);
  static const Color _lightSuccessText = Color(0xFF047857);
  static const Color _lightWarningText = Color(0xFFB45309);
  static const Color _lightErrorText = Color(0xFFDC2626);
  static const Color _lightInfo = Color(0xFF1D4ED8);

  // ── 当前生效值（默认暗色，由 applyTheme 刷新）──
  static Color background = _darkBackground;
  static Color surface = _darkSurface;
  static Color surfaceElevated = _darkSurfaceElevated;
  static Color surfaceSubtle = _darkSurfaceSubtle;
  static Color border = _darkBorder;
  static Color borderSubtle = _darkBorderSubtle;
  static Color borderActive = Color(0xFFD97706); // 激活边框（跟随强调色）
  static Color textPrimary = _darkTextPrimary;
  static Color textSecondary = _darkTextSecondary;
  static Color textMuted = _darkTextMuted;
  static Color textPlaceholder = _darkTextPlaceholder;

  // 强调色家族（跟随强调色方案）
  static Color primary = Color(0xFFD97706);
  static Color primaryHover = Color(0xFFB45309);
  static Color primarySubtle = Color(0xFF2D2318); // 深色背景上的强调色微光底
  static Color primaryFocus = Color(0xFF382A1C); // 强调色激活胶囊底
  static Color primaryBright = Color(0xFFF59E0B); // 强调色高亮前景
  static Color primaryWash = Color(0x60D97706); // 半透明强调色描边
  static Color onPrimarySubtle = _darkOnPrimarySubtle;
  static Color activeSegmentBg = Color(0xFF2D2318); // 激活字幕微光底
  static Color activeSegmentBorder = Color(0xFFD97706); // 激活字幕边框
  static Color selectionWash = Color(0x30F59E0B); // 时间轴选区半透明底
  static Color timelineTrack = _darkTimelineTrack;
  static Color timelineBuffer = _darkTimelineBuffer;

  // 状态语义色
  static Color success = Color(0xFF10B981);
  static Color successSubtle = _darkSuccessSubtle;
  static Color successText = _darkSuccessText;
  static Color warning = Color(0xFFF59E0B);
  static Color warningSubtle = _darkWarningSubtle;
  static Color warningText = _darkWarningText;
  static Color error = Color(0xFFEF4444);
  static Color errorSubtle = _darkErrorSubtle;
  static Color errorText = _darkErrorText;
  static Color info = _darkInfo;

  // 温暖灰阶层
  static Color chromePanel = _darkChromePanel;
  static Color chromeCard = _darkChromeCard;
  static Color chromeFill = _darkChromeFill;
  static Color chromeOutline = _darkChromeOutline;
  static Color chromeOutlineStrong = _darkChromeOutlineStrong;
  static Color chromeHairline = _darkChromeHairline;
  static Color inputBorder = _darkInputBorder;
  static Color warmTextSecondary = _darkWarmTextSecondary;
  static Color warmTextTertiary = _darkWarmTextTertiary;
  static Color warmTextQuaternary = _darkWarmTextQuaternary;
  static Color warmTextFaint = _darkWarmTextFaint;
  static Color warmTextPlaceholder = _darkWarmTextPlaceholder;

  // Apple Glass 毛玻璃层次色（随明暗切换，初值与暗色 applyTheme 保持一致）
  static Color glassSurface = const Color(0xCC1E1C1A);
  static Color glassElevated = const Color(0xE0262320);
  static Color glassHighlight = const Color(0x14FFFFFF);
  static Color glassBorder = const Color(0x1FFFFFFF);
  static Color glassSidebar = const Color(0xD8161412);

  /// 按当前明暗与强调色整体刷新语义色。必须在构造 MaterialApp 之前调用，
  /// 否则命令式取值（[StudioColors] 的公开字段）会落后于 Material 主题一帧。
  ///
  /// 强调色为琥珀时，暗色下全部像素与历史版本一致；其余强调色在琥珀常量基础上
  /// 按色相派生（悬停色、微光底、聚焦底等），明暗两套底色都能保证可读性。
  // 石墨蓝使用中性的窗口底色。其他已保存的强调色保留原配色。
  static const _graphiteDark = (
    background: Color(0xFF18191C),
    surface: Color(0xFF242529),
    raised: Color(0xFF303136),
    sidebar: Color(0xFF222327),
    line: Color(0xFF37383D),
    fill: Color(0xFF2C2D31),
    ink: Color(0xFFF2F2F5),
    secondary: Color(0xFFB7B8BF),
  );
  static const _graphiteLight = (
    background: Color(0xFFFAFAFC),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    sidebar: Color(0xFFECEEF2),
    line: Color(0xFFDADCE1),
    fill: Color(0xFFE5E7EC),
    ink: Color(0xFF1C1C20),
    secondary: Color(0xFF585A63),
  );

  static void applyTheme({
    required Brightness brightness,
    required AppThemeAccent accent,
  }) {
    final bool isDark = brightness == Brightness.dark;
    final bool amber = accent == AppThemeAccent.amber;

    background = isDark ? _darkBackground : _lightBackground;
    surface = isDark ? _darkSurface : _lightSurface;
    surfaceElevated = isDark ? _darkSurfaceElevated : _lightSurfaceElevated;
    surfaceSubtle = isDark ? _darkSurfaceSubtle : _lightSurfaceSubtle;
    border = isDark ? _darkBorder : _lightBorder;
    borderSubtle = isDark ? _darkBorderSubtle : _lightBorderSubtle;
    textPrimary = isDark ? _darkTextPrimary : _lightTextPrimary;
    textSecondary = isDark ? _darkTextSecondary : _lightTextSecondary;
    textMuted = isDark ? _darkTextMuted : _lightTextMuted;
    textPlaceholder = isDark ? _darkTextPlaceholder : _lightTextPlaceholder;

    primary = accent.primary;
    primaryHover = amber
        ? const Color(0xFFB45309)
        : Color.lerp(accent.primary, Colors.black, 0.25)!;
    primarySubtle = amber
        ? (isDark ? const Color(0xFF2D2318) : const Color(0xFFFBEFDD))
        : (isDark
            ? Color.lerp(accent.primary, Colors.black, 0.84)!
            : Color.lerp(accent.primary, Colors.white, 0.88)!);
    primaryFocus = amber
        ? (isDark ? const Color(0xFF382A1C) : const Color(0xFFF7E3C2))
        : (isDark
            ? Color.lerp(accent.primary, Colors.black, 0.78)!
            : Color.lerp(accent.primary, Colors.white, 0.82)!);
    primaryBright = isDark ? accent.highlight : accent.primary;
    // 琥珀 0x60 与 0x30 的透明度按 /255 精确还原，保证暗色像素不变。
    primaryWash = accent.primary.withValues(alpha: isDark ? 96 / 255 : 0.5);
    onPrimary = accent.onPrimary;
    onPrimarySubtle = isDark ? _darkOnPrimarySubtle : accent.primary;
    borderActive = accent.primary;
    activeSegmentBg = primarySubtle;
    activeSegmentBorder = accent.primary;
    selectionWash = accent.highlight.withValues(alpha: 48 / 255);

    timelineTrack = isDark ? _darkTimelineTrack : _lightTimelineTrack;
    timelineBuffer = isDark ? _darkTimelineBuffer : _lightTimelineBuffer;

    success = const Color(0xFF10B981);
    successSubtle = isDark ? _darkSuccessSubtle : _lightSuccessSubtle;
    successText = isDark ? _darkSuccessText : _lightSuccessText;
    warning = const Color(0xFFF59E0B);
    warningSubtle = isDark ? _darkWarningSubtle : _lightWarningSubtle;
    warningText = isDark ? _darkWarningText : _lightWarningText;
    error = const Color(0xFFEF4444);
    errorSubtle = isDark ? _darkErrorSubtle : _lightErrorSubtle;
    errorText = isDark ? _darkErrorText : _lightErrorText;
    info = isDark ? _darkInfo : _lightInfo;

    chromePanel = isDark ? _darkChromePanel : _lightChromePanel;
    chromeCard = isDark ? _darkChromeCard : _lightChromeCard;
    chromeFill = isDark ? _darkChromeFill : _lightChromeFill;
    chromeOutline = isDark ? _darkChromeOutline : _lightChromeOutline;
    chromeOutlineStrong =
        isDark ? _darkChromeOutlineStrong : _lightChromeOutlineStrong;
    chromeHairline = isDark ? _darkChromeHairline : _lightChromeHairline;
    inputBorder = isDark ? _darkInputBorder : _lightInputBorder;
    warmTextSecondary =
        isDark ? _darkWarmTextSecondary : _lightWarmTextSecondary;
    warmTextTertiary = isDark ? _darkWarmTextTertiary : _lightWarmTextTertiary;
    warmTextQuaternary =
        isDark ? _darkWarmTextQuaternary : _lightWarmTextQuaternary;
    warmTextFaint = isDark ? _darkWarmTextFaint : _lightWarmTextFaint;
    warmTextPlaceholder =
        isDark ? _darkWarmTextPlaceholder : _lightWarmTextPlaceholder;

    glassSurface =
        isDark ? const Color(0xCC1E1C1A) : const Color(0xEBFFFFFF);
    glassElevated =
        isDark ? const Color(0xE0262320) : const Color(0xF5FFFFFF);
    glassHighlight =
        isDark ? const Color(0x14FFFFFF) : const Color(0x70FFFFFF);
    glassBorder =
        isDark ? const Color(0x1FFFFFFF) : const Color(0x18000000);
    glassSidebar =
        isDark ? const Color(0xD8161412) : const Color(0xEEF4F2EE);

    if (accent == AppThemeAccent.graphite) {
      final palette = isDark ? _graphiteDark : _graphiteLight;
      background = palette.background;
      surface = palette.surface;
      surfaceElevated = palette.raised;
      surfaceSubtle = chromePanel = palette.sidebar;
      border = inputBorder = chromeOutline = chromeOutlineStrong = palette.line;
      borderSubtle = chromeFill = palette.fill;
      chromeCard = palette.surface;
      chromeHairline = isDark
          ? const Color(0xFF505158)
          : const Color(0xFFC7C9CE);
      timelineTrack = palette.fill;
      timelineBuffer = palette.line;
      textPrimary = palette.ink;
      textSecondary = warmTextSecondary = palette.secondary;
      textMuted = warmTextTertiary = isDark
          ? const Color(0xFF9A9CA6)
          : const Color(0xFF676972);
      warmTextQuaternary = warmTextFaint = warmTextPlaceholder = textMuted;
      glassSurface = palette.surface.withValues(alpha: .88);
      glassElevated = palette.raised.withValues(alpha: .94);
      glassSidebar = palette.sidebar.withValues(alpha: .92);
      primarySubtle = Color.alphaBlend(primary.withValues(alpha: .13), surface);
      primaryFocus = Color.alphaBlend(primary.withValues(alpha: .28), surface);
      onPrimarySubtle = isDark ? textPrimary : primary;
      activeSegmentBg = primarySubtle;
    }
  }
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
    final Color onPrimary = accent.onPrimary;
    final palette = accent != AppThemeAccent.graphite
        ? null
        : isDark
        ? StudioColors._graphiteDark
        : StudioColors._graphiteLight;
    final Color background =
        palette?.background ??
        (isDark ? StudioColors._darkBackground : StudioColors._lightBackground);
    final Color surface =
        palette?.surface ??
        (isDark ? StudioColors._darkSurface : StudioColors._lightSurface);
    final Color surfaceElevated =
        palette?.raised ??
        (isDark
            ? StudioColors._darkSurfaceElevated
            : StudioColors._lightSurfaceElevated);
    final Color border =
        palette?.line ??
        (isDark ? StudioColors._darkBorder : StudioColors._lightBorder);
    final Color textPrimary =
        palette?.ink ??
        (isDark
            ? StudioColors._darkTextPrimary
            : StudioColors._lightTextPrimary);
    final Color textSecondary =
        palette?.secondary ??
        (isDark
            ? StudioColors._darkTextSecondary
            : StudioColors._lightTextSecondary);

    final ColorScheme colorScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
    ).copyWith(
      surface: surface,
      surfaceContainerLowest: background,
      surfaceContainerLow: palette?.sidebar ?? (isDark ? StudioColors._darkSurfaceSubtle : StudioColors._lightSurfaceSubtle),
      surfaceContainer: surfaceElevated,
      surfaceContainerHigh: palette?.fill ?? (isDark ? StudioColors._darkChromeFill : StudioColors._lightChromePanel),
      surfaceContainerHighest: palette?.line ?? (isDark ? StudioColors._darkChromeOutlineStrong : StudioColors._lightChromeFill),
      surfaceTint: Colors.transparent,
      onSurface: textPrimary,
      onSurfaceVariant: textSecondary,
      outline: border,
      outlineVariant: palette?.fill ?? (isDark ? StudioColors._darkBorderSubtle : StudioColors._lightBorderSubtle),
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: isDark
          ? Color.lerp(primary, Colors.black, 0.75)!
          : Color.lerp(primary, Colors.white, 0.85)!,
      onPrimaryContainer: isDark ? Colors.white : primary,
      secondary: palette?.secondary ?? (isDark ? StudioColors._darkWarmTextTertiary : StudioColors._lightWarmTextTertiary),
      onSecondary: onPrimary,
      secondaryContainer: palette?.fill ?? (isDark ? StudioColors._darkChromeFill : StudioColors._lightChromeFill),
      onSecondaryContainer: textPrimary,
      tertiary: highlight,
      error: const Color(0xFFEF4444),
      errorContainer: isDark ? StudioColors._darkErrorSubtle : StudioColors._lightErrorSubtle,
      onErrorContainer: const Color(0xFFEF4444),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      textTheme: TextTheme(
        headlineSmall: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: textPrimary,
          letterSpacing: -0.4,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: textPrimary,
          letterSpacing: -0.2,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          color: textPrimary,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: textSecondary,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: textPrimary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: textSecondary,
        ),
      ),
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
          borderRadius: BorderRadius.circular(StudioRadius.lg),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: isDark ? const Color(0xF0201E1C) : const Color(0xF8FFFFFF),
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(StudioRadius.lg),
          side: BorderSide(color: border, width: 0.8),
        ),
        menuPadding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        textStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: textPrimary,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: isDark
            ? const Color(0xF2211D1A)
            : const Color(0xFAFFFFFF),
        surfaceTintColor: Colors.transparent,
        elevation: 20,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.50 : 0.16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(StudioRadius.xl),
          side: BorderSide(
            color: isDark
                ? const Color(0x24FFFFFF)
                : const Color(0x18000000),
            width: 0.9,
          ),
        ),
        titleTextStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: textPrimary,
        ),
        contentTextStyle: TextStyle(
          fontSize: 13,
          color: textSecondary,
          height: 1.4,
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xEB262320)
              : const Color(0xEB181512),
          borderRadius: BorderRadius.circular(StudioRadius.sm),
          border: Border.all(
            color: const Color(0x24FFFFFF),
            width: 0.6,
          ),
        ),
        textStyle: const TextStyle(
          fontSize: 11,
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: BorderSide(color: border, width: 1),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(StudioRadius.sm),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor:
            palette?.surface ??
            (isDark ? StudioColors._darkSurface : const Color(0xFFF5F3EF)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(StudioRadius.sm),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(StudioRadius.sm),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(StudioRadius.sm),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
      ),
    );
  }
}
