/// 导出时叠加的用户自定义文字。
///
/// **不是商业水印**：不强制、不带本应用 logo、默认关闭。做它的理由只有一个——
/// 用户自己想在发出去的片段上留个名字/账号。Vimpo 的水印是商业行为
/// （免费版带标、付费去标），本项目不照搬那部分，只保留"自定义文字"这个能力。
///
/// 实现是 ffmpeg 的 `drawtext` 滤镜：开滤镜就必须重编码，所以「只加水印 /
/// 快速导出」不能共存，遇到时自动退回重编码并在说明里讲清楚。
library;

import 'dart:io';

/// 水印位置。九宫格够用了，不做像素级拖拽。
enum WatermarkPosition {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  topCenter,
  bottomCenter;

  String get label => switch (this) {
    WatermarkPosition.topLeft => '左上',
    WatermarkPosition.topRight => '右上',
    WatermarkPosition.bottomLeft => '左下',
    WatermarkPosition.bottomRight => '右下',
    WatermarkPosition.topCenter => '顶部居中',
    WatermarkPosition.bottomCenter => '底部居中',
  };

  static WatermarkPosition? fromName(String? value) {
    if (value == null) return null;
    for (final WatermarkPosition position in WatermarkPosition.values) {
      if (position.name == value) return position;
    }
    return null;
  }
}

/// 文字水印设置。默认关闭，文字为空时也不会往画面上写东西。
class WatermarkSettings {
  const WatermarkSettings({
    this.enabled = false,
    this.text = '',
    this.position = WatermarkPosition.bottomRight,
    this.fontSize = 24,
    this.opacity = 0.8,
    this.margin = 20,
  });

  final bool enabled;

  /// 要叠加的文字。
  final String text;

  final WatermarkPosition position;

  /// 字号（像素）。过小在高分屏上糊，过大挡画面，收在 10–96。
  final int fontSize;

  /// 不透明度 0–1。
  final double opacity;

  /// 距边缘的像素边距。
  final double margin;

  /// 真正生效：开了开关且写了字。
  bool get active => enabled && text.trim().isNotEmpty;

  int get clampedFontSize => fontSize.clamp(10, 96);

  double get clampedOpacity => opacity.clamp(0.1, 1.0).toDouble();

  double get clampedMargin => margin.clamp(0, 200).toDouble();

  WatermarkSettings copyWith({
    bool? enabled,
    String? text,
    WatermarkPosition? position,
    int? fontSize,
    double? opacity,
    double? margin,
  }) => WatermarkSettings(
    enabled: enabled ?? this.enabled,
    text: text ?? this.text,
    position: position ?? this.position,
    fontSize: fontSize ?? this.fontSize,
    opacity: opacity ?? this.opacity,
    margin: margin ?? this.margin,
  );

  Map<String, Object> toJson() => <String, Object>{
    'enabled': enabled,
    'text': text,
    'position': position.name,
    'fontSize': fontSize,
    'opacity': opacity,
    'margin': margin,
  };

  /// 读偏好。字段缺失或类型不对都退回默认值，坏数据不该让导出失败。
  static WatermarkSettings fromJson(Object? value) {
    if (value is! Map) return const WatermarkSettings();
    final Object? fontSize = value['fontSize'];
    final Object? opacity = value['opacity'];
    final Object? margin = value['margin'];
    return WatermarkSettings(
      enabled: value['enabled'] == true,
      text: value['text'] is String ? value['text'] as String : '',
      position:
          WatermarkPosition.fromName(
            value['position'] is String
                ? value['position'] as String
                : null,
          ) ??
          WatermarkPosition.bottomRight,
      fontSize: fontSize is num ? fontSize.toInt() : 24,
      opacity: opacity is num ? opacity.toDouble() : 0.8,
      margin: margin is num ? margin.toDouble() : 20,
    );
  }
}

/// `drawtext` 里要转义的字符。
///
/// `\`、`:`、`'` 在滤镜表达式里有语法含义，漏转义会直接让 ffmpeg 报
/// "Unable to parse option value"；`%` 会被当成时间/帧的格式化占位符。
String escapeDrawText(String value) {
  final StringBuffer buffer = StringBuffer();
  for (final int unit in value.codeUnits) {
    final String char = String.fromCharCode(unit);
    switch (char) {
      case '\\':
      case ':':
      case "'":
      case '%':
        buffer.write('\\$char');
      default:
        buffer.write(char);
    }
  }
  return buffer.toString();
}

