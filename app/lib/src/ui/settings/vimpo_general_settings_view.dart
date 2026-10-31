/// Vimpo 1:1 像素级「通用」设置页（对齐 GeneralSettingsPage 规范）。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/diagnostics/feedback_center.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/feedback_dialog.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/update/update_checker.dart';
import 'package:vsasr_app/src/update/update_installer.dart';
class VimpoGeneralSettingsView extends StatefulWidget {
  const VimpoGeneralSettingsView({
    super.key,
    required this.currentLibraryPath,
    this.currentVersion = '1.7.5 (100)',
    this.onSwitchLibrary,
    this.onCreateLibrary,
    this.onCheckUpdate,
    this.onRedetectComponents,
    this.repository,
    this.uiLanguage = UiLanguage.system,
    this.onUiLanguageChanged,
  });

  final String currentLibraryPath;
  final String currentVersion;
  final VoidCallback? onSwitchLibrary;
  final VoidCallback? onCreateLibrary;
  final VoidCallback? onCheckUpdate;
  final VoidCallback? onRedetectComponents;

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

  /// 影院模式在播放器页里改，这里只负责原样保留，保存时不丢。
  bool _cinemaMode = false;
  String _selectedBrowser = '不使用';
  String _ytDlpStatus = '已就绪 · 由用户管理';
  String _ffmpegStatus = '已就绪 · 由用户管理';
  String? _customFfmpegPath;
  String? _customYtDlpPath;
  bool _checkingUpdate = false;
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

