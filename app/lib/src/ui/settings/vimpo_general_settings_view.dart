/// Vimpo 1:1 像素级「通用」设置页（对齐 GeneralSettingsPage 规范）。
library;

import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/diagnostics/feedback_center.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/library/media_library_item.dart'
    show kLibraryExtensions;
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/feedback_dialog.dart';
import 'package:vsasr_app/src/ui/settings/settings_widgets.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/update/update_checker.dart';
import 'package:vsasr_app/src/update/update_installer.dart';

/// 组件探测还没出结果时的占位文案。探测完成前绝不显示「已就绪」。
const String kToolStatusDetecting = '正在检测…';

class VimpoGeneralSettingsView extends StatefulWidget {
  const VimpoGeneralSettingsView({
    super.key,
    required this.currentLibraryPath,
    this.currentVersion = '',
    this.onSwitchLibrary,
    this.onCreateLibrary,
    this.onDirectThumbnailsChanged,
    this.onCheckUpdate,
    this.onRedetectComponents,
    this.toolRunner,
    this.toolsDirectory,
    this.repository,
    this.uiLanguage = UiLanguage.system,
    this.onUiLanguageChanged,
  });

  final String currentLibraryPath;

  /// 当前版本号，由外层从 PackageInfo 读来；读不到就传空串，界面显示「未知」，
  /// 检查更新时也不拿假版本去比。
  final String currentVersion;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onCreateLibrary;
  final ValueChanged<bool>? onDirectThumbnailsChanged;
  final VoidCallback? onCheckUpdate;
  final VoidCallback? onRedetectComponents;

  /// 组件探测用的进程替身与工具目录，测试注入；为空时跑真实进程、用应用支持目录。
  final ToolProcessRunner? toolRunner;
  final Directory? toolsDirectory;

  /// 设置存储。为 null 时（纯预览/测试）不读写偏好。
  final AppSettingsRepository? repository;

  /// 界面语言（由外壳下发）与切换回调。
  final UiLanguage uiLanguage;
  final ValueChanged<UiLanguage>? onUiLanguageChanged;

  @override
  State<VimpoGeneralSettingsView> createState() => _VimpoGeneralSettingsViewState();
}

class _VimpoGeneralSettingsViewState extends State<VimpoGeneralSettingsView> {
  late UiLanguage _uiLanguage = widget.uiLanguage;
  bool _autoCheckUpdate = true;
  bool _fullscreenOnOpen = false;

  String _selectedBrowser = '不使用';
  /// 组件状态文案。初始是「正在检测」，探测完成后才敢说已就绪——
  /// 之前的默认值直接写死「已就绪」，探测没跑完或失败时界面就在撒谎。
  String _ytDlpStatus = kToolStatusDetecting;
  String _ffmpegStatus = kToolStatusDetecting;
  String? _customFfmpegPath;
  String? _customYtDlpPath;
  bool _checkingUpdate = false;
  bool? _directThumbnails;
  bool _savingThumbnails = false;
  bool _installingUpdate = false;
  double? _installProgress;
  String? _updateStatus;
  AppRelease? _updateRelease;

  /// 诊断与反馈：遥测默认关闭，反馈地址留空则不可提交。
  TelemetrySettings _telemetry = const TelemetrySettings();
  late final TextEditingController _telemetryHost;
  late final TextEditingController _telemetryApiKey;
  late final TextEditingController _feedbackEndpoint;
  bool _feedbackIncludeDiagnostics = true;

  @override
  void initState() {
    super.initState();
    _telemetryHost = TextEditingController();
    _telemetryApiKey = TextEditingController();
    _feedbackEndpoint = TextEditingController();
    if (Platform.isMacOS && widget.repository != null) {
      unawaited(_readThumbnailSetting());
    }
    unawaited(_loadPreferencesAndDetect());
  }

