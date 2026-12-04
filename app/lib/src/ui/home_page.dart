/// 主页面：模型准备、文件转写与实时字幕两个页签、分段列表、导出字幕。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/diagnostics/performance_log_store.dart';
import 'package:vsasr_app/src/diagnostics/performance_report.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/batch_translation_cache.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/ui/batch_queue_store.dart';
import 'package:vsasr_app/src/ui/background_task_center.dart';
import 'package:vsasr_app/src/ui/notifications/message_center.dart';
import 'package:vsasr_app/src/project/vimpo_bundle.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_settings_hub_view.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/watermark.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/library_auto_transcribe_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';
import 'package:vsasr_app/src/library/trash.dart';
import 'package:vsasr_app/src/ui/download/download_page.dart';
import 'package:vsasr_app/src/ui/library/media_import_dialog.dart';
import 'package:vsasr_app/src/ui/library/create_library_dialog.dart';
import 'package:vsasr_app/src/video/hard_subtitle_encoder.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';
import 'package:vsasr_app/src/settings/settings_page.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/update/update_checker.dart';
import 'package:vsasr_app/src/subtitles/subtitle_editor_page.dart';
import 'package:vsasr_app/src/ui/live_controller.dart';
import 'package:vsasr_app/src/ui/batch_page.dart';
import 'package:vsasr_app/src/ui/folder_batch_controller.dart';
import 'package:vsasr_app/src/ui/folder_batch_page.dart';
import 'package:vsasr_app/src/ui/folder_batch_store.dart';
import 'package:vsasr_app/src/ui/batch_transcription_controller.dart';
import 'package:vsasr_app/src/ui/home_export_coordinator.dart';
import 'package:vsasr_app/src/ui/home_workflow_coordinator.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/ui/transcription_task_scheduler.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/translation_disclosure.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';
import 'package:vsasr_app/src/ui/studio/studio_workspace.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/ui/navigation/mode_switch_bar.dart';

/// 选择要转写的文件，返回绝对路径；用户取消时返回 null。
typedef PickFile = Future<String?> Function();

/// 检查媒体引用是否仍可读；测试可注入内存或临时文件实现。
typedef MediaFileExists = Future<bool> Function(String path);

/// 保存字幕：给文件名与内容，返回落地位置的描述；用户取消时返回 null。
typedef SaveFile = Future<String?> Function(String fileName, String content);

/// 文件选择器返回的项目文件。Android SAF 可能只有可读字节，没有本地路径。
class PickedProjectFile {
  const PickedProjectFile({required this.name, this.path, this.bytes});

  final String name;
  final String? path;
  final Uint8List? bytes;
}

/// 选择项目文件，测试可注入本地路径或内存字节。
typedef PickProjectFile = Future<PickedProjectFile?> Function();

/// 加载项目文件。测试可注入内存实现，生产环境默认使用 [ProjectFileStore]。
typedef LoadProjectFile = Future<VsasrProject> Function(String path);