  /// 先读偏好再探测组件：自定义路径要先拿到，探测才知道从哪找。
  Future<void> _loadPreferencesAndDetect() async {
    final AppSettingsRepository? repository = widget.repository;
    if (repository != null) {
      try {
        final bool autoCheck = await repository.loadAutoCheckUpdate();
        final VideoViewingSettings viewing =
            await repository.loadVideoViewingSettings();
        final DownloadCookieOptions cookies =
            await repository.loadDownloadCookieOptions();
        final String ytDlp = await repository.loadToolPath('yt-dlp');
        final String ffmpeg = await repository.loadToolPath('ffmpeg');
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
          _cinemaMode = viewing.cinemaMode;
          _selectedBrowser = cookies.source == CookiesSource.browser
              ? (cookies.browser?.label ?? '不使用')
              : '不使用';
          _customYtDlpPath = ytDlp.isEmpty ? null : ytDlp;
          _customFfmpegPath = ffmpeg.isEmpty ? null : ffmpeg;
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
    if (!mounted) return;
    unawaited(_detectComponents());
  }

  Future<void> _detectComponents() async {
    widget.onRedetectComponents?.call();
    if (widget.onRedetectComponents != null) return;
    try {
      // 用统一的组件管理器探测：自定义路径 → 环境变量 → 已部署 → PATH → Homebrew。
      final ExternalToolManager manager = ExternalToolManager(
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
    } on Object {
      // 探测失败保持现有文案，不弹错。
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
        backgroundColor: const Color(0xFF211D1A),
        title: Text('$toolName 组件路径管理', style: const TextStyle(color: Color(0xFFEDEDED), fontSize: 14)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('指定自定义二进制路径（支持系统 PATH 或 Homebrew）：', style: TextStyle(fontSize: 11.5, color: Color(0xFF9E968F))),
            const SizedBox(height: 8),
            TextField(
              controller: pathCtrl,
              style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED), fontFamily: 'monospace'),
              decoration: InputDecoration(
                hintText: '如 /opt/homebrew/bin/$toolName',
                filled: true,
                fillColor: const Color(0xFF26211E),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  icon: const Icon(Icons.folder_open, size: 14),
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
                  child: const Text('恢复系统自动检测', style: TextStyle(fontSize: 11, color: Color(0xFFD97706))),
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
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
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
  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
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
      currentVersion:
          AppVersion.tryParse(widget.currentVersion.split(' ').first) ??
              const AppVersion(0, 0, 0),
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
              '发现新版本 ${release.version.label}，当前 ${widget.currentVersion}';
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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF141210),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: <Widget>[
          // 分组 0: 外观与全局主题
          _buildGroupHeader('外观与全局主题'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('主题模式', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  SegmentedButton<ThemeMode>(
                    segments: const <ButtonSegment<ThemeMode>>[
                      ButtonSegment<ThemeMode>(value: ThemeMode.dark, label: Text('深色', style: TextStyle(fontSize: 11))),
                      ButtonSegment<ThemeMode>(value: ThemeMode.light, label: Text('浅色', style: TextStyle(fontSize: 11))),
                      ButtonSegment<ThemeMode>(value: ThemeMode.system, label: Text('跟随系统', style: TextStyle(fontSize: 11))),
                    ],
                    selected: <ThemeMode>{AppThemeScope.maybeOf(context)?.themeMode ?? ThemeMode.dark},
                    onSelectionChanged: (Set<ThemeMode> sel) {
                      final scope = AppThemeScope.maybeOf(context);
                      if (scope != null) {
                        scope.setTheme(sel.first, scope.themeAccent);
                      }
                    },
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 20),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('全局主题强调色', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AppThemeAccent.values.map((AppThemeAccent accent) {
                      final bool active = (AppThemeScope.maybeOf(context)?.themeAccent ?? AppThemeAccent.amber) == accent;
                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          final scope = AppThemeScope.maybeOf(context);
                          if (scope != null) {
                            scope.setTheme(scope.themeMode, accent);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: active ? accent.primary.withValues(alpha: 0.15) : const Color(0xFF26211E),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: active ? accent.primary : const Color(0xFF38312B),
                              width: active ? 1.5 : 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: accent.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                accent.label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                  color: active ? const Color(0xFFEDEDED) : const Color(0xFF9E968F),
                                ),
                              ),
                              if (active) ...<Widget>[
                                const SizedBox(width: 4),
                                Icon(Icons.check_rounded, size: 12, color: accent.primary),
                              ],
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),
          // 分组 1: 资料库
          _buildGroupHeader('资料库'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    '当前资料库',
                    style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED), fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  Text(
                    widget.currentLibraryPath,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF9E968F), fontFamily: 'monospace'),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.folder_outlined, size: 16, color: Color(0xFF9E968F)),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: widget.onCreateLibrary,
                    icon: const Icon(Icons.add_rounded, size: 14, color: Color(0xFFD97706)),
                    label: const Text('新建…', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: widget.onSwitchLibrary,
                    icon: const Icon(Icons.folder_open_outlined, size: 14, color: Color(0xFFD4CDC5)),
                    label: const Text('切换…', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                '每部影片是资料库里的一个文件夹，视频、封面、字幕和 item.json 都是普通文件。切换资料库会停止进行中的任务。',
                style: TextStyle(fontSize: 11, color: Color(0xFF7A7269), height: 1.4),
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 2: 语言
          _buildGroupHeader('语言'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('界面语言', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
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
          _buildGroupHeader('更新'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('自动检查更新', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    value: _autoCheckUpdate,
                    activeTrackColor: const Color(0xFFD97706),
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
              const Divider(color: Color(0xFF26211E), height: 16),
              Row(
                children: <Widget>[
                  Text('当前版本 ${widget.currentVersion}', style: const TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: () {
                      final VoidCallback? injected = widget.onCheckUpdate;
                      if (injected != null) {
                        injected();
                        return;
                      }
                      unawaited(_checkUpdate());
                    },
                    child: const Text('检查更新…', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              if (_updateStatus != null) ...<Widget>[
                const Divider(color: Color(0xFF26211E), height: 16),
                Text(
                  _updateStatus!,
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF9E968F), height: 1.4),
                ),
                if (_installingUpdate) ...<Widget>[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _installProgress,
                    minHeight: 3,
                    backgroundColor: const Color(0xFF26211E),
                    color: const Color(0xFFD97706),
                  ),
                ],
                if (_updateRelease != null && !_installingUpdate) ...<Widget>[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFD97706),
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
          _buildGroupHeader('播放'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('打开影片时全屏', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    value: _fullscreenOnOpen,
                    activeTrackColor: const Color(0xFFD97706),
                    onChanged: (bool val) {
                      setState(() => _fullscreenOnOpen = val);
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(
                          repository.saveVideoViewingSettings(
                            VideoViewingSettings(
                              cinemaMode: _cinemaMode,
                              fullscreenOnOpen: val,
                            ),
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
          _buildGroupHeader('组件'),
          _buildSettingsCard(
            children: <Widget>[
              // yt-dlp 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF382A1C),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.arrow_downward_rounded, size: 18, color: Color(0xFFF59E0B)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('yt-dlp', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED))),
                        Text(_ytDlpStatus, style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: () => _showToolDialog('yt-dlp', _customYtDlpPath, (String? p) {
                      _customYtDlpPath = p;
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(repository.saveToolPath('yt-dlp', p ?? ''));
                      }
                    }),
                    child: const Text('更多', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              const Divider(color: Color(0xFF26211E), height: 16),
              // FFmpeg 行
              Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E3A28),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.movie_creation_rounded, size: 18, color: Color(0xFF10B981)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('FFmpeg', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED))),
                        Text(_ffmpegStatus, style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: Color(0xFF38322D)),
                    ),
                    onPressed: () => _showToolDialog('FFmpeg', _customFfmpegPath, (String? p) {
                      _customFfmpegPath = p;
                      final AppSettingsRepository? repository = widget.repository;
                      if (repository != null) {
                        unawaited(repository.saveToolPath('ffmpeg', p ?? ''));
                      }
                    }),
                    child: const Text('更多', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '组件由用户自主管理（优先使用自定义指定路径或系统 PATH / Homebrew）。语音识别已内置，无需额外配置。',
                      style: TextStyle(fontSize: 11, color: Color(0xFF7A7269), height: 1.4),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      _detectComponents();
                      widget.onRedetectComponents?.call();
                    },
                    child: const Text('重新检测', style: TextStyle(fontSize: 12, color: Color(0xFF3B82F6))),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 24),
          // 分组 6: 网络
          _buildGroupHeader('网络'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('使用浏览器登录信息', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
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
          _buildGroupHeader('诊断与反馈'),
          _buildSettingsCard(
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('发送匿名错误与使用数据', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    key: const Key('telemetryEnabled'),
                    value: _telemetry.enabled,
                    activeTrackColor: const Color(0xFFD97706),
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
              const Text(
                '默认关闭。开启后只发送脱敏后的错误类型、消息、版本号与事件名；'
                '路径和密钥会被替换成占位符，不含任何媒体、字幕或识别文本。',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF9E968F), height: 1.4),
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
              const Divider(color: Color(0xFF26211E), height: 20),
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
                  const Text('附带诊断信息', style: TextStyle(fontSize: 13, color: Color(0xFFEDEDED))),
                  const Spacer(),
                  Switch(
                    key: const Key('feedbackIncludeDiagnostics'),
                    value: _feedbackIncludeDiagnostics,
                    activeTrackColor: const Color(0xFFD97706),
                    onChanged: (bool val) {
                      setState(() => _feedbackIncludeDiagnostics = val);
                      unawaited(_saveFeedbackSettings());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '只附带版本、平台、识别语言与线程数这类元数据，不含媒体路径、字幕或任何识别文本。',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF9E968F), height: 1.4),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const Key('openFeedbackButton'),
                  icon: const Icon(Icons.feedback_outlined, size: 14),
                  label: const Text('写反馈', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: const BorderSide(color: Color(0xFF38322D)),
                  ),
                  onPressed: () => unawaited(_openFeedback()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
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
      style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED)),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 11.5, color: Color(0xFF9E968F)),
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 11.5, color: Color(0xFF52525B)),
        filled: true,
        fillColor: const Color(0xFF26211E),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
    );
  }

  Widget _buildGroupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Color(0xFF9E968F),
        ),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1A17),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2E2824), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<T> items,
    required ValueChanged<T> onChanged,
    String Function(T value)? labelOf,
  }) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF26211E),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF38322D)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          dropdownColor: const Color(0xFF211D1A),
          icon: const Icon(Icons.unfold_more_rounded, size: 14, color: Color(0xFF9E968F)),
          style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED)),
          items: items.map((T item) {
            return DropdownMenuItem<T>(
              value: item,
              child: Text(labelOf?.call(item) ?? item.toString()),
            );
          }).toList(),
          onChanged: (T? val) {
            if (val != null) onChanged(val);
          },
        ),
      ),
    );
  }
}
