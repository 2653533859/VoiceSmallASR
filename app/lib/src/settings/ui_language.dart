/// 界面语言：设置项、解析规则与外壳文案。
///
/// 这里只放「外壳」这一圈：一级导航、顶栏、设置页的分组标题与语言开关本身。
/// 各页面正文的文案在 [AppStrings] 的页面级 extension 里（见
/// `ui_language_pages.dart`，目前覆盖资料库页与下载页）；字幕工作台、剪辑器
/// 等页面仍是中文，与 Vimpo 的全量本地化有差距——这一点记录在
/// VIMPO_PARITY.md 的差异清单里，不假装做到。
library;

import 'package:flutter/widgets.dart';

/// 界面语言选项。
enum UiLanguage {
  /// 跟随系统。系统是中文就用中文，其它一律英文。
  system,

  zhHans,
  english;

  /// 写进偏好存储的值。用语言标签而不是枚举序号，将来插入新选项不会串味。
  String get wireName => switch (this) {
    UiLanguage.system => 'system',
    UiLanguage.zhHans => 'zh-Hans',
    UiLanguage.english => 'en',
  };

  static UiLanguage parse(Object? value) {
    return switch (value) {
      'zh-Hans' || 'zh' || 'zh_CN' || 'zh-Hans-CN' => UiLanguage.zhHans,
      'en' || 'en-US' || 'en_US' => UiLanguage.english,
      _ => UiLanguage.system,
    };
  }

  /// 选项名用「该语言自己的写法」，切错语言时也找得回来。
  String get label => switch (this) {
    UiLanguage.system => '跟随系统',
    UiLanguage.zhHans => '简体中文',
    UiLanguage.english => 'English',
  };

  /// 对应的 [Locale]；[UiLanguage.system] 为 null。
  Locale? get locale => switch (this) {
    UiLanguage.system => null,
    UiLanguage.zhHans => const Locale('zh', 'Hans'),
    UiLanguage.english => const Locale('en'),
  };

  bool get isEnglish => this == UiLanguage.english;
}

/// 把「跟随系统」展开成具体一种语言。
///
/// 只认中文与非中文两类：本应用的英文界面覆盖面最小，把日语系统也归到英文
/// 比归到中文更不容易让人误以为有完整日文翻译。
UiLanguage resolveUiLanguage(UiLanguage setting, Locale platformLocale) {
  if (setting != UiLanguage.system) return setting;
  return platformLocale.languageCode.toLowerCase() == 'zh'
      ? UiLanguage.zhHans
      : UiLanguage.english;
}

/// 界面文案。中英各一份，用 [pick] 收口，避免散落的 if/三元。
class AppStrings {
  const AppStrings(this.language);

  /// 已解析出的语言，不会是 [UiLanguage.system]。
  final UiLanguage language;

  bool get isEnglish => language == UiLanguage.english;

  String pick({required String zh, required String en}) => isEnglish ? en : zh;

  String get navLibrary => pick(zh: '资料库', en: 'Library');
  String get navPlayer => pick(zh: '播放器', en: 'Player');
  String get navDownloads => pick(zh: '下载', en: 'Downloads');
  String get navSettings => pick(zh: '设置', en: 'Settings');

  String get settingsInterface => pick(zh: '界面', en: 'Interface');
  String get settingsUiLanguage => pick(zh: '界面语言', en: 'Language');
  String get settingsUiLanguageHelp => pick(
    zh: '立刻生效。覆盖导航、顶栏、设置标题，以及资料库页与下载页的全部界面文字。',
    en: 'Applies immediately. Covers navigation, the top bar, settings headings, '
        'and every label on the library and download pages.',
  );
  String get settingsUiLanguageSystemNote => pick(
    zh: '系统语言是中文时用简体中文，其它语言用 English。',
    en: 'Uses Simplified Chinese when the system language is Chinese, '
        'English otherwise.',
  );

  String get settingsRecognition => pick(zh: '识别设置', en: 'Recognition');
  String get settingsTranslation => pick(zh: '翻译', en: 'Translation');
  String get settingsAiHighlights =>
      pick(zh: 'AI 建议', en: 'AI suggestions');
  String get settingsWatermark => pick(zh: '导出水印', en: 'Export watermark');
  String get settingsVideoSubtitles =>
      pick(zh: '视频字幕', en: 'Video subtitles');
  String get settingsPlayback =>
      pick(zh: '播放与影院', en: 'Playback & cinema');
  String get settingsLive => pick(zh: '实时识别', en: 'Live transcription');
  String get settingsModels => pick(zh: '识别模型', en: 'Models');
  String get settingsDiagnostics =>
      pick(zh: '诊断与上报', en: 'Diagnostics');
  String get settingsHelp => pick(zh: '帮助与反馈', en: 'Help & feedback');

  String get topBarFeedback => pick(zh: '发送反馈', en: 'Send feedback');
  String get modelTranscribing => pick(zh: '识别中', en: 'Transcribing');
  String get modelDownloaded => pick(zh: '已下载', en: 'Downloaded');
  String get modelMissing => pick(zh: '未下载', en: 'Not downloaded');

  /// 读当前上下文的文案；没有作用域时退回简体中文。
  ///
  /// 退回中文而不是抛异常：绝大多数页面与测试不关心语言，不该为此都要包一层。
  static AppStrings of(BuildContext context) {
    final AppStringsScope? scope = context
        .dependOnInheritedWidgetOfExactType<AppStringsScope>();
    return scope?.strings ?? const AppStrings(UiLanguage.zhHans);
  }
}

/// 把文案下发给整棵树。放在 MaterialApp 里面，切语言时整屏一起变。
class AppStringsScope extends InheritedWidget {
  const AppStringsScope({
    super.key,
    required this.strings,
    required super.child,
  });

  final AppStrings strings;

  @override
  bool updateShouldNotify(AppStringsScope oldWidget) =>
      oldWidget.strings.language != strings.language;
}