/// 创建翻译 provider。生产环境使用可配置的第三方 API，测试可以注入不触网的替身。
typedef TranslationProviderFactory = TranslationProvider Function(
  String apiKey,
);

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.controller,
    this.live,
    this.video,
    this.pickFile,
    this.pickBatchFiles,
    this.pickImportFiles,
    this.pickProjectFile,
    this.pickSubtitleFile,
    this.loadProjectFile,
    this.saveFile,
    this.autosaveStore,
    this.batchTranslationCache,
    this.batchQueueStore,
    this.performanceLogStore,
    this.mediaFileExists,
    this.settings,
    this.translationProviderFactory,
    this.translationProviderResolver,
    this.legacyStudio = false,
    this.appVersion,
    this.uiLanguage = UiLanguage.system,
    this.onUiLanguageChanged,
    this.library,
    this.download,
    this.pickCookiesFile,
  });

  final bool legacyStudio;
  final TranscribeController controller;

  /// 实时字幕。为 null 时不显示「实时字幕」页签（不需要麦克风的测试用）。
  final LiveController? live;

  /// 视频播放控制器。为 null 时不显示「视频播放」页签（测试用）。
  final VideoPlaybackController? video;

  /// 文件选择与保存。测试注入替身，默认走 `file_picker`。
  final PickFile? pickFile;
  final PickBatchFiles? pickBatchFiles;

  /// 媒体导入的多选通道（影视墙「导入」按钮用）；测试可注入替身，
  /// 默认走 `file_picker` 多选。
  final PickBatchFiles? pickImportFiles;
  final PickProjectFile? pickProjectFile;
  final PickSubtitleFile? pickSubtitleFile;
  final LoadProjectFile? loadProjectFile;
  final SaveFile? saveFile;

  /// 自动保存与恢复存储。生产环境使用应用支持目录，测试可注入内存实现。
  final ProjectAutosaveStore? autosaveStore;

  /// 翻译缓存。测试可注入临时目录；生产环境默认使用应用私有支持目录。
  final BatchTranslationCache? batchTranslationCache;

  /// 批量队列恢复存储。测试可注入内存或临时目录实现。
  final BatchQueueStore? batchQueueStore;

  /// 性能历史存储。测试可注入临时目录；生产环境默认使用应用支持目录。
  final PerformanceLogStore? performanceLogStore;

  final MediaFileExists? mediaFileExists;

  /// 设置存储。测试注入替身；生产环境由顶层应用复用同一个仓库。
  final AppSettingsRepository? settings;

  /// 应用版本号（由启动入口解析）。为空时自动查更新直接跳过。
  final String? appVersion;

  /// 界面语言与切换回调，由顶层应用下发到设置页。
  final UiLanguage uiLanguage;
  final ValueChanged<UiLanguage>? onUiLanguageChanged;

  /// 媒体资料库控制器（与下载入库共用）。为 null 时由 HomePage 自建。
  final LibraryController? library;

  /// 在线下载控制器。为 null 时由 HomePage 自建。
  final DownloadController? download;

  /// 在线下载用的 cookies 文件选择。测试注入替身，默认走 `file_picker`。
  final Future<String?> Function()? pickCookiesFile;

  final TranslationProviderFactory? translationProviderFactory;
  final Future<TranslationProvider?> Function()? translationProviderResolver;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final HomeWorkflowCoordinator _workflow;
  final HomeExportCoordinator _exporter = HomeExportCoordinator();
  final BackgroundTaskRegistry _backgroundTasks = BackgroundTaskRegistry();
  final AppMessageCenter _messageCenter = AppMessageCenter();
  TranscribeController? _folderWorker;
  FolderBatchController? _folderBatch;
  TranscribeController? _libraryWorker;

  /// 播放器手动识别用的独立 worker：不占主控制器的忙碌状态，也不用等导入队列。
  TranscribeController? _playerWorker;

  /// 正在后台手动识别的条目 id → 播放器状态文案；只对当前停留的条目显示。
  final Map<String, String> _playerTranscribing = <String, String>{};

  /// 导入后的自动识别 / 翻译流水线；识别 worker 懒建，随页面一起销毁。
  late final LibraryAutoTranscribeController _autoTranscribe =
      LibraryAutoTranscribeController(
        transcribe: _transcribeForLibrary,
        manualTranscribe: _transcribeForPlayer,
        prepareTranslation: _prepareAutoTranslation,
        cache: _batchTranslationCache,
      );

  /// 已经触发过影视墙刷新的自动任务条目 id（按条目去重，避免重复扫描）。
  final Set<String> _handledAutoTaskIds = <String>{};
  final Set<String> _recordedFolderFailures = <String>{};
  bool _translationDisclosureAccepted = false;
  bool _liveTranslationDisclosureAccepted = false;
  late final VideoPlaybackController _video =
      widget.video ??
      VideoPlaybackController(backend: const _StubVideoPlayerBackend());
  late final bool _ownsVideo = widget.video == null;
  late final PlayerSessionController _playerSession = PlayerSessionController(
    playback: _video,
    shouldFullscreenOnOpen: _shouldFullscreenOnOpen,
    onOpenLocalFile: _openFile,
    onBack: () {
      _video.pause();
      setState(() {
        _navSection = VimpoNavSection.allVideos;
      });
    },
    onTranslate: _translate,
    onExport: _exportFile,
    onSaveProject: _saveProject,
    onDiagnostics: _showPerformanceReport,
    onHistory: _showPerformanceHistory,
    onOpenRecentProject: _openRecentProject,
    onSettings: _openSettings,
    onRetranslateSegment: _retranslateSegment,
    onImportSubtitle: _importSubtitle,
    onEncodeHardSubtitles: _handleHardSubtitleEncode,
    onSaveClip: (LibraryClip clip) => unawaited(_saveActiveClip(clip)),
    onSuggestHighlights: _suggestHighlights,
    editor: _editor,
    pickEditorSourceFile: _pickFile,
    pickEditorExportPath: _pickEditorExportPath,
    onOpenNetworkStream: (String url) => unawaited(_openNetworkStream(url)),
    // 字幕样式接上设置：播放器里调好的样式在硬字幕导出时同一份生效。
    // 取仓库必须延迟到真正读/写时：getter 会现建 AppSettingsRepository，
    // build 期取它在没有平台实现的测试环境里会直接抛错。
    loadSubtitleStyle: () => _settingsRepository.loadSubtitleStyle(),
    onSubtitleStyleChanged: (SubtitleStyle style) {
      unawaited(_saveSubtitleStyleSafely(style));
    },
  );
  /// 封面与时长都靠本机 ffmpeg；移动端没有可用的 ffmpeg，退化成空实现
  /// （占位封面、时长 0）。资料库控制器与导入入库共用同一对实例。
  static bool get _hasLocalFfmpeg => !(Platform.isAndroid || Platform.isIOS);
  final CoverExtractor _coverExtractor = _hasLocalFfmpeg
      ? const FfmpegCoverExtractor()
      : const NoopCoverExtractor();
  final MediaDurationProbe _durationProbe = _hasLocalFfmpeg
      ? const FfmpegDurationProbe()
      : const NoopDurationProbe();
  late final LibraryController _library =
      widget.library ??
      LibraryController(
        coverExtractor: _coverExtractor,
        durationProbe: _durationProbe,
      );
  late final bool _ownsLibrary = widget.library == null;

  /// 在线下载复用同一个资料库控制器，下载完成直接入库。
  late final DownloadController _download =
      widget.download ??
      DownloadController(tools: ExternalToolManager(), library: _library);
  late final bool _ownsDownload = widget.download == null;
  VimpoNavSection _navSection = VimpoNavSection.allVideos;
  bool _showSidebar = true;

  /// 侧栏响应式收起：记录最近一次布局的宽窄与是否已校准。
  bool _lastSidebarWide = true;
  bool _sidebarSynced = false;

  /// 当前收起是不是自动发生的（窄窗口）。手动收起后置假，
  /// 回到宽窗口只恢复「非手动收起」的侧栏。
  bool _sidebarAutoCollapsed = false;
  String? _activeMediaPath;
  String? _activeMovieTitle;
  String? _activeItemDirectory;

  /// 当前媒体的影视库条目 id（联网补画面要写回来源）。直接打开的文件为 null。
  String? _activeItemId;

  /// 当前网络串流的来源记录：key 是喂给播放器的地址，切到别的媒体后自然失效。
  ({String mediaPath, RemoteSourceRef ref})? _streamSource;

  /// 已经为「联网补画面」触发过一次 yt-dlp 探测。
  bool _ytDlpProbeStarted = false;

  /// 多轨剪辑工程。桌面端用本机 ffmpeg 导出，移动端没有 ffmpeg 就退化成空实现。
  late final TimelineEditorController _editor = TimelineEditorController(
    exporter: Platform.isAndroid || Platform.isIOS
        ? const NoopTimelineExporter()
        : const FfmpegTimelineExporter(),
  );

  /// 导出成片叠加的文字水印。默认关闭，启动后从设置读取。
  WatermarkSettings _watermark = const WatermarkSettings();

  /// drawtext 要的字体文件路径；为空表示这个环境叠不了水印。
  String _watermarkFontFile = '';
  List<LibraryClip> _activeClips = <LibraryClip>[];
  List<MediaItemRecord> _scannedLibraryItems = <MediaItemRecord>[];

  /// 当前资料库目录。为空表示还没配置（没有注入 settings 的嵌入/测试场景），
  /// 此时导入只播放和识别、不落任何资料库文件；生产由 [_initLibrary] 从设置读取。
  String _currentLibraryPath = '';
  bool _encodingHardSubtitles = false;
  double? _hardSubtitleProgress;

  /// 窄窗口（<700）自动把侧栏收成图标导轨：条目（含设置入口）依然可达，
  /// 只是不再占 220 宽；回到宽窗口自动恢复。手动收起/展开后置
  /// [_sidebarAutoCollapsed] 为假，之后不再被自动逻辑覆盖。
  void _syncSidebarForWidth(double width) {
    final bool isWide = width >= 700;
    if (_sidebarSynced && isWide == _lastSidebarWide) return;
    _sidebarSynced = true;
    _lastSidebarWide = isWide;
    bool changed = false;
    if (!isWide && _showSidebar) {
      _showSidebar = false;
      _sidebarAutoCollapsed = true;
      changed = true;
    } else if (isWide && !_showSidebar && _sidebarAutoCollapsed) {
      _showSidebar = true;
      _sidebarAutoCollapsed = false;
      changed = true;
    }
    if (changed) {
      // 侧栏开关在本次布局前已构建，状态下一帧刷新。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  /// 手动收起 / 展开侧栏（图标导轨 <-> 完整）。
  void _toggleSidebar() {
    setState(() {
      _showSidebar = !_showSidebar;
      _sidebarAutoCollapsed = false;
    });
  }

  Future<void> _initLibrary() async {
    if (widget.settings != null) {
      try {
        final String path = await _settingsRepository.loadLibraryPath();
        if (!mounted) return;
        setState(() {
          _currentLibraryPath = path;
        });
      } catch (_) {}
    }
    await _scanLibrary();
    _syncLibraryController();
  }

  Future<void> _scanLibrary() async {
    final List<MediaItemRecord> scanned = await scanVimpoLibrary(_currentLibraryPath);
    if (!mounted) return;
    setState(() {
      _scannedLibraryItems = scanned;
    });
  }

  /// 启动后按设置自动查一次更新：只提示「发现新版本」，失败保持安静。
  ///
  /// 没拿到版本号时（测试或 PackageInfo 失败）直接跳过，避免测试里发网络请求。
  /// 已经自动进过全屏的媒体路径：同一个媒体从影视墙回到播放页时不再进第二次。
  String? _autoFullscreenedPath;

  /// 播放器问「这个媒体要不要自动进全屏」：看设置开关，且每个媒体只进一次。
  Future<bool> _shouldFullscreenOnOpen(String mediaPath) async {
    if (_autoFullscreenedPath == mediaPath) return false;
    bool enabled;
    try {
      enabled =
          (await _settingsRepository.loadVideoViewingSettings()).fullscreenOnOpen;
    } on Object {
      return false;
    }
    if (!enabled) return false;
    _autoFullscreenedPath = mediaPath;
    return true;
  }

  Future<void> _maybeAutoCheckUpdate() async {
    final AppVersion? current = AppVersion.tryParse(widget.appVersion ?? '');
    if (current == null) return;
    try {
      final AppSettingsRepository repository = _settingsRepository;
      if (!await repository.loadAutoCheckUpdate()) return;
      final String manifest =
          (await repository.loadUpdateManifestUrl()).trim();
      final UpdateCheckResult result = await UpdateChecker(
        manifestUrl: manifest.isEmpty ? kDefaultUpdateManifestUrl : manifest,
        currentVersion: current,
      ).check();
      if (!mounted) return;
      if (result is UpdateAvailable) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('发现新版本 ${result.release.version.label}'),
            action: SnackBarAction(
              label: '查看',
              onPressed: () {
                setState(
                  () => _navSection = VimpoNavSection.settings,
                );
              },
            ),
          ),
        );
      }
    } on Object {
      // 自动检查失败不打扰启动流程。
    }
  }

  AppSettingsRepository get _settingsRepository =>
      widget.settings ?? AppSettingsRepository();

  /// 保存视频页字幕样式；保存失败不打断播放（样式只是界面偏好）。
  Future<void> _saveSubtitleStyleSafely(SubtitleStyle style) async {
    try {
      await _settingsRepository.saveSubtitleStyle(style);
    } on Object {
      // 磁盘或权限问题不值得惊动用户，保留播放器里的当前样式。
    }
  }
  BatchTranslationCache get _batchTranslationCache =>
      widget.batchTranslationCache ?? const BatchTranslationCache();

  @override
  void initState() {
    super.initState();
    unawaited(_loadWatermark());
    _workflow = HomeWorkflowCoordinator(
      controller: widget.controller,
      live: widget.live,
      settings: widget.settings,
      autosave: widget.autosaveStore ?? const FileProjectAutosaveStore(),
      batchQueue: widget.batchQueueStore ?? const BatchQueueStore(),
      performanceLog: widget.performanceLogStore ?? PerformanceLogStore(),
      onError: _showWorkflowError,
    )..init();
    _autoTranscribe.addListener(_onAutoTranscribeChanged);
    // build 之后再查模型，避免在 initState 里同步 notifyListeners。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.refreshModel();
      unawaited(_workflow.loadRecentProjects());
      unawaited(
        _workflow.loadRecovery(
          onProjectRecovery: _showProjectRecoveryPrompt,
          onBatchRecovery: _showBatchRecoveryPrompt,
        ),
      );
      unawaited(_initLibrary());
      unawaited(_maybeAutoCheckUpdate());
    });
  }

  void _showWorkflowError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool?> _showBatchRecoveryPrompt(
    BatchQueueSnapshot snapshot,
    int pendingCount,
  ) {
    if (!mounted) return Future<bool?>.value();
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('发现未完成的批量任务'),
        content: Text('检测到上次退出前仍有 $pendingCount 个批量条目未完成，是否恢复任务？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('放弃任务'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('恢复任务'),
          ),
        ],
      ),
    );
  }

  Future<bool?> _showProjectRecoveryPrompt(VsasrProject project) async {
    if (!mounted) return null;
    final String mediaName = project.mediaPath == null
        ? '未关联媒体文件'
        : p.basename(project.mediaPath!);
    final bool? recover = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('发现未完成的项目'),
        content: Text('检测到上次退出前的自动保存快照（媒体：$mediaName）。\n是否恢复字幕和译文？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('放弃恢复'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('恢复项目'),
          ),
        ],
      ),
    );
    if (!mounted || recover != true) return recover;
    try {
      await widget.controller.loadProject(project);
      await _checkProjectMedia();
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已恢复上次自动保存的项目')));
      return true;
    } on Object catch (error) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('恢复项目失败：$error')));
      return null;
    }
  }

  Future<String?> _pickFile() async {
    final PickFile? injected = widget.pickFile;
    if (injected != null) return injected();
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: '选择音频或视频',
      type: FileType.custom,
      allowedExtensions: kSupportedAudioExtensions,
    );
    return picked?.path;
  }

  Future<List<String>> _pickBatchFiles() async {
    final PickBatchFiles? injected = widget.pickBatchFiles;
    if (injected != null) return injected();
    final List<PlatformFile> picked = await FilePicker.pickFiles(
      dialogTitle: '选择多个音频或视频文件',
      type: FileType.custom,
      allowedExtensions: kSupportedAudioExtensions,
    );
    if (picked.any((PlatformFile file) => file.path == null)) {
      throw const FormatException('批量转写需要可访问的本地文件路径，请逐个选择或先将文件保存到本机');
    }
    return picked
        .map((PlatformFile file) => file.path)
        .whereType<String>()
        .toList(growable: false);
  }

  Future<void> _openBatch() async {
    await _video.pause();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => BatchPage(
          controller: _workflow.batch,
          pickFiles: _pickBatchFiles,
          onOpenFolder: _openFolderBatch,
          onTranslate: _translateBatch,
          onExport: _exportBatch,
          onDiagnostics: _showBatchPerformanceReport,
        ),
      ),
    );
  }

  Future<void> _openBackgroundTaskCenter() => showDialog<void>(
    context: context,
    builder: (BuildContext context) => BackgroundTaskCenterDialog(
      controller: widget.controller,
      batch: _workflow.batch,
      live: widget.live,
      registry: _backgroundTasks,
      onOpenBatch: _openBatch,
    ),
  );

  Future<void> _openFolderBatch() async {
    if (widget.controller.busy || _workflow.batch.running) return;
    await _video.pause();
    if (!mounted) return;
    final FolderBatchController folder = await _ensureFolderBatch();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FolderBatchPage(
          controller: folder,
          pickDirectory: () =>
              FilePicker.getDirectoryPath(dialogTitle: '选择要顺序处理的文件夹'),
          pickOutputDirectory: () =>
              FilePicker.getDirectoryPath(dialogTitle: '选择字幕输出文件夹'),
        ),
      ),
    );
    await folder.flush();
  }

  Future<FolderBatchController> _ensureFolderBatch() async {
    final FolderBatchController? existing = _folderBatch;
    if (existing != null) return existing;
    final TranscribeController worker = TranscribeController(
      config: widget.controller.config,
      offlineMode: widget.controller.offlineMode,
      scheduler: widget.controller.scheduler,
      workerPool: widget.controller.workerPool,
      launch: widget.controller.launch,
      // 与主控制器共用同一个全局上报入口。
      telemetry: telemetry,
    );
    final FolderBatchController folder = FolderBatchController(
      store: const FolderBatchStore(),
      initialLanguage: widget.controller.config.language,
      transcribeWithLanguage: (path, language) async {
        worker.setOfflineMode(widget.controller.offlineMode);
        await worker.applyConfig(
          widget.controller.config.copyWith(language: language),
          markProjectChange: false,
        );
        final output = await worker.transcribeFile(path);
        if (output == null) throw StateError(worker.errorText ?? '未得到识别结果');
        return output.result;
      },
      cancelCurrent: worker.cancelCurrentTask,
      prepareTranslation: () async {
        final settings = await _settingsRepository.loadTranslationApiSettings();
        if (!mounted) return null;
        if (!_translationDisclosureAccepted) {
          final accepted = await confirmThirdPartyTranslation(context);
          if (!accepted || !mounted) return null;
          _translationDisclosureAccepted = true;
        }
        final provider = await _createBatchTranslationProvider(settings);
        return (
          provider: provider,
          targetLanguage: settings.targetLanguage,
          contextWindowSize: settings.contextWindowSize,
        );
      },
    );
    _folderWorker = worker;
    _folderBatch = folder;
    folder.addListener(_syncFolderTask);
    try {
      await folder.restore();
      if (mounted) _syncFolderTask();
      return folder;
    } on Object {
      folder.removeListener(_syncFolderTask);
      folder.dispose();
      await worker.shutdown();
      worker.dispose();
      _folderBatch = null;
      _folderWorker = null;
      rethrow;
    }
  }

  void _syncFolderTask() {
    final FolderBatchController? folder = _folderBatch;
    if (folder == null) return;
    final List<FolderItem> items = folder.items;
    final FolderItem? current = items
        .where(
          (FolderItem item) =>
              item.status == FolderItemStatus.transcribing ||
              item.status == FolderItemStatus.translating,
        )
        .firstOrNull;
    final int completed = items
        .where(
          (FolderItem item) =>
              item.status == FolderItemStatus.completed ||
              item.status == FolderItemStatus.skipped,
        )
        .length;
    final int failed = items
        .where((FolderItem item) => item.status == FolderItemStatus.failed)
        .length;
    final Iterable<FolderItem> failedItems = items.where(
      (FolderItem item) => item.status == FolderItemStatus.failed,
    );
    final Set<String> failedPaths = failedItems
        .map((FolderItem item) => item.path)
        .toSet();
    _recordedFolderFailures.retainAll(failedPaths);
    for (final FolderItem item in failedItems) {
      if (_recordedFolderFailures.add(item.path)) {
        _backgroundTasks.recordFailure(
          title: '文件夹自动处理',
          message: '文件处理失败',
          filePath: item.path,
        );
      }
    }
    final bool visible =
        folder.loading || folder.running || folder.paused || folder.hasPending;
    if (!visible) {
      _backgroundTasks.remove('folderBatch');
      return;
    }
    final String state = folder.loading
        ? '正在扫描'
        : current?.status == FolderItemStatus.translating
        ? '正在翻译'
        : folder.running
        ? '正在识别'
        : folder.paused
        ? '已暂停'
        : '等待开始';
    _backgroundTasks.upsert(
      RegisteredBackgroundTask(
        id: 'folderBatch',
        title: '文件夹自动处理',
        detail: <String>[
          '$state · 已处理 $completed/${items.length}',
          if (current != null) p.basename(current.path),
          if (failed > 0) '$failed 个失败条目',
        ].join('\n'),
        icon: current?.status == FolderItemStatus.translating
            ? Icons.translate
            : Icons.folder_copy_outlined,
        indeterminate: folder.loading || folder.running,
        actions: <BackgroundTaskAction>[
          if (folder.running)
            BackgroundTaskAction(
              label: '完成当前项后暂停',
              icon: Icons.pause,
              onPressed: () async => folder.stopAfterCurrent(),
            ),
          if (folder.running)
            BackgroundTaskAction(
              label: '立即暂停',
              icon: Icons.stop_circle_outlined,
              onPressed: folder.cancelNow,
            ),
        ],
      ),
    );
  }

  Future<TranslationProvider> _createBatchTranslationProvider(
    TranslationApiSettings settings,
  ) async {
    final resolver = widget.translationProviderResolver;
    if (resolver != null) {
      final provider = await resolver();
      if (provider == null) throw StateError('请先在设置中配置可用的第三方翻译服务');
      return provider;
    }
    final key = await _settingsRepository.translationSecrets.readApiKey();
    if (key == null) throw StateError('请先在设置中保存第三方翻译 API Key');
    return widget.translationProviderFactory?.call(key) ??
        ApiTranslationProvider.fromSettings(apiKey: key, settings: settings);
  }

  Future<String?> _saveFile(
    String fileName,
    String content, {
    String dialogTitle = '导出字幕',
  }) async {
    final SaveFile? injected = widget.saveFile;
    if (injected != null) return injected(fileName, content);
    // file_picker 12 的 saveFile 自己落盘（Android SAF、macOS sandbox 都由它处理），
    // 因此这里交出字节而不是路径。
    final Uri? saved = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(content)),
      mimeType: fileName.endsWith('.json') ? 'application/json' : 'text/plain',
    );
    if (saved == null) return null;
    return saved.isScheme('file') ? saved.toFilePath() : saved.toString();
  }

  /// 读设置里的水印配置并解析可用字体。读失败保持默认（关闭）。
  Future<void> _loadWatermark() async {
    try {
      final WatermarkSettings settings =
          await _settingsRepository.loadWatermarkSettings();
      final String? fontFile = await resolveWatermarkFontFile(settings);
      if (!mounted) return;
      setState(() {
        _watermark = settings;
        _watermarkFontFile = fontFile ?? '';
      });
    } on Object {
      // 读失败就保持默认（关闭），不打扰用户。
    }
  }

  /// 播一个网络地址：媒体直链（mp4 / m3u8 等）直接喂播放器，
  /// 网页地址（B 站、YouTube 之类）先用 yt-dlp 解析出直链再播。
  ///
  /// 网络串流没有本地文件：不建条目目录、不写片段、也不启动识别。
  /// 旧的识别结果要清掉，否则上一部片子的字幕会压在这条流上。
  Future<void> _openNetworkStream(String url) async {
    final String pageUrl = url.trim();
    if (pageUrl.isEmpty) return;
    // 正在跑的识别/翻译先取消并阻止迟到结果写回，再清空旧字幕——
    // 否则上一部片子的字会压在这条流上。
    unawaited(widget.controller.cancelCurrentTask());
    widget.controller.clearResult();

    String mediaUrl = pageUrl;
    RemoteSourceRef? remote;
    if (!looksLikeDirectMediaUrl(pageUrl)) {
      final String? ytDlp = await _ensureYtDlpPath();
      if (!mounted) return;
      if (ytDlp == null) {
        // 没有 yt-dlp 就按原样交给播放器碰碰运气，但要把原因说清楚。
        _showWorkflowError(
          '未找到 yt-dlp，网页地址可能无法直接播放；可在「下载」页部署组件后重试',
        );
      } else {
        try {
          remote = await DirectUrlResolver(executable: ytDlp).resolve(
            RemoteSourceRef(pageUrl: pageUrl),
            options: await _downloadOptionsFromSettings(),
          );
          mediaUrl = remote.directUrl ?? pageUrl;
        } on Object catch (error) {
          if (!mounted) return;
          _showWorkflowError('解析在线视频地址失败：$error');
          return;
        }
      }
    }
    if (!mounted) return;

    await _video.open(mediaUrl);
    if (!mounted) return;
    final String? openError = _video.errorText;
    if (openError != null) {
      // open() 不抛异常，失败只写进 errorText；不提示的话界面就一声不响地停在旧画面。
      _showWorkflowError(openError);
      return;
    }
    final ({String mediaPath, RemoteSourceRef ref})? stream =
        remote == null ? null : (mediaPath: mediaUrl, ref: remote);
    setState(() {
      _activeMediaPath = mediaUrl;
      _activeMovieTitle = mediaSourceLabel(pageUrl);
      _activeItemDirectory = null;
      _activeItemId = null;
      _activeClips = <LibraryClip>[];
      _streamSource = stream;
      _navSection = VimpoNavSection.nowPlaying;
    });
  }

  /// 当前播放的网络串流的来源记录；切到别的媒体后为空。
  RemoteSourceRef? get _activeStreamSource {
    final ({String mediaPath, RemoteSourceRef ref})? stream = _streamSource;
    if (stream == null || stream.mediaPath != _activeMediaPath) return null;
    return stream.ref;
  }

  /// 播放器重新解析了直链（过期补画面）：跟着记下来，下次过期判定才准。
  void _updateStreamSource(RemoteSourceRef ref) {
    final String? mediaPath = _activeMediaPath;
    if (mediaPath == null || _activeItemId != null) return;
    setState(() => _streamSource = (mediaPath: mediaPath, ref: ref));
  }

  /// 网络流 / 下载用的选项：只带设置页里保存的登录信息，其余默认。
  Future<DownloadOptions> _downloadOptionsFromSettings() async {
    try {
      final DownloadCookieOptions cookies =
          await _settingsRepository.loadDownloadCookieOptions();
      return cookies.applyTo(const DownloadOptions());
    } on Object {
      return const DownloadOptions();
    }
  }

  /// 拿到可用的 yt-dlp 路径；没解析过或上次没找到就再探测一次，找不到返回 null。
  Future<String?> _ensureYtDlpPath() async {
    final ToolResolution? known = _download.ytDlp;
    if (known != null && known.available) return known.path;
    final ToolResolution fresh = await _download.checkTools();
    return fresh.available ? fresh.path : null;
  }

  /// 后台把 yt-dlp 找出来并刷新界面：播放器的「联网补画面」按钮靠它拿到工具路径，
  /// 否则要先进过一次下载页才会亮。
  void _ensureYtDlpResolved() {
    if (_ytDlpProbeStarted || (_download.ytDlp?.available ?? false)) return;
    _ytDlpProbeStarted = true;
    unawaited(
      _download.checkTools().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  /// 剪辑导出时问目标路径。file_picker 12 会先写 0 字节占位文件，
  /// 真正的成片由 ffmpeg 覆盖写（导出器带 -y）。
  Future<String?> _pickEditorExportPath(String suggestedName) async {
    if (Platform.isIOS) return null;
    final Uri? saved = await FilePicker.saveFile(
      dialogTitle: '选择剪辑成片输出路径',
      fileName: suggestedName,
      bytes: Uint8List(0),
      mimeType: 'video/mp4',
    );
    if (saved == null) return null;
    if (!saved.isScheme('file') &&
        !(Platform.isAndroid && saved.isScheme('content'))) {
      _showWorkflowError('当前平台只能把成片保存到本地文件路径');
      return null;
    }
    return saved.isScheme('file') ? saved.toFilePath() : saved.toString();
  }

  /// 要导入的媒体文件（可多选）：优先用注入替身，其次单文件替身，
  /// 都没有时走 `file_picker` 多选。
  Future<List<String>> _pickImportFiles() async {
    final PickBatchFiles? injected = widget.pickImportFiles;
    if (injected != null) return injected();
    final PickFile? single = widget.pickFile;
    if (single != null) {
      final String? path = await single();
      return path == null ? const <String>[] : <String>[path];
    }
    final List<PlatformFile> picked = await FilePicker.pickFiles(
      dialogTitle: '选择要导入的音频或视频（可多选）',
      type: FileType.custom,
      allowedExtensions: kSupportedAudioExtensions,
    );
    final List<String?> rawPaths = picked
        .map((PlatformFile file) => file.path)
        .toList(growable: false);
    if (rawPaths.any((String? path) => path == null)) {
      throw const FormatException(
        '导入需要可访问的本地文件路径，请逐个选择或先将文件保存到本机',
      );
    }
    return rawPaths.whereType<String>().toList(growable: false);
  }

  Future<void> _openFile() async {
    if (widget.legacyStudio) {
      // 旧版工作室只做「选文件 → 识别」，不进影视库。
      final String? path = await _pickFile();
      if (path == null) return;
      await widget.controller.transcribeFile(path);
      return;
    }

    List<String> paths;
    try {
      paths = await _pickImportFiles();
    } on FormatException catch (error) {
      _showWorkflowError(error.message);
      return;
    } on Object catch (error) {
      _showWorkflowError('打开文件选择器失败：$error');
      return;
    }
    if (paths.isEmpty || !mounted) return;
    await _importPaths(paths);
  }

  /// 把本地文件拖进影视墙：按支持的格式筛一遍，再走与选文件相同的导入流程。
  Future<void> _handleDropMedia(List<String> paths) async {
    if (widget.legacyStudio) return;
    final List<String> accepted = <String>[];
    int skipped = 0;
    for (final String path in paths) {
      final String ext = p.extension(path).toLowerCase().replaceFirst('.', '');
      if (ext.isNotEmpty && kSupportedAudioExtensions.contains(ext)) {
        accepted.add(path);
      } else {
        skipped++;
      }
    }
    if (!mounted) return;
    if (skipped > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已忽略 $skipped 个不支持的文件，只导入音频和视频')),
      );
    }
    if (accepted.isEmpty) return;
    await _importPaths(accepted);
  }

  /// 选好或拖入的路径统一从这里入库：先问导入方式，再逐个登记。
  Future<void> _importPaths(List<String> paths) async {
    MediaImportStrategy strategy = MediaImportStrategy.link;
    bool autoOpen = true;
    bool autoTranscribe = true;
    bool autoTranslate = true;

    if (widget.pickFile == null && widget.pickImportFiles == null) {
      if (!mounted) return;
      final MediaImportChoice? choice = await showDialog<MediaImportChoice>(
        context: context,
        builder: (BuildContext ctx) => MediaImportDialog(videoPaths: paths),
      );
      if (choice == null || !mounted) return;
      strategy = choice.strategy;
      autoOpen = choice.autoOpen;
      autoTranscribe = choice.autoTranscribe;
      autoTranslate = choice.autoTranslate;
    }

    int imported = 0;
    for (final String path in paths) {
      if (!mounted) return;
      try {
        final bool ok = await _importOne(
          path,
          strategy: strategy,
          // 立即打开只在单文件导入时生效；批量导入一律后台识别。
          autoOpen: autoOpen && paths.length == 1,
          autoTranscribe: autoTranscribe,
          autoTranslate: autoTranslate,
        );
        if (ok) imported++;
      } on Object catch (error) {
        _showWorkflowError('导入《${p.basename(path)}》失败：$error');
      }
    }

    if (!mounted || imported == 0) return;
    if (paths.length > 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            autoTranscribe
                ? '已导入 $imported 部影片，正在后台自动识别字幕'
                : '已导入 $imported 部影片至当前影视库',
          ),
        ),
      );
    } else if (!autoOpen) {
      final String title = paths.first.split('/').last.split('\\').last;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            autoTranscribe ? '已导入《$title》，正在后台自动识别字幕' : '已导入《$title》至当前影视库',
          ),
        ),
      );
    }
  }

  /// 导入单个文件：登记条目（可选复制），按需立即打开并识别，
  /// 或交给后台自动流水线识别。返回是否已受理。
  Future<bool> _importOne(
    String path, {
    required MediaImportStrategy strategy,
    required bool autoOpen,
    required bool autoTranscribe,
    required bool autoTranslate,
  }) async {
    final String id = LibraryItem.newId('$path@${DateTime.now().microsecondsSinceEpoch}');
    final String title = path.split('/').last.split('\\').last;
    final String shortId = LibraryItem.shortId(id).toUpperCase();
    final String folderName = '$title [$shortId]';
    if (_currentLibraryPath.trim().isEmpty) {
      _currentLibraryPath = AppSettingsRepository.defaultLibraryPath();
    }
    final Directory? itemDir = _currentLibraryPath.isEmpty
        ? null
        : Directory(p.join(_currentLibraryPath, folderName));

    String targetVideoPath = path;
    if (strategy == MediaImportStrategy.copy && itemDir != null) {
      final String ext = p.extension(path).isEmpty ? '.mp4' : p.extension(path);
      final String destPath = p.join(itemDir.path, '$title$ext');
      try {
        await itemDir.create(recursive: true);
        // 异步拷贝：大视频用 copySync 会把 UI isolate 卡死到拷完为止。
        await File(path).copy(destPath);
        targetVideoPath = destPath;
      } catch (error) {
        // 复制失败不阻断导入：回退成引用原文件，但要让用户知道，
        // 否则用户按「已复制」的预期删掉源文件后条目会失效。
        targetVideoPath = path;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('《$title》复制到影视库失败（$error），已改为引用原文件'),
            ),
          );
        }
      }
    }
    if (!mounted) return false;

    // 异步建立影视库元数据与抽取封面，不阻塞识别流水线。
    final Future<void>? itemWrite = itemDir == null
        ? null
        : _writeImportedItem(
            itemDir: itemDir,
            item: LibraryItem(
              id: id,
              title: title,
              coverFile: 'cover.jpg',
              createdAt: DateTime.now().toUtc(),
              linkedVideo: targetVideoPath,
              folderName: folderName,
            ),
          );

    if (autoOpen) {
      unawaited(_video.open(targetVideoPath));
      setState(() {
        _activeMediaPath = targetVideoPath;
        _activeMovieTitle = title;
        _activeItemDirectory = itemDir?.path;
        _activeItemId = itemDir == null ? null : id;
        _activeClips = <LibraryClip>[];
        _navSection = VimpoNavSection.nowPlaying;
      });
      if (autoTranscribe) {
        unawaited(
          _transcribeImportedForeground(
            videoPath: targetVideoPath,
            itemId: id,
            itemDirectory: itemDir?.path,
            title: title,
            translate: autoTranslate,
            itemWrite: itemWrite,
          ),
        );
      }
      return true;
    }

    if (autoTranscribe && itemDir != null) {
      unawaited(
        _enqueueAutoTranscribe(
          itemId: id,
          itemDirectory: itemDir.path,
          videoPath: targetVideoPath,
          title: title,
          translate: autoTranslate,
          itemWrite: itemWrite,
        ),
      );
    }
    return true;
  }

  /// 等条目元数据先落盘，再交给后台流水线，避免写回字幕时读不到 item.json。
  Future<void> _enqueueAutoTranscribe({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    required bool translate,
    Future<void>? itemWrite,
  }) async {
    if (itemWrite != null) await itemWrite;
    if (!mounted) return;
    _autoTranscribe.enqueue(
      itemId: itemId,
      itemDirectory: itemDirectory,
      videoPath: videoPath,
      title: title,
      translate: translate,
    );
  }

  /// 导入后立即打开的路径：识别仍由主控制器前台完成（播放器逐步上屏），
  /// 完成后把字幕补写进影视库条目，并按需翻译成中文。
  Future<void> _transcribeImportedForeground({
    required String videoPath,
    required String itemId,
    required String? itemDirectory,
    required String title,
    required bool translate,
    Future<void>? itemWrite,
  }) async {
    final ({TranscriptionResult result, PerformanceReport report})? output =
        await widget.controller.transcribeFile(videoPath);
    final String? directory = itemDirectory;
    if (output == null || directory == null) return;
    if (itemWrite != null) await itemWrite;
    if (!mounted) return;
    // 完成提示由本方法统一弹出；预登记避免流水线终态监听再弹一条重复的。
    _handledAutoTaskIds.add(itemId);
    final ({bool ok, bool translated, String? message}) saved =
        await _autoTranscribe.saveRecognized(
          itemId: itemId,
          itemDirectory: directory,
          videoPath: videoPath,
          title: title,
          result: output.result,
          translate: translate,
        );
    if (!mounted) return;
    final String message = !saved.ok
        ? '《$title》识别完成，但字幕写入影视库失败'
        : saved.translated
        ? '《$title》字幕已识别并翻译为中文，已写入影视库'
        : saved.message == null
        ? '《$title》字幕已识别并写入影视库'
        : '《$title》字幕已写入影视库；${saved.message}';
    _messageCenter.push(
      title: saved.ok ? '任务完成 · $title' : '写入失败 · $title',
      body: message,
      level: saved.ok
          ? (saved.message != null
                ? AppMessageLevel.warning
                : AppMessageLevel.success)
          : AppMessageLevel.error,
    );
  }

  /// 后台让路重试的总预算：前台转写可能持续十几分钟，等它结束再接手；
  /// 超过预算仍在被抢占，基本是卡死而不是短暂占用，判失败。
  static const Duration _backgroundRetryBudget = Duration(minutes: 30);

  /// 让路重试的间隔：3 秒起指数退避，封顶 5 分钟。
  static Duration _backgroundRetryDelay(int attempt) {
    final int exponent = attempt < 0 ? 0 : (attempt > 7 ? 7 : attempt);
    final int seconds = 3 << exponent;
    return Duration(seconds: seconds > 300 ? 300 : seconds);
  }

  /// 导入流水线的识别通道：后台优先级，排在实时字幕与用户任务之后。
  Future<TranscriptionResult> _transcribeForLibrary(
    String path, {
    void Function(TranscriptionResult result)? onUpdate,
    bool Function()? isCancelled,
  }) => _transcribeInBackground(
    path,
    worker: _ensureLibraryWorker(),
    priority: TranscriptionTaskPriority.backgroundCache,
    onUpdate: onUpdate,
    isCancelled: isCancelled,
  );

  /// 播放器手动识别的通道：用户任务优先级、独立 worker，不用等导入队列，
  /// 也不占主控制器的结果与忙碌状态。
  Future<TranscriptionResult> _transcribeForPlayer(
    String path, {
    void Function(TranscriptionResult result)? onUpdate,
    bool Function()? isCancelled,
  }) => _transcribeInBackground(
    path,
    worker: _ensurePlayerWorker(),
    priority: TranscriptionTaskPriority.userTask,
    onUpdate: onUpdate,
    isCancelled: isCancelled,
  );

  /// 后台识别通道的公共部分：用独立 worker（不占主界面的结果与忙碌状态）；
  /// 被更高优先级任务抢占、或该 worker 正被上一个后台任务占着时让路后重试。
  Future<TranscriptionResult> _transcribeInBackground(
    String path, {
    required TranscribeController worker,
    required TranscriptionTaskPriority priority,
    void Function(TranscriptionResult result)? onUpdate,
    bool Function()? isCancelled,
  }) async {
    worker.setOfflineMode(widget.controller.offlineMode);
    await worker.applyConfig(widget.controller.config, markProjectChange: false);
    Duration retryBudget = _backgroundRetryBudget;
    // 预算内睡掉退避间隔返回 true；预算耗尽返回 false（调用方 rethrow）。
    Future<bool> waitBeforeRetry(int attempt) async {
      final Duration delay = _backgroundRetryDelay(attempt);
      if (retryBudget < delay) return false;
      retryBudget -= delay;
      await Future<void>.delayed(delay);
      return true;
    }
    for (int attempt = 0; ; attempt++) {
      if (isCancelled?.call() ?? false) {
        throw StateError('后台识别已取消');
      }
      try {
        return await worker.transcribeVideoStream(
          path,
          taskPriority: priority,
          onUpdate: onUpdate,
          isCancelled: isCancelled,
        );
      } on TranscriptionTaskPreempted {
        if ((isCancelled?.call() ?? false) || !await waitBeforeRetry(attempt)) {
          rethrow;
        }
      } on StateError catch (error) {
        // 只对「worker 正被别的任务占用」让路重试；解码类真错误立即失败。
        if (!error.message.contains('当前正在处理另一个文件')) rethrow;
        if ((isCancelled?.call() ?? false) || !await waitBeforeRetry(attempt)) {
          rethrow;
        }
      }
    }
  }

  TranscribeController _ensureLibraryWorker() =>
      _libraryWorker ??= _newBackgroundWorker();

  TranscribeController _ensurePlayerWorker() =>
      _playerWorker ??= _newBackgroundWorker();

  /// 后台识别用的轻量控制器：与主控制器共用调度器与 worker 池。
  TranscribeController _newBackgroundWorker() => TranscribeController(
    decoder: widget.controller.decoder,
    config: widget.controller.config,
    offlineMode: widget.controller.offlineMode,
    scheduler: widget.controller.scheduler,
    workerPool: widget.controller.workerPool,
    launch: widget.controller.launch,
    // 与主控制器共用同一个全局上报入口。
    telemetry: telemetry,
  );

  /// 导入后自动翻译的 provider 装配；未配置服务或读密钥失败时返回 null（跳过翻译）。
  Future<LibraryAutoTranslationConfig?> _prepareAutoTranslation() async {
    try {
      final TranslationApiSettings settings =
          await _settingsRepository.loadTranslationApiSettings();
      final TranslationProvider provider =
          await _createBatchTranslationProvider(settings);
      return LibraryAutoTranslationConfig(
        provider: provider,
        targetLanguage: isChineseLanguageCode(settings.targetLanguage)
            ? settings.targetLanguage.trim()
            : 'zh-CN',
        providerScope: _batchProviderScope(settings),
        contextWindowSize: settings.contextWindowSize,
      );
    } on Object {
      return null;
    }
  }

  /// 流水线任务进入终态时刷新影视墙并提示结果（每条只处理一次）。
  void _onAutoTranscribeChanged() {
    bool needsRescan = false;
    for (final LibraryAutoTask task in _autoTranscribe.tasks) {
      if (!task.isTerminal) continue;
      needsRescan = true;
      if (!_handledAutoTaskIds.add(task.itemId)) continue;
      if (!mounted) continue;
      if (task.phase == LibraryAutoPhase.failed) {
        _backgroundTasks.recordFailure(
          title: '导入自动识别',
          message: '《${task.title}》自动识别失败',
          filePath: task.videoPath,
        );
      } else if (task.translated) {
        _messageCenter.push(
          title: '任务完成 · ${task.title}',
          body: '《${task.title}》字幕已识别并翻译为中文',
          level: AppMessageLevel.success,
        );
      } else if (task.note != null) {
        _messageCenter.push(
          title: '任务提示 · ${task.title}',
          body: '《${task.title}》：${task.note}',
          level: AppMessageLevel.warning,
        );
      } else {
        _messageCenter.push(
          title: '任务完成 · ${task.title}',
          body: '《${task.title}》字幕已识别并写入影视库',
          level: AppMessageLevel.success,
        );
      }
    }
    if (needsRescan && mounted) {
      unawaited(_scanLibrary());
    }
  }

  /// 把导入后自动识别 / 翻译的进度合并进影视墙卡片状态。
  List<MediaItemRecord> _mergeAutoTranscribeProgress(
    List<MediaItemRecord> items,
  ) {
    final List<LibraryAutoTask> tasks = _autoTranscribe.tasks;
    if (tasks.isEmpty) return items;
    return items.map((MediaItemRecord item) {
      final LibraryAutoTask? task = _autoTranscribe.taskFor(item.id);
      if (task == null || task.isTerminal) return item;
      final MediaTaskPhase phase = switch (task.phase) {
        LibraryAutoPhase.queued => MediaTaskPhase.queued,
        LibraryAutoPhase.transcribing => MediaTaskPhase.transcribing,
        LibraryAutoPhase.translating => MediaTaskPhase.translating,
        LibraryAutoPhase.completed || LibraryAutoPhase.failed =>
          MediaTaskPhase.completed,
      };
      return item.copyWith(taskPhase: phase, progress: task.progress ?? 0);
    }).toList(growable: false);
  }

  /// 把导入的条目写进资料库：缺 library.json 时先建库；探一次时长后 item.json 走
  /// [MediaLibraryStore.saveItemAt] 原子写入，结构与 [LibraryItem.toJson] 一致，
  /// 不再手写一份字段不全的 JSON；最后抽封面、刷新影视墙。
  Future<void> _writeImportedItem({
    required Directory itemDir,
    required LibraryItem item,
  }) async {
    try {
      final Directory libDir = Directory(_currentLibraryPath);
      if (!await libDir.exists()) {
        await const MediaLibraryStore().create(
          _currentLibraryPath,
          title: p.basenameWithoutExtension(_currentLibraryPath),
        );
      }
      // 时长写进 item.json 影视墙卡片才有得显示；探测不到（没有 ffmpeg）保持 0。
      final String videoPath = item.linkedVideo!;
      final Duration? duration = await _durationProbe.probe(videoPath);
      await const MediaLibraryStore().saveItemAt(
        itemDir.path,
        duration == null ? item : item.copyWith(duration: duration),
      );
      try {
        await _coverExtractor.extractCover(
          videoPath: videoPath,
          outputDirectory: itemDir.path,
          seekTo: coverSeekFor(duration, preferred: const Duration(seconds: 5)),
        );
      } catch (_) {
        // 没有 ffmpeg 也不影响入库，只是没封面。
      }
      await _scanLibrary();
    } on Object catch (error) {
      if (mounted) {
        _showWorkflowError('写入影视库失败：$error');
      }
    }
  }

  Future<void> _handleCreateLibrary() async {
    final result = await showDialog<({String name, String location, String targetPath})>(
      context: context,
      builder: (BuildContext ctx) => CreateLibraryDialog(
        initialLocation: Directory(_currentLibraryPath).existsSync()
            ? Directory(_currentLibraryPath).parent.path
            : null,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await const MediaLibraryStore().create(result.targetPath, title: result.name);
      await _settingsRepository.saveLibraryPath(result.targetPath);
      if (!mounted) return;
      setState(() {
        _currentLibraryPath = result.targetPath;
      });
      await _scanLibrary();
      _syncLibraryController();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已成功创建影视库：${result.name}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('创建影视库失败：$e')),
        );
      }
    }
  }

  Future<void> _handleSwitchLibrary() async {
    final String? pickedDir = await FilePicker.getDirectoryPath(
      dialogTitle: '选择影视库文件夹 (.vimpo / .vlib)',
    );
    if (pickedDir == null || !mounted) return;

    final File manifest = File(p.join(pickedDir, 'library.json'));
    if (!await manifest.exists()) {
      if (!mounted) return;
      final bool? init = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          title: Text('初始化影视库？', style: TextStyle(color: StudioColors.textPrimary, fontSize: 14)),
          content: Text(
            '目录“${p.basename(pickedDir)}”中未发现 library.json。\n是否在此目录中初始化为新影视库？',
            style: TextStyle(color: StudioColors.warmTextTertiary, fontSize: 12),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: StudioColors.primary),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('初始化并打开'),
            ),
          ],
        ),
      );
      if (init != true || !mounted) return;
      try {
        await const MediaLibraryStore().create(pickedDir, title: p.basename(pickedDir));
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('初始化影视库失败：$e')),
          );
        }
        return;
      }
    }

    await _settingsRepository.saveLibraryPath(pickedDir);
    if (!mounted) return;
    setState(() {
      _currentLibraryPath = pickedDir;
    });
    await _scanLibrary();
    _syncLibraryController();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已切换至影视库：${p.basename(pickedDir)}')),
      );
    }
  }

  Future<PickedProjectFile?> _pickProjectFile() async {
    final PickProjectFile? injected = widget.pickProjectFile;
    if (injected != null) return injected();
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: '打开 VoiceSmallASR 项目',
      type: FileType.custom,
      allowedExtensions: <String>['json'],
    );
    if (picked == null) return null;
    final String? path = picked.path;
    return PickedProjectFile(
      name: picked.name,
      path: path,
      bytes: path == null ? await picked.readAsBytes() : null,
    );
  }

  Future<SubtitleFileData?> _pickSubtitleFile() async {
    final PickSubtitleFile? injected = widget.pickSubtitleFile;
    if (injected != null) return injected();
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: '导入字幕',
      type: FileType.custom,
      allowedExtensions: kSubtitleImportFormats,
    );
    if (picked == null) return null;
    final String? path = picked.path;
    return SubtitleFileData(
      name: picked.name,
      path: path,
      bytes: path == null ? await picked.readAsBytes() : null,
    );
  }

  Future<String> _readSubtitleFile(SubtitleFileData selected) async {
    final Uint8List? bytes = selected.bytes;
    if (bytes != null) return utf8.decode(bytes);
    final String? path = selected.path;
    if (path == null) throw const FormatException('字幕文件没有可读取的路径');
    return File(path).readAsString();
  }

  String _subtitleFormat(SubtitleFileData selected) {
    final String source = selected.name.isNotEmpty
        ? selected.name
        : (selected.path ?? '');
    return p.extension(source).replaceFirst('.', '').toLowerCase();
  }

  Future<void> _importSubtitle() async {
    if (widget.controller.busy) return;
    final SubtitleFileData? selected = await _pickSubtitleFile();
    if (selected == null) return;
    try {
      final TranscriptionResult result = parseSubtitleText(
        await _readSubtitleFile(selected),
        format: _subtitleFormat(selected),
      );
      widget.controller.applyImportedResult(result);
      if (!mounted) return;
      if (!widget.legacyStudio) {
        setState(() {
          _activeMovieTitle = selected.name;
          _navSection = VimpoNavSection.nowPlaying;
        });
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导入字幕：${selected.name}')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导入字幕失败：$error')));
    }
  }

  Future<void> _openProject() async {
    final PickedProjectFile? selected = await _pickProjectFile();
    if (selected == null) return;
    await _openSelectedProject(selected);
  }

  Future<void> _openRecentProject(String path) => _openProjectAt(path);

  Future<void> _openProjectAt(String path) async {
    await _openSelectedProject(
      PickedProjectFile(name: p.basename(path), path: path),
    );
  }

  Future<void> _openSelectedProject(PickedProjectFile selected) async {
    try {
      final VsasrProject project;
      final Uint8List? bytes = selected.bytes;
      if (bytes != null) {
        project = const ProjectFileStore().loadBytes(bytes);
      } else {
        final String? path = selected.path;
        if (path == null) throw const FormatException('项目文件没有可读取的路径');
        if (isVimpoBundle(Directory(path))) {
          project = await loadVimpoBundle(Directory(path));
        } else {
          final LoadProjectFile load =
              widget.loadProjectFile ?? const ProjectFileStore().load;
          project = await load(path);
        }
      }
      await widget.controller.loadProject(project);
      await _checkProjectMedia();
      if (!widget.legacyStudio && project.mediaPath != null && await _mediaFileExists(project.mediaPath)) {
        unawaited(_video.open(project.mediaPath!));
        setState(() {
          _activeMediaPath = project.mediaPath!;
          _activeMovieTitle = selected.name;
          _activeItemId = null;
          _navSection = VimpoNavSection.nowPlaying;
        });
      }
      final VsasrProject currentProject = widget.controller.projectSnapshot;
      final String? recentPath = await _workflow.projectPathForRecent(
        project: currentProject,
        externalPath: selected.path,
        identity: selected.path ?? selected.name,
        refreshCache: currentProject.mediaPath != project.mediaPath,
      );
      if (recentPath != null) {
        await _workflow.rememberRecentProject(recentPath);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已打开项目：${selected.name}')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('打开项目失败：$error')));
    }
  }

  /// 让下载入库用的资料库控制器跟随当前影视库。
  void _syncLibraryController() {
    final String path = _currentLibraryPath;
    if (path.isEmpty || _library.libraryPath == path) return;
    unawaited(_openLibraryAndBackfill(path));
  }

  /// 打开资料库后给早期条目补封面与时长（当初抽帧失败、或从没探测过），
  /// 有补上的就刷新影视墙；什么都不缺时一个子进程都不起。
  Future<void> _openLibraryAndBackfill(String path) async {
    await _library.open(path);
    if (!mounted || _library.status != LibraryStatus.ready) return;
    final int covers = await _library.backfillCovers();
    final int durations = await _library.backfillDurations();
    if (!mounted || covers + durations == 0) return;
    await _scanLibrary();
  }

  /// 影视墙卡片菜单「移到废纸篓」：确认后把条目目录交给 [LibraryController.removeItem]。
  ///
  /// 默认进系统废纸篓、可放回；没有废纸篓的平台（Windows / Android）再问一次是否
  /// 永久删除。链接入库的条目只删字幕、封面与片段标记，原视频文件不动；拷贝入库的
  /// 会连视频一起进废纸篓，确认框按 [LibraryController.holdsVideoFile] 区分说明。
  Future<void> _handleDeleteMediaRecord(MediaItemRecord item) async {
    if (_library.status != LibraryStatus.ready || _library.itemById(item.id) == null) {
      _showWorkflowError('「${item.title}」不在当前影视库里，无法从影视库删除');
      return;
    }
    final bool holdsVideo = _library.holdsVideoFile(item.id);
    final bool? confirmed = await _confirmDeleteMedia(
      title: '移到废纸篓？',
      message: holdsVideo
          ? '「${item.title}」的字幕、封面、片段标记和入库时拷贝的视频文件都会移到废纸篓，'
                '可以从废纸篓放回。'
          : '「${item.title}」的字幕、封面和片段标记会移到废纸篓，可以从废纸篓放回；'
                '原视频文件不受影响。',
      confirmLabel: '移到废纸篓',
    );
    if (confirmed != true || !mounted) return;
    TrashResult? result = await _library.removeItem(item.id);
    if (!mounted) return;
    if (result?.outcome == TrashOutcome.unsupported) {
      final bool? permanent = await _confirmDeleteMedia(
        title: '永久删除？',
        message: '${result!.description}。永久删除后无法恢复，确定继续吗？',
        confirmLabel: '永久删除',
      );
      if (permanent != true || !mounted) return;
      result = await _library.removeItem(item.id, permanent: true);
      if (!mounted) return;
    }
    if (result == null || !result.isGone) {
      _showWorkflowError(result?.description ?? '条目已不在影视库里');
      return;
    }
    if (_activeItemId == item.id) {
      // 正在播放的就是它：目录已经不在了，片段与抽帧不能再往里写。
      setState(() {
        _activeItemDirectory = null;
        _activeItemId = null;
        _activeClips = <LibraryClip>[];
      });
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('「${item.title}」${result.description}')),
    );
    await _scanLibrary();
  }

  Future<bool?> _confirmDeleteMedia({
    required String title,
    required String message,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: StudioColors.chromeCard,
        title: Text(title, style: TextStyle(color: StudioColors.textPrimary, fontSize: 14)),
        content: Text(
          message,
          style: TextStyle(color: StudioColors.warmTextTertiary, fontSize: 12),
        ),
        actions: <Widget>[
          TextButton(
            key: const Key('cancelDeleteMedia'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirmDeleteMedia'),
            style: FilledButton.styleFrom(backgroundColor: StudioColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  /// 下载页「在资料库中显示」：打开对应条目，还没扫描到就回影片墙刷新。
  void _openLibraryItemById(String id) {
    for (final MediaItemRecord record in _scannedLibraryItems) {
      if (record.id == id) {
        unawaited(_handleOpenMediaRecord(record));
        return;
      }
    }
    setState(() => _navSection = VimpoNavSection.allVideos);
    unawaited(_scanLibrary());
  }

  Future<String?> _defaultPickCookiesFile() async {
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: '选择 Netscape 格式的 cookies 文件',
    );
    final String? path = picked?.path;
    return path == null || path.isEmpty ? null : path;
  }

  Future<void> _handleOpenMediaRecord(MediaItemRecord item) async {
    // 1. 资料库条目：目录里有 item.json（字幕、片段都在里面）。
    //    目录来自扫描时记下的 itemDirectory；id 是 UUID，不能当路径用。
    final Directory? bundleDir = _resolveBundleDirectory(item);
    if (bundleDir != null) {
      try {
        final VsasrProject project = await loadVimpoBundle(bundleDir);
        await widget.controller.loadProject(project);
        final String? videoPath = project.mediaPath ?? (item.mediaPath.isNotEmpty ? item.mediaPath : null);
        if (videoPath != null && await File(videoPath).exists()) {
          await _video.open(videoPath);
        }
        final List<LibraryClip> clips = await _readClipsAt(bundleDir.path);
        if (!mounted) return;
        setState(() {
          _activeMediaPath = videoPath ?? item.mediaPath;
          _activeMovieTitle = item.title;
          _activeItemDirectory = bundleDir.path;
          _activeItemId = item.id;
          _activeClips = clips;
          _navSection = VimpoNavSection.nowPlaying;
        });
        // 下载来的条目记着来源网页：先把 yt-dlp 找出来，播放器的「联网补画面」才有工具可用。
        if (_library.itemById(item.id)?.remoteSource?.hasPageUrl ?? false) {
          _ensureYtDlpResolved();
        }
        return;
      } catch (error) {
        if (!mounted) return;
        final String message = error
            .toString()
            .replaceFirst(RegExp(r'^(Bad state: |Exception: )+'), '');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打开影视条目失败：$message')),
        );
        return;
      }
    }

    // 2. 如果是 .vsasr.json 项目文件
    if (item.mediaPath.endsWith('.vsasr.json')) {
      await _openProjectAt(item.mediaPath);
      return;
    }

    // 3. 如果是本地存在的音视频媒体文件（.mp4, .ts, .mkv, .mov 等）
    final File mediaFile = File(item.mediaPath);
    if (await mediaFile.exists()) {
      try {
        await _video.open(item.mediaPath);
        if (!mounted) return;
        setState(() {
          _activeMediaPath = item.mediaPath;
          _activeMovieTitle = item.title;
          // 不属于任何资料库条目：清掉上一个条目的目录、来源与片段，
          // 否则抽帧会写进别人的目录、片段也会存到别人的 item.json 里。
          _activeItemDirectory = null;
          _activeItemId = null;
          _activeClips = <LibraryClip>[];
          _navSection = VimpoNavSection.nowPlaying;
        });
        // 如果该媒体还没有字幕结果，启动识别
        if (widget.controller.result == null || widget.controller.filePath != item.mediaPath) {
          unawaited(widget.controller.transcribeFile(item.mediaPath));
        }
        return;
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('打开视频文件失败：$error')),
        );
        return;
      }
    }

    // 4. 其他情况回退
    await _openProjectAt(item.mediaPath);
  }

  /// 条目对应的资料库目录：优先用扫描时记下的目录；老记录退回把 id 当路径试一次。
  Directory? _resolveBundleDirectory(MediaItemRecord item) {
    for (final String? candidate in <String?>[item.itemDirectory, item.id]) {
      if (candidate == null || candidate.isEmpty) continue;
      final Directory dir = Directory(candidate);
      if (isVimpoBundle(dir)) return dir;
    }
    return null;
  }

  /// 读条目目录里的 item.json；不存在或损坏时返回 null。
  Future<LibraryItem?> _readLibraryItemAt(String directory) async {
    final File file = File(p.join(directory, 'item.json'));
    try {
      if (!await file.exists()) return null;
      return LibraryItem.fromJson(jsonDecode(await file.readAsString()));
    } on Object {
      return null;
    }
  }

  Future<List<LibraryClip>> _readClipsAt(String directory) async =>
      (await _readLibraryItemAt(directory))?.clips ?? const <LibraryClip>[];

  /// 保存片段：先更新界面，再写回条目的 item.json（原子写入）。
  /// 媒体不在资料库里（没有条目目录）时只保留在本次会话。
  Future<void> _saveActiveClip(LibraryClip clip) async {
    final List<LibraryClip> clips = <LibraryClip>[..._activeClips, clip];
    setState(() => _activeClips = clips);
    final String? directory = _activeItemDirectory;
    if (directory == null) {
      _showWorkflowError('已添加至精彩片段（该媒体未入库，片段仅保留在本次会话）');
      return;
    }
    try {
      final String mediaPath = _activeMediaPath ?? '';
      final LibraryItem item = await _readLibraryItemAt(directory) ??
          LibraryItem(
            id: LibraryItem.newId('$mediaPath@${DateTime.now().microsecondsSinceEpoch}'),
            title: _activeMovieTitle ?? LibraryItem.titleFromPath(mediaPath),
            createdAt: DateTime.now().toUtc(),
            linkedVideo: mediaPath.isEmpty ? null : mediaPath,
          );
      await const MediaLibraryStore().saveItemAt(directory, item.copyWith(clips: clips));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已添加至精彩片段')),
      );
    } on Object catch (error) {
      _showWorkflowError('片段已加入列表，但写入资料库失败：$error');
    }
  }

  Future<bool> _mediaFileExists(String? path) async {
    if (path == null) return false;
    final String? normalized = _workflow.normalizeRecentProjectPath(path);
    if (normalized == null) return false;
    return widget.mediaFileExists?.call(normalized) ??
        File(normalized).exists();
  }

  Future<void> _checkProjectMedia() async {
    if (await _mediaFileExists(widget.controller.filePath)) return;
    if (!mounted) return;
    final bool? relocate = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('媒体文件不存在'),
        content: const Text('项目中的原媒体文件已不可用。你仍可以继续查看和编辑字幕，或重新选择对应的音频/视频文件。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('继续使用字幕'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('重新选择媒体'),
          ),
        ],
      ),
    );
    if (!mounted || relocate != true) return;
    final String? path = await _pickFile();
    if (!mounted || path == null) return;
    final String? normalized = _workflow.normalizeRecentProjectPath(path);
    if (normalized == null || !await _mediaFileExists(normalized)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('所选媒体文件不存在，请重新选择')));
      return;
    }
    widget.controller.relocateMedia(normalized);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('媒体文件已重新定位：${p.basename(normalized)}')),
    );
  }

  Future<void> _saveProject() async {
    if (widget.controller.result == null) return;
    try {
      final VsasrProject project = widget.controller.projectSnapshot;
      final String content = const JsonEncoder.withIndent('  ')
          .convert(project.toJson());
      final String? saved = await _saveFile(
        'VoiceSmallASR.vsasr.json',
        '$content\n',
        dialogTitle: '保存 VoiceSmallASR 项目',
      );
      if (saved != null) {
        final String? recentPath = await _workflow.projectPathForRecent(
          project: project,
          externalPath: saved,
          identity: saved,
        );
        if (recentPath != null) {
          await _workflow.rememberRecentProject(recentPath);
        }
      }
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('项目已保存到 $saved')));
      }
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存项目失败：$error')));
    }
  }

  Future<void> _export({
    required String Function(String format) render,
    required String baseName,
  }) async {
    final String? format = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => SimpleDialog(
        title: const Text('导出格式'),
        children: <Widget>[
          for (final String value in kSubtitleFormats)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, value),
              child: Text('${value.toUpperCase()} — ${_formatHints[value]}'),
            ),
        ],
      ),
    );
    if (format == null || !mounted) return;

    final String fileName = '$baseName.$format';
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final String content = render(format);
      final String? saved = await _saveFile(fileName, content);
      if (saved != null) {
        messenger.showSnackBar(SnackBar(content: Text('已导出到 $saved')));
      }
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败：$error')));
    }
  }

  Future<void> _exportFile() {
    final String source = widget.controller.filePath ?? 'subtitle';
    return _export(
      render: widget.controller.renderResult,
      baseName: p.basenameWithoutExtension(source),
    );
  }

  Future<void> _showPerformanceReport() async {
    final PerformanceReport? report = widget.controller.performanceReport;
    if (report == null || !mounted) return;
    final String? action = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('性能诊断报告'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(report.toText())),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            key: const Key('exportPerformanceReport'),
            onPressed: () => Navigator.of(context).pop('save'),
            child: const Text('导出 JSON'),
          ),
        ],
      ),
    );
    if (action != 'save' || !mounted) return;
    final String source = widget.controller.filePath ?? 'transcription';
    final String fileName =
        '${p.basenameWithoutExtension(source)}.performance.json';
    try {
      final String? saved = await _saveFile(
        fileName,
        report.toJsonString(),
        dialogTitle: '导出性能诊断报告',
      );
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('诊断报告已导出到 $saved')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出诊断报告失败：$error')));
    }
  }

  Future<void> _showBatchPerformanceReport() async {
    final BatchPerformanceReport? report = _workflow.batch.performanceReport;
    if (report == null || !mounted) return;
    final String? action = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('批量性能汇总'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(report.toText())),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            key: const Key('exportBatchPerformanceReport'),
            onPressed: () => Navigator.of(context).pop('save'),
            child: const Text('导出 JSON'),
          ),
        ],
      ),
    );
    if (action != 'save' || !mounted) return;
    try {
      final String? saved = await _saveFile(
        'batch.performance.json',
        report.toJsonString(),
        dialogTitle: '导出批量性能汇总',
      );
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('批量性能汇总已导出到 $saved')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出批量性能汇总失败：$error')));
    }
  }

  Future<void> _showLivePerformanceReport() async {
    final LivePerformanceReport? report = widget.live?.performanceReport;
    if (report == null || !mounted) return;
    final String? action = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('实时性能报告'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(report.toText())),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            key: const Key('exportLivePerformanceReport'),
            onPressed: () => Navigator.of(context).pop('save'),
            child: const Text('导出 JSON'),
          ),
        ],
      ),
    );
    if (action != 'save' || !mounted) return;
    try {
      final String? saved = await _saveFile(
        'live.performance.json',
        report.toJsonString(),
        dialogTitle: '导出实时性能报告',
      );
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('实时性能报告已导出到 $saved')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出实时性能报告失败：$error')));
    }
  }

  Future<void> _showPerformanceHistory() async {
    if (!mounted) return;
    final Object? selected = await showDialog<Object?>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('性能历史'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: _workflow.performanceHistory.isEmpty
              ? const Center(child: Text('暂无性能历史记录'))
              : ListView.separated(
                  itemCount: _workflow.performanceHistory.length,
                  separatorBuilder: (BuildContext context, int index) =>
                      const Divider(height: 1),
                  itemBuilder: (BuildContext context, int index) {
                    final PerformanceLogEntry entry =
                        _workflow.performanceHistory[index];
                    return ListTile(
                      title: Text(entry.label),
                      subtitle: Text(entry.generatedAt.toLocal().toString()),
                      onTap: () => Navigator.of(context).pop(entry),
                    );
                  },
                ),
        ),
        actions: <Widget>[
          TextButton(
            key: const Key('clearPerformanceHistory'),
            onPressed: _workflow.performanceHistory.isEmpty
                ? null
                : () => Navigator.of(context).pop('clear'),
            child: const Text('清空历史'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (selected == 'clear') {
      try {
        await _workflow.clearPerformanceHistory();
        if (!mounted) return;
      } on Object catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('清空性能历史失败：$error')));
      }
      return;
    }
    if (selected is! PerformanceLogEntry || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('${selected.label}性能报告'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              const JsonEncoder.withIndent('  ').convert(selected.report),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportBatch(String format) async {
    final HomeBatchExportSummary summary = await _exporter.exportBatch(
      items: _workflow.batch.items,
      format: format,
      saveFile: _saveFile,
    );
    if (!mounted) return;
    final String message;
    if (summary.cancelled) {
      message =
          '已导出 ${summary.exportedCount}/${summary.totalCount} 个文件，已取消剩余导出';
    } else if (summary.failedCount > 0) {
      message =
          '批量导出完成：成功 ${summary.exportedCount} 个，失败 ${summary.failedCount} 个：${summary.lastError}';
    } else {
      message = '已批量导出 ${summary.exportedCount} 个文件';
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportLive() {
    final LiveController? live = widget.live;
    if (live == null) return Future<void>.value();
    return _export(render: live.renderResult, baseName: 'live');
  }

  Future<void> _openSettings() async {
    await _video.pause();
    if (!mounted) return;
    final bool isLegacy =
        widget.legacyStudio || (widget.live != null && widget.video == null);
    if (!isLegacy) {
      setState(() => _navSection = VimpoNavSection.settings);
      return;
    }
    final List<Listenable> externalTaskStates = <Listenable>[
      ?widget.live,
      ?_folderBatch,
    ];
    final Listenable? externalTaskState = externalTaskStates.isEmpty
        ? null
        : Listenable.merge(externalTaskStates);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SettingsPage(
          controller: widget.controller,
          repository: widget.settings ?? AppSettingsRepository(),
          externalTaskState: externalTaskState,
          externalAsrBusy: () =>
              (widget.live?.busy ?? false) || (_folderBatch?.running ?? false),
        ),
      ),
    );
  }

  Future<void> _openEditor() async {
    final TranscriptionResult? result = widget.controller.result;
    if (result == null || widget.controller.busy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => SubtitleEditorPage(
          initialResult: result,
          player: widget.video,
          onSave: widget.controller.applyEditedResult,
        ),
      ),
    );
  }

  Future<void> _translate() async {
    final TranscriptionResult? result = widget.controller.result;
    if (result == null || widget.controller.busy) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final AppSettingsRepository repository =
          widget.settings ?? AppSettingsRepository();
      final TranslationApiSettings settings = await repository
          .loadTranslationApiSettings();
      final String? apiKey = await repository.translationSecrets.readApiKey();
      if (!mounted) return;
      if (apiKey == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('请先在设置中保存第三方翻译 API Key')),
        );
        return;
      }
      if (!_translationDisclosureAccepted) {
        final bool confirmed = await confirmThirdPartyTranslation(context);
        if (!confirmed || !mounted) return;
        _translationDisclosureAccepted = true;
      }
      final TranslationProvider provider =
          widget.translationProviderFactory?.call(apiKey) ??
          ApiTranslationProvider.fromSettings(
            apiKey: apiKey,
            settings: settings,
          );
      try {
        await widget.controller.translateCurrentResult(
          provider,
          targetLanguage: settings.targetLanguage,
          contextWindowSize: settings.contextWindowSize,
        );
      } finally {
        if (provider is ClosableTranslationProvider) provider.close();
      }
      await _persistActiveTranslation(settings.targetLanguage);
    } on Object catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('翻译失败：${describeTranslationError(error)}')),
      );
    }
  }

  /// 播放器里的「开始识别字幕」：识别完成后，若当前媒体是影视库条目，就把
  /// 字幕轨写回 item.json，下次打开直接读到，不必再识别一遍；直接打开的
  /// 文件没有条目，只识别不落库。
  /// 播放器里点「识别字幕」。影视库条目走后台通道：不占主控制器的忙碌状态，
  /// 识别期间照常播放、切换影片、导入字幕；结果写回条目，完成时若还停在这个
  /// 条目就直接上屏，否则下次打开从字幕轨读。直接打开的文件没有条目可写，
  /// 仍走主控制器的前台识别。
  Future<void> _transcribeActiveMedia() async {
    final TranscribeController c = widget.controller;
    final String? path = _activeMediaPath ?? c.filePath;
    if (path == null) return;
    // 识别可能跑十几分钟，期间用户可能切去别的条目，先记下这次的目标。
    final String? directory = _activeItemDirectory;
    final String? itemId = _activeItemId;
    final String title = _activeMovieTitle ?? p.basename(path);
    if (directory == null || itemId == null) {
      await c.transcribeFile(path);
      return;
    }
    if (_playerTranscribing.containsKey(itemId)) return;
    void snack(String text) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
    // 完成提示由这里统一弹出；预登记避免流水线终态监听再弹一条重复的。
    _handledAutoTaskIds.add(itemId);
    setState(() {
      _playerTranscribing[itemId] = '后台识别中，可以继续播放或切换其他影片';
    });
    try {
      final ({TranscriptionResult result, String? note})? output =
          await _autoTranscribe.transcribeNow(
            itemId: itemId,
            itemDirectory: directory,
            videoPath: path,
            title: title,
            onUpdate: (TranscriptionResult partial) {
              if (!mounted) return;
              setState(() {
                _playerTranscribing[itemId] =
                    '后台识别中：已识别 ${partial.length} 段';
              });
            },
            isCancelled: () => !mounted,
          );
      if (!mounted) return;
      if (output == null) {
        snack('《$title》正在后台识别中');
        return;
      }
      // 仍停在这个条目且主控制器空闲才上屏；上屏失败不影响已写入的字幕轨，
      // 重新打开条目即可看到。
      if (_activeItemId == itemId && !c.busy) {
        try {
          c.applyImportedResult(
            output.result,
            mediaPath: path,
            statusText: '识别完成：${output.result.length} 段',
          );
        } on Object {
          // 见上。
        }
      }
      snack(
        output.note == null
            ? '《$title》字幕已写入影视库'
            : '《$title》：${output.note}',
      );
    } on Object catch (error) {
      if (!mounted) return;
      final String message = error
          .toString()
          .replaceFirst(RegExp(r'^(Bad state: |Exception: )+'), '');
      _backgroundTasks.recordFailure(
        title: '字幕识别',
        message: '《$title》识别失败',
        filePath: path,
      );
      snack('《$title》识别失败：$message');
    } finally {
      if (mounted) {
        setState(() => _playerTranscribing.remove(itemId));
      } else {
        _playerTranscribing.remove(itemId);
      }
    }
  }

  /// 播放器里手动翻译完成后，把译文轨写回当前影视库条目；直接打开的文件
  /// 没有条目，跳过。
  Future<void> _persistActiveTranslation(String targetLanguage) async {
    final String? directory = _activeItemDirectory;
    final String? itemId = _activeItemId;
    final TranscriptionResult? result = widget.controller.result;
    final String? path = _activeMediaPath ?? widget.controller.filePath;
    if (!mounted || directory == null || itemId == null) return;
    if (result == null || path == null) return;
    final String title = _activeMovieTitle ?? p.basename(path);
    final ({bool ok, String? message}) saved =
        await _autoTranscribe.saveTranslated(
          itemId: itemId,
          itemDirectory: directory,
          videoPath: path,
          title: title,
          result: result,
          targetLanguage: targetLanguage,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved.ok
              ? '《$title》译文已写入影视库'
              : '《$title》翻译完成，但译文写入影视库失败：${saved.message ?? ''}',
        ),
      ),
    );
    unawaited(_scanLibrary());
  }

  /// 为 Studio 单句翻译按需创建 provider。
  ///
  /// 顶层应用通常会注入共享 resolver；直接挂载 [HomePage] 的测试和嵌入场景则
  /// 沿用文件翻译相同的设置与 provider 工厂。
  Future<TranslationProvider?> _resolveStudioTranslationProvider() async {
    final Future<TranslationProvider?> Function()? resolver =
        widget.translationProviderResolver;
    if (resolver != null) return resolver();
    final AppSettingsRepository repository = _settingsRepository;
    final String? apiKey = await repository.translationSecrets.readApiKey();
    if (apiKey == null) return null;
    final TranslationApiSettings settings = await repository
        .loadTranslationApiSettings();
    return widget.translationProviderFactory?.call(apiKey) ??
        ApiTranslationProvider.fromSettings(apiKey: apiKey, settings: settings);
  }

  /// AI 挑精彩片段：用设置里的翻译端点与模型；没配 Key 或配置坏了就退回规则打分。
  Future<HighlightSuggestions> _suggestHighlights(
    TranscriptionResult result,
    Duration duration,
  ) async {
    final AppSettingsRepository repository = _settingsRepository;
    final HighlightSettings highlight = await repository.loadHighlightSettings();
    HighlightSuggester suggester = const HighlightSuggester();
    OpenAiCompatibleHighlightLlm? llmClient;
    try {
      final String? apiKey = await repository.translationSecrets.readApiKey();
      if (apiKey != null && apiKey.trim().isNotEmpty) {
        final TranslationApiSettings settings = await repository
            .loadTranslationApiSettings();
        final OpenAiCompatibleHighlightLlm client =
            OpenAiCompatibleHighlightLlm(
              apiKey: apiKey.trim(),
              endpoint: settings.endpoint,
              model: highlight.model.trim().isNotEmpty
                  ? highlight.model.trim()
                  : settings.model,
              customHeaders: parseTranslationCustomHeaders(
                settings.customHeaders,
              ),
            );
        llmClient = client;
        suggester = HighlightSuggester(
          llm: LlmHighlightSuggester(client: client),
        );
      }
    } on Object {
      // 配置读不出来时走规则通道：挑片段不该被设置问题挡住。
      suggester = const HighlightSuggester();
    }
    final Duration total = duration > Duration.zero
        ? duration
        : Duration(milliseconds: (result.duration * 1000).round());
    try {
      return await suggester.suggest(
        HighlightRequest(
          result: result,
          duration: total,
          maxSuggestions: highlight.count,
        ),
      );
    } finally {
      // 本次自建的补全客户端用完即关；规则通道下为 null。
      llmClient?.close();
    }
  }
  Future<void> _retranslateSegment(int index) async {
    final TranscriptionResult? result = widget.controller.result;
    if (result == null || index < 0 || index >= result.segments.length) return;
    final TranslationProvider? provider = await _resolveStudioTranslationProvider();
    if (provider == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在设置中保存第三方翻译 API Key')),
        );
      }
      return;
    }
    final Segment targetSeg = result.segments[index];
    final TranslationApiSettings settings = await _settingsRepository.loadTranslationApiSettings();
    final List<String> contextBefore = index > 0
        ? result.segments.sublist(math.max(0, index - 5), index).map((s) => s.text).toList()
        : const <String>[];
    final List<String> contextAfter = index < result.segments.length - 1
        ? result.segments.sublist(index + 1, math.min(result.segments.length, index + 6)).map((s) => s.text).toList()
        : const <String>[];
    try {
      final List<String> translated = await translateTexts(
        provider,
        <String>[targetSeg.text],
        from: targetSeg.language.trim().isEmpty ? null : targetSeg.language,
        to: settings.targetLanguage,
        contextBefore: contextBefore,
        contextAfter: contextAfter,
      );
      if (translated.isNotEmpty && mounted) {
        final List<Segment> updated = List<Segment>.from(result.segments);
        updated[index] = updated[index].copyWith(translation: translated.first);
        await widget.controller.loadProject(
          VsasrProject(
            mediaPath: widget.controller.filePath,
            config: widget.controller.config,
            result: TranscriptionResult(
              segments: updated,
              language: result.language,
              duration: result.duration,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('单句重新翻译失败：${describeTranslationError(e)}')),
        );
      }
    } finally {
      if (provider is ClosableTranslationProvider) provider.close();
    }
  }
  Future<void> _handleHardSubtitleEncode() async {
    final String? videoPath = _activeMediaPath ?? widget.controller.filePath;
    final TranscriptionResult? result = widget.controller.result;
    if (videoPath == null || result == null || result.segments.isEmpty) {
      _showWorkflowError('请先载入视频并生成/导入字幕');
      return;
    }
    // 重复点击、识别进行中、iOS 没有可用的 FFmpeg，这三道闸旧版视频页都有。
    if (_encodingHardSubtitles) return;
    if (widget.controller.busy) {
      _showWorkflowError('识别进行中，请等识别完成后再压制硬字幕');
      return;
    }
    if (Platform.isIOS) {
      _showWorkflowError('iOS 暂不支持硬字幕视频编码');
      return;
    }
    final String fileName = '${p.basenameWithoutExtension(videoPath)}_hardsub.mp4';
    final Uri? saved = await FilePicker.saveFile(
      dialogTitle: '选择硬字幕视频输出路径',
      fileName: fileName,
      bytes: Uint8List(0),
      mimeType: 'video/mp4',
    );
    if (saved == null || !mounted) return;
    if (!saved.isScheme('file') &&
        !(Platform.isAndroid && saved.isScheme('content'))) {
      _showWorkflowError('当前平台只能把硬字幕视频保存到本地文件路径');
      return;
    }
    final String outputPath =
        saved.isScheme('file') ? saved.toFilePath() : saved.toString();
    // 用设置里调好的字幕样式，而不是默认样式。
    final SubtitleStyle style = await _settingsRepository.loadSubtitleStyle();
    if (!mounted) return;
    final HardSubtitleEncoder encoder = Platform.isAndroid
        ? AndroidHardSubtitleEncoder()
        : FfmpegHardSubtitleEncoder();
    setState(() {
      _encodingHardSubtitles = true;
      _hardSubtitleProgress = 0.0;
    });
    _syncHardSubtitleTask(videoPath);
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('正在压制硬字幕视频…')),
      );
      await encoder.encode(
        inputPath: videoPath,
        outputPath: outputPath,
        result: result,
        style: style,
        onProgress: (double? progress) {
          if (!mounted) return;
          setState(() => _hardSubtitleProgress = progress);
          _syncHardSubtitleTask(videoPath);
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('硬字幕视频压制完成：$outputPath')),
        );
      }
    } on Object catch (error) {
      final String message =
          error is HardSubtitleEncodeException ? error.message : '$error';
      _backgroundTasks.recordFailure(
        title: '硬字幕视频编码',
        message: message,
        filePath: videoPath,
      );
      _showWorkflowError('压制硬字幕失败：$message');
    } finally {
      if (mounted) {
        setState(() {
          _encodingHardSubtitles = false;
          _hardSubtitleProgress = null;
        });
      }
      _backgroundTasks.remove('videoHardSubtitleEncoding');
    }
  }

  /// 把硬字幕压制进度同步到后台任务中心。
  void _syncHardSubtitleTask(String mediaPath) {
    if (!mounted || !_encodingHardSubtitles) return;
    final double? progress = _hardSubtitleProgress;
    _backgroundTasks.upsert(
      RegisteredBackgroundTask(
        id: 'videoHardSubtitleEncoding',
        title: '硬字幕视频编码',
        detail: p.basename(mediaPath),
        icon: Icons.movie_creation_outlined,
        progress: progress,
        indeterminate: progress == null,
      ),
    );
  }



  Future<void> _diarize() async {
    final TranscriptionResult? result = widget.controller.result;
    if (result == null || widget.controller.busy) return;
    final String? input = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        String value = '';
        return AlertDialog(
          title: const Text('自动标注说话人'),
          content: TextField(
            key: const Key('speakerCountInput'),
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '说话人数（可选）',
              hintText: '留空：自动判断人数',
            ),
            onChanged: (String next) => value = next,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(value.trim()),
              child: const Text('开始分析'),
            ),
          ],
        );
      },
    );
    if (!mounted || input == null) return;

    final String countText = input.trim();
    final int? count = countText.isEmpty ? null : int.tryParse(countText);
    if (countText.isNotEmpty && (count == null || count <= 0)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('说话人数必须是正整数，或留空自动判断')));
      return;
    }
    try {
      await widget.controller.diarizeCurrentResult(numClusters: count ?? -1);
      if (!mounted) return;
      final String? error = widget.controller.errorText;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error == null ? '说话人标注完成' : '说话人标注失败：$error')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('说话人标注失败：$error')));
    }
  }

  Future<void> _translateBatch() async {
    if (_workflow.batch.running || !_workflow.batch.hasTranslatableItems) {
      return;
    }
    final AppSettingsRepository repository = _settingsRepository;
    final TranslationApiSettings settings = await repository
        .loadTranslationApiSettings();
    if (!mounted) return;

    final String providerScope = _batchProviderScope(settings);
    final Map<int, TranscriptionResult> cached =
        await _readBatchTranslationCache(
          targetLanguage: settings.targetLanguage,
          providerScope: providerScope,
        );
    if (!mounted) return;
    if (cached.isNotEmpty) {
      final bool? reuse = await _confirmBatchTranslationCache(cached.length);
      if (!mounted || reuse == null) return;
      if (reuse) {
        int applied = 0;
        for (final MapEntry<int, TranscriptionResult> entry in cached.entries) {
          try {
            _workflow.batch.applyCachedTranslation(entry.key, entry.value);
            applied++;
          } on Object {
            // 页面状态可能在异步确认期间发生变化，单个缓存失效按未命中处理。
          }
        }
        if (!_workflow.batch.hasTranslatableItems) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('已复用 $applied 个本地翻译缓存')));
          return;
        }
      }
    }
    if (!_translationDisclosureAccepted) {
      final bool confirmed = await confirmThirdPartyTranslation(context);
      if (!confirmed || !mounted) return;
      _translationDisclosureAccepted = true;
    }

    final provider = await _createBatchTranslationProvider(settings);
    try {
      await _workflow.batch.translateAll(
        provider,
        targetLanguage: settings.targetLanguage,
        contextWindowSize: settings.contextWindowSize,
        onItemTranslated: (BatchItem item) async {
          final TranscriptionResult? result = item.result;
          if (result == null) return;
          await _batchTranslationCache.write(
            mediaPath: item.path,
            translated: result,
            targetLanguage: settings.targetLanguage,
            providerScope: providerScope,
          );
        },
      );
    } finally {
      if (provider is ClosableTranslationProvider) provider.close();
    }
  }

  String _batchProviderScope(TranslationApiSettings settings) {
    // 不把 API Key 写入缓存；术语表变化也必须使旧翻译缓存失效。
    return '${settings.endpoint.trim()}\n${settings.model.trim()}\n${settings.glossary.trim()}';
  }

  Future<Map<int, TranscriptionResult>> _readBatchTranslationCache({
    required String targetLanguage,
    required String providerScope,
  }) async {
    final Map<int, TranscriptionResult> cached = <int, TranscriptionResult>{};
    for (int index = 0; index < _workflow.batch.items.length; index++) {
      final BatchItem item = _workflow.batch.items[index];
      if ((item.status != BatchItemStatus.completed &&
              item.status != BatchItemStatus.translationFailed) ||
          item.result == null) {
        continue;
      }
      try {
        final TranscriptionResult? result = await _batchTranslationCache.read(
          mediaPath: item.path,
          source: item.result!,
          targetLanguage: targetLanguage,
          providerScope: providerScope,
        );
        if (result != null) cached[index] = result;
      } on Object {
        // 缓存读取失败按未命中处理，不影响在线翻译。
      }
    }
    return cached;
  }

  Future<bool?> _confirmBatchTranslationCache(int count) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('发现本地翻译缓存'),
        content: Text('发现 $count 个与当前识别结果匹配的本地翻译缓存，是否复用？'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('重新翻译'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('复用缓存'),
          ),
        ],
      ),
    );
  }

  Future<void> _setLiveTranslation(bool enabled) async {
    final LiveController? live = widget.live;
    if (live == null) return;
    if (!enabled || _liveTranslationDisclosureAccepted) {
      live.setTranslationEnabled(enabled);
      return;
    }
    final bool confirmed = await confirmThirdPartyTranslation(context);
    if (!mounted || !confirmed) return;
    _liveTranslationDisclosureAccepted = true;
    live.setTranslationEnabled(true);
  }

  /// 影视墙 / 工作室里粘贴的链接：交给下载队列并切到下载页；
  /// 没有 yt-dlp 时也切到下载页——那里有一键部署按钮。
  Future<void> _handlePasteLink(String url) async {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) return;
    if (!isNetworkMediaSource(trimmed)) {
      _showWorkflowError('请粘贴以 http:// 或 https:// 开头的视频链接');
      return;
    }
    final String? ytDlp = await _ensureYtDlpPath();
    if (!mounted) return;
    setState(() => _navSection = VimpoNavSection.downloads);
    if (ytDlp == null) {
      _showWorkflowError(
        _download.toolsMessage ?? '未找到 yt-dlp，请先在下载页部署组件',
      );
      return;
    }
    final DownloadOptions options = await _downloadOptionsFromSettings();
    if (!mounted) return;
    await _download.enqueue(trimmed, options: options);
    _showWorkflowError('已加入下载队列：$trimmed');
  }

  List<MediaItemRecord> _buildMediaRecords(List<String> paths) {
    return paths.map((String path) {
      final String name = path.replaceAll('\\', '/').split('/').last;
      final String cleanTitle = name.endsWith('.vsasr.json')
          ? name.substring(0, name.length - '.vsasr.json'.length)
          : name;
      return MediaItemRecord(
        id: path,
        title: cleanTitle,
        mediaPath: path,
        subtitleState: SubtitleState.bilingual,
        taskPhase: MediaTaskPhase.completed,
      );
    }).toList();
  }

  Widget _buildStudioWorkspace(TranscribeController c, bool batchBusy) {
    return StudioWorkspace(
      controller: c,
      videoController: _video,
      onOpen: _openFile,
      onOpenProject: _openProject,
      recentProjects: _workflow.recentProjects,
      onOpenRecentProject: _openRecentProject,
      onSaveProject: _saveProject,
      onExport: _exportFile,
      onEdit: _openEditor,
      onTranslate: _translate,
      onDiarize: _diarize,
      onImport: _importSubtitle,
      onBatch: _openBatch,
      onDiagnostics: _showPerformanceReport,
      onHistory: _showPerformanceHistory,
      historyAvailable: _workflow.hasPerformanceHistory,
      batchBusy: batchBusy,
      settings: widget.settings,
      translationProviderResolver: _resolveStudioTranslationProvider,
      onSuggestHighlights: _suggestHighlights,
      onPasteLink: _handlePasteLink,
    );
  }

  String _resolveActiveMovieTitle(TranscribeController c) =>
      _activeMovieTitle ??
      (c.filePath != null
          ? c.filePath!.split('/').last.split('\\').last
          : '当前影片');

  Widget _buildVimpoPlayerView(TranscribeController c) {
    final String activeMovieTitle = _resolveActiveMovieTitle(c);

    // 当前条目正在后台手动识别时，播放器显示识别中与进度文案；主控制器
    // 并不忙，播放、切换影片、导入字幕都不受影响。
    final String? activeItemId = _activeItemId;
    final String? playerTranscribeStatus =
        activeItemId == null ? null : _playerTranscribing[activeItemId];
    final bool playerTranscribing = playerTranscribeStatus != null;
    _playerSession.syncState(
      videoTitle: activeMovieTitle,
      result: c.result,
      isTranscribing: c.busy || playerTranscribing,
      progress: playerTranscribing ? null : c.progress,
      statusText: playerTranscribeStatus ?? c.statusText,
      sourceLanguage: c.language == 'ja'
          ? '日本語'
          : c.language == 'yue'
              ? '粤语'
              : c.language == 'en'
                  ? 'English'
                  : '中文',
      targetLanguage: '简体中文',
      itemDirectory: _activeItemDirectory,
      clips: _activeClips,
      remoteSource: _activeItemId == null
          ? _activeStreamSource
          : _library.itemById(_activeItemId!)?.remoteSource,
      ytDlpPath: _download.ytDlp?.path,
      editor: _editor,
      watermark: _watermark,
      watermarkFontFile: _watermarkFontFile,
      historyAvailable: _workflow.hasPerformanceHistory,
      recentProjects: _workflow.recentProjects,
      onTranscribe: !playerTranscribing &&
              (c.filePath != null || _activeMediaPath != null) &&
              !isNetworkMediaSource(_activeMediaPath ?? c.filePath)
          ? () => unawaited(_transcribeActiveMedia())
          : null,
      onRemoteSourceChanged: _activeItemId == null
          ? _updateStreamSource
          : (RemoteSourceRef ref) {
              unawaited(_library.setRemoteSource(_activeItemId!, ref));
            },
    );
    return VimpoPlayerView(session: _playerSession);
  }

  @override
  Widget build(BuildContext context) {
    AppThemeScope.maybeOf(context);
    final LiveController? live = widget.live;
    return ListenableBuilder(
      // 两个控制器都要监听：语言下拉在录音时必须禁用（切语言会重启 isolate）。
      listenable: Listenable.merge(<Listenable>[
        widget.controller,
        _workflow,
        _autoTranscribe,
        ?live,
      ]),
      builder: (BuildContext context, Widget? _) {
        final TranscribeController c = widget.controller;
        final bool batchBusy = _workflow.batchBusy;
        final bool hasActiveMedia = (_activeMediaPath != null) ||
            (c.filePath != null) ||
            (c.result != null && c.result!.segments.isNotEmpty);

        final bool isTestingLegacyTabs = widget.legacyStudio || (live != null && widget.video == null);
        Widget content;
        if (isTestingLegacyTabs) {
          if (!c.modelReady) {
            content = _ModelSetupView(controller: c);
          } else if (live == null && widget.video == null) {
            content = _buildStudioWorkspace(c, batchBusy);
          } else {
            content = _Tabs(
              transcribe: _buildStudioWorkspace(c, batchBusy),
              live: live == null
                  ? null
                  : _LiveView(
                      controller: live,
                      onExport: _exportLive,
                      onDiagnostics: _showLivePerformanceReport,
                      onHistory: _showPerformanceHistory,
                      historyAvailable: _workflow.hasPerformanceHistory,
                      onTranslationChanged: (bool enabled) {
                        unawaited(_setLiveTranslation(enabled));
                      },
                    ),
              video: widget.video == null ? null : _buildVimpoPlayerView(c),
            );
          }
        } else {
          switch (_navSection) {
            case VimpoNavSection.nowPlaying:
              content = _buildVimpoPlayerView(c);
              break;
            case VimpoNavSection.allVideos:
            case VimpoNavSection.localImport:
              if (!c.modelReady) {
                content = _ModelSetupView(controller: c);
              } else {
                final List<MediaItemRecord> candidateItems = _scannedLibraryItems.isNotEmpty
                    ? _scannedLibraryItems
                    : _buildMediaRecords(_workflow.recentProjects);
                // 彻底过滤掉任何非真实的默认假影片（如 VoiceSmallASR 00:00）
                final List<MediaItemRecord> displayItems = _mergeAutoTranscribeProgress(
                  candidateItems.where((it) {
                    // 只隐藏旧版本遗留的占位条目（无媒体路径、无时长）；
                    // 用户自己的文件即使叫 VoiceSmallASR 也照常显示。
                    if (it.title == 'VoiceSmallASR' &&
                        it.duration == Duration.zero &&
                        it.mediaPath.trim().isEmpty) {
                      return false;
                    }
                    if (_navSection == VimpoNavSection.localImport) {
                      if (isNetworkMediaSource(it.mediaPath)) return false;
                      if (_library.itemById(it.id)?.remoteSource != null) {
                        return false;
                      }
                    }
                    return true;
                  }).toList(),
                );

                content = WallView(
                  items: displayItems,
                  libraryTitle: _navSection == VimpoNavSection.localImport ? '本地导入' : '全部影片',
                  onImportMedia: _openFile,
                  onOpenMedia: _handleOpenMediaRecord,
                  onOpenBatch: _openBatch,
                  onOpenProject: _openProject,
                  onPasteLink: _handlePasteLink,
                  onDropMedia: _handleDropMedia,
                  onDeleteMedia: _handleDeleteMediaRecord,
                  extraActions: <Widget>[
                    _LanguagePicker(controller: c, enabled: !(live?.busy ?? false)),
                    const SizedBox(width: 4),
                    BackgroundTaskCenterButton(
                      controller: c,
                      batch: _workflow.batch,
                      live: live,
                      registry: _backgroundTasks,
                      onPressed: () => unawaited(_openBackgroundTaskCenter()),
                    ),
                    IconButton(
                      tooltip: '设置',
                      onPressed: _openSettings,
                      icon: const Icon(Icons.settings_outlined, size: 18),
                      style: IconButton.styleFrom(
                        foregroundColor: StudioColors.textSecondary,
                        padding: const EdgeInsets.all(8),
                      ),
                    ),
                    IconButton(
                      key: const Key('openBatchProcessing'),
                      tooltip: '批量处理',
                      icon: Icon(Icons.queue_rounded, size: 16, color: StudioColors.warmTextTertiary),
                      onPressed: _openBatch,
                    ),
                    IconButton(
                      key: const Key('importSubtitle'),
                      tooltip: '导入字幕',
                      icon: Icon(Icons.subtitles_outlined, size: 16, color: StudioColors.warmTextTertiary),
                      onPressed: _importSubtitle,
                    ),
                  ],
                );
              }
              break;
            case VimpoNavSection.settings:
              content = VimpoSettingsHubView(
                controller: c,
                repository: widget.settings ?? AppSettingsRepository(),
                currentLibraryPath: _currentLibraryPath,
                currentVersion: widget.appVersion ?? '',
                uiLanguage: widget.uiLanguage,
                onUiLanguageChanged: widget.onUiLanguageChanged,
                onSwitchLibrary: _handleSwitchLibrary,
                onCreateLibrary: _handleCreateLibrary,
              );
              break;
            case VimpoNavSection.downloads:
              content = DownloadPage(
                controller: _download,
                settingsRepository: _settingsRepository,
                pickCookiesFile:
                    widget.pickCookiesFile ?? _defaultPickCookiesFile,
                onOpenLibraryItem: _openLibraryItemById,
              );
              break;
          }
        }

        final PreferredSizeWidget appBar = AppBar(
          toolbarHeight: 46,
          titleSpacing: 16,
          backgroundColor: StudioColors.surface,
          elevation: 0,
          scrolledUnderElevation: 0,
          shape: Border(
            bottom: BorderSide(color: StudioColors.border, width: 1),
          ),
          leading: IconButton(
            tooltip: _showSidebar ? '收起边栏' : '展开边栏',
            icon: Icon(
              _showSidebar ? Icons.view_sidebar_rounded : Icons.view_sidebar_outlined,
              size: 18,
              color: StudioColors.textSecondary,
            ),
            onPressed: () => setState(() => _showSidebar = !_showSidebar),
          ),
          title: Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: StudioColors.primarySubtle,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  size: 18,
                  color: StudioColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '影视库 · 本地媒体库与播放器',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: StudioColors.textPrimary,
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            _LanguagePicker(controller: c, enabled: !(live?.busy ?? false)),
            const SizedBox(width: 8),
            BackgroundTaskCenterButton(
              controller: c,
              batch: _workflow.batch,
              live: live,
              registry: _backgroundTasks,
              onPressed: () => unawaited(_openBackgroundTaskCenter()),
            ),
            IconButton(
              tooltip: '设置',
              onPressed: _openSettings,
              icon: const Icon(Icons.settings_outlined, size: 18),
              style: IconButton.styleFrom(
                foregroundColor: StudioColors.textSecondary,
                padding: const EdgeInsets.all(8),
              ),
            ),
            const SizedBox(width: 12),
          ],
        );

        final bool showTopAppBar = isTestingLegacyTabs;
        final Widget animatedContent = isTestingLegacyTabs
            ? content
            : AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                reverseDuration: Duration.zero,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (Widget child, Animation<double> anim) {
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.012),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: KeyedSubtree(
                  key: ValueKey<Object>((_navSection, c.modelReady)),
                  child: content,
                ),
              );
        final Widget contentWithErrors = c.modelReady && (c.errorText != null || c.statusText == '解码失败') && !showTopAppBar
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    color: StudioColors.errorSubtle,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: <Widget>[
                        Icon(Icons.error_outline, size: 16, color: StudioColors.error),
                        const SizedBox(width: 8),
                        if (c.statusText.isNotEmpty)
                          Text(
                            c.statusText,
                            style: TextStyle(color: StudioColors.error, fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        const SizedBox(width: 6),
                        if (c.errorText != null)
                          Expanded(
                            child: Text(
                              c.errorText!,
                              style: TextStyle(color: StudioColors.error, fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(child: animatedContent),
                ],
              )
            : animatedContent;

        final Widget mainArea = showTopAppBar
            ? Column(
                children: <Widget>[
                  appBar,
                  Expanded(child: content),
                ],
              )
            : contentWithErrors;
        final bool isDarkCanvas = Theme.of(context).brightness == Brightness.dark;
        return Scaffold(
          backgroundColor: StudioColors.background,
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.4, -0.7),
                radius: 1.35,
                colors: <Color>[
                  StudioColors.primary.withValues(alpha: isDarkCanvas ? 0.07 : 0.025),
                  StudioColors.background,
                ],
              ),
            ),
            child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final bool isWide = constraints.maxWidth >= 840;
              _syncSidebarForWidth(constraints.maxWidth);
              // 非 legacy：侧栏常驻，窄窗只是收成图标导轨，设置入口不丢；
              // legacy：沿用旧行为，窄窗整个藏起，用顶栏开关找回。
              final bool showSidebar =
                  !isTestingLegacyTabs || (isTestingLegacyTabs && isWide && _showSidebar);

              if (showSidebar) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    VimpoSidebar(
                      currentSection: _navSection,
                      onSectionChanged: (VimpoNavSection s) {
                        if (_navSection == VimpoNavSection.nowPlaying &&
                            s != VimpoNavSection.nowPlaying &&
                            _video.playing) {
                          unawaited(_video.pause());
                        }
                        setState(() => _navSection = s);
                      },
                      videoCount: _scannedLibraryItems.isNotEmpty
                          ? _scannedLibraryItems.length
                          : _workflow.recentProjects.length,
                      hasActiveMedia: hasActiveMedia,
                      activeMediaTitle: _resolveActiveMovieTitle(c),
                      isPlaying: _video.playing,
                      isTranscribing: c.busy,
                      onSwitchLibrary: _openProject,
                      onFeedback: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('感谢支持 VoiceSmallASR！')),
                        );
                      },
                      collapsed: !isTestingLegacyTabs && !_showSidebar,
                      onToggleCollapsed: _toggleSidebar,
                      messageCenterAction: MessageCenterButton(
                        center: _messageCenter,
                      ),
                    ),
                    Expanded(child: mainArea),
                  ],
                );
              } else {
                return mainArea;
              }
            },
          ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _playerSession.dispose();
    _editor.dispose();
    if (_ownsVideo) _video.dispose();
    _workflow.dispose();
    final FolderBatchController? folder = _folderBatch;
    folder?.removeListener(_syncFolderTask);
    folder?.dispose();
    final TranscribeController? worker = _folderWorker;
    if (worker != null) {
      unawaited(worker.shutdown().whenComplete(worker.dispose));
    }
    _autoTranscribe.removeListener(_onAutoTranscribeChanged);
    _autoTranscribe.dispose();
    final TranscribeController? libraryWorker = _libraryWorker;
    if (libraryWorker != null) {
      unawaited(libraryWorker.shutdown().whenComplete(libraryWorker.dispose));
    }
    final TranscribeController? playerWorker = _playerWorker;
    if (playerWorker != null) {
      unawaited(playerWorker.shutdown().whenComplete(playerWorker.dispose));
    }
    _backgroundTasks.dispose();
    _messageCenter.dispose();
    if (_ownsDownload) _download.dispose();
    if (_ownsLibrary) _library.dispose();
    super.dispose();
  }
}

