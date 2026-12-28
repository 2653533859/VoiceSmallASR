/// 视频播放器字幕叠加样式。
///
/// 字段照 Vimpo 的「字幕样式」面板：字体、字号、颜色、描边、底框、离底部距离、
/// 双语排布，外加三档预设（默认 / 影院 / 大字）。工作室与导出共用同一套样式，
/// 所以改一次播放器里的字幕外观，硬字幕导出出来的也是这个样子。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

enum SubtitlePosition { top, center, bottom }

extension SubtitlePositionLabels on SubtitlePosition {
  String get label {
    switch (this) {
      case SubtitlePosition.top:
        return '顶部';
      case SubtitlePosition.center:
        return '居中';
      case SubtitlePosition.bottom:
        return '底部';
    }
  }

  Alignment get alignment {
    switch (this) {
      case SubtitlePosition.top:
        return Alignment.topCenter;
      case SubtitlePosition.center:
        return Alignment.center;
      case SubtitlePosition.bottom:
        return Alignment.bottomCenter;
    }
  }
}

/// 双语字幕的上下排布。
enum SubtitleBilingualOrder {
  /// 原文在上、译文在下。
  originalFirst,

  /// 译文在上、原文在下。
  translationFirst;

  String get label => switch (this) {
    SubtitleBilingualOrder.originalFirst => '原文在上',
    SubtitleBilingualOrder.translationFirst => '译文在上',
  };
}

/// 可选字体。[family] 为 null 表示跟随系统，不写死字体名。
class SubtitleFontOption {
  const SubtitleFontOption({this.family, required this.label});

  final String? family;
  final String label;
}

const List<SubtitleFontOption> kSubtitleFontOptions = <SubtitleFontOption>[
  SubtitleFontOption(family: null, label: '系统默认'),
  SubtitleFontOption(family: 'PingFang SC', label: '苹方'),
  SubtitleFontOption(family: 'STHeiti', label: '华文黑体'),
  SubtitleFontOption(family: 'Hiragino Sans GB', label: '冬青黑体'),
  SubtitleFontOption(family: 'Songti SC', label: '宋体'),
  SubtitleFontOption(family: 'Arial', label: 'Arial'),
];

/// 三档预设。Vimpo 的预设就是「影院」和「大字」两档外加默认值，
/// 本质是一组数值，不需要额外存字段——应用预设等于整组替换。
enum SubtitlePreset { normal, cinema, largeText }

extension SubtitlePresetStyle on SubtitlePreset {
  String get label => switch (this) {
    SubtitlePreset.normal => '默认',
    SubtitlePreset.cinema => '影院',
    SubtitlePreset.largeText => '大字',
  };

  String get description => switch (this) {
    SubtitlePreset.normal => '日常观看，字号适中',
    SubtitlePreset.cinema => '大而靠下，带描边，像在影院看片',
    SubtitlePreset.largeText => '最大字号加粗，坐远也看得清',
  };

  SubtitleStyle get style => switch (this) {
    SubtitlePreset.normal => SubtitleStyle.defaults,
    SubtitlePreset.cinema => SubtitleStyle.cinema,
    SubtitlePreset.largeText => SubtitleStyle.largeText,
  };
}

/// 可持久化的播放器字幕叠加配置。
class SubtitleStyle {
  const SubtitleStyle({
    this.fontSize = 18.0,
    this.fontFamily,
    this.bold = false,
    this.textColor = 0xFFFFFFFF,
    this.backgroundColor = 0xC7000000,
    this.boxEnabled = true,
    this.outlineWidth = 0.0,
    this.outlineColor = 0xFF000000,
    this.bottomMargin = 92.0,
    this.position = SubtitlePosition.bottom,
    this.bilingualOrder = SubtitleBilingualOrder.originalFirst,
    this.secondaryFontSize,
    this.secondaryTextColor,
    this.secondaryBold,
    this.secondaryOutlineWidth,
  });

  /// 默认样式：白字、半透明底框、离底部 92（正好在控制条上方）。
  static const SubtitleStyle defaults = SubtitleStyle();

