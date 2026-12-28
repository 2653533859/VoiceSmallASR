/// 应用外壳：主题与首页。
library;
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/live_controller.dart';
import 'package:vsasr_app/src/ui/onboarding_page.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 顶层 Widget。[controller] / [live] / [video] 只在测试里显式传入。
/// 全局主题作用域，方便在设置页中任意切换主题模式与强调色。
class AppThemeScope extends InheritedWidget {
  const AppThemeScope({
    super.key,
    required this.themeMode,
    required this.themeAccent,
    required this.setTheme,
    required super.child,
  });

  final ThemeMode themeMode;
  final AppThemeAccent themeAccent;
  final void Function(ThemeMode mode, AppThemeAccent accent) setTheme;

  static AppThemeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppThemeScope>();

  static AppThemeScope of(BuildContext context) {
    final AppThemeScope? scope = maybeOf(context);
    assert(scope != null, 'No AppThemeScope found in context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppThemeScope oldWidget) =>
      themeMode != oldWidget.themeMode || themeAccent != oldWidget.themeAccent;
}

class VsasrApp extends StatefulWidget {
  const VsasrApp({
    super.key,
    this.controller,
    this.live,
    this.video,
    this.initialConfig,
    this.initialOfflineMode = false,
    this.settings,
    this.translationProviderResolver,
    this.appVersion,
  });

  final TranscribeController? controller;
  final LiveController? live;
  final VideoPlaybackController? video;
  final AsrConfig? initialConfig;
  final bool initialOfflineMode;
  final AppSettingsRepository? settings;
  final TranslationProviderResolver? translationProviderResolver;

  /// 应用版本号，由启动入口解析后传入。
  final String? appVersion;

  @override
  State<VsasrApp> createState() => _VsasrAppState();
}

class _VsasrAppState extends State<VsasrApp> with WidgetsBindingObserver {
  ThemeMode _themeMode = ThemeMode.dark;
  AppThemeAccent _themeAccent = AppThemeAccent.graphite;

  /// 界面语言。默认跟随系统，读到偏好后替换。
  UiLanguage _uiLanguage = UiLanguage.system;

  @override
  void initState() {
    super.initState();
    // 跟随系统明暗时需要感知平台亮度变化。
    WidgetsBinding.instance.addObserver(this);
    _loadTheme();
    unawaited(_restoreUiLanguage());
    unawaited(_loadOnboardingDone());
  }

  Future<void> _loadTheme() async {
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    final ThemeMode mode = await repository.loadThemeMode();
    final AppThemeAccent accent = await repository.loadThemeAccent();
    if (!mounted) return;
    setState(() {
      _themeMode = mode;
      _themeAccent = accent;
    });
  }

  void _updateTheme(ThemeMode mode, AppThemeAccent accent) {
    setState(() {
      _themeMode = mode;
      _themeAccent = accent;
    });
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    unawaited(repository.saveThemeMode(mode));
    unawaited(repository.saveThemeAccent(accent));
  }

  /// 当前实际生效的明暗：跟随系统时取平台亮度。
  Brightness get _effectiveBrightness => switch (_themeMode) {
        ThemeMode.dark => Brightness.dark,
        ThemeMode.light => Brightness.light,
        ThemeMode.system =>
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
      };

  @override
  void didChangePlatformBrightness() {
    // 跟随系统时，系统明暗变化要重刷 StudioColors。
    if (_themeMode == ThemeMode.system) setState(() {});
  }

  /// 启动时读一次界面语言。读不到就保持「跟随系统」，不阻塞首帧。
  Future<void> _restoreUiLanguage() async {
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    final UiLanguage language = await repository.loadUiLanguage();
    if (!mounted || language == _uiLanguage) return;
    setState(() => _uiLanguage = language);
  }

  Future<void> _setUiLanguage(UiLanguage language) async {
    if (language == _uiLanguage) return;
    setState(() => _uiLanguage = language);
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    await repository.saveUiLanguage(language);
  }

  /// 首次启动标记。null 表示还没读到，先垫一块中性底色，读完后决定进引导还是主界面。
  bool? _onboardingDone;
  static const _fileMenu = MethodChannel('vsasr/file_menu');
  bool _listeningForFiles = false;

  void _leaveOnboarding() {
    if (_listeningForFiles) {
      _fileMenu.setMethodCallHandler(null);
      _listeningForFiles = false;
    }
    setState(() => _onboardingDone = true);
  }

  Future<void> _loadOnboardingDone() async {
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    bool done = true;
    try {
      done = await repository.loadOnboardingDone();
    } on Object {
      // 偏好读不出来时不要拿引导页堵住启动。
      done = true;
    }
    if (!mounted) return;
    setState(() => _onboardingDone = done);
    if (done || !Platform.isMacOS) return;
    // 首次从 Finder 打开时只跳过本次引导。查询不阻塞首屏，文件仍留给主页取。
    _listeningForFiles = true;
    _fileMenu.setMethodCallHandler((call) async {
      if (!mounted || !_listeningForFiles) return;
      if (call.method == 'filesAvailable') {
        _leaveOnboarding();
      } else if (call.method == 'command') {
        final action = StartupAction.fromMenu(call.arguments);
        if (action != null) _finishOnboarding(action);
      }
    });
    try {
      // 欢迎页也需要原生菜单来接收 ⌘O 和 ⇧⌘O。
      await _fileMenu.invokeMethod<void>('attach');
      if (!mounted || !_listeningForFiles) return;
      final pending = await _fileMenu.invokeMethod<bool>('hasOpenFiles');
      if (mounted && _listeningForFiles && pending == true) _leaveOnboarding();
    } on MissingPluginException {
      // 测试宿主没有原生文件通道。
    }
  }

  StartupAction? _startupAction;

  void _finishOnboarding([StartupAction? action]) {
    if (_onboardingDone != false) return;
    _startupAction = action;
    _leaveOnboarding();
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    unawaited(repository.saveOnboardingDone());
  }

  late final TranscribeController _controller =
      widget.controller ??
      TranscribeController(
        config: widget.initialConfig,
        offlineMode: widget.initialOfflineMode,
        // 注入全局单例：开关关闭或未配置时所有上报都是空操作。
        telemetry: telemetry,
      );
  late final bool _ownsController = widget.controller == null;

  /// 实时字幕借用同一个识别 worker：模型 240 MB，不能加载两份。
  late final LiveController _live =
      widget.live ??
      LiveController(
        provideWorker: _controller.acquireWorker,
        releaseWorker: (worker) => _controller.releaseWorker(worker),
        discardWorker: _controller.discardWorker,
        languageOf: () => _controller.language,
        scheduler: _controller.scheduler,
        provideTranslationProvider:
            widget.translationProviderResolver ?? _loadTranslationProvider,
      );
  late final bool _ownsLive = widget.live == null;
  late final VideoPlaybackController _video =
      widget.video ?? VideoPlaybackController();

  Future<TranslationProvider?> _loadTranslationProvider() async {
    final AppSettingsRepository repository =
        widget.settings ?? AppSettingsRepository();
    final String? apiKey = await repository.translationSecrets.readApiKey();
    if (apiKey == null) return null;
    final TranslationApiSettings settings = await repository
        .loadTranslationApiSettings();
    _live.setTranslationTargetLanguage(settings.targetLanguage);
    return ApiTranslationProvider.fromSettings(
      apiKey: apiKey,
      settings: settings,
    );
  }

  @override
  void dispose() {
    if (_listeningForFiles) _fileMenu.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    // 先收实时会话再关 worker：会话活在 worker 的 isolate 里。
    if (_ownsLive) _live.dispose();
    if (_ownsController) _controller.dispose();
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // StudioColors 是命令式取色表：必须在构造 MaterialApp 之前按当前主题刷新，
    // 子树取色才会与 Material 主题一致（此前切主题无效就是因为这里缺失）。
    StudioColors.applyTheme(
      brightness: _effectiveBrightness,
      accent: _themeAccent,
    );
    final Locale platformLocale =
        WidgetsBinding.instance.platformDispatcher.locale;
    final UiLanguage resolved = resolveUiLanguage(_uiLanguage, platformLocale);
    final AppStrings strings = AppStrings(resolved);
    return AppThemeScope(
      themeMode: _themeMode,
      themeAccent: _themeAccent,
      setTheme: _updateTheme,
      child: MaterialApp(
        title: strings.pick(
          zh: 'VoiceSmallASR · 本地 AI 字幕播放器',
          en: 'VoiceSmallASR · Media Player with On-Device AI Subtitles',
        ),
        debugShowCheckedModeBanner: false,
        // 只声明支持的语言与当前语言：字体与文字方向由框架接管。
        locale: resolved.locale,
        supportedLocales: const <Locale>[Locale('zh', 'Hans'), Locale('en')],
        // 注册全局委托：否则 zh_Hans 下 MaterialLocalizations 缺失，
        // Material 控件（输入框、对话框按钮等）会直接构建失败。
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // 文案作用域放进 MaterialApp 内层：切语言时整屏一起重建。
        builder: (BuildContext context, Widget? child) => AppStringsScope(
          strings: strings,
          child: child ?? const SizedBox.shrink(),
        ),
        theme: StudioTheme.getThemeData(
          accent: _themeAccent,
          brightness: Brightness.light,
        ),
        darkTheme: StudioTheme.getThemeData(
          accent: _themeAccent,
          brightness: Brightness.dark,
        ),
        themeMode: _themeMode,
        themeAnimationDuration: const Duration(milliseconds: 220),
        themeAnimationCurve: Curves.easeOutCubic,
        home: switch (_onboardingDone) {
          // 完成标记没读到前先垫一块中性底色：直接构造主界面会让更新检查、
          // 恢复队列这些首帧工作先跑一遍，引导结束后再跑一遍。
          null => ColoredBox(
            color: StudioColors.background,
            child: const SizedBox.expand(),
          ),
          true => HomePage(
            controller: _controller,
            startupAction: _startupAction,
            live: _live,
            video: _video,
            settings: widget.settings,
            translationProviderResolver:
                widget.translationProviderResolver ?? _loadTranslationProvider,
            appVersion: widget.appVersion,
            uiLanguage: _uiLanguage,
            onUiLanguageChanged: _setUiLanguage,
          ),
          false => OnboardingPage(
            onFinished: _finishOnboarding,
            onOpenFile: () => _finishOnboarding(StartupAction.file),
            onOpenUrl: () => _finishOnboarding(StartupAction.url),
          ),
        },
      ),
    );
  }
}