/// 位置表达式：用 `W-tw`、`H-th` 让水印贴边，与素材分辨率无关。
String watermarkPositionExpression(
  WatermarkPosition position, {
  double margin = 20,
}) {
  final String m = margin.toStringAsFixed(0);
  return switch (position) {
    WatermarkPosition.topLeft => 'x=$m:y=$m',
    WatermarkPosition.topRight => 'x=W-tw-$m:y=$m',
    WatermarkPosition.bottomLeft => 'x=$m:y=H-th-$m',
    WatermarkPosition.bottomRight => 'x=W-tw-$m:y=H-th-$m',
    WatermarkPosition.topCenter => 'x=(W-tw)/2:y=$m',
    WatermarkPosition.bottomCenter => 'x=(W-tw)/2:y=H-th-$m',
  };
}

/// 本平台可用的字体文件；找不到时返回 null（drawtext 没有字体就画不出字）。
///
/// 顺序按各平台的通用性排：macOS 系统字体、Linux 的 DejaVu、Windows 的 Arial。
/// 注意字体存在**不代表 ffmpeg 能用**：还要看它有没有编译 drawtext。
String? defaultWatermarkFontFile() {
  final List<String> candidates = Platform.isMacOS
      ? <String>[
          '/System/Library/Fonts/Helvetica.ttc',
          '/System/Library/Fonts/Hiragino Sans GB.ttc',
          '/Library/Fonts/Arial.ttf',
        ]
      : Platform.isWindows
      ? <String>['C:/Windows/Fonts/arial.ttf']
      : <String>[
          '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
          '/usr/share/fonts/TTF/DejaVuSans.ttf',
          '/usr/share/fonts/dejavu/DejaVuSans.ttf',
        ];
  for (final String candidate in candidates) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

/// 构造 `drawtext` 滤镜；不生效时返回 null。
///
/// [fontFile] 为空表示本平台没找到字体——此时返回 null，由调用方在说明里
/// 告诉用户"没找到可用字体"，而不是让 ffmpeg 甩一句解析错误。
String? buildWatermarkFilter(
  WatermarkSettings settings, {
  required String fontFile,
}) {
  if (!settings.active) return null;
  if (fontFile.trim().isEmpty) return null;
  final String text = escapeDrawText(settings.text.trim());
  final String position = watermarkPositionExpression(
    settings.position,
    margin: settings.clampedMargin,
  );
  return "drawtext=fontfile='${escapeFilterText(fontFile)}'"
      ":text='$text'"
      ':fontsize=${settings.clampedFontSize}'
      ':fontcolor=white@${settings.clampedOpacity.toStringAsFixed(2)}'
      ':box=1:boxcolor=black@0.35:boxborderw=4'
      ':$position';
}

/// 探测 ffmpeg 有没有编译 `drawtext`（依赖 freetype/libfreetype）。
///
/// 与 libass 同一类问题：homebrew 装的 ffmpeg 未必带全滤镜。探测失败就
/// 当作没有——否则导出会以 "No such filter: 'drawtext'" 失败，用户看不懂。
Future<bool> ffmpegHasDrawText({
  Future<ProcessResult> Function(List<String> arguments)? runner,
}) async {
  final Future<ProcessResult> Function(List<String> arguments) run =
      runner ??
      (List<String> arguments) => Process.run(
        Platform.environment['VSASR_FFMPEG_PATH'] ?? 'ffmpeg',
        arguments,
      );
  try {
    final ProcessResult result = await run(<String>[
      '-hide_banner',
      '-filters',
    ]).timeout(const Duration(seconds: 10));
    final String text = '${result.stdout ?? ''}\n${result.stderr ?? ''}';
    return text.contains('drawtext');
  } on Object {
    return false;
  }
}

/// 综合判断：这个环境能不能真的叠水印。
///
/// 三件事都要满足：开关打开、ffmpeg 有 drawtext、找得到字体文件。
Future<String?> resolveWatermarkFontFile(WatermarkSettings settings) async {
  if (!settings.active) return null;
  if (!await ffmpegHasDrawText()) return null;
  return defaultWatermarkFontFile();
}

/// 滤镜里的路径转义：`\` 与 `:` 是分隔符，单引号用来包住整个值。
String escapeFilterText(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll(':', '\\:')
    .replaceAll("'", "\\'");