  /// 影院：字号更大、更靠下、带描边，画面被挡得更少。
  static const SubtitleStyle cinema = SubtitleStyle(
    fontSize: 26.0,
    backgroundColor: 0xB3000000,
    bottomMargin: 120.0,
    outlineWidth: 2.0,
  );

  /// 大字：最大号加粗，坐在远处也看得清。
  static const SubtitleStyle largeText = SubtitleStyle(
    fontSize: 32.0,
    bold: true,
    backgroundColor: 0xCC000000,
    bottomMargin: 108.0,
    outlineWidth: 2.5,
  );

  factory SubtitleStyle.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('subtitleStyle 必须是 JSON 对象');
    }
    final Object? rawFontSize = value['fontSize'];
    final Object? rawTextColor = value['textColor'];
    final Object? rawBackgroundColor = value['backgroundColor'];
    final Object? rawPosition = value['position'];
    final Object? rawOutlineColor = value['outlineColor'];
    final double? fontSize = rawFontSize is num ? rawFontSize.toDouble() : null;
    final int? textColor = _jsonColor(rawTextColor);
    final int? backgroundColor = _jsonColor(rawBackgroundColor);
    final SubtitlePosition? position = rawPosition is String
        ? SubtitlePosition.values.where((SubtitlePosition item) {
            return item.name == rawPosition;
          }).firstOrNull
        : null;
    if (fontSize == null ||
        !fontSize.isFinite ||
        fontSize < 12.0 ||
        fontSize > 48.0 ||
        textColor == null ||
        backgroundColor == null ||
        position == null) {
      throw const FormatException('subtitleStyle 包含无效值');
    }
    final Object? rawFamily = value['fontFamily'];
    final Object? rawOutline = value['outlineWidth'];
    final Object? rawMargin = value['bottomMargin'];
    final Object? rawOrder = value['bilingualOrder'];
    // 译文样式字段可能缺失（旧数据）或损坏：一律降级为 null（跟随原文），
    // 不因为一个可选字段把整份样式打回默认值。
    final Object? rawSecondarySize = value['secondaryFontSize'];
    final double? secondaryFontSize =
        rawSecondarySize is num &&
            rawSecondarySize.isFinite &&
            rawSecondarySize >= 12.0 &&
            rawSecondarySize <= 48.0
        ? rawSecondarySize.toDouble()
        : null;
    final int? secondaryTextColor = _jsonColor(value['secondaryTextColor']);
    return SubtitleStyle(
      fontSize: fontSize,
      fontFamily: rawFamily is String && rawFamily.isNotEmpty
          ? rawFamily
          : null,
      bold: value['bold'] == true,
      textColor: textColor,
      backgroundColor: backgroundColor,
      boxEnabled: value['boxEnabled'] != false,
      outlineWidth: rawOutline is num
          ? rawOutline.toDouble().clamp(0.0, 6.0).toDouble()
          : 0.0,
      outlineColor: _jsonColor(rawOutlineColor) ?? 0xFF000000,
      bottomMargin: rawMargin is num
          ? rawMargin.toDouble().clamp(8.0, 240.0).toDouble()
          : 92.0,
      position: position,
      bilingualOrder: rawOrder is String
          ? SubtitleBilingualOrder.values
                    .where(
                      (SubtitleBilingualOrder item) => item.name == rawOrder,
                    ) //
                    .firstOrNull ??
                SubtitleBilingualOrder.originalFirst
          : SubtitleBilingualOrder.originalFirst,
      secondaryFontSize: secondaryFontSize,
      secondaryTextColor: secondaryTextColor,
      secondaryBold: value['secondaryBold'] is bool
          ? value['secondaryBold'] as bool
          : null,
      secondaryOutlineWidth: switch (value['secondaryOutlineWidth']) {
        final num width when width.isFinite => width.clamp(0, 6).toDouble(),
        _ => null,
      },
    );
  }

  final double fontSize;

  /// 字体名；null 表示跟随系统。
  final String? fontFamily;
  final bool bold;
  final int textColor;
  final int backgroundColor;

  /// 是否画底框。关掉后只靠描边保证在亮画面上看得清。
  final bool boxEnabled;

  /// 描边宽度；0 表示不描边。
  final double outlineWidth;
  final int outlineColor;

  /// 离底部的距离。控制条常驻时默认 92，正好压在它上面。
  final double bottomMargin;
  final SubtitlePosition position;
  final SubtitleBilingualOrder bilingualOrder;

  /// 译文行的字号；null 表示跟随 [fontSize]（「译文单独样式」未开启）。
  final double? secondaryFontSize;

  /// 译文行的颜色；null 表示跟随 [textColor]。
  final int? secondaryTextColor;

  final bool? secondaryBold;
  final double? secondaryOutlineWidth;

  bool get effectiveSecondaryBold => secondaryBold ?? bold;
  double get effectiveSecondaryOutlineWidth =>
      secondaryOutlineWidth ?? outlineWidth;

  bool get hasSecondaryOverride =>
      secondaryFontSize != null ||
      secondaryTextColor != null ||
      secondaryBold != null ||
      secondaryOutlineWidth != null;

  /// 译文行实际使用的字号（未单独设置时跟随原文）。
  double get effectiveSecondaryFontSize => secondaryFontSize ?? fontSize;

  /// 译文行实际使用的颜色（未单独设置时跟随原文）。
  Color get effectiveSecondaryForeground => Color(effectiveSecondaryTextColor);

  /// 译文行实际使用的颜色（ARGB 整数版；ASS 导出用）。
  int get effectiveSecondaryTextColor => secondaryTextColor ?? textColor;

  Color get foreground => Color(textColor);

  Color get background => Color(backgroundColor);

  Color get outline => Color(outlineColor);

  /// 当前数值命中的预设；都不是时返回 null（用户自定义过）。
  SubtitlePreset? get matchingPreset {
    for (final SubtitlePreset preset in SubtitlePreset.values) {
      if (preset.style.matchesVisually(this)) return preset;
    }
    return null;
  }

  /// 只看「观感相关」的字段，忽略与预设无关的差异。
  bool matchesVisually(SubtitleStyle other) =>
      fontSize == other.fontSize &&
      fontFamily == other.fontFamily &&
      textColor == other.textColor &&
      backgroundColor == other.backgroundColor &&
      position == other.position &&
      outlineColor == other.outlineColor &&
      bold == other.bold &&
      outlineWidth == other.outlineWidth &&
      bottomMargin == other.bottomMargin &&
      boxEnabled == other.boxEnabled &&
      secondaryFontSize == other.secondaryFontSize &&
      secondaryTextColor == other.secondaryTextColor &&
      secondaryBold == other.secondaryBold &&
      secondaryOutlineWidth == other.secondaryOutlineWidth;

  SubtitleStyle copyWith({
    double? fontSize,
    String? fontFamily,
    bool? bold,
    int? textColor,
    int? backgroundColor,
    bool? boxEnabled,
    double? outlineWidth,
    int? outlineColor,
    double? bottomMargin,
    SubtitlePosition? position,
    SubtitleBilingualOrder? bilingualOrder,
    bool clearFontFamily = false,
    double? secondaryFontSize,
    int? secondaryTextColor,
    bool? secondaryBold,
    double? secondaryOutlineWidth,
    bool clearSecondary = false,
  }) {
    return SubtitleStyle(
      fontSize: fontSize ?? this.fontSize,
      fontFamily: clearFontFamily ? null : (fontFamily ?? this.fontFamily),
      bold: bold ?? this.bold,
      textColor: textColor ?? this.textColor,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      boxEnabled: boxEnabled ?? this.boxEnabled,
      outlineWidth: outlineWidth ?? this.outlineWidth,
      outlineColor: outlineColor ?? this.outlineColor,
      bottomMargin: bottomMargin ?? this.bottomMargin,
      position: position ?? this.position,
      bilingualOrder: bilingualOrder ?? this.bilingualOrder,
      secondaryBold: clearSecondary
          ? null
          : (secondaryBold ?? this.secondaryBold),
      secondaryOutlineWidth: clearSecondary
          ? null
          : (secondaryOutlineWidth ?? this.secondaryOutlineWidth),
      secondaryFontSize: clearSecondary
          ? null
          : (secondaryFontSize ?? this.secondaryFontSize),
      secondaryTextColor: clearSecondary
          ? null
          : (secondaryTextColor ?? this.secondaryTextColor),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'fontSize': fontSize,
    if (fontFamily != null) 'fontFamily': fontFamily,
    'bold': bold,
    'textColor': textColor,
    'backgroundColor': backgroundColor,
    'boxEnabled': boxEnabled,
    'outlineWidth': outlineWidth,
    'outlineColor': outlineColor,
    'bottomMargin': bottomMargin,
    'position': position.name,
    'bilingualOrder': bilingualOrder.name,
    if (secondaryFontSize != null) 'secondaryFontSize': secondaryFontSize,
    if (secondaryBold != null) 'secondaryBold': secondaryBold,
    if (secondaryOutlineWidth != null)
      'secondaryOutlineWidth': secondaryOutlineWidth,
    if (secondaryTextColor != null) 'secondaryTextColor': secondaryTextColor,
  };

  @override
  bool operator ==(Object other) {
    return other is SubtitleStyle &&
        other.fontSize == fontSize &&
        other.fontFamily == fontFamily &&
        other.bold == bold &&
        other.textColor == textColor &&
        other.backgroundColor == backgroundColor &&
        other.boxEnabled == boxEnabled &&
        other.outlineWidth == outlineWidth &&
        other.outlineColor == outlineColor &&
        other.bottomMargin == bottomMargin &&
        other.position == position &&
        other.bilingualOrder == bilingualOrder &&
        other.secondaryFontSize == secondaryFontSize &&
        other.secondaryTextColor == secondaryTextColor &&
        other.secondaryBold == secondaryBold &&
        other.secondaryOutlineWidth == secondaryOutlineWidth;
  }

  @override
  int get hashCode => Object.hash(
    fontSize,
    fontFamily,
    bold,
    textColor,
    backgroundColor,
    boxEnabled,
    outlineWidth,
    outlineColor,
    bottomMargin,
    position,
    bilingualOrder,
    secondaryFontSize,
    secondaryTextColor,
    secondaryBold,
    secondaryOutlineWidth,
  );
}