class _StubVideoPlayerBackend implements VideoPlayerBackend {
  const _StubVideoPlayerBackend();

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => const Stream<Duration>.empty();

  @override
  Stream<Duration> get duration => const Stream<Duration>.empty();

  @override
  Stream<bool> get playing => const Stream<bool>.empty();

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {}
}

/// 「文件转写 / 实时字幕 / 视频播放」页签，采用紧凑现代的桌面 Studio 标签条。
/// 对齐 Vimpo 的原位流转切换器：杜绝整页横向滑动，采用 200ms easeOut 淡入淡出过渡。
class _VimpoViewSwitcher extends StatefulWidget {
  const _VimpoViewSwitcher({required this.children});

  final List<Widget> children;

  @override
  State<_VimpoViewSwitcher> createState() => _VimpoViewSwitcherState();
}

class _VimpoViewSwitcherState extends State<_VimpoViewSwitcher> {
  TabController? _controller;
  int _currentIndex = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final TabController? newController = DefaultTabController.maybeOf(context);
    if (newController != _controller) {
      _controller?.removeListener(_handleTabChange);
      _controller = newController;
      _controller?.addListener(_handleTabChange);
      if (_controller != null) {
        _currentIndex = _controller!.index;
      }
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_handleTabChange);
    super.dispose();
  }

  void _handleTabChange() {
    if (_controller != null && _controller!.index != _currentIndex) {
      setState(() {
        _currentIndex = _controller!.index;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (Widget child, Animation<double> animation) {
        return FadeTransition(opacity: animation, child: child);
      },
      child: KeyedSubtree(
        key: ValueKey<int>(_currentIndex),
        child: widget.children[_currentIndex.clamp(0, widget.children.length - 1)],
      ),
    );
  }
}

/// 「文件转写 / 实时字幕 / 视频播放」页签，采用紧凑现代的桌面 Studio 标签条。
class _Tabs extends StatelessWidget {
  const _Tabs({required this.transcribe, this.live, this.video});

  final Widget transcribe;
  final Widget? live;
  final Widget? video;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 1 + (live == null ? 0 : 1) + (video == null ? 0 : 1),
      child: Column(
        children: <Widget>[
          ModeSwitchBar(
            hasLive: live != null,
            hasVideo: video != null,
          ),
          Expanded(
            child: _VimpoViewSwitcher(
              children: <Widget>[transcribe, ?live, ?video],
            ),
          ),
        ],
      ),
    );
  }
}