  @override
  void dispose() {
    _telemetryHost.dispose();
    _telemetryApiKey.dispose();
    _feedbackEndpoint.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(VimpoGeneralSettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外壳切了语言：下拉立即跟随。
    if (widget.uiLanguage != oldWidget.uiLanguage) {
      _uiLanguage = widget.uiLanguage;
    }
  }

  Future<void> _readThumbnailSetting() async {
    var enabled = false;
    try {
      enabled = await widget.repository!.loadDirectThumbnails();
    } on Object {
      // 偏好不可用时与首页一致，保持隐藏。
    }
    if (mounted) setState(() => _directThumbnails = enabled);
  }

  Future<void> _changeThumbnails(bool enabled) async {
    final changed = widget.onDirectThumbnailsChanged;
    setState(() => _savingThumbnails = true);
    if (!enabled) changed?.call(false);
    try {
      await widget.repository!.saveDirectThumbnails(enabled);
      if (enabled) changed?.call(true);
      if (mounted) setState(() => _directThumbnails = enabled);
    } on Object {
      if (!mounted) return;
      setState(() => _directThumbnails = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.ui('缩略图偏好未能保存，本次仍隐藏画面。'))));
    } finally {
      if (mounted) setState(() => _savingThumbnails = false);
    }
  }

  /// 先读组件路径再探测：自定义路径要先拿到，探测才知道从哪找。
  ///
  /// 探测不等其余偏好（遥测、反馈等）读完——那些读取慢或卡住时，
  /// 组件状态不该一直停在初始文案上。
  Future<void> _loadPreferencesAndDetect() async {
    final AppSettingsRepository? repository = widget.repository;
    if (repository != null) {
      try {
        final String ytDlp = await repository.loadToolPath('yt-dlp');
        final String ffmpeg = await repository.loadToolPath('ffmpeg');
        if (!mounted) return;
        setState(() {
          _customYtDlpPath = ytDlp.isEmpty ? null : ytDlp;
          _customFfmpegPath = ffmpeg.isEmpty ? null : ffmpeg;
        });
      } on Object {
        // 路径读不出来就按系统自动检测。
      }
    }
    if (!mounted) return;
    unawaited(_detectComponents());
    if (repository == null) return;
    try {
      final bool autoCheck = await repository.loadAutoCheckUpdate();
      final VideoViewingSettings viewing =
          await repository.loadVideoViewingSettings();
      final DownloadCookieOptions cookies =
          await repository.loadDownloadCookieOptions();
      final TelemetrySettings telemetrySettings =
          await TelemetrySettingsStore(
            preferences: repository.preferences,
          ).load();
      final FeedbackSettings feedbackSettings =
          await FeedbackSettingsStore(
            preferences: repository.preferences,
          ).load();
      if (!mounted) return;
      setState(() {
        _autoCheckUpdate = autoCheck;
        _fullscreenOnOpen = viewing.fullscreenOnOpen;
        _selectedBrowser = cookies.source == CookiesSource.browser
            ? (cookies.browser?.label ?? '不使用')
            : '不使用';
        _telemetry = telemetrySettings;
        _telemetryHost.text = telemetrySettings.host;
        _telemetryApiKey.text = telemetrySettings.apiKey;
        _feedbackEndpoint.text = feedbackSettings.endpoint;
        _feedbackIncludeDiagnostics =
            feedbackSettings.includeDiagnostics;
      });
    } on Object {
      // 偏好读不出来就用默认值，不打扰用户。
    }
  }

  /// 探测 yt-dlp 与 ffmpeg，并把结果写回面板。
  ///
  /// 之前只要 [VimpoGeneralSettingsView.onRedetectComponents] 非空就直接返回、
  /// 探测出错也静默保留旧文案——面板因此可能一直显示假的「已就绪」。
  Future<void> _detectComponents() async {
    widget.onRedetectComponents?.call();
    if (!mounted) return;
    if (_ytDlpStatus != kToolStatusDetecting ||
        _ffmpegStatus != kToolStatusDetecting) {
      setState(() {
        _ytDlpStatus = kToolStatusDetecting;
        _ffmpegStatus = kToolStatusDetecting;
      });
    }
    try {
      // 用统一的组件管理器探测：自定义路径 → 环境变量 → 已部署 → PATH → Homebrew。
      final ExternalToolManager manager = ExternalToolManager(
        runner: widget.toolRunner ?? const SystemToolProcessRunner(),
        toolsDirectory: widget.toolsDirectory,
        configuredPaths: <ExternalTool, String>{
          if (_customYtDlpPath != null && _customYtDlpPath!.isNotEmpty)
            ExternalTool.ytDlp: _customYtDlpPath!,
          if (_customFfmpegPath != null && _customFfmpegPath!.isNotEmpty)
            ExternalTool.ffmpeg: _customFfmpegPath!,
        },
      );
      final ToolResolution yt = await manager.resolve(ExternalTool.ytDlp);
      final ToolResolution ffmpeg = await manager.resolve(ExternalTool.ffmpeg);
      if (!mounted) return;
      setState(() {
        _ytDlpStatus = _toolStatus(yt);
        _ffmpegStatus = _toolStatus(ffmpeg);
      });
    } on Object catch (error) {
      // 探测抛错也要让用户看见，不能留着「正在检测」或假「已就绪」。
      if (!mounted) return;
      setState(() {
        _ytDlpStatus = '检测失败：$error';
        _ffmpegStatus = '检测失败：$error';
      });
    }
  }

  /// 组件状态一行字：找到显示来源与版本，找不到显示中文指引。
  String _toolStatus(ToolResolution resolution) {
    final String? path = resolution.path;
    if (path == null || path.isEmpty) {
      return resolution.message ?? '未检测到可执行文件';
    }
    final String source = resolution.source ?? '已就绪';
    final String? version = resolution.version;
    return version == null || version.isEmpty
        ? '已就绪 · $source（$path）'
        : '已就绪 · $source · $version';
  }

  Future<void> _showToolDialog(String toolName, String? currentPath, ValueChanged<String?> onSave) async {
    final TextEditingController pathCtrl = TextEditingController(text: currentPath ?? '');
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('$toolName 组件路径管理', style: TextStyle(color: StudioColors.textPrimary, fontSize: 14)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('指定自定义二进制路径（支持系统 PATH 或 Homebrew）：', style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextTertiary)),
            const SizedBox(height: 8),
            TextField(
              controller: pathCtrl,
              style: TextStyle(fontSize: 12, color: StudioColors.textPrimary, fontFamily: 'monospace'),
              decoration: InputDecoration(
                hintText: '如 /opt/homebrew/bin/$toolName',
                filled: true,
                fillColor: StudioColors.chromeFill,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(StudioRadius.sm)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  icon: const Icon(CupertinoIcons.folder_open, size: 14),
                  label: const Text('选择文件…', style: TextStyle(fontSize: 11)),
                  onPressed: () async {
                    final PlatformFile? picked = await FilePicker.pickFile();
                    if (picked != null && picked.path != null) {
                      pathCtrl.text = picked.path!;
                    }
                  },
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => pathCtrl.clear(),
                  child: Text('恢复系统自动检测', style: TextStyle(fontSize: 11, color: StudioColors.primary)),
                ),
              ],
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: StudioColors.primary),
            onPressed: () {
              onSave(pathCtrl.text.trim().isEmpty ? null : pathCtrl.text.trim());
              Navigator.pop(ctx);
              _detectComponents();
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  /// 检查更新：设置里没填清单地址时退回内置的 GitHub Releases 清单。
  /// 网络失败、清单坏掉都只写进状态文案，不抛给界面。
  /// 版本号读不到时的显示；空串来自 PackageInfo 失败或超时。
  String get _versionLabel {
    final version = widget.currentVersion.trim();
    if (version.isEmpty) return '未知';
    final parts = version.split('+');
    return parts.length == 2 && parts.last.isNotEmpty
        ? '${parts.first} (${parts.last})'
        : version;
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    final AppVersion? current =
        AppVersion.tryParse(widget.currentVersion.split(' ').first);
    if (current == null) {
      // 没有真实版本号就没法比较；拿兜底值去比只会得出「已是最新」或
      // 「发现新版本」这种假结论，不如直接说清楚。
      setState(() {
        _updateStatus = '无法读取当前版本号，无法比较更新；请到发布页手动查看';
        _updateRelease = null;
      });
      return;
    }
    setState(() {
      _checkingUpdate = true;
      _updateStatus = null;
      _updateRelease = null;
    });
    String manifestUrl = '';
    final AppSettingsRepository? repository = widget.repository;
    if (repository != null) {
      try {
        manifestUrl = await repository.loadUpdateManifestUrl();
      } on Object {
        manifestUrl = '';
      }
    }
    final UpdateChecker checker = UpdateChecker(
      manifestUrl: manifestUrl.trim().isEmpty
          ? kDefaultUpdateManifestUrl
          : manifestUrl,
      currentVersion: current,
    );
    final UpdateCheckResult result = await checker.check();
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      switch (result) {
        case UpdateUpToDate(:final AppVersion current):
          _updateStatus = '已是最新版本（${current.label}）';
        case UpdateAvailable(:final AppRelease release):
          _updateStatus =
              '发现新版本 ${release.version.label}，当前 $_versionLabel';
          _updateRelease = release;
        case UpdateCheckFailed(:final String message):
          _updateStatus = message;
      }
    });
  }

  /// 下载新版本并替换当前程序。
  ///
  /// 桌面端会写一个替换脚本、脱离本进程启动，然后主动退出让脚本换文件；
  /// 所以成功后这行下面的代码通常根本不会执行——界面直接没了。
  Future<void> _installUpdate() async {
    final AppRelease? release = _updateRelease;
    if (release == null || _installingUpdate) return;
    setState(() {
      _installingUpdate = true;
      _installProgress = null;
      _updateStatus = '正在下载 ${release.version.label}…';
    });
    final UpdateInstaller installer = UpdateInstaller(
      downloadDirectory: await _publicDownloadDirectory(),
    );
    final UpdateInstallResult result = await installer.install(
      release,
      onProgress: (UpdateInstallProgress progress) {
        if (!mounted) return;
        setState(() {
          _installProgress = progress.ratio;
          _updateStatus = progress.label;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _installingUpdate = false;
      switch (result) {
        case UpdateInstallScheduled(:final String? message):
          _updateStatus = message ?? '已安排替换，应用即将重启';
        case UpdateInstallDownloaded(:final String path, :final String? message):
          _updateStatus = message ?? '已下载到 $path';
        case UpdateInstallFailed(:final String message):
          _updateStatus = message;
      }
    });
  }

  /// Android 才需要公共下载目录；其它平台返回 null。
  Future<String?> _publicDownloadDirectory() async {
    if (!Platform.isAndroid) return null;
    try {
      final Directory? directory = await getExternalStorageDirectory();
      final String? path = directory?.path;
      return path == null || path.isEmpty ? null : path;
    } on Object {
      return null;
    }
  }

  Widget _libraryLocation() {
    final path = widget.currentLibraryPath;
    final name = kLibraryExtensions.contains(p.extension(path).toLowerCase())
        ? p.basenameWithoutExtension(path)
        : p.basename(path);
    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            side: BorderSide(color: StudioColors.inputBorder),
          ),
          onPressed: widget.onCreateLibrary,
          icon: Icon(
            CupertinoIcons.plus,
            size: 14,
            color: StudioColors.primary,
          ),
          label: Text(
            '新建…',
            style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
          ),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            side: BorderSide(color: StudioColors.inputBorder),
          ),
          onPressed: widget.onSwitchLibrary,
          icon: Icon(
            CupertinoIcons.folder_open,
            size: 14,
            color: StudioColors.warmTextSecondary,
          ),
          label: Text(
            '切换…',
            style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
          ),
        ),
      ],
    );
    if (Platform.isAndroid) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前资料库 · $name',
            style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
          ),
          actions,
        ],
      );
    }
    final location = Tooltip(
      message: path,
      child: Row(
        children: [
          Icon(
            CupertinoIcons.folder_fill,
            size: 22,
            color: StudioColors.primaryBright,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? '当前资料库' : name,
                  key: const Key('currentLibraryName'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: StudioColors.textPrimary,
                  ),
                ),
                if (path.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: StudioColors.warmTextTertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (_, box) => box.maxWidth < 445
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [location, const SizedBox(height: 10), actions],
            )
          : Row(
              children: [
                Expanded(child: location),
                const SizedBox(width: 12),
                actions,
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsCenteredBody(
      padding: Platform.isMacOS && MediaQuery.sizeOf(context).width < 480
          ? const EdgeInsets.fromLTRB(12, 16, 12, 28)
          : const EdgeInsets.fromLTRB(28, 20, 28, 36),
      children: <Widget>[
          // 分组 0: 外观与全局主题
          SettingsSectionHeader('外观与全局主题'),
          SettingsCard(
            children: <Widget>[
              Text(
                '外观模式',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: StudioColors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (BuildContext context) {
                  final AppThemeScope? scope = AppThemeScope.maybeOf(context);
                  final ThemeMode currentMode = scope?.themeMode ?? ThemeMode.dark;
                  final AppThemeAccent currentAccent =
                      scope?.themeAccent ?? AppThemeAccent.graphite;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _buildThemeModeTile(
                            mode: ThemeMode.dark,
                            label: '深色',
                            selected: currentMode == ThemeMode.dark,
                            accent: currentAccent,
                            onTap: () => scope?.setTheme(ThemeMode.dark, currentAccent),
                          ),
                          const SizedBox(width: 12),
                          _buildThemeModeTile(
                            mode: ThemeMode.light,
                            label: '浅色',
                            selected: currentMode == ThemeMode.light,
                            accent: currentAccent,
                            onTap: () => scope?.setTheme(ThemeMode.light, currentAccent),
                          ),
                          const SizedBox(width: 12),
                          _buildThemeModeTile(
                            mode: ThemeMode.system,
                            label: '跟随系统',
                            selected: currentMode == ThemeMode.system,
                            accent: currentAccent,
                            onTap: () => scope?.setTheme(ThemeMode.system, currentAccent),
                          ),
                        ],
                      ),
                      Divider(color: StudioColors.glassBorder, height: 26),
                      _accentPicker(currentAccent, (accent) {
                        scope?.setTheme(currentMode, accent);
                      }),
                    ],
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
          // 分组 1: 资料库
          SettingsSectionHeader('资料库'),
          SettingsCard(
            children: <Widget>[
              _libraryLocation(),
              const SizedBox(height: 8),
              Text(
                '每部影片的封面、字幕和片段信息保存在独立文件夹中。切换资料库会停止当前任务。',
                style: TextStyle(fontSize: 12, color: StudioColors.textSecondary, height: 1.5),
              ),
              if (Platform.isMacOS && widget.repository != null) ...[
                Divider(color: StudioColors.chromeFill, height: 22),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.ui('显示直接播放的缩略图'),
                        style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
                      ),
                    ),
                    const SizedBox(width: 8),
                    CupertinoSwitch(
                      key: const Key('showDirectThumbnails'),
                      value: _directThumbnails ?? false,
                      activeTrackColor: StudioColors.primary,
                      onChanged: _directThumbnails == null || _savingThumbnails
                          ? null
                          : _changeThumbnails,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  context.ui('仅在最近播放、继续观看和收藏中显示。画面只存于内存，首页始终隐藏。'),
                  style: TextStyle(fontSize: 12, color: StudioColors.textSecondary, height: 1.5),
                ),
              ],
            ],
          ),

          const SizedBox(height: 24),
          // 分组 2: 语言
          SettingsSectionHeader('语言'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('界面语言', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  _buildDropdown<UiLanguage>(
                    value: _uiLanguage,
                    items: UiLanguage.values,
                    labelOf: (UiLanguage value) => value.label,
                    onChanged: (UiLanguage val) {
                      setState(() => _uiLanguage = val);
                      widget.onUiLanguageChanged?.call(val);
                    },
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 3: 更新
          SettingsSectionHeader('更新'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('自动检查更新', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  Switch(
                    value: _autoCheckUpdate,
                    activeTrackColor: StudioColors.primary,
                    onChanged: (bool val) {
                      setState(() => _autoCheckUpdate = val);
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(repository.saveAutoCheckUpdate(val));
                      }
                    },
                  ),
                ],
              ),
              Divider(color: StudioColors.chromeFill, height: 16),
              Row(
                children: <Widget>[
                  Expanded(child: Text('当前版本 $_versionLabel', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary))),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: StudioColors.inputBorder),
                    ),
                    onPressed: () {
                      final VoidCallback? injected = widget.onCheckUpdate;
                      if (injected != null) {
                        injected();
                        return;
                      }
                      unawaited(_checkUpdate());
                    },
                    child: Text('检查更新…', style: TextStyle(fontSize: 12, color: StudioColors.textPrimary)),
                  ),
                ],
              ),
              if (_updateStatus != null) ...<Widget>[
                Divider(color: StudioColors.chromeFill, height: 16),
                Text(
                  _updateStatus!,
                  style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextTertiary, height: 1.4),
                ),
                if (_installingUpdate) ...<Widget>[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _installProgress,
                    minHeight: 3,
                    backgroundColor: StudioColors.chromeFill,
                    color: StudioColors.primary,
                  ),
                ],
                if (_updateRelease != null && !_installingUpdate) ...<Widget>[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: StudioColors.primary,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => unawaited(_installUpdate()),
                      child: const Text('立即更新', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
              ],
            ],
          ),

          const SizedBox(height: 24),
          // 分组 4: 播放
          SettingsSectionHeader('播放'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('打开影片时全屏', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  Switch(
                    value: _fullscreenOnOpen,
                    activeTrackColor: StudioColors.primary,
                    onChanged: (bool val) {
                      setState(() => _fullscreenOnOpen = val);
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(
                          repository.saveVideoViewingSettings(
                            VideoViewingSettings(fullscreenOnOpen: val),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 5: 组件
          SettingsSectionHeader('组件'),
          SettingsCard(
            children: <Widget>[
              // yt-dlp 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: StudioColors.primaryFocus,
                      borderRadius: BorderRadius.circular(StudioRadius.sm),
                    ),
                    child: Icon(CupertinoIcons.arrow_down_circle, size: 18, color: StudioColors.warning),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('yt-dlp', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: StudioColors.textPrimary)),
                        Text(_ytDlpStatus, style: TextStyle(fontSize: 11, color: StudioColors.warmTextTertiary)),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: StudioColors.inputBorder),
                    ),
                    onPressed: () => _showToolDialog('yt-dlp', _customYtDlpPath, (String? p) {
                      _customYtDlpPath = p;
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(repository.saveToolPath('yt-dlp', p ?? ''));
                      }
                    }),
                    child: Text('更多', style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary)),
                  ),
                ],
              ),
              Divider(color: StudioColors.chromeFill, height: 16),
              // FFmpeg 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: StudioColors.successSubtle,
                      borderRadius: BorderRadius.circular(StudioRadius.sm),
                    ),
                    child: Icon(CupertinoIcons.film, size: 18, color: StudioColors.success),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('FFmpeg', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: StudioColors.textPrimary)),
                        Text(_ffmpegStatus, style: TextStyle(fontSize: 11, color: StudioColors.warmTextTertiary)),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(color: StudioColors.inputBorder),
                    ),
                    onPressed: () => _showToolDialog('FFmpeg', _customFfmpegPath, (String? p) {
                      _customFfmpegPath = p;
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(repository.saveToolPath('ffmpeg', p ?? ''));
                      }
                    }),
                    child: Text('更多', style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '可使用指定路径或系统已安装的组件。语音识别引擎已内置，首次生成字幕时可在播放器中准备模型。',
                      style: TextStyle(fontSize: 12, color: StudioColors.textSecondary, height: 1.5),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_detectComponents()),
                    child: Text('重新检测', style: TextStyle(fontSize: 12, color: StudioColors.info)),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 6: 网络
          SettingsSectionHeader('网络'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(child: Text('使用浏览器登录信息', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary))),
                  const SizedBox(width: 8),
                  _buildDropdown<String>(
                    value: _selectedBrowser,
                    items: <String>[
                      '不使用',
                      ...BrowserKind.values.map((BrowserKind kind) => kind.label),
                    ],
                    onChanged: (String val) {
                      setState(() => _selectedBrowser = val);
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository == null) return;
                      final BrowserKind? kind =
                          val == '不使用' ? null : BrowserKind.tryParse(val);
                      unawaited(
                        repository.saveDownloadCookieOptions(
                          DownloadCookieOptions(
                            source: kind == null
                                ? CookiesSource.none
                                : CookiesSource.browser,
                            browser: kind,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          // 分组 8: 诊断与反馈
          SettingsSectionHeader('诊断与反馈'),
          SettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(child: Text('发送匿名错误与使用数据', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary))),
                  const SizedBox(width: 8),
                  Switch(
                    key: const Key('telemetryEnabled'),
                    value: _telemetry.enabled,
                    activeTrackColor: StudioColors.primary,
                    onChanged: (bool val) {
                      setState(
                        () => _telemetry = _telemetry.copyWith(enabled: val),
                      );
                      unawaited(_saveTelemetrySettings());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '默认关闭。开启后只发送脱敏后的错误类型、消息、版本号与事件名；'
                '路径和密钥会被替换成占位符，不含任何媒体、字幕或识别文本。',
                style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextTertiary, height: 1.4),
              ),
              if (_telemetry.enabled) ...<Widget>[
                const SizedBox(height: 10),
                _buildPlainField(
                  key: const Key('telemetryHost'),
                  controller: _telemetryHost,
                  label: '上报地址',
                  hint: 'https://eu.i.posthog.com',
                  onChanged: (_) => unawaited(_saveTelemetrySettings()),
                ),
                const SizedBox(height: 8),
                _buildPlainField(
                  key: const Key('telemetryApiKey'),
                  controller: _telemetryApiKey,
                  label: '上报项目 Key',
                  hint: '填 PostHog 项目 key；留空等于不发送',
                  onChanged: (_) => unawaited(_saveTelemetrySettings()),
                ),
              ],
              Divider(color: StudioColors.chromeFill, height: 20),
              _buildPlainField(
                key: const Key('feedbackEndpoint'),
                controller: _feedbackEndpoint,
                label: '反馈接收地址',
                hint: '一个能收 POST JSON 的地址；留空则无法提交反馈',
                onChanged: (_) => unawaited(_saveFeedbackSettings()),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Text('附带诊断信息', style: TextStyle(fontSize: 13, color: StudioColors.textPrimary)),
                  const Spacer(),
                  Switch(
                    key: const Key('feedbackIncludeDiagnostics'),
                    value: _feedbackIncludeDiagnostics,
                    activeTrackColor: StudioColors.primary,
                    onChanged: (bool val) {
                      setState(() => _feedbackIncludeDiagnostics = val);
                      unawaited(_saveFeedbackSettings());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '只附带版本、平台、识别语言与线程数这类元数据，不含媒体路径、字幕或任何识别文本。',
                style: TextStyle(fontSize: 11.5, color: StudioColors.warmTextTertiary, height: 1.4),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('openFeedbackButton'),
                  icon: const Icon(CupertinoIcons.chat_bubble_text, size: 14),
                  label: Text('写反馈', style: TextStyle(fontSize: 12, color: StudioColors.textPrimary)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: StudioColors.inputBorder),
                  ),
                  onPressed: () => unawaited(_openFeedback()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
      ],
    );
  }

  /// 保存遥测设置并立刻生效：关掉开关后这一行会把全局上报置成空操作，
  /// 不用等到下次启动才停止发请求。
  Future<void> _saveTelemetrySettings() async {
    final AppSettingsRepository? repository = widget.repository;
    if (repository == null) return;
    final TelemetrySettings saved = _telemetry.copyWith(
      host: _telemetryHost.text,
      apiKey: _telemetryApiKey.text,
      // 首次开启时生成一个匿名标识；不含任何设备信息。
      distinctId: _telemetry.distinctId.trim().isEmpty
          ? DateTime.now().microsecondsSinceEpoch.toRadixString(36)
          : _telemetry.distinctId,
    );
    await TelemetrySettingsStore(
      preferences: repository.preferences,
    ).save(saved);
    if (!mounted) return;
    setState(() => _telemetry = saved);
    telemetry.configure(
      settings: saved,
      appVersion: widget.currentVersion.split(' ').first,
      platform: Platform.operatingSystem,
    );
  }

  Future<void> _saveFeedbackSettings() async {
    final AppSettingsRepository? repository = widget.repository;
    if (repository == null) return;
    await FeedbackSettingsStore(preferences: repository.preferences).save(
      FeedbackSettings(
        endpoint: _feedbackEndpoint.text,
        includeDiagnostics: _feedbackIncludeDiagnostics,
      ),
    );
  }

  /// 打开反馈窗口。用的是输入框里**当前**的地址，不用先保存就能试。
  Future<void> _openFeedback() async {
    AsrConfig config = AsrConfig();
    bool offlineMode = false;
    final AppSettingsRepository? repository = widget.repository;
    if (repository != null) {
      try {
        config = await repository.loadConfig();
        offlineMode = await repository.loadOfflineMode();
      } on Object {
        // 读不到就用默认值，反馈本身不依赖它。
      }
    }
    if (!mounted) return;
    await showFeedbackDialog(
      context,
      center: FeedbackCenter(
        endpoint: _feedbackEndpoint.text,
        appVersion: widget.currentVersion.split(' ').first,
        platform: Platform.operatingSystem,
        diagnostics: <String, Object?>{
          'asr_language': config.language,
          'num_threads': config.numThreads,
          'offline_mode': offlineMode,
        },
      ),
      includeDiagnostics: _feedbackIncludeDiagnostics,
    );
  }

  /// 深色风格的单行输入框，样式与组件路径对话框一致。
  Widget _buildPlainField({
    Key? key,
    required TextEditingController controller,
    required String label,
    String? hint,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      key: key,
      controller: controller,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.url,
      onChanged: onChanged,
      style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 11.5, color: StudioColors.warmTextTertiary),
        hintText: hint,
        hintStyle: TextStyle(fontSize: 11.5, color: StudioColors.textPlaceholder),
        filled: true,
        fillColor: StudioColors.chromeFill,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(StudioRadius.sm)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
  }

  Widget _accentPicker(
    AppThemeAccent current,
    ValueChanged<AppThemeAccent> onChanged,
  ) => LayoutBuilder(
    builder: (context, box) {
      // 横排布局也要为颜色组分配有限宽度，否则 Wrap 会按单行宽度布局。
      final stacked =
          box.maxWidth < (Platform.isAndroid ? 450 : 370) ||
          MediaQuery.textScalerOf(context).scale(13) > 17;
      final touch = Platform.isAndroid || stacked;
      final title = Text(
        '主题强调色',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: StudioColors.textPrimary,
        ),
      );
      final name = Text(
        current.label,
        style: TextStyle(fontSize: 11.5, color: StudioColors.textSecondary),
      );
      final count = AppThemeAccent.values.length;
      final split = stacked && box.maxWidth < 42 * count;
      final touchWidth = split
          ? box.maxWidth / (count / 2).ceil()
          : stacked
          ? (box.maxWidth / count).floorToDouble().clamp(42.0, 48.0)
          : 48.0;
      final colors = Wrap(
        alignment: split
            ? WrapAlignment.center
            : stacked
            ? WrapAlignment.spaceBetween
            : WrapAlignment.end,
        spacing: touch ? 0 : 10,
        runSpacing: touch ? 0 : 8,
        children: [
          for (final accent in AppThemeAccent.values)
            Semantics(
              button: true,
              label: '强调色，${accent.label}',
              selected: current == accent,
              child: Tooltip(
                excludeFromSemantics: true,
                message: accent.label,
                child: InkWell(
                  key: Key('themeAccent_${accent.name}'),
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => onChanged(accent),
                  child: SizedBox(
                    width: touch ? touchWidth : 28,
                    height: touch ? 48 : 28,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        width: touch ? 32 : 28,
                        height: touch ? 32 : 28,
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: current == accent
                                ? accent.primary
                                : StudioColors.glassBorder,
                            width: current == accent ? 2 : 1,
                          ),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent.primary,
                          ),
                          child: current == accent
                              ? const Icon(
                                  CupertinoIcons.checkmark_alt,
                                  size: 13,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [title, name],
            ),
            const SizedBox(height: 4),
            colors,
          ],
        );
      }
      return Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [title, name],
          ),
          const SizedBox(width: 10),
          Expanded(child: colors),
        ],
      );
    },
  );

  Widget _buildThemeModeTile({
    required ThemeMode mode,
    required String label,
    required bool selected,
    required AppThemeAccent accent,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        key: Key('themeMode_${mode.name}'),
        borderRadius: BorderRadius.circular(StudioRadius.md),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected
                ? accent.primary.withValues(alpha: 0.12)
                : StudioColors.chromeFill.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(StudioRadius.md),
            border: Border.all(
              color: selected ? accent.primary : StudioColors.glassBorder,
              width: selected ? 1.5 : 0.8,
            ),
          ),
          child: Column(
            children: <Widget>[
              // 微型窗口明暗缩略图
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: <Widget>[
                      if (mode != ThemeMode.light)
                        Expanded(
                          child: Container(
                            color: const Color(0xFF181614),
                            padding: const EdgeInsets.all(5),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                                width: 14,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: accent.primary,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (mode != ThemeMode.dark)
                        Expanded(
                          child: Container(
                            color: const Color(0xFFF5F3EF),
                            padding: const EdgeInsets.all(5),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                                width: 14,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: accent.primary,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? StudioColors.textPrimary
                        : StudioColors.warmTextTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<T> items,
    required ValueChanged<T> onChanged,
    String Function(T value)? labelOf,
  }) {
    return AppleDropdown<T>(
      value: value,
      items: items.map((T item) {
        return DropdownMenuItem<T>(
          value: item,
          child: Text(labelOf?.call(item) ?? item.toString()),
        );
      }).toList(),
      onChanged: (T? val) {
        if (val != null) onChanged(val);
      },
    );
  }
}