int? _jsonColor(Object? value) {
  if (value is! num || !value.isFinite) return null;
  final int integer = value.toInt();
  return value == integer && integer >= 0 && integer <= 0xFFFFFFFF
      ? integer
      : null;
}

/// 画描边字：底层用 stroke 描一圈，上层填色。
///
/// Flutter 的 [TextStyle] 没有 outline 参数，`shadows` 只能做偏移阴影，
/// 所以要么双 Text 叠，要么用 `foreground` 的 Paint 自己描。这里走双 Text，
/// 因为 `foreground` 一设就会连填充一起接管，反而不容易只描边。
Widget buildOutlinedText(
  String text, {
  required TextStyle style,
  required double outlineWidth,
  required Color outlineColor,
  TextAlign textAlign = TextAlign.center,
}) {
  if (outlineWidth <= 0) {
    return Text(text, textAlign: textAlign, style: style);
  }
  return Stack(
    alignment: Alignment.center,
    children: <Widget>[
      Text(
        text,
        textAlign: textAlign,
        style: style.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = outlineWidth * 2
            ..strokeJoin = StrokeJoin.round
            ..color = outlineColor,
        ),
      ),
      Text(text, textAlign: textAlign, style: style),
    ],
  );
}

/// 数值夹取。放在这里是为了让样式读取与 UI 滑块共用同一套上下界。
double clampSubtitleValue(double value, double min, double max) =>
    math.min(max, math.max(min, value));