const Map<String, String> _formatHints = <String, String>{
  'srt': '最通用的字幕格式',
  'vtt': '网页播放器用',
  'json': '带 token 级时间戳',
  'txt': '纯文本，不含时间',
};

/// 语言选择。切换会重启识别 isolate（语言在建识别器时就定死了），
/// 因此录音过程中必须禁用 —— 否则会把正在用的会话拆掉。
class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({required this.controller, this.enabled = true});

  final TranscribeController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final bool interactive = !controller.busy && enabled;
    final String currentLabel =
        kLanguageLabels[controller.language] ?? controller.language;
    return PopupMenuButton<String>(
      key: const Key('languagePickerButton'),
      enabled: interactive,
      tooltip: '识别语言',
      initialValue: controller.language,
      onSelected: (String value) => controller.setLanguage(value),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        for (final String code in kLanguages)
          PopupMenuItem<String>(
            value: code,
            height: 34,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  controller.language == code
                      ? CupertinoIcons.checkmark_alt
                      : CupertinoIcons.globe,
                  size: 14,
                  color: controller.language == code
                      ? StudioColors.primary
                      : StudioColors.warmTextTertiary,
                ),
                const SizedBox(width: 8),
                Text(
                  kLanguageLabels[code] ?? code,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: controller.language == code
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: StudioColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: StudioColors.glassSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: StudioColors.glassBorder, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              CupertinoIcons.globe,
              size: 13,
              color: interactive
                  ? StudioColors.primary
                  : StudioColors.warmTextFaint,
            ),
            const SizedBox(width: 5),
            Text(
              currentLabel,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: interactive
                    ? StudioColors.textPrimary
                    : StudioColors.warmTextFaint,
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              CupertinoIcons.chevron_down,
              size: 11,
              color: StudioColors.warmTextTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 首次运行的模型准备页。
class _ModelSetupView extends StatelessWidget {
  const _ModelSetupView({required this.controller});

  final TranscribeController controller;

  @override
  Widget build(BuildContext context) {
    final bool working =
        controller.stage == JobStage.preparingModel ||
        controller.stage == JobStage.managingModel;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Icon(Icons.cloud_download_outlined, size: 48),
              const SizedBox(height: 16),
              Text(
                '首次使用需要下载模型',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                '识别模型约 155 MB（解压后 240 MB），另有 630 KB 的断句模型。\n'
                '下载会依次尝试 GitHub 与两个镜像源，任一成功即止；\n'
                '下好之后完全离线可用，不会再联网。',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              if (working) ...<Widget>[
                LinearProgressIndicator(value: controller.progress),
                const SizedBox(height: 8),
                Text(controller.statusText, textAlign: TextAlign.center),
              ] else
                FilledButton.icon(
                  onPressed: controller.downloadModel,
                  icon: const Icon(Icons.download),
                  label: Text(controller.errorText == null ? '下载模型' : '重试'),
                ),
              if (controller.errorText != null) ...<Widget>[
                const SizedBox(height: 16),
                _ErrorBox(message: controller.errorText!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 实时字幕页：录音按钮 + 定稿列表 + 末尾一行临时结果。
class _LiveView extends StatelessWidget {
  const _LiveView({
    required this.controller,
    required this.onExport,
    required this.onDiagnostics,
    required this.onHistory,
    required this.historyAvailable,
    required this.onTranslationChanged,
  });

  final LiveController controller;
  final VoidCallback onExport;
  final VoidCallback onDiagnostics;
  final VoidCallback onHistory;
  final bool historyAvailable;
  final ValueChanged<bool> onTranslationChanged;

  @override
  Widget build(BuildContext context) {
    final bool recording = controller.recording;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton.icon(
                onPressed: controller.stage == LiveStage.idle
                    ? controller.start
                    : (recording ? controller.stop : null),
                icon: Icon(recording ? Icons.stop : Icons.mic),
                label: Text(recording ? '停止' : '开始录音'),
                style: recording
                    ? FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                        foregroundColor: Theme.of(context).colorScheme.onError,
                      )
                    : null,
              ),
              OutlinedButton.icon(
                onPressed: controller.hasResult ? onExport : null,
                icon: const Icon(Icons.save_alt),
                label: const Text('导出字幕'),
              ),
              OutlinedButton.icon(
                onPressed: controller.hasResult && !controller.busy
                    ? controller.clear
                    : null,
                icon: const Icon(Icons.clear_all),
                label: const Text('清空'),
              ),
              if (controller.performanceReport != null)
                OutlinedButton.icon(
                  key: const Key('livePerformanceDiagnostics'),
                  onPressed: onDiagnostics,
                  icon: const Icon(Icons.speed_outlined),
                  label: const Text('性能诊断'),
                ),
              if (historyAvailable)
                OutlinedButton.icon(
                  key: const Key('livePerformanceHistory'),
                  onPressed: onHistory,
                  icon: const Icon(Icons.history_toggle_off),
                  label: const Text('性能历史'),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text('实时翻译'),
                  Switch.adaptive(
                    key: const Key('liveTranslationToggle'),
                    value: controller.translationEnabled,
                    onChanged: onTranslationChanged,
                  ),
                ],
              ),
            ],
          ),
        ),
        // 只在准备/收尾这两个过渡态转圈。录音本身可能持续几十分钟，
        // 一直挂着不定量进度条既没信息量，也会让界面永远处于动画中。
        if (controller.busy && !recording) const LinearProgressIndicator(),
        if (controller.statusText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Text(controller.statusText),
          ),
        if (controller.errorText != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: _ErrorBox(message: controller.errorText!),
          ),
        const Divider(height: 1),
        Expanded(
          child: controller.finals.isEmpty && controller.partial == null
              ? const Center(child: Text('点「开始录音」，边说边出字幕'))
              : _LiveList(controller: controller),
        ),
      ],
    );
  }
}

/// 定稿句子在上、临时结果在最后一行。
///
/// 临时结果不给序号、用斜体加省略号 —— 它随时会被同一句的定稿结果整行替换，
/// 界面上要一眼看出「这行还没定」。
class _LiveList extends StatelessWidget {
  const _LiveList({required this.controller});

  final LiveController controller;

  @override
  Widget build(BuildContext context) {
    final List<Segment> finals = controller.finals;
    final Segment? partial = controller.partial;
    final ThemeData theme = Theme.of(context);
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: finals.length + (partial == null ? 0 : 1),
      separatorBuilder: (BuildContext context, int index) =>
          const Divider(height: 1),
      itemBuilder: (BuildContext context, int index) {
        if (index >= finals.length) {
          return ListTile(
            dense: true,
            leading: Icon(
              Icons.graphic_eq,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            title: Text(
              '${partial!.text} …',
              style: TextStyle(
                fontStyle: FontStyle.italic,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final Segment segment = finals[index];
        return ListTile(
          dense: true,
          leading: Text('${segment.index + 1}'),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if ((segment.speaker ?? '').trim().isNotEmpty)
                Text(
                  '【${segment.speaker!.trim()}】',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              Text(segment.text),
              if ((segment.translation ?? '').trim().isNotEmpty)
                Text(
                  segment.translation!.trim(),
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: Theme.of(context).colorScheme.primary),
                ),
            ],
          ),
          subtitle: Text(
            '${formatTimestamp(segment.start, sep: '.')} → '
            '${formatTimestamp(segment.end, sep: '.')}',
            style: theme.textTheme.bodySmall,
          ),
          trailing:
              controller.translationEnabled &&
                  controller.canRetryTranslation(segment)
              ? IconButton(
                  key: ValueKey<String>('retryTranslation_${segment.index}'),
                  tooltip: '重试翻译',
                  onPressed: controller.isRetrying(segment)
                      ? null
                      : () => unawaited(controller.retryTranslation(segment)),
                  icon: controller.isRetrying(segment)
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                )
              : null,
        );
      },
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline, color: colors.onErrorContainer, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colors.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}
