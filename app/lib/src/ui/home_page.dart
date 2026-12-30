/// 主页面：模型准备、文件转写与实时字幕两个页签、分段列表、导出字幕。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show
        LogicalKeyboardKey,
        MethodChannel,
        MissingPluginException,
        SystemUiOverlayStyle;
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/subtitle_editor_controller.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/diagnostics/performance_log_store.dart';
import 'package:vsasr_app/src/diagnostics/performance_report.dart';
import 'package:vsasr_app/src/diagnostics/recognition_failure.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/diagnostics/video_transcription_report.dart';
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
import 'package:vsasr_app/src/ui/player/player_recognition.dart';
import 'package:vsasr_app/src/ui/player/player_recognition_dialog.dart';
import 'package:vsasr_app/src/ui/studio/range_retranscription_dialog.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_dialogs.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_recovery.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/ui/editor/timeline_dialogs.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';
import 'package:vsasr_app/src/video/video_cache_manager_dialog.dart';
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
import 'package:vsasr_app/src/ui/library/media_relink_dialog.dart';
import 'package:vsasr_app/src/ui/library/create_library_dialog.dart';
import 'package:vsasr_app/src/video/hard_subtitle_encoder.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/ui/library/direct_thumbnail_cache.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';
import 'package:vsasr_app/src/settings/settings_page.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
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

enum StartupAction {
  file('file.open'),
  url('file.stream'),
  libraryImport('file.import'),
  project('file.project'),
  models('file.models'),
  settings('file.settings');

  const StartupAction(this.command);
  final String command;

  static StartupAction? fromMenu(Object? command) {
    for (final action in values) {
      if (action.command == command) return action;
    }
    return null;
  }
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.controller,
    this.live,
    this.video,
    this.pickFile,
    this.startupAction,
    this.pickBatchFiles,
    this.pickImportFiles,
    this.pickProjectFile,
    this.pickSubtitleFile,
    this.loadProjectFile,
    this.saveFile,
    this.autosaveStore,
    this.subtitleCache = const VideoSubtitleCache(),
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
  final VideoSubtitleCache subtitleCache;

  /// 实时字幕。为 null 时不显示「实时字幕」页签（不需要麦克风的测试用）。
  final LiveController? live;

  /// 视频播放控制器。为 null 时不显示「视频播放」页签（测试用）。
  final VideoPlaybackController? video;

  /// 文件选择与保存。测试注入替身，默认走 `file_picker`。
  final PickFile? pickFile;
  final StartupAction? startupAction;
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

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final HomeWorkflowCoordinator _workflow;
  final HomeExportCoordinator _exporter = HomeExportCoordinator();
  final BackgroundTaskRegistry _backgroundTasks = BackgroundTaskRegistry();
  final AppMessageCenter _messageCenter = AppMessageCenter();
  TranscribeController? _folderWorker;
  FolderBatchController? _folderBatch;
  TranscribeController? _libraryWorker;

  /// 播放器手动识别用的独立 worker：不占主控制器的忙碌状态，也不用等导入队列。
  TranscribeController? _playerWorker;

  // 影视库按条目目录隔离，直接播放则按完整路径隔离。
  final _playerTranscribing = <String, PlayerRecognition>{};
  final _recognitionErrors = <String, String>{};
  VideoTranscriptionReport? _lastPlayerReport;
  // 手动挂载的字幕只跟随本次播放列表，不写入模型缓存或影视库原轨。
  final _queueSubtitles = <String, TranscriptionResult>{};
  TranscriptionResult? _generatedSubtitles;
  ({int index, bool automatic})? _lastAudioChoice;
  final _trackDocuments = <int, (TranscriptionResult, SubtitleSource?)>{};
  Future<void>? _pendingSubtitleRestore;
  String? _observedModelId;
  bool _showingModelSetup = false;
  int _subtitleLoad = 0;
  final _subtitleIssues = <String, String>{};
  SubtitleSource? _activeSubtitleSource;
  // 只给实际保存过的文稿显示成功状态，编辑或换片后的新文稿不会继承。
  final _subtitleStorage = Expando<String>();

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
  String? _translationTarget;
  bool _liveTranslationDisclosureAccepted = false;
  late final VideoPlaybackController _video =
      widget.video ??
      VideoPlaybackController(backend: const _StubVideoPlayerBackend());
  late final bool _ownsVideo = widget.video == null;

  SubtitleEditorController? _timingEditor;
  String? _timingPath;

  // 切换影片或替换字幕后，不允许旧的撤销记录覆盖新字幕。
  SubtitleEditorController? _currentTimingEditor() {
    final editor = _timingEditor;
    if (editor != null &&
        (_timingPath != _video.filePath ||
            !identical(editor.result, widget.controller.result))) {
      editor.dispose();
      _timingEditor = null;
    }
    return _timingEditor;
  }

  void _restorePlayerTiming({required bool redo}) {
    final editor = _currentTimingEditor();
    if (editor == null || widget.controller.busy) return;
    if (redo) {
      editor.redo();
    } else {
      editor.undo();
    }
    _subtitleStorage[editor.result] ??= '当前文稿';
    widget.controller.applyEditedResult(editor.result);
  }

  late final PlayerSessionController _playerSession = PlayerSessionController(
    playback: _video,
    shouldFullscreenOnOpen: _shouldFullscreenOnOpen,
    onOpenLocalFile: widget.legacyStudio ? _openFile : _openForPlayback,
    onBack: () {
      _trackPlayback(flush: true);
      _video.pause();
      setState(() => _navSection = _returnSection);
      _refreshFileStatus();
    },
    onTranslate: _translate,
    onChooseTranslationLanguage: _chooseTranslationLanguage,
    onExportFormat: (format) => _exportFile(format: format),
    onExport: _exportFile,
    onSaveProject: _saveProject,
    onHistory: _showPerformanceHistory,
    onOpenRecentProject: _openRecentProject,
    onSettings: widget.legacyStudio ? _openSettings : _openPlayerSettings,
    onRetranslateSegment: _retranslateSegment,
    onImportSubtitle: _importSubtitle,
    onEncodeHardSubtitles: _handleHardSubtitleEncode,
    onTimingChanged: (index, start, end) {
      final result = widget.controller.result;
      if (result == null || widget.controller.busy) return;
      try {
        final editor =
            _currentTimingEditor() ??
            (_timingEditor = SubtitleEditorController(initial: result));
        _timingPath = _video.filePath;
        editor.updateSegment(index, start: start, end: end);
        _subtitleStorage[editor.result] = '修改待导出';
        widget.controller.applyEditedResult(editor.result);
      } on Object catch (error) {
        _showWorkflowError('修改字幕时间失败：$error');
      }
    },
    onSaveClip: _saveActiveClip,
    onSuggestHighlights: _suggestHighlights,
    editor: _editor,
    pickEditorSourceFile: _pickFile,
    pickEditorProjectFile: () => _timelineFile('打开剪辑工程', ['vtimeline']),
    pickEditorSubtitleFile: _pickEditorSubtitleFile,
    pickEditorExportPath: _pickEditorExportPath,
    onOpenNetworkStream: (String url) => unawaited(_openNetworkStream(url)),
    // 字幕样式接上设置：播放器里调好的样式在硬字幕导出时同一份生效。
    // 取仓库必须延迟到真正读/写时：getter 会现建 AppSettingsRepository，
    // build 期取它在没有平台实现的测试环境里会直接抛错。
    loadReaderPreferences: () => _settingsRepository.loadReaderPreferences(),
    saveReaderPreferences: (prefs) =>
        _settingsRepository.saveReaderPreferences(prefs),
    loadSubtitleStyle: () => _settingsRepository.loadSubtitleStyle(),
    onSubtitleStyleChanged: (SubtitleStyle style) {
      unawaited(_saveSubtitleStyleSafely(style));
    },
  );

  // Android 使用系统解码器在后台取封面和时长，桌面端沿用 ffmpeg。
  final CoverExtractor _coverExtractor = Platform.isAndroid
      ? const AndroidMediaMetadata()
      : Platform.isIOS
      ? const NoopCoverExtractor()
      : const FfmpegCoverExtractor();
  final MediaDurationProbe _durationProbe = Platform.isAndroid
      ? const AndroidMediaMetadata()
      : Platform.isIOS
      ? const NoopDurationProbe()
      : const FfmpegDurationProbe();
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
  final _librarySettings = GlobalKey<VimpoSettingsHubViewState>();
  VimpoSettingsTab _settingsEntry = VimpoSettingsTab.general;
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

  late final _timelineStore = TimelineRecoveryStore(
    rootDirectory: switch (widget.autosaveStore) {
      FileProjectAutosaveStore store => store.rootDirectory,
      _ => null,
    },
  );
  final _timelineDrafts = <TimelineDraft>[];

  /// 多轨剪辑工程。桌面端用本机 ffmpeg 导出，移动端没有 ffmpeg 就退化成空实现。
  late final TimelineEditorController _editor = TimelineEditorController(
    recovery: _timelineStore,
    exporter: Platform.isAndroid || Platform.isIOS
        ? const NoopTimelineExporter()
        : FfmpegTimelineExporter(
            loadFfmpegPath: () => _settingsRepository.loadToolPath('ffmpeg'),
          ),
  );

  /// 导出成片叠加的文字水印。默认关闭，启动后从设置读取。
  WatermarkSettings _watermark = const WatermarkSettings();

  /// drawtext 要的字体文件路径；为空表示这个环境叠不了水印。
  String _watermarkFontFile = '';
  List<LibraryClip> _activeClips = <LibraryClip>[];
  Future<void> _clipOperations = Future.value();
  int _directClipGeneration = 0;
  // 空队列代表只播放当前媒体。历史记录只提供续播时间，不参与组队。
  List<MediaItemRecord> _playQueue = const [];
  bool? _queueAutoplay;
  bool _switchingQueueItem = false;
  List<MediaItemRecord> _scannedLibraryItems = <MediaItemRecord>[];

  /// 当前资料库目录。为空表示还没配置（没有注入 settings 的嵌入/测试场景），
  /// 此时导入只播放和识别、不落任何资料库文件；生产由 [_initLibrary] 从设置读取。
  String _currentLibraryPath = '';
  String _defaultLibraryPath = '';
  bool _encodingHardSubtitles = false;
  double? _hardSubtitleProgress;

  /// 窄窗口（<700）自动把侧栏收成图标导轨：条目（含设置入口）依然可达，
  /// 只是不再占用展开宽度；回到宽窗口自动恢复。手动收起/展开后置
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

  final _history = <String, WatchEntry>{};
  DirectThumbnailCache? _directThumbnails;
  bool _thumbnailPreferenceChanged = false;

  Future<void> _loadDirectThumbnails() async {
    try {
      final show = await _settingsRepository.loadDirectThumbnails();
      if (mounted && show && !_thumbnailPreferenceChanged) {
        setState(() => _directThumbnails = DirectThumbnailCache());
      }
    } on Object {
      // 未能读取隐私偏好时不显示画面。观看记录和字幕仍然可以正常读取。
    }
  }

  void _setDirectThumbnails(bool show) {
    if (!mounted) return;
    _thumbnailPreferenceChanged = true;
    if (show == (_directThumbnails != null)) return;
    _directThumbnails?.clear();
    setState(() => _directThumbnails = show ? DirectThumbnailCache() : null);
  }

  Future<void> _historyLoaded = Future.value();
  Future<void> _initialLibrary = Future.value();
  final _subtitleIndex = SubtitleIndex();
  Map<String, SubtitleAvailability> _captions = {};
  int _captionScan = 0;
  String? _independentProject;
  String? _activeSignature;
  final _wallSearch = <VimpoNavSection, FocusNode>{};
  final _libraryFocus = FocusNode(debugLabel: '影视库');
  // 缺失的本机文件及其是否仍有已保存的字幕。
  Map<String, bool> _missingDirect = {};
  int _scanGeneration = 0;
  String? _lastConnectedLibrary;
  String? _unavailableLibrary;
  bool get _libraryOffline => _unavailableLibrary == _currentLibraryPath;
  int _historyScan = 0;
  ({String oldPath, MediaItemRecord item})? _relinkedCurrent;

  bool get _showingWall => switch (_navSection) {
    VimpoNavSection.allVideos ||
    VimpoNavSection.recent ||
    VimpoNavSection.resume ||
    VimpoNavSection.favorites ||
    VimpoNavSection.localImport => true,
    _ => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _showingWall &&
        !_recoveringMedia) {
      _refreshFileStatus();
    }
  }

  void _findInLibrary() {
    final search = _wallSearch[_navSection];
    if (search?.context != null) search!.requestFocus();
  }

  void _setWallLayout(bool list) {
    if (_listView != list && _wallSearch[_navSection]?.context != null) {
      setState(() => _listModes[_navSection] = list);
    }
  }

  Future<void> _pendingSave = Future.value();
  String? _recordingKey;
  DateTime? _lastCheckpoint;
  bool _wasPlaying = false;
  VimpoNavSection _returnSection = VimpoNavSection.allVideos;

  WallSection get _wallSection => switch (_navSection) {
    VimpoNavSection.recent => WallSection.recent,
    VimpoNavSection.resume => WallSection.resume,
    VimpoNavSection.favorites => WallSection.favorites,
    _ => WallSection.library,
  };

  void _selectSection(
    VimpoNavSection section, {
    VimpoSettingsTab tab = VimpoSettingsTab.general,
  }) {
    if (section == VimpoNavSection.nowPlaying) _dismissWallFeedback();
    final relinked = _relinkedCurrent;
    if (section == VimpoNavSection.nowPlaying && relinked != null) {
      _relinkedCurrent = null;
      if (_activeMediaPath == relinked.oldPath) {
        unawaited(_playFromWall(relinked.item, queue: _playQueue));
        return;
      }
    }
    if (_navSection == VimpoNavSection.nowPlaying && section != _navSection) {
      _trackPlayback(flush: true);
      if (_video.playing) unawaited(_video.pause());
    }
    setState(() {
      if (section != VimpoNavSection.nowPlaying &&
          section != VimpoNavSection.settings &&
          section != VimpoNavSection.downloads) {
        _returnSection = section;
      }
      _settingsEntry = tab;
      _navSection = section;
    });
    if (_showingWall) {
      _libraryFocus.requestFocus();
      _refreshFileStatus();
    }
  }

  final _listModes = <VimpoNavSection, bool>{
    VimpoNavSection.recent: true,
    VimpoNavSection.resume: true,
  };
  bool get _listView => _listModes[_navSection] ?? false;

  Future<void> _loadHistory() async {
    try {
      final saved = await _settingsRepository.loadWatchHistory();
      if (!mounted) return;
      setState(() {
        for (final entry in saved.entries) {
          _history.putIfAbsent(entry.key, () => entry.value);
        }
      });
      unawaited(_checkDirectHistory());
    } on Object {
      // 偏好存储不可用时仍允许在本次会话中使用记录。
    }
  }

  void _saveHistory() {
    final settings = _settingsRepository;
    _pendingSave = _pendingSave.then((_) async {
      try {
        await settings.saveWatchHistory(_history);
      } on Object {
        if (mounted) _showWorkflowError('观看记录未能保存到本机');
      }
    });
  }

  Future<void> _savePlaybackOnExit() {
    _trackPlayback(flush: true);
    return _pendingSave;
  }

  void _trackPlayback({bool flush = false}) {
    if (_workflow.endingSession && !flush) return;
    // 返回片库时已经保存过进度，之后打开网址、文件不应再刷新上一部的时间。
    if (_navSection != VimpoNavSection.nowPlaying ||
        _independentProject != null) {
      return;
    }
    if (_video.busy) {
      _recordingKey = null;
      return;
    }
    final path = _video.filePath;
    if (path == null ||
        _video.isRemote ||
        _video.errorText != null ||
        path != _activeMediaPath) {
      return;
    }
    final key = _activeItemDirectory ?? path;
    // 恢复草稿时保持暂停。没有播放过也应保存之后确认的定位，但打开时的零帧
    // 和续播尚未生效的临时目标都不能覆盖上次的真实进度。
    if (_recordingKey != key &&
        (_video.seeking ||
            !_video.playing && _video.actualPosition == Duration.zero)) {
      return;
    }
    if (_video.seeking && !flush) return;
    final now = DateTime.now();
    final old = _history[key];
    final next = (old ?? const WatchEntry()).copyWith(
      position: _video.seeking ? _video.actualPosition : _video.position,
      duration: _video.duration,
      playedAt: now.microsecondsSinceEpoch,
      favorite: old?.favorite ?? false,
      direct: _activeItemDirectory == null,
      itemId: _activeItemId,
      mediaSignature: _activeSignature,
      hasEmbedded: _video.embeddedSubtitleTracks.isNotEmpty
          ? true
          : _video.duration > Duration.zero
          ? false
          : old?.hasEmbedded,
    );
    if (!flush &&
        _recordingKey == key &&
        _wasPlaying == _video.playing &&
        old != null &&
        old.resumable == next.resumable &&
        old.hasEmbedded == next.hasEmbedded &&
        old.mediaSignature == next.mediaSignature) {
      // 连续播放保留近期检查点。暂停、明显跳转或正常退出时直接写入。
      if (_video.playing) {
        if (_lastCheckpoint != null &&
            now.difference(_lastCheckpoint!).inMilliseconds < 750 &&
            (old.position - next.position).abs() < const Duration(seconds: 1)) {
          return;
        }
      } else if (old.position == next.position &&
          old.duration == next.duration) {
        return;
      }
    }
    _wasPlaying = _video.playing;
    _lastCheckpoint = now;
    _recordingKey = key;
    _history[key] = next;
    _saveHistory();
  }

  GlobalKey? _wallMessageKey;

  void _dismissWallFeedback() {
    if (_wallMessageKey?.currentContext != null) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
    }
    _wallMessageKey = null;
  }

  // 片库提示不挡左侧导航。操作按钮的默认行为会使提示一直留在窗口中。
  void _wallFeedback(String message, {VoidCallback? undo}) {
    final narrow = MediaQuery.sizeOf(context).width < 460;
    _wallMessageKey = GlobalKey();
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: _wallMessageKey,
          behavior: SnackBarBehavior.floating,
          width: narrow ? null : 292,
          margin: narrow ? const EdgeInsets.fromLTRB(72, 8, 10, 12) : null,
          hitTestBehavior: HitTestBehavior.deferToChild,
          persist: false,
          duration: Duration(seconds: undo == null ? 3 : 5),
          backgroundColor: StudioColors.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: StudioColors.border),
          ),
          content: Text(
            message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: StudioColors.textPrimary, fontSize: 13),
          ),
          action: undo == null
              ? null
              : SnackBarAction(
                  label: '撤销',
                  textColor: StudioColors.primaryBright,
                  onPressed: undo,
                ),
        ),
      );
  }

  void _toggleFavorite(
    String key, {
    bool direct = false,
    bool allowUndo = false,
  }) {
    final previous = _history[key];
    setState(() {
      final item = direct
          ? null
          : _scannedLibraryItems
                .where((row) => row.watchKey == key)
                .firstOrNull;
      final next =
          (_history[key] ??
                  WatchEntry(
                    direct: direct,
                    itemId: item?.id,
                    mediaSignature: item?.mediaSignature,
                  ))
              .toggleFavorite();
      if (!next.favorite &&
          next.playedAt == 0 &&
          next.subtitles.isEmpty &&
          next.directSource == null) {
        _directThumbnails?.forget(key);
        _history.remove(key);
      } else {
        _history[key] = next;
      }
    });
    _saveHistory();
    if (!allowUndo || previous == null || !previous.favorite) return;
    _wallFeedback(
      '已取消收藏',
      undo: () {
        if (!mounted || _history[key]?.favorite == true) return;
        // 只恢复收藏，不把撤销期间的观看进度一起回滚。
        _toggleFavorite(key, direct: previous.direct);
      },
    );
  }

  void _forgetPlayback(MediaItemRecord item) {
    final key = item.watchKey;
    final previous = _history[key];
    if (previous == null || previous.playedAt == 0) return;
    _directThumbnails?.forget(key);
    setState(() {
      if (_recordingKey == key) _recordingKey = null;
      if (previous.favorite ||
          !previous.subtitles.isEmpty ||
          previous.directSource != null) {
        _history[key] = previous.copyWith(playedAt: 0, position: Duration.zero);
      } else {
        _history.remove(key);
      }
    });
    _saveHistory();
    _wallFeedback(
      '已移除播放记录，文件和收藏已保留',
      undo: () {
        if (!mounted || (_history[key]?.playedAt ?? 0) != 0) return;
        final favorite = _history[key]?.favorite ?? false;
        setState(() {
          _history[key] = previous.favorite == favorite
              ? previous
              : previous.toggleFavorite();
        });
        _saveHistory();
      },
    );
  }

  bool _recoveringMedia = false;

  Future<void> _recoverMedia(
    MediaItemRecord item, [
    MissingMediaAction action = MissingMediaAction.details,
  ]) async {
    if (_recoveringMedia) return;
    _recoveringMedia = true;
    try {
      final directory = item.itemDirectory;
      final entry = _history[item.watchKey];
      final stored = directory == null
          ? null
          : await _readLibraryItemAt(directory);
      final oldPath = item.mediaPath == directory ? '' : item.mediaPath;
      if (directory != null &&
          (stored?.id != item.id || (stored?.linkedVideo ?? '') != oldPath)) {
        _refreshFileStatus();
        if (mounted) _showWorkflowError('条目已改变，请重试');
        return;
      }
      TranscriptionResult? result;
      try {
        final external = entry?.subtitles.external;
        if (external != null) {
          result = await external.load();
        } else if (directory != null && (entry?.audioTrackIndex ?? 0) == 0) {
          result = (await loadVimpoBundle(Directory(directory))).result;
        }
        if (result?.isEmpty != false && oldPath.isNotEmpty) {
          result =
              (await widget.subtitleCache
                      .forAudioTrack(entry?.audioTrackIndex ?? 0)
                      .readForRelink(oldPath))
                  ?.result;
        }
      } on Object {
        // 字幕损坏或卷不可读不应阻止文件定位，也不改写字幕。
      }
      if (!mounted) return;
      final path = await showDialog<String>(
        context: context,
        builder: (context) => MediaRelinkDialog(
          item: item.duration == Duration.zero && entry != null
              ? item.copyWith(duration: entry.duration)
              : item,
          action: action,
          signature: stored?.mediaSignature ?? entry?.mediaSignature,
          subtitles: result,
          probe: _durationProbe,
          pickFile: () => _pickReplacement(deferAccess: true),
          onConfirm: (path, signature, duration) async {
            if (!mounted ||
                _playerTranscribing.containsKey(item.watchKey) ||
                _autoTranscribe.taskFor(item.id)?.isTerminal == false) {
              throw StateError('请等当前字幕任务结束后再定位');
            }
            await _clipOperations;
            if (directory == null) {
              await _relinkDirectFile(oldPath, path, signature);
              return;
            }
            if (!p.equals(p.dirname(directory), _currentLibraryPath)) {
              throw StateError('当前影视库已改变，请返回原库重试');
            }
            if (_library.libraryPath != _currentLibraryPath) {
              await _library.open(_currentLibraryPath);
            } else if (_library.itemDirectoryFor(item.id) == null) {
              await _library.refresh();
            }
            if (!mounted || _library.itemDirectoryFor(item.id) != directory) {
              throw StateError('原条目已改变，请刷新后重试');
            }
            await _library.relinkMedia(
              item.id,
              path,
              expectedDirectory: directory,
              expectedPath: oldPath,
              expectedSignature: signature,
              duration: duration,
            );
            if (_library.error != null ||
                _library.itemById(item.id)?.linkedVideo != path) {
              throw StateError(_library.error ?? '无法更新文件位置，请重试');
            }
          },
        ),
      );
      if (!mounted || path == null) return;
      final direct = directory == null;
      if (!direct &&
          oldPath.isNotEmpty &&
          oldPath != path &&
          stored?.mediaSignature != null) {
        try {
          if (await LibraryItem.sampleMedia(path) == stored!.mediaSignature) {
            await widget.subtitleCache.copyForRelink(oldPath, path);
          }
        } on Object {
          if (mounted) _showWorkflowError('已定位原片，已有字幕缓存保留在原位置');
        }
      }
      if (!mounted) return;
      final updated = item.copyWith(
        id: direct ? path : item.id,
        title: direct ? p.basename(path) : item.title,
        mediaPath: path,
        taskPhase: MediaTaskPhase.completed,
      );
      setState(() {
        _playQueue = [
          for (final other in _playQueue)
            if (other.watchKey == item.watchKey) updated else other,
        ];
        _missingDirect.remove(oldPath);
        if (direct && path != oldPath) {
          final manual = _queueSubtitles.remove(oldPath);
          if (manual != null) _queueSubtitles[path] = manual;
        }
        if (_recognitionKey == item.watchKey && oldPath != path) {
          // 暂停在后台的旧文件句柄不能再向旧路径写进度。下次进入当前播放时再开新文件。
          _relinkedCurrent = (oldPath: oldPath, item: updated);
          _recordingKey = null;
        }
      });
      _refreshFileStatus();
      _wallFeedback(
        path == oldPath
            ? '已重新连接「${item.title}」'
            : '已重新定位到「${p.basename(path)}」',
      );
    } finally {
      _recoveringMedia = false;
      if (Platform.isAndroid) await AndroidMediaDocuments.discard();
    }
  }

  Future<void> _relinkDirectFile(
    String oldPath,
    String newPath,
    String signature,
  ) async {
    await _pendingSave;
    final original = _history[oldPath];
    if (original == null || !original.direct) throw StateError('原播放记录已改变，请重试');
    if (_history.containsKey(newPath) ||
        _activeMediaPath == newPath ||
        _playQueue.any((item) => item.mediaPath == newPath)) {
      throw StateError('所选文件已有播放记录或正在队列中，请检查文件');
    }
    final settings = _settingsRepository;
    // 先排除片段冲突。目标已有独立字幕时，也不应留下错误的片段标记。
    await settings.copyDirectClips(oldPath, newPath, checkOnly: true);
    await widget.subtitleCache.copyForRelink(oldPath, newPath);
    await settings.copyDirectClips(oldPath, newPath);
    final updated = original.copyWith(mediaSignature: signature);
    // 写入成功后再切换可见记录，旧路径的缓存和标记保留为副本。
    await settings.saveWatchHistory(
      {..._history, newPath: updated}..remove(oldPath),
    );
    _history
      ..remove(oldPath)
      ..[newPath] = updated;
  }

  Future<String?> _pickReplacement({bool deferAccess = false}) async {
    final path = await _pickFile(deferAccess: deferAccess);
    if (path == null) return null;
    return _workflow.normalizeRecentProjectPath(path);
  }

  Future<void> _playFromWall(
    MediaItemRecord item, {
    bool restart = false,
    List<MediaItemRecord> queue = const [],
    bool restoreSubtitles = true,
  }) async {
    final entry = _history[item.watchKey];
    if (item.itemDirectory != null &&
        !await Directory(item.itemDirectory!).exists()) {
      if (mounted) _showWorkflowError('找不到影视库条目：${item.title}');
      return;
    }
    if (!mounted) return;
    final direct = entry?.direct == true && item.itemDirectory == null;
    if ((direct || item.itemDirectory != null) &&
        !isNetworkMediaSource(item.mediaPath) &&
        (item.missing || !await _mediaFileExists(item.mediaPath))) {
      if (mounted) {
        if (!item.missing) _refreshFileStatus();
        await _recoverMedia(item);
      }
      return;
    }
    if (!mounted) return;
    if (direct) {
      return _playLocalFile(
        source: item.mediaPath,
        restart: restart,
        queue: queue,
      );
    }
    if (item.itemDirectory != null && !_sameLibraryItem(entry, item)) {
      _refreshFileStatus();
      _showWorkflowError('条目已更换，请刷新后重新打开');
      return;
    }
    if (item.itemDirectory != null && !isNetworkMediaSource(item.mediaPath)) {
      final signature = item.mediaSignature ?? entry?.mediaSignature;
      final current = signature == null
          ? null
          : await LibraryItem.sampleMedia(item.mediaPath);
      if (signature != null && current != signature) {
        if (!mounted) return;
        // 同一挂载位置可能已经换成另一块磁盘，不得向旧记录写入新文件的进度。
        final missing = item.copyWith(taskPhase: MediaTaskPhase.missing);
        setState(() {
          _scannedLibraryItems = [
            for (final row in _scannedLibraryItems)
              if (row.watchKey == item.watchKey) missing else row,
          ];
        });
        await _recoverMedia(
          missing,
          current == null
              ? MissingMediaAction.details
              : MissingMediaAction.changed,
        );
        return;
      }
    }
    if (!mounted) return;
    _dismissWallFeedback();
    _recordingKey = null;
    await _handleOpenMediaRecord(
      item,
      queue: queue,
      restart: restart,
      restoreSubtitles: restoreSubtitles,
    );
    if (!mounted ||
        _navSection != VimpoNavSection.nowPlaying ||
        _video.filePath != _activeMediaPath ||
        _video.errorText != null ||
        _video.filePath == null ||
        _video.busy) {
      return;
    }
    // 已有记录的续播和播放列表的首次播放只发一次播放指令。
    if ((_activeItemDirectory ?? _activeMediaPath) == item.watchKey) {
      await _resume(entry, restart: restart);
    }
  }

  Future<void> _openWatchedFile(
    String path,
    WatchEntry? entry, {
    bool restart = false,
    bool restoreSubtitles = true,
  }) {
    _trackDocuments.clear();
    final local = Platform.isAndroid && !isNetworkMediaSource(path);
    // Android 重建视频表面时，第一条 seek 可能早于首帧。打开时就指定续播点，
    // 后续仍由 _resume 校准位置。选择「从头播放」只重置时间，保留字幕选择。
    return _video.open(
      path,
      initialPosition: local && !restart && entry != null && entry.resumable
          ? entry.position
          : null,
      initialSubtitleTrack: local && restoreSubtitles
          ? entry?.subtitles.embeddedId
          : null,
      initialAudioTrackIndex: Platform.isMacOS && entry?.autoAudioTrack == false
          ? entry?.audioTrackIndex
          : null,
    );
  }

  Future<void> _resume(
    WatchEntry? entry, {
    bool restart = false,
    bool autoplay = true,
  }) async {
    final path = _video.filePath;
    if (!restart && entry != null && entry.resumable) {
      // 原生 open 返回时解复用器可能还未就绪，过早 seek 会被忽略。
      if (_video.duration == Duration.zero) {
        final ready = Completer<void>();
        void checkReady() {
          if (!ready.isCompleted &&
              (_video.duration > Duration.zero ||
                  _video.filePath != path ||
                  _video.errorText != null)) {
            ready.complete();
          }
        }

        _video.addListener(checkReady);
        try {
          await ready.future.timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
        } finally {
          _video.removeListener(checkReady);
        }
        if (!mounted ||
            _video.filePath != path ||
            _video.errorText != null ||
            _navSection != VimpoNavSection.nowPlaying ||
            _video.playing ||
            _video.seeking) {
          return;
        }
      }
      if (!Platform.isAndroid ||
          (_video.actualPosition - entry.position).abs() >
              const Duration(milliseconds: 80)) {
        await _video.seek(entry.position);
      }
    }
    if (autoplay &&
        mounted &&
        _video.filePath == path &&
        !_video.playing &&
        _navSection == VimpoNavSection.nowPlaying) {
      await _video.playOrPause();
    }
  }

  bool _sameLibraryItem(WatchEntry? entry, MediaItemRecord item) =>
      (entry?.itemId == null || entry!.itemId == item.id) &&
      (entry?.mediaSignature == null ||
          item.mediaSignature == null ||
          entry!.mediaSignature == item.mediaSignature);

  // 只在当前库内关联唯一的原路径。文件副本即使采样一致，也不共享记录。
  MediaItemRecord? _linkedItem(String path, String? signature) {
    if (signature == null || _libraryOffline) return null;
    final matches = _scannedLibraryItems.where(
      (item) =>
          !item.missing &&
          item.itemDirectory != null &&
          p.equals(p.dirname(item.itemDirectory!), _currentLibraryPath) &&
          p.equals(item.mediaPath, path) &&
          item.mediaSignature == signature,
    );
    if (matches.length != 1) return null;
    final item = matches.single;
    final entry = _history[item.watchKey];
    if (!_sameLibraryItem(entry, item)) return null;
    return item;
  }

  Future<bool> _linkHistory(MediaItemRecord item, String directPath) async {
    final dir = item.itemDirectory;
    final signature = item.mediaSignature;
    final original = _history[directPath];
    final existing = _history[dir];
    if (original == null) return true;
    if (dir == null ||
        signature == null ||
        !original.direct ||
        original.mediaSignature != signature ||
        !p.equals(item.mediaPath, directPath) ||
        !_sameLibraryItem(existing, item) ||
        _playerTranscribing.containsKey(directPath)) {
      return false;
    }
    try {
      await _settingsRepository.backupWatchEntries({
        directPath: original,
        dir: ?existing,
      });
    } on Object {
      if (mounted) _showWorkflowError('无法备份观看记录，已保留两份原记录');
      return false;
    }
    if (!mounted || !p.equals(p.dirname(dir), _currentLibraryPath)) {
      return false;
    }
    if (!identical(_history[directPath], original) ||
        !identical(_history[dir], existing)) {
      return !_history.containsKey(directPath) &&
          _history[dir]?.itemId == item.id;
    }
    setState(() {
      _directThumbnails?.forget(directPath);
      _history.remove(directPath);
      _history[dir] = original.linkTo(
        path: directPath,
        id: item.id,
        signature: signature,
        existing: existing,
      );
      final manual = _queueSubtitles.remove(directPath);
      if (manual != null) _queueSubtitles[dir] = manual;
      if (_recognitionKey == directPath && _activeSignature == signature) {
        _activeItemDirectory = dir;
        _activeItemId = item.id;
        _recordingKey = null;
      }
      _playQueue = [
        for (final row in _playQueue)
          if (row.watchKey == directPath) item else row,
      ];
    });
    _saveHistory();
    return true;
  }

  Future<void> _reconcileHistory(int generation) async {
    await _historyLoaded;
    if (!mounted ||
        generation != _scanGeneration ||
        widget.legacyStudio ||
        _libraryOffline) {
      return;
    }
    // 资料库被替换、条目目录被复用时，保留原记录但不能套用到新条目上。
    for (final item in _scannedLibraryItems) {
      final key = item.watchKey;
      final saved = _history[key];
      if (saved == null ||
          saved.direct ||
          key == _activeItemDirectory ||
          _sameLibraryItem(saved, item)) {
        continue;
      }
      try {
        await _settingsRepository.backupWatchEntries({key: saved});
      } on Object {
        if (mounted) _showWorkflowError('无法备份原条目的观看记录，请检查本机存储');
        continue;
      }
      if (!mounted || generation != _scanGeneration) return;
      if (identical(_history[key], saved)) {
        setState(() => _history.remove(key));
        _saveHistory();
      }
    }
    // 仅给同一路径确实存在两套记录的旧版本做一次核对和迁移。
    final direct = {
      for (final e in _history.entries)
        if (e.value.direct) p.normalize(e.key): e.key,
    };
    if (direct.isEmpty) return;
    for (final item in _scannedLibraryItems) {
      final path = direct[p.normalize(item.mediaPath)];
      if (path == null ||
          item.missing ||
          item.mediaSignature == null ||
          _history[path]?.mediaSignature != item.mediaSignature ||
          _linkedItem(path, item.mediaSignature)?.id != item.id) {
        continue;
      }
      final sampled = await LibraryItem.sampleMedia(path);
      if (!mounted || generation != _scanGeneration) return;
      if (sampled == item.mediaSignature) await _linkHistory(item, path);
    }
  }

  Future<void> _initLibrary() async {
    if (widget.settings != null || Platform.isAndroid) {
      try {
        _defaultLibraryPath =
            await _settingsRepository.resolveDefaultLibraryPath();
        final String path = await _settingsRepository.loadLibraryPath();
        if (Platform.isAndroid && path == _defaultLibraryPath) {
          await _ensureLibraryRoot(Directory(path));
        }
        if (!mounted) return;
        setState(() {
          _currentLibraryPath = path;
        });
      } on Object catch (error) {
        if (mounted && Platform.isAndroid) {
          _showWorkflowError('无法打开应用内影视库：$error');
        }
      }
    }
    await _scanLibrary();
    if (mounted && !_libraryOffline) _syncLibraryController();
  }

  Future<SubtitleAvailability> _lookupCaptions(
    MediaItemRecord item, {
    String? scope,
  }) async {
    final watch = _history[item.watchKey];
    final external = watch?.subtitles.external;
    final library = item.availability;
    if (!item.missing &&
        watch?.hasEmbedded == true &&
        watch?.subtitles.embeddedId != null) {
      return SubtitleAvailability.embedded;
    }
    if (external != null) return _subtitleIndex.external(external);
    if (library?.available == true && (watch?.audioTrackIndex ?? 0) == 0) {
      return library!;
    }
    if (isNetworkMediaSource(item.mediaPath)) {
      return library ?? SubtitleAvailability.unknown;
    }
    try {
      final found = await _subtitleIndex.cached(
        widget.subtitleCache.forAudioTrack(watch?.audioTrackIndex ?? 0),
        item.mediaPath,
        scope ?? localSubtitleCacheScope(widget.controller.config),
        offline: item.missing,
      );
      if (found.available || item.missing) return found;
    } on Object {
      return SubtitleAvailability.unknown;
    }
    if (watch?.hasEmbedded == true) return SubtitleAvailability.embedded;
    if (library?.source == SubtitleSource.libraryMissing) return library!;
    if (watch?.hasEmbedded == null) return SubtitleAvailability.unknown;
    return SubtitleAvailability.none;
  }

  Future<void> _refreshCaptions() async {
    if (!mounted || widget.legacyStudio) return;
    final generation = ++_captionScan;
    final scope = localSubtitleCacheScope(widget.controller.config);
    final files = [
      ..._scannedLibraryItems,
      for (final row in _history.entries)
        if (row.value.direct)
          MediaItemRecord(
            id: row.key,
            title: '',
            mediaPath: row.key,
            taskPhase: _missingDirect.containsKey(row.key)
                ? MediaTaskPhase.missing
                : MediaTaskPhase.idle,
          ),
    ];
    final next = <String, SubtitleAvailability>{};
    for (final item in files) {
      if (!mounted || generation != _captionScan) return;
      next[item.watchKey] = await _lookupCaptions(item, scope: scope);
    }
    if (!mounted || generation != _captionScan) return;
    if (scope != localSubtitleCacheScope(widget.controller.config)) {
      unawaited(_refreshCaptions());
      return;
    }
    if (!mapEquals(next, _captions)) setState(() => _captions = next);
  }

  Map<String, SubtitleAvailability> _wallCaptions() {
    final current = widget.controller.result;
    final info = Map.of(_captions);
    final paths = {
      for (final item in _scannedLibraryItems) item.watchKey: item.mediaPath,
    };
    for (final entry in _history.entries) {
      final key = entry.key;
      final path = entry.value.direct ? key : paths[key];
      if (path == null || isNetworkMediaSource(path)) continue;
      final known = info[key] ?? SubtitleAvailability.unknown;
      if (known.brokenExternal || known.source == SubtitleSource.offlineCache) {
        continue;
      }
      if (key == _recognitionKey &&
          widget.controller.filePath == path &&
          current != null &&
          !current.isEmpty &&
          !identical(current, _generatedSubtitles) &&
          !known.available &&
          !widget.controller.busy) {
        info[key] = SubtitleAvailability.fromResult(
          SubtitleSource.loaded,
          current,
        );
      } else if (!known.available && _workflow.hasSubtitleDraft(path)) {
        info[key] = SubtitleAvailability.draft;
      }
    }
    return info;
  }

  PlaybackSubtitles get _playbackSubtitles =>
      _history[_recognitionKey]?.subtitles ?? const PlaybackSubtitles();

  void _rememberSubtitles(PlaybackSubtitles next) {
    final key = _recognitionKey;
    if (!mounted ||
        key == null ||
        _independentProject != null ||
        _video.isRemote ||
        _video.filePath != _activeMediaPath) {
      return;
    }
    final entry =
        _history[key] ??
        WatchEntry(
          direct: _activeItemDirectory == null,
          mediaSignature: _activeSignature,
          itemId: _activeItemId,
        );
    setState(() => _history[key] = entry.copyWith(subtitles: next));
    _saveHistory();
  }

  Future<void> _checkDirectHistory() async {
    final generation = ++_historyScan;
    final missing = <String, bool>{};
    final paths = _history.entries
        .where((e) => e.value.direct)
        .map((e) => e.key)
        .toList();
    for (final path in paths) {
      if (!mounted || generation != _historyScan) return;
      final known = _history[path]?.mediaSignature;
      if (!await _mediaFileExists(path) ||
          _missingDirect.containsKey(path) &&
              known != null &&
              await LibraryItem.sampleMedia(path) != known) {
        missing[path] = await widget.subtitleCache
            .forAudioTrack(_history[path]?.audioTrackIndex ?? 0)
            .hasSavedResult(path);
      }
    }
    if (!mounted || generation != _historyScan) return;
    if (!mapEquals(_missingDirect, missing)) {
      for (final path in missing.keys) {
        _directThumbnails?.forget(path);
      }
      setState(() => _missingDirect = missing);
      // 媒体和片库的磁盘检查并行，卷恢复后再补上刚刚找回的直开文件。
      unawaited(_refreshCaptions());
    }
  }

  void _refreshFileStatus() {
    if (widget.legacyStudio) return;
    unawaited(_checkDirectHistory());
    unawaited(_scanLibrary());
  }

  // 默认库在首次导入时才创建。曾经连接的库或外接卷消失时，不能在原路径另建空库。
  bool _requiresExistingLibrary(String path) =>
      path.isNotEmpty &&
      (path == _lastConnectedLibrary ||
          path != _defaultLibraryPath);

  Future<void> _scanLibrary() async {
    final generation = ++_scanGeneration;
    final path = _currentLibraryPath;
    final scanned = await scanVimpoLibrary(
      path,
      previouslyMissing: {
        for (final item in _scannedLibraryItems)
          if (item.missing) item.mediaPath,
      },
    );
    final available =
        path.isNotEmpty &&
        (scanned.isNotEmpty || await Directory(path).exists());
    if (!mounted ||
        generation != _scanGeneration ||
        path != _currentLibraryPath) {
      return;
    }
    final reconnected = _libraryOffline && available;
    setState(() {
      _scannedLibraryItems = scanned;
      _unavailableLibrary = !available && _requiresExistingLibrary(path)
          ? path
          : null;
      if (available) _lastConnectedLibrary = path;
    });
    if (reconnected) unawaited(_openLibraryAndBackfill(path));
    if (!widget.legacyStudio) {
      await _reconcileHistory(generation);
      if (mounted && generation == _scanGeneration) {
        unawaited(_refreshCaptions());
      }
    }
  }

  Widget? _wallNotice() {
    final draft = _recoveryNotice();
    if (!_libraryOffline && _timelineDrafts.isEmpty && !_editor.modified) {
      return draft;
    }
    Widget editNotice(
      String text,
      String action,
      String key,
      VoidCallback onTap,
    ) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      child: Row(
        children: [
          Icon(Icons.movie_edit, size: 18, color: StudioColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(key: Key(key), onPressed: onTap, child: Text(action)),
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_editor.modified)
          editNotice(
            context.ui('%1 · 剪辑未保存', [
              _editor.projectName ?? context.ui('未命名工程'),
            ]),
            context.ui('继续剪辑'),
            'resumeTimeline',
            _showTimeline,
          ),
        if (_timelineDrafts.isNotEmpty)
          editNotice(
            context.ui('有 %1 份未保存的剪辑工程', [_timelineDrafts.length]),
            context.ui('查看剪辑草稿'),
            'reviewTimelineDraft',
            _reviewTimeline,
          ),
        ?draft,
        if (_libraryOffline)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.folder_off_outlined,
                  size: 17,
                  color: StudioColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message: _currentLibraryPath,
                    child: Text(
                      '影视库暂不可用，请检查磁盘连接',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: StudioColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('wallReconnectLibrary'),
                  onPressed: () async {
                    await _scanLibrary();
                    if (mounted && _libraryOffline) {
                      _wallFeedback('仍无法连接影视库，请检查磁盘和访问权限');
                    }
                  },
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
      ],
    );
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
      enabled = (await _settingsRepository.loadVideoViewingSettings())
          .fullscreenOnOpen;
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
      final String manifest = (await repository.loadUpdateManifestUrl()).trim();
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
                _selectSection(VimpoNavSection.settings);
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

  static const _fileMenu = MethodChannel('vsasr/file_menu');
  bool _openFilesPending = false;
  bool _readingOpenFiles = false;
  bool _openingPanel = false;
  final _openFileFocus = FocusNode(debugLabel: '打开文件播放');
  final _openUrlFocus = FocusNode(debugLabel: '打开网址');

  Future<void> _openForPlayback() => _openCommand(StartupAction.file);
  Future<void> _openStreamPanel() => _openCommand(StartupAction.url);

  // 原生菜单、快捷键和首页共用一个入口。系统选取器不一定会产生 Flutter 路由。
  Future<void> _openCommand(StartupAction action) async {
    if (_openingPanel || ModalRoute.isCurrentOf(context) != true) return;
    _openingPanel = true;
    final original = FocusManager.instance.primaryFocus;
    final section = _navSection;
    final media = _video.filePath;
    try {
      switch (action) {
        case StartupAction.file:
          await _playLocalFile();
        case StartupAction.url:
          await _askForStream();
        case StartupAction.libraryImport:
          await _openFile();
        case StartupAction.project:
          await _openProject();
        case StartupAction.models:
          _openModelSettings();
        case StartupAction.settings:
          if (_navSection == VimpoNavSection.nowPlaying) {
            await _openPlayerSettings();
          } else {
            await _openSettings();
          }
      }
    } finally {
      _openingPanel = false;
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        if (section == _navSection && media == _video.filePath) {
          final target = switch (action) {
            StartupAction.file => _openFileFocus,
            StartupAction.url => _openUrlFocus,
            _ => original,
          };
          if (target?.context != null && target!.canRequestFocus) {
            target.requestFocus();
          } else if (original?.context != null && original!.canRequestFocus) {
            original.requestFocus();
          }
        }
        if (_openFilesPending) unawaited(_readOpenFiles());
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 对话框关闭后再处理 Finder 的请求，避免在用户编辑或确认时切走影片。
    if (Platform.isMacOS &&
        ModalRoute.isCurrentOf(context) == true &&
        _openFilesPending) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_readOpenFiles());
      });
    }
  }

  Future<void> _readOpenFiles() async {
    _openFilesPending = true;
    if (_readingOpenFiles || _openingPanel) return;
    _readingOpenFiles = true;
    try {
      while (mounted && ModalRoute.isCurrentOf(context) == true) {
        _openFilesPending = false;
        final paths = await _fileMenu.invokeListMethod<String>('takeOpenFiles');
        if (!mounted) return;
        if (paths == null || paths.isEmpty) {
          if (_openFilesPending) continue;
          break;
        }
        await _dropOnPlayer(paths);
        _openFilesPending = true;
      }
    } on MissingPluginException {
      _openFilesPending = false;
    } finally {
      _readingOpenFiles = false;
    }
  }

  Future<void> _attachFileMenu() async {
    try {
      await _fileMenu.invokeMethod<void>('attach');
    } on MissingPluginException {
      return;
    }
    if (!mounted) return;
    _fileMenu.setMethodCallHandler((call) async {
      if (mounted && call.method == 'filesAvailable') {
        await _readOpenFiles();
        return;
      }
      if (!mounted ||
          call.method != 'command' ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final action = StartupAction.fromMenu(call.arguments);
      if (action != null) return _openCommand(action);
      switch (call.arguments) {
        case 'file.find':
          _findInLibrary();
        case 'file.grid':
          _setWallLayout(false);
        case 'file.list':
          _setWallLayout(true);
      }
    });
    await _readOpenFiles();
  }

  @override
  void initState() {
    super.initState();
    if (!widget.legacyStudio) WidgetsBinding.instance.addObserver(this);
    unawaited(_loadWatermark());
    _workflow = HomeWorkflowCoordinator(
      controller: widget.controller,
      live: widget.live,
      settings: widget.settings,
      autosave: widget.autosaveStore ?? const FileProjectAutosaveStore(),
      batchQueue: widget.batchQueueStore ?? const BatchQueueStore(),
      performanceLog: widget.performanceLogStore ?? PerformanceLogStore(),
      onError: _showWorkflowError,
      onConfirmExit: _confirmTimelineExit,
      onSavePlayback: widget.legacyStudio ? null : _savePlaybackOnExit,
    )..init();
    _autoTranscribe.addListener(_onAutoTranscribeChanged);
    unawaited(_loadTranslationTarget());
    if (!widget.legacyStudio) {
      _video.addListener(_trackPlayback);
      _video.addListener(_observeAudioChoice);
      _observedModelId = widget.controller.config.modelId;
      widget.controller.addListener(_observeModelChoice);
      _pendingSave = _historyLoaded = _loadHistory();
      if (Platform.isMacOS) unawaited(_loadDirectThumbnails());
      unawaited(_loadQueueAutoplay());
    }
    // build 之后再查模型，避免在 initState 里同步 notifyListeners。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final modelCheck = widget.controller.refreshModel();
      _initialLibrary = _initLibrary();
      if (!widget.legacyStudio) {
        unawaited(_loadTimelineDrafts());
        unawaited(
          Future.wait([modelCheck, _pendingSave]).then((_) async {
            if (mounted && Platform.isMacOS) await _attachFileMenu();
            // Finder 已有待打开的文件时，优先交给原生文件队列。
            if (!mounted || _video.filePath != null || _video.busy) return;
            final action = widget.startupAction;
            if (action != null) await _openCommand(action);
          }),
        );
      }
      unawaited(_workflow.loadRecentProjects());
      unawaited(
        _workflow.loadRecovery(
          inlineRecovery: !widget.legacyStudio,
          onProjectRecovery: _showProjectRecoveryPrompt,
          onBatchRecovery: _showBatchRecoveryPrompt,
        ),
      );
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
    // 只恢复队列，不自动执行。Finder 打开媒体时无需先处理批量弹窗。
    if (!widget.legacyStudio) return Future<bool?>.value(true);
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

  String _draftLabel(VsasrProject project) {
    final name = project.mediaPath == null
        ? '未关联媒体文件'
        : p.basename(project.mediaPath!);
    final result = project.result;
    final source = subtitleSourceLabel(result);
    final target = result.translationLanguage.trim();
    final translated = result.segments.any(
      (s) => s.translation?.trim().isNotEmpty == true,
    );
    final time = _workflow.draftModified;
    return [
      name,
      if (translated && target.isNotEmpty)
        '$source → ${translationTargetLabel(target)}'
      else
        translated ? '$source · 双语' : source,
      result.isEmpty ? '已清空字幕' : '${result.length} 句字幕',
      if (time != null) draftTime(time),
    ].join(' · ');
  }

  Widget? _recoveryNotice() {
    final project = _workflow.recoveryPreview;
    if (project == null) return null;
    final label = _draftLabel(project);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: BoxDecoration(
        color: StudioColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final summary = Row(
            children: [
              Icon(
                CupertinoIcons.doc_text,
                size: 18,
                color: StudioColors.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '有未保存的字幕草稿',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: StudioColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          final actions = Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: () => _workflow.reviewDraft(_confirmDiscard),
                child: const Text('丢弃…'),
              ),
              TextButton(
                onPressed: _workflow.postponeDraft,
                child: const Text('稍后'),
              ),
              FilledButton(
                onPressed: () => _workflow.reviewDraft(_restoreProject),
                child: Text(context.ui('恢复字幕草稿')),
              ),
            ],
          );
          return box.maxWidth < 490
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [summary, actions],
                )
              : Row(
                  children: [
                    Expanded(child: summary),
                    actions,
                  ],
                );
        },
      ),
    );
  }

  Future<bool?> _confirmDiscard(VsasrProject project) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('丢弃这份草稿？'),
      content: Text('${_draftLabel(project)}\n此操作无法撤销。原媒体和已保存的项目不会受影响。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: StudioColors.error),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('丢弃草稿'),
        ),
      ],
    ),
  );

  Future<bool?> _showProjectRecoveryPrompt(VsasrProject project) async {
    if (!mounted) return null;
    final recover = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.ui('发现未保存的字幕草稿')),
        content: Text(_draftLabel(project)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('丢弃…'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_workflow.draftCount > 1 ? '稍后 · 下一份' : '稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.ui('恢复字幕草稿')),
          ),
        ],
      ),
    );
    if (!mounted || recover == null) return null;
    if (!recover) return _confirmDiscard(project);
    return _restoreProject(project);
  }

  Future<bool?> _restoreProject(VsasrProject project) async {
    if (!mounted) return null;
    try {
      ++_subtitleLoad;
      await widget.controller.loadProject(project);
      await _checkProjectMedia();
      if (!mounted) return null;
      if (!widget.legacyStudio) {
        final path = widget.controller.filePath;
        if (path != null && await _mediaFileExists(path)) {
          if (!mounted) return null;
          final item = _scannedLibraryItems
              .where((entry) => entry.mediaPath == path)
              .firstOrNull;
          final directory = item?.itemDirectory;
          await _openWatchedFile(path, _history[directory ?? path]);
          if (!mounted || _video.filePath != path || _video.errorText != null) {
            if (mounted) _showWorkflowError(_video.errorText ?? '无法打开原媒体');
            return null;
          }
          final clips = directory == null
              ? <LibraryClip>[]
              : await _readClipsAt(directory);
          if (!mounted || _video.filePath != path) return null;
          setState(() {
            _navSection = VimpoNavSection.nowPlaying;
            _independentProject = null;
            _activeSignature = _history[directory ?? path]?.mediaSignature;
            _activeMediaPath = path;
            _activeMovieTitle = item?.title ?? p.basename(path);
            _activeItemDirectory = directory;
            _activeItemId = item?.id;
            _activeClips = clips;
            _streamSource = null;
            _playQueue = const [];
            _queueSubtitles.clear();
          });
          if (directory == null) _restoreDirectClips(path);
          await _resume(_history[directory ?? path], autoplay: false);
        } else if (mounted) {
          unawaited(_openEditor());
        }
      }
      if (mounted) _showWorkflowError('已恢复上次自动保存的项目');
      return true;
    } on Object catch (error) {
      if (mounted) _showWorkflowError('恢复项目失败：$error');
      return null;
    }
  }

  Future<String?> _pickFile({bool deferAccess = false}) async {
    final PickFile? injected = widget.pickFile;
    if (injected != null) return injected();
    if (Platform.isAndroid) {
      final files = await AndroidMediaDocuments.pick(
        kSupportedAudioExtensions,
        deferAccess: deferAccess,
      );
      return files.firstOrNull;
    }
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
        final provider = await _resolveStudioTranslationProvider(settings);
        if (provider == null) return null;
        if (!mounted || !await confirmThirdPartyTranslation(
          context, settings: settings, batch: true,
        ) || !mounted) {
          if (provider is ClosableTranslationProvider) provider.close();
          return null;
        }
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
    return saved == null ? null : _exporter.savedLocation(saved);
  }

  /// 读设置里的水印配置并解析可用字体。读失败保持默认（关闭）。
  Future<void> _loadWatermark() async {
    try {
      final WatermarkSettings settings = await _settingsRepository
          .loadWatermarkSettings();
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

  Future<void> _askForStream() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const NetworkStreamDialog(),
    );
    if (mounted && url != null) await _openNetworkStream(url);
  }

  /// 播一个网络地址：媒体直链（mp4 / m3u8 等）直接喂播放器，
  /// 网页地址（B 站、YouTube 之类）先用 yt-dlp 解析出直链再播。
  ///
  /// 网络串流没有本地文件：不建条目目录、不写片段、也不启动识别。
  /// 旧的识别结果要清掉，否则上一部片子的字幕会压在这条流上。
  Future<void> _openNetworkStream(
    String url, {
    List<MediaItemRecord> queue = const [],
  }) async {
    final String pageUrl = url.trim();
    if (pageUrl.isEmpty) return;
    _dismissWallFeedback();
    if (_video.busy || widget.controller.busy) {
      _showWorkflowError('当前任务进行中，请稍后切换影片');
      return;
    }
    final previousPath = _video.filePath;

    String mediaUrl = pageUrl;
    RemoteSourceRef? remote;
    if (!looksLikeDirectMediaUrl(pageUrl)) {
      final String? ytDlp = await _ensureYtDlpPath();
      if (!mounted) return;
      if (ytDlp == null) {
        // 没有 yt-dlp 就按原样交给播放器碰碰运气，但要把原因说清楚。
        _showWorkflowError('未找到 yt-dlp，网页地址可能无法直接播放；可在「下载」页部署组件后重试');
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
    // 解析地址期间可能已切换了影片，过期结果不应覆盖新画面和字幕。
    if (!mounted ||
        _video.filePath != previousPath ||
        _video.busy ||
        widget.controller.busy) {
      return;
    }

    _trackPlayback(flush: true);
    await _video.open(mediaUrl);
    if (!mounted) return;
    final String? openError = _video.errorText;
    if (openError != null && !_video.networkFailed) {
      // open() 不抛异常，失败只写进 errorText；不提示的话界面就一声不响地停在旧画面。
      _showWorkflowError(openError);
      return;
    }
    widget.controller.clearResult();
    final ({String mediaPath, RemoteSourceRef ref})? stream = remote == null
        ? null
        : (mediaPath: mediaUrl, ref: remote);
    setState(() {
      _independentProject = null;
      _activeSignature = null;
      _activeMediaPath = mediaUrl;
      _activeMovieTitle = mediaSourceLabel(pageUrl);
      _playQueue = [
        for (final item in queue)
          if (item.id == pageUrl) item.copyWith(mediaPath: mediaUrl) else item,
      ];
      _activeItemDirectory = null;
      _activeItemId = null;
      _activeClips = <LibraryClip>[];
      _streamSource = stream;
      _navSection = VimpoNavSection.nowPlaying;
    });
    if (!_video.networkFailed && !_video.playing) await _video.playOrPause();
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
      final DownloadCookieOptions cookies = await _settingsRepository
          .loadDownloadCookieOptions();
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

  Future<String?> _timelineFile(
    String title,
    List<String> extensions, {
    String? name,
  }) async {
    if (Platform.isMacOS) {
      return _fileMenu.invokeMethod<String>('timelineFile', {
        'title': title,
        'extensions': extensions,
        'name': ?name,
      });
    }
    if (name == null) {
      final file = await FilePicker.pickFile(
        dialogTitle: title,
        type: FileType.custom,
        allowedExtensions: extensions,
      );
      return file?.path;
    }
    // file_picker 12 的 saveFile 会立即写入，不能用空字节占位。
    final directory = await FilePicker.getDirectoryPath(dialogTitle: title);
    if (directory == null) return null;
    final path = p.join(directory, p.basename(name));
    if (await File(path).exists()) {
      throw FileSystemException('目录中已有同名文件，请选择其他目录', path);
    }
    return path;
  }

  Future<String?> _pickEditorSubtitleFile() async {
    final path = await _timelineFile('导入成片字幕', ['srt', 'vtt', 'ass', 'ssa']);
    if (path == null) return null;
    final result = parseSubtitleText(
      await File(path).readAsString(),
      format: p.extension(path),
    );
    if (result.isEmpty) throw const FormatException('没有可用的字幕，请检查文件');
    return path;
  }

  Future<String?> _pickEditorExportPath(String suggestedName) {
    final ext = p.extension(suggestedName).toLowerCase().substring(1);
    final title = switch (ext) {
      'vtimeline' => '保存剪辑工程',
      'fcpxml' => '导出 FCPXML',
      'mp4' => '导出视频',
      _ => throw const FormatException('不支持的剪辑输出格式'),
    };
    return _timelineFile(title, [ext], name: suggestedName);
  }

  /// 要导入的媒体文件（可多选）：优先用注入替身，其次单文件替身，
  /// 都没有时走 `file_picker` 多选。
  Future<List<String>> _pickImportFiles({bool forPlaylist = false}) async {
    final PickBatchFiles? injected = widget.pickImportFiles;
    if (injected != null) return injected();
    final PickFile? single = widget.pickFile;
    if (single != null) {
      final String? path = await single();
      return path == null ? const <String>[] : <String>[path];
    }
    if (Platform.isAndroid) {
      return AndroidMediaDocuments.pick(
        kSupportedAudioExtensions,
        multiple: true,
        deferAccess: !forPlaylist,
      );
    }
    final List<PlatformFile> picked = await FilePicker.pickFiles(
      dialogTitle: forPlaylist ? '追加到播放列表（可多选）' : '选择要导入的音频或视频（可多选）',
      type: FileType.custom,
      allowedExtensions: kSupportedAudioExtensions,
    );
    final List<String?> rawPaths = picked
        .map((PlatformFile file) => file.path)
        .toList(growable: false);
    if (rawPaths.any((String? path) => path == null)) {
      throw const FormatException('导入需要可访问的本地文件路径，请逐个选择或先将文件保存到本机');
    }
    return rawPaths.whereType<String>().toList(growable: false);
  }

  Future<void> _playLocalFile({
    String? source,
    bool restart = false,
    bool restoreSubtitles = true,
    List<MediaItemRecord> queue = const [],
  }) async {
    try {
      // 文件菜单、首页及播放器多选时与 Finder 使用同一条临时队列路径。
      if (source == null && widget.pickFile == null) {
        final extensions = [
          ...kSupportedAudioExtensions,
          TimelineEditorController.fileExtension,
        ];
        if (Platform.isAndroid) {
          final files = await AndroidMediaDocuments.pick(
            extensions,
            multiple: true,
          );
          if (mounted && files.isNotEmpty) await _dropOnPlayer(files);
          return;
        }
        final picked = await FilePicker.pickFiles(
          dialogTitle: '打开音视频（可多选）或单个剪辑工程',
          type: FileType.custom,
          allowedExtensions: extensions,
        );
        if (!mounted || picked.isEmpty) return;
        final files = picked
            .map((item) => item.path)
            .whereType<String>()
            .toList();
        if (files.isEmpty) return _showWorkflowError('无法读取所选文件的路径');
        await _dropOnPlayer(files);
        return;
      }
      final String? path = source ?? await _pickFile();
      if (!mounted || path == null || _video.busy) return;
      if (_isTimeline(path)) {
        await _openTimeline(path);
        return;
      }
      _dismissWallFeedback();
      if (widget.controller.busy && widget.controller.filePath != path) {
        _showWorkflowError('当前任务进行中，请稍后切换影片');
        return;
      }
      _trackPlayback(flush: true);
      await _historyLoaded;
      if (_scannedLibraryItems.isEmpty &&
          _history.values.any((entry) => !entry.direct)) {
        await _initialLibrary;
      }
      if (!mounted || _video.busy) return;
      // 新文件的首帧无需等待磁盘采样。命中旧路径才先核实身份。
      final needsCheck =
          _history[path]?.mediaSignature != null ||
          _scannedLibraryItems.any((item) => p.equals(item.mediaPath, path));
      final sampling = LibraryItem.sampleMedia(path);
      final signature = needsCheck ? await sampling : null;
      if (!mounted || _video.busy) return;
      final linked = _linkedItem(path, signature);
      if (linked != null && await _linkHistory(linked, path)) {
        if (!mounted) return;
        final mapped = [
          for (final row in queue)
            if (row.watchKey == path) linked else row,
        ];
        await _playFromWall(
          linked,
          restart: restart,
          queue: mapped,
          restoreSubtitles: restoreSubtitles,
        );
        return;
      }
      final prior = _history[path];
      if (prior == null && linked == null && signature != null) {
        final replaced = _scannedLibraryItems.where(
          (row) =>
              p.equals(row.mediaPath, path) &&
              row.mediaSignature != null &&
              row.mediaSignature != signature &&
              _history[row.watchKey]?.directSource == path,
        );
        if (replaced.length == 1) {
          await _recoverMedia(replaced.single, MissingMediaAction.changed);
          return;
        }
      }
      if (prior?.mediaSignature != null &&
          signature != null &&
          prior!.mediaSignature != signature) {
        _missingDirect[path] = await widget.subtitleCache
            .forAudioTrack(_history[path]?.audioTrackIndex ?? 0)
            .hasSavedResult(path);
        if (mounted) {
          setState(() {});
          _showWorkflowError('原路径的影片已更换，已保留原记录。请从影视库重新定位原片。');
        }
        return;
      }
      final resumeEntry = _history[path];
      _recordingKey = null;
      await _openWatchedFile(
        path,
        resumeEntry,
        restart: restart,
        restoreSubtitles: restoreSubtitles,
      );
      if (!mounted) return;
      if (_video.errorText != null) {
        _showWorkflowError(_video.errorText!);
        return;
      }
      if ((_independentProject != null ||
              _activeItemDirectory != null ||
              widget.controller.filePath != path ||
              identical(widget.controller.result, _generatedSubtitles)) &&
          widget.controller.result != null) {
        widget.controller.clearResult();
      }
      setState(() {
        _navSection = VimpoNavSection.nowPlaying;
        _activeMediaPath = path;
        _activeSignature = signature;
        _independentProject = null;
        _activeMovieTitle = p.basename(path);
        _playQueue = queue;
        _activeItemDirectory = null;
        _activeItemId = null;
        _activeClips = <LibraryClip>[];
        _streamSource = null;
      });
      _restoreDirectClips(path);
      if (!needsCheck) {
        unawaited(
          sampling.then((value) {
            if (!mounted || value == null) return;
            if (_recognitionKey == path) _activeSignature = value;
            final saved = _history[path];
            if (saved != null && saved.direct && saved.mediaSignature == null) {
              _history[path] = saved.copyWith(mediaSignature: value);
              _saveHistory();
            }
          }),
        );
      }
      if (restoreSubtitles) {
        unawaited(_restoreSubtitles(path));
      } else {
        _queueSubtitles.clear();
      }
      _recordingKey = null;
      await _resume(resumeEntry, restart: restart);
    } on Object catch (error) {
      if (mounted) _showWorkflowError('打开本地文件失败：$error');
    }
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
    try {
      await _importPaths(paths);
    } finally {
      if (Platform.isAndroid) await AndroidMediaDocuments.discard();
    }
  }

  bool _openingTimeline = false;

  Future<bool> _confirmTimelineExit() async {
    if (!mounted) return false;
    final resume = _editor.modified && _video.playing;
    final media = _video.filePath;
    if (resume) await _video.pause();
    if (!mounted) return false;
    final approved = await protectTimeline(
      context,
      _editor,
      title: context.ui('退出前保存剪辑工程？'),
      pickPath: _pickEditorExportPath,
      currentMedia: _video.isRemote ? null : _video.filePath,
      proceed: () async {
        final before = _editor.project;
        if (_editor.modified) {
          await _editor.discardOnExit();
        } else {
          await _editor.pendingRecovery;
        }
        return identical(before, _editor.project);
      },
    );
    if (!approved &&
        mounted &&
        resume &&
        media == _video.filePath &&
        !_video.playing) {
      await _video.playOrPause();
    }
    return approved;
  }

  Future<void> _loadTimelineDrafts() async {
    try {
      final drafts = await _timelineStore.drafts();
      if (!mounted || drafts.isEmpty) return;
      setState(
        () =>
            _timelineDrafts.addAll(drafts.where((d) => !_editor.ownsDraft(d))),
      );
    } on MissingPluginException {
      // 没有应用支持目录的测试宿主仍可使用播放器。
    } on Object catch (error) {
      if (mounted) _showWorkflowError('读取剪辑草稿失败：$error');
    }
  }

  Future<void> _reviewTimeline() async {
    if (_timelineDrafts.isEmpty || _openingTimeline || _editor.exporting) {
      return;
    }
    final draft = _timelineDrafts.first;
    final choice = await reviewTimelineDraft(
      context,
      draft,
      hasMore: _timelineDrafts.length > 1,
    );
    if (!mounted) return;
    if (choice == null) {
      setState(() {
        _timelineDrafts.remove(draft);
        _timelineDrafts.add(draft);
      });
    } else if (!choice) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.ui('丢弃这份剪辑草稿？')),
          content: Text(ctx.ui('此操作无法撤销。原工程、媒体和字幕草稿不受影响。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.ui('取消')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: StudioColors.error,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.ui('丢弃剪辑草稿')),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
      try {
        await _timelineStore.clear(draft.id);
        if (mounted) setState(() => _timelineDrafts.remove(draft));
      } on Object catch (error) {
        if (mounted) _showWorkflowError('丢弃剪辑草稿失败：$error');
      }
    } else {
      await _showTimeline(draft: draft);
    }
  }

  bool _isTimeline(String path) =>
      p.extension(path).toLowerCase() ==
      '.${TimelineEditorController.fileExtension}';

  Future<void> _openTimeline(String path) => _showTimeline(path: path);

  Future<void> _showTimeline({String? path, TimelineDraft? draft}) async {
    if (_openingTimeline || _editor.exporting) return;
    _openingTimeline = true;
    try {
      if (path != null || draft != null) {
        final changed = await protectTimeline(
          context,
          _editor,
          title: context.ui('打开其他工程前保存当前剪辑？'),
          pickPath: _pickEditorExportPath,
          currentMedia: _video.isRemote ? null : _video.filePath,
          proceed: () async {
            if (draft != null) {
              await _editor.restoreDraft(draft);
              if (mounted) setState(() => _timelineDrafts.remove(draft));
            } else {
              final error = await _editor.loadFrom(path!);
              if (error != null) {
                if (mounted) _showWorkflowError(error);
                return false;
              }
            }
            return true;
          },
        );
        if (!mounted || !changed) return;
      }
      // 只读取工程，不自动打开其中引用的素材，也不把它写进播放历史。
      if (_video.playing) await _video.pause();
      if (!mounted) return;
      await showTimelineEditor(
        context,
        EditorPage(
          controller: _editor,
          currentMedia: _video.isRemote ? null : _video.filePath,
          currentDuration: _video.duration,
          currentFrameRate: _video.frameRate,
          currentAspectRatio: _video.displayAspectRatio,
          pickProjectFile: _playerSession.pickEditorProjectFile,
          pickSubtitleFile: _playerSession.pickEditorSubtitleFile,
          pickSourceFile: _playerSession.pickEditorSourceFile,
          pickExportPath: _playerSession.pickEditorExportPath,
          watermark: _watermark,
          watermarkFontFile: _watermarkFontFile,
        ),
        backLabel: _navSection == VimpoNavSection.nowPlaying
            ? '返回播放器'
            : '返回影视库',
      );
    } finally {
      _openingTimeline = false;
      if (mounted) setState(() {});
    }
  }

  // 播放器接收文件时只建临时播放列表，影视库的拖放仍走原有导入流程。
  Future<void> _dropOnPlayer(List<String> paths) async {
    if (_video.busy || widget.controller.busy) {
      _showWorkflowError('当前任务进行中，请稍后打开文件');
      return;
    }
    if (paths.any(_isTimeline)) {
      if (paths.length != 1) return _showWorkflowError('请单独打开一个剪辑工程');
      return _openTimeline(paths.single);
    }
    String ext(String path) =>
        p.extension(path).toLowerCase().replaceFirst('.', '');
    final media = paths
        .where((path) => kSupportedAudioExtensions.contains(ext(path)))
        .toSet()
        .toList();
    final subtitles = paths.where(
      (path) => kSubtitleImportFormats.contains(ext(path)),
    );
    if (media.isEmpty && subtitles.isEmpty) {
      _showWorkflowError('请拖入音频、视频或字幕文件');
      return;
    }
    if (media.isNotEmpty) {
      await _playLocalFile(
        source: media.first,
        restoreSubtitles: subtitles.isEmpty,
        queue: media.map(_localPlaylistItem).toList(growable: false),
      );
      if (!mounted ||
          _video.filePath != media.first ||
          _video.errorText != null) {
        return;
      }
    }
    if (!mounted || subtitles.isEmpty) return;
    if (_navSection != VimpoNavSection.nowPlaying || _video.filePath == null) {
      _showWorkflowError('请先打开影片，再载入字幕文件');
      return;
    }
    final path = subtitles.first;
    await _importSubtitle(SubtitleFileData(name: p.basename(path), path: path));
  }

  /// 把本地文件拖进影视墙：按支持的格式筛一遍，再走与选文件相同的导入流程。
  Future<void> _handleDropMedia(List<String> paths) async {
    if (widget.legacyStudio) return;
    if (paths.any(_isTimeline)) return _dropOnPlayer(paths);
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已忽略 $skipped 个不支持的文件，只导入音频和视频')));
    }
    if (accepted.isEmpty) return;
    await _importPaths(accepted);
  }

  /// 选好或拖入的路径统一从这里入库：先问导入方式，再逐个登记。
  Future<void> _importPaths(List<String> paths) async {
    if (Platform.isAndroid) {
      await _initialLibrary;
      if (!mounted) return;
    }
    if (_requiresExistingLibrary(_currentLibraryPath) &&
        !await Directory(_currentLibraryPath).exists()) {
      if (!mounted) return;
      unawaited(_scanLibrary());
      _showWorkflowError('影视库不可用，连接磁盘后再导入。也可用「打开文件」直接播放');
      return;
    }
    if (!mounted) return;
    MediaImportStrategy strategy = MediaImportStrategy.link;
    bool autoOpen = true;
    bool autoTranscribe = true;
    bool autoTranslate = false;

    if (widget.pickFile == null && widget.pickImportFiles == null) {
      final c = widget.controller;
      await c.scanLocalModel();
      if (!mounted) return;
      final scan = c.currentInspection;
      final ready = c.modelReady;
      final hint = ready ? null : c.offlineMode
          ? '本机模型未就绪，可先播放，再从播放器准备模型。'
          : '首次识别需下载${scan?.downloadLabel ?? c.currentModel.sizeLabel}，音视频留在本机。';
      final MediaImportChoice? choice = await showDialog<MediaImportChoice>(
        context: context,
        builder: (BuildContext ctx) => MediaImportDialog(
          videoPaths: paths,
          initialAutoTranscribe: ready,
          canTranscribe: ready || !c.offlineMode,
          modelHint: hint,
        ),
      );
      if (choice == null || !mounted) return;
      strategy = choice.strategy;
      autoOpen = choice.autoOpen;
      autoTranscribe = choice.autoTranscribe;
      autoTranslate = choice.autoTranslate;
    }

    final translationBatch = autoTranscribe && autoTranslate
        ? LibraryTranslationBatch(paths.length)
        : null;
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
          translationBatch: translationBatch,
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
    required LibraryTranslationBatch? translationBatch,
  }) async {
    final String id = LibraryItem.newId(
      '$path@${DateTime.now().microsecondsSinceEpoch}',
    );
    final String title = path.split('/').last.split('\\').last;
    final String shortId = LibraryItem.shortId(id).toUpperCase();
    final String folderName = '$title [$shortId]';
    if (_currentLibraryPath.trim().isEmpty) {
      _defaultLibraryPath = Platform.isAndroid
          ? await _settingsRepository.resolveDefaultLibraryPath()
          : AppSettingsRepository.defaultLibraryPath();
      _currentLibraryPath = _defaultLibraryPath;
    }
    final Directory? itemDir = _currentLibraryPath.isEmpty
        ? null
        : Directory(p.join(_currentLibraryPath, folderName));

    String targetVideoPath = path;
    if (strategy == MediaImportStrategy.copy && itemDir != null) {
      final String fileName = p.extension(title).isEmpty ? '$title.mp4' : title;
      final String destPath = p.join(itemDir.path, fileName);
      try {
        await _ensureLibraryRoot(itemDir.parent);
        // 异步拷贝：大视频用 copySync 会把 UI isolate 卡死到拷完为止。
        if (!AndroidMediaDocuments.manages(path) ||
            !await AndroidMediaDocuments.accept(path, copyTo: destPath)) {
          await itemDir.create(recursive: true);
          await File(path).copy(destPath);
        }
        targetVideoPath = destPath;
      } catch (error) {
        // 系统选择器的“拷贝”没有授权我们长期访问原文件。
        if (AndroidMediaDocuments.manages(path)) rethrow;
        // 复制失败不阻断导入：回退成引用原文件，但要让用户知道，
        // 否则用户按「已复制」的预期删掉源文件后条目会失效。
        targetVideoPath = path;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('《$title》复制到影视库失败（$error），已改为引用原文件')),
          );
        }
      }
    }
    if (!mounted) return false;

    if (targetVideoPath == path && AndroidMediaDocuments.manages(path)) {
      await AndroidMediaDocuments.accept(path);
    }
    await _historyLoaded;
    if (!mounted) return false;
    final needsMatch =
        _history.containsKey(targetVideoPath) ||
        _scannedLibraryItems.any(
          (row) => p.equals(row.mediaPath, targetVideoPath),
        );
    final signature = needsMatch || Platform.isAndroid
        ? await LibraryItem.sampleMedia(targetVideoPath)
        : null;
    if (!mounted) return false;
    final existing = _linkedItem(targetVideoPath, signature);
    if (existing != null) {
      await _linkHistory(existing, targetVideoPath);
      if (!mounted) return false;
      if (autoOpen) await _playFromWall(existing);
      _wallFeedback('原片已在当前影视库，沿用已有条目');
      return false;
    }
    final inherit =
        itemDir != null &&
        signature != null &&
        targetVideoPath == path &&
        _history[path]?.direct == true &&
        _history[path]?.mediaSignature == signature;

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
              mediaSignature: signature,
              folderName: folderName,
            ),
          );

    if (Platform.isAndroid || inherit) {
      // 直开记录只在落盘后迁移。Android 转入后台后进程可能被回收，
      // 普通导入也要等条目保存后再提示成功。
      await itemWrite;
      if (!mounted) return false;
    }
    if (inherit) {
      final linked = _linkedItem(path, signature);
      if (linked == null || linked.id != id) return false;
      await _linkHistory(linked, path);
      if (!mounted) return false;
      final available = await _lookupCaptions(linked);
      if (!mounted) return false;
      if (!autoTranscribe ||
          available.available ||
          available.brokenExternal ||
          _workflow.hasSubtitleDraft(path)) {
        if (autoOpen) await _playFromWall(linked);
        return true;
      }
    }

    if (autoOpen) {
      _trackPlayback(flush: true);
      _recordingKey = null;
      final resume = _history[itemDir?.path ?? targetVideoPath];
      final opening = _openWatchedFile(targetVideoPath, resume);
      if (!autoTranscribe && widget.controller.filePath != targetVideoPath) {
        widget.controller.clearResult();
      }
      setState(() {
        _independentProject = null;
        _activeSignature = signature;
        _activeMediaPath = targetVideoPath;
        _activeSubtitleSource = null;
        _activeMovieTitle = title;
        _activeItemDirectory = itemDir?.path;
        _playQueue = const [];
        _activeItemId = itemDir == null ? null : id;
        _activeClips = <LibraryClip>[];
        _navSection = VimpoNavSection.nowPlaying;
      });
      if (itemDir == null) _restoreDirectClips(targetVideoPath);
      if (inherit) {
        final clips = await _readClipsAt(itemDir.path);
        if (mounted && _activeItemDirectory == itemDir.path) {
          setState(() => _activeClips = clips);
        }
      }
      if (resume?.resumable == true) {
        await opening;
        if (mounted && _activeMediaPath == targetVideoPath) {
          await _resume(resume);
        }
      }
      if (autoTranscribe) {
        if (Platform.isMacOS && !widget.legacyStudio) {
          // 等播放器选好本片的默认轨，再启动导入识别。原片可能把第二轨设为首选。
          await opening;
          if (!mounted ||
              _video.filePath != targetVideoPath ||
              _activeMediaPath != targetVideoPath) {
            return true;
          }
          _rememberAudioChoice();
          if (_recognitionAudio?.index != 0) {
            if (widget.controller.filePath != targetVideoPath) {
              widget.controller.clearResult();
            }
            if (_recognitionAudio != null) {
              unawaited(
                _recognizeAlternateImport(
                  targetVideoPath,
                  translate: translationBatch != null,
                ),
              );
            }
            return true;
          }
        }
        unawaited(
          _transcribeImportedForeground(
            videoPath: targetVideoPath,
            itemId: id,
            itemDirectory: itemDir?.path,
            title: title,
            translationBatch: translationBatch,
            itemWrite: itemWrite,
          ),
        );
      } else {
        unawaited(
          opening.then((_) async {
            if (mounted &&
                _video.filePath == targetVideoPath &&
                _activeMediaPath == targetVideoPath) {
              await _restoreSubtitles(targetVideoPath);
            }
          }),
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
          translationBatch: translationBatch,
          itemWrite: itemWrite,
        ),
      );
    }
    return true;
  }

  Future<void> _recognizeLibraryItem(MediaItemRecord item) async {
    final directory = item.itemDirectory;
    if (directory == null || item.subtitleState != SubtitleState.none) return;
    if (!await _mediaFileExists(item.mediaPath) ||
        (AndroidMediaDocuments.manages(item.mediaPath) &&
            !await AndroidMediaDocuments.available(item.mediaPath, restore: true))) {
      if (mounted) {
        _refreshFileStatus();
        await _recoverMedia(item);
      }
      return;
    }
    if (!mounted) return;
    await widget.controller.scanLocalModel();
    if (!mounted) return;
    if (!widget.controller.modelReady) return _openModelSettings();
    if (!mounted ||
        _autoTranscribe.taskFor(item.id)?.isTerminal == false ||
        _playerTranscribing.containsKey(item.watchKey)) {
      return;
    }
    _handledAutoTaskIds.remove(item.id);
    await _enqueueAutoTranscribe(
      itemId: item.id,
      itemDirectory: directory,
      videoPath: item.mediaPath,
      title: item.title,
    );
  }

  /// 等条目元数据先落盘，再交给后台流水线，避免写回字幕时读不到 item.json。
  Future<void> _enqueueAutoTranscribe({
    required String itemId,
    required String itemDirectory,
    required String videoPath,
    required String title,
    LibraryTranslationBatch? translationBatch,
    Future<void>? itemWrite,
  }) async {
    if (itemWrite != null) await itemWrite;
    if (!mounted) return;
    _autoTranscribe.enqueue(
      itemId: itemId,
      itemDirectory: itemDirectory,
      videoPath: videoPath,
      title: title,
      translate: translationBatch != null,
      translationBatch: translationBatch,
    );
  }

  /// 导入后立即打开的路径：识别仍由主控制器前台完成（播放器逐步上屏），
  /// 完成后把字幕补写进影视库条目，并按需翻译成中文。
  Future<void> _transcribeImportedForeground({
    required String videoPath,
    required String itemId,
    required String? itemDirectory,
    required String title,
    LibraryTranslationBatch? translationBatch,
    Future<void>? itemWrite,
  }) async {
    final result = await _recognizeImportedMedia(
      videoPath,
      itemDirectory ?? videoPath,
    );
    final String? directory = itemDirectory;
    if (result == null || directory == null) return;
    if (itemWrite != null) await itemWrite;
    if (!mounted) return;
    // 完成提示由本方法统一弹出；预登记避免流水线终态监听再弹一条重复的。
    _handledAutoTaskIds.add(itemId);
    TranscriptionResult? translation;
    final ({bool ok, bool translated, String? message}) saved =
        await _autoTranscribe.saveRecognized(
          itemId: itemId,
          itemDirectory: directory,
          videoPath: videoPath,
          title: title,
          result: result,
          translate: translationBatch != null,
          translationBatch: translationBatch,
          onTranslated: (next) => translation = next,
        );
    if (!mounted) return;
    if (saved.ok) unawaited(_scanLibrary());
    final c = widget.controller;
    if (_recognitionKey == directory && _video.filePath == videoPath &&
        _recognitionAudio?.index == 0 && identical(c.result, result) && !c.busy) {
      final written = saved.ok &&
          _autoTranscribe.taskFor(itemId)?.originalSaved == true;
      setState(() => _activeSubtitleSource =
          written ? SubtitleSource.library : SubtitleSource.loaded);
      final translated = translation;
      if (saved.translated && translated != null) {
        c.applyImportedResult(
          translated,
          mediaPath: videoPath,
          statusText: '双语字幕已写入影视库',
          markProjectChange: false,
        );
      }
      _playerSession.subtitleImported(
        videoPath,
        text: written
            ? '已写入影视库 · ${result.subtitleCount}'
            : '未写入影视库，请导出字幕',
      );
    }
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

  // 副音轨使用播放器的本机缓存，不能作为第一轨字幕发布到影视库。
  Future<void> _recognizeAlternateImport(
    String path, {
    required bool translate,
  }) async {
    final index = _recognitionAudio?.index;
    await _restoreSubtitles(path);
    bool current() =>
        mounted && path == _video.filePath && _recognitionAudio?.index == index;
    if (!current() || widget.controller.result?.isEmpty == false) return;
    await _transcribeActiveMedia();
    if (translate && current() && widget.controller.result?.isEmpty == false) {
      await _translate();
    }
  }

  /// 单文件导入仍走文件转写，保留性能报告和可恢复快照。播放器共用进度与缓存。
  Future<TranscriptionResult?> _recognizeImportedMedia(
    String path,
    String key,
  ) async {
    final c = widget.controller;
    if (widget.legacyStudio) return (await c.transcribeFile(path))?.result;
    final task = PlayerRecognition(
      path: path,
      original: null,
      duration: Duration.zero,
      cancelForeground: c.cancelCurrentTask,
    );
    ++_subtitleLoad;
    _recognitionErrors.remove(key);
    _playerTranscribing[key] = task;
    final scope = localSubtitleCacheScope(c.config);
    final media = File(path);
    // 读取媒体指纹与解码并行。无法在识别期间确认来源时，跳过可选缓存。
    FileStat? snapshot;
    unawaited(
      media.stat().then((stat) {
        snapshot = stat;
      }),
    );
    try {
      final output = await c.transcribeFile(
        path,
        onProgress: (_) {
          if (!mounted ||
              task.cancelled ||
              c.filePath != path ||
              c.result == null) {
            return;
          }
          if (_video.filePath == path) task.duration = _video.duration;
          task.update(c.result!, c.processedAudio);
          if (_recognitionKey == key) setState(() {});
        },
      );
      if (!mounted || task.cancelled) return null;
      final result = output?.result;
      if (result == null || result.isEmpty || result.text.trim().isEmpty) {
        if (c.errorText != null || result != null) {
          _recognitionErrors[key] = RecognitionFailure.from(
            c.errorText ?? RecognitionFailure.noSpeech,
          ).message;
        }
        return null;
      }
      if (!c.modelReady) await c.scanLocalModel();
      final before = snapshot;
      if (before != null &&
          before.type == FileSystemEntityType.file &&
          result.segments.every((s) => s.isFinal)) {
        task.saving = true;
        final after = await media.stat();
        if (mounted &&
            before.size == after.size &&
            before.modified == after.modified) {
          if (await _cachePlayerSubtitles(path, result, scope) &&
              mounted &&
              identical(c.result, result)) {
            await _workflow.projectSaved(c.projectSnapshot);
          }
        }
      }
      return result;
    } finally {
      if (identical(_playerTranscribing[key], task)) {
        _playerTranscribing.remove(key);
      }
      if (mounted &&
          task.cancelled &&
          key == _recognitionKey &&
          _video.filePath == path &&
          _recognitionAudio?.index != 0 &&
          c.result == null &&
          !_playerTranscribing.containsKey(key)) {
        unawaited(_restoreSubtitles(path, sameMedia: true));
      }
      if (mounted) setState(() {});
    }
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
  }) {
    final worker = _ensureLibraryWorker();
    final task = _autoTranscribe.tasks
        .where(
          (task) =>
              task.phase == LibraryAutoPhase.transcribing &&
              task.videoPath == path &&
              !_playerTranscribing.containsKey(task.itemDirectory),
        )
        .firstOrNull;
    final total = _scannedLibraryItems
        .where((item) => item.itemDirectory == task?.itemDirectory)
        .firstOrNull
        ?.duration;
    return _transcribeInBackground(
      path,
      worker: worker,
      priority: TranscriptionTaskPriority.backgroundCache,
      onUpdate: (partial) {
        // 解码可能先读完。使用识别器实际处理的时长，写回成功前不显示 100%。
        if (task != null && total != null && total > Duration.zero) {
          task.progress =
              (worker.processedAudio.inMicroseconds / total.inMicroseconds)
                  .clamp(0.0, .99);
        }
        onUpdate?.call(partial);
      },
      isCancelled: isCancelled,
    );
  }

  /// 播放器手动识别的通道：用户任务优先级、独立 worker，不用等导入队列，
  /// 也不占主控制器的结果与忙碌状态。
  Future<TranscriptionResult> _transcribeForPlayer(
    String path, {
    AudioStreamSelection? audioTrack,
    void Function(TranscriptionResult result)? onUpdate,
    bool Function()? isCancelled,
  }) => _transcribeInBackground(
    path,
    worker: _ensurePlayerWorker(),
    priority: TranscriptionTaskPriority.userTask,
    audioTrack: audioTrack ?? _recognitionAudio ?? const AudioStreamSelection(),
    onUpdate: onUpdate,
    isCancelled: isCancelled,
  );

  /// 后台识别通道的公共部分：用独立 worker（不占主界面的结果与忙碌状态）；
  /// 被更高优先级任务抢占、或该 worker 正被上一个后台任务占着时让路后重试。
  Future<TranscriptionResult> _transcribeInBackground(
    String path, {
    required TranscribeController worker,
    required TranscriptionTaskPriority priority,
    AudioStreamSelection audioTrack = const AudioStreamSelection(),
    void Function(TranscriptionResult result)? onUpdate,
    bool Function()? isCancelled,
  }) async {
    // 播放页的下载由模型准备窗口单独确认，识别本身只使用本机文件。
    worker.setOfflineMode(
      priority == TranscriptionTaskPriority.userTask || widget.controller.offlineMode,
    );
    await worker.applyConfig(
      widget.controller.config,
      markProjectChange: false,
    );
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
          audioTrack: audioTrack,
          taskPriority: priority,
          onUpdate: onUpdate,
          isCancelled: isCancelled,
          onDiagnostics: (report) {
            if (priority == TranscriptionTaskPriority.userTask &&
                mounted &&
                !(isCancelled?.call() ?? false)) {
              _lastPlayerReport = report;
            }
          },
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
      final TranslationApiSettings settings = await _settingsRepository
          .loadTranslationApiSettings();
      final TranslationProvider provider =
          await _createBatchTranslationProvider(settings);
      final target = isChineseLanguageCode(settings.targetLanguage)
          ? settings.targetLanguage.trim()
          : 'zh-CN';
      return LibraryAutoTranslationConfig(
        provider: provider,
        targetLanguage: target,
        providerScope: _batchProviderScope(settings),
        contextWindowSize: settings.contextWindowSize,
        confirmSend: (task, count) async {
          if (!mounted) return false;
          final batch = task.translationBatch ?? LibraryTranslationBatch(1);
          final scope = jsonEncode([
            settings.endpoint, settings.model, target, settings.contextWindowSize,
            settings.glossary, settings.customPrompt, settings.promptTemplate,
          ]);
          final accepted = await batch.confirm(scope, () => confirmThirdPartyTranslation(
            context,
            settings: settings,
            targetLanguage: target,
            count: count,
            importFiles: batch.fileCount,
            title: task.title,
            saveToLibrary: true,
          ));
          return accepted && mounted;
        },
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
      if (!_handledAutoTaskIds.add(task.itemId)) continue;
      needsRescan = true;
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
    return items
        .map((MediaItemRecord item) {
          final LibraryAutoTask? task = _autoTranscribe.taskFor(item.id);
          if (task == null || task.isTerminal) return item;
          final MediaTaskPhase phase = switch (task.phase) {
            LibraryAutoPhase.queued => MediaTaskPhase.queued,
            LibraryAutoPhase.transcribing => MediaTaskPhase.transcribing,
            LibraryAutoPhase.translating => MediaTaskPhase.translating,
            LibraryAutoPhase.completed ||
            LibraryAutoPhase.failed => MediaTaskPhase.completed,
          };
          return item.copyWith(taskPhase: phase, progress: task.progress ?? 0);
        })
        .toList(growable: false);
  }

  // 拷贝到库时，必须在创建首个条目目录之前落盘 library.json。
  Future<void> _ensureLibraryRoot(Directory root) async {
    if (!await root.exists() ||
        (Platform.isAndroid && await root.list().isEmpty)) {
      await const MediaLibraryStore().create(
        root.path,
        title: p.basenameWithoutExtension(root.path),
      );
    }
  }

  /// 把导入的条目写进资料库：缺 library.json 时先建库；探一次时长后 item.json 走
  /// [MediaLibraryStore.saveItemAt] 原子写入，结构与 [LibraryItem.toJson] 一致，
  /// 不再手写一份字段不全的 JSON；最后抽封面、刷新影视墙。
  Future<void> _writeImportedItem({
    required Directory itemDir,
    required LibraryItem item,
  }) async {
    try {
      await _ensureLibraryRoot(itemDir.parent);
      // 时长写进 item.json 影视墙卡片才有得显示；探测不到（没有 ffmpeg）保持 0。
      final String videoPath = item.linkedVideo!;
      final Duration? duration = await _durationProbe.probe(videoPath);
      await const MediaLibraryStore().saveItemAt(
        itemDir.path,
        item.copyWith(
          duration: duration,
          mediaSignature:
              item.mediaSignature ?? await LibraryItem.sampleMedia(videoPath),
        ),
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
      if (Platform.isAndroid) rethrow;
      if (mounted) {
        _showWorkflowError('写入影视库失败：$error');
      }
    }
  }

  Future<void> _handleCreateLibrary() async {
    if (Platform.isAndroid) {
      await _initialLibrary;
      if (!mounted) return;
      if (_defaultLibraryPath.isEmpty) {
        _showWorkflowError('无法打开应用存储，请稍后再试');
        return;
      }
    }
    final result =
        await showDialog<({String name, String location, String targetPath})>(
          context: context,
          builder: (BuildContext ctx) => CreateLibraryDialog(
            initialLocation: Platform.isAndroid
                ? p.dirname(_defaultLibraryPath)
                : Directory(_currentLibraryPath).existsSync()
                ? Directory(_currentLibraryPath).parent.path
                : null,
          ),
        );
    if (result == null || !mounted) return;
    try {
      await const MediaLibraryStore().create(
        result.targetPath,
        title: result.name,
      );
      await _settingsRepository.saveLibraryPath(result.targetPath);
      if (!mounted) return;
      setState(() {
        _currentLibraryPath = result.targetPath;
      });
      await _scanLibrary();
      _syncLibraryController();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已成功创建影视库：${result.name}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('创建影视库失败：$e')));
      }
    }
  }

  // 影视库需要目录内的原子写入。Android 的系统选择器返回文档授权，
  // 不能把它当作可自由写入的文件系统目录。
  Future<String?> _pickAndroidLibrary() async {
    await _initialLibrary;
    if (!mounted) return null;
    if (_defaultLibraryPath.isEmpty) {
      _showWorkflowError('无法打开应用存储，请稍后再试');
      return null;
    }
    final libraries = <String>{_defaultLibraryPath};
    final root = Directory(p.dirname(_defaultLibraryPath));
    try {
      await for (final dir in root.list(followLinks: false)) {
        if (dir is Directory &&
            kLibraryExtensions.contains(p.extension(dir.path).toLowerCase()) &&
            await File(p.join(dir.path, 'library.json')).exists()) {
          libraries.add(dir.path);
        }
      }
    } on FileSystemException {
      if (mounted) _showWorkflowError('无法读取应用内影视库');
      return null;
    }
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('切换影视库'),
        children: [
          for (final path in libraries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, path),
              child: Row(
                children: [
                  Expanded(child: Text(p.basenameWithoutExtension(path))),
                  if (path == _currentLibraryPath) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _handleSwitchLibrary() async {
    final String? pickedDir = Platform.isAndroid
        ? await _pickAndroidLibrary()
        : await FilePicker.getDirectoryPath(
            dialogTitle: '选择影视库文件夹 (.vimpo / .vlib)',
          );
    if (pickedDir == null || !mounted) return;
    if (Platform.isAndroid && pickedDir == _currentLibraryPath) return;

    final File manifest = File(p.join(pickedDir, 'library.json'));
    if (!await manifest.exists()) {
      if (!mounted) return;
      final bool? init = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          title: Text(
            '初始化影视库？',
            style: TextStyle(color: StudioColors.textPrimary, fontSize: 14),
          ),
          content: Text(
            '目录“${p.basename(pickedDir)}”中未发现 library.json。\n是否在此目录中初始化为新影视库？',
            style: TextStyle(
              color: StudioColors.warmTextTertiary,
              fontSize: 12,
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: StudioColors.primary,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('初始化并打开'),
            ),
          ],
        ),
      );
      if (init != true || !mounted) return;
      try {
        await const MediaLibraryStore().create(
          pickedDir,
          title: p.basename(pickedDir),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('初始化影视库失败：$e')));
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
      dialogTitle: widget.legacyStudio ? '打开 VoiceSmallASR 项目' : '打开剪辑工程或字幕项目',
      type: FileType.custom,
      allowedExtensions: <String>[
        'json',
        if (!widget.legacyStudio && Platform.isMacOS)
          TimelineEditorController.fileExtension,
      ],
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

  Future<void> _importSubtitle([SubtitleFileData? dropped]) async {
    if (widget.controller.busy) return;
    final media = _navSection == VimpoNavSection.nowPlaying
        ? _video.filePath
        : null;
    final source = _recognitionKey;
    final revision = _subtitleLoad;
    bool current() =>
        mounted &&
        revision == _subtitleLoad &&
        !widget.controller.busy &&
        (media == null ||
            _video.filePath == media && _recognitionKey == source);
    final SubtitleFileData? selected = dropped ?? await _pickSubtitleFile();
    if (selected == null || !current()) return;
    try {
      final format = _subtitleFormat(selected);
      final content = await _readSubtitleFile(selected);
      var result = parseSubtitleText(content, format: format);
      var splitLines = false;
      if (!mounted || !current()) return;
      final previous = media == null ? null : _playbackSubtitles.external;
      final relocating =
          previous != null &&
          _subtitleIssues.containsKey(source) &&
          previous.matches(content);
      final bilingual = format == 'srt' || format == 'vtt'
          ? suggestBilingualImport(result)
          : null;
      if (relocating) {
        // 找回同一份外挂只更新引用，继续沿用分轨、显示顺序、偏移及关闭状态。
        splitLines = previous.split;
        if (splitLines) {
          result = bilingual ?? (throw const FormatException('无法恢复双语字幕'));
        }
      } else if (bilingual != null) {
        final split = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(ctx.ui('按中英双语导入？')),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  bilingual.language == 'zh'
                      ? ctx.ui('第一行作为中文原文，第二行作为英语译文。')
                      : ctx.ui('第一行作为英语原文，第二行作为中文译文。'),
                ),
                const SizedBox(height: 12),
                for (final line in result.segments.first.text.split('\n'))
                  Text(line, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.ui('保留原样')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.ui('按双语导入')),
              ),
            ],
          ),
        );
        if (split == null || !current()) return;
        if (split) {
          result = bilingual;
          splitLines = true;
        }
      }
      if (media != null &&
          !relocating &&
          (dropped == null || previous != null)) {
        await _workflow.preserveSubtitleDraft(media);
        if (!current()) return;
      }
      ++_subtitleLoad;
      _recognitionErrors.remove(_recognitionKey);
      widget.controller.applyImportedResult(
        result,
        mediaPath: media,
        // 手动导入校对稿是编辑，随媒体一起打开的外挂文件仅用于播放。
        markProjectChange: media == null || dropped == null && !relocating,
      );
      final key = _recognitionKey;
      if (media != null && key != null) {
        _queueSubtitles[key] = result;
        _subtitleIssues.remove(key);
        _activeSubtitleSource = SubtitleSource.external;
        final file = selected.path;
        final external = file == null || !p.isAbsolute(file)
            ? null
            : ExternalSubtitle.fromText(file, content, split: splitLines);
        _rememberSubtitles(
          _playbackSubtitles.copyWith(
            external: external,
            clearExternal: external == null,
            mode: relocating ? _playbackSubtitles.mode : 'bilingual',
          ),
        );
        _captions[key] = SubtitleAvailability.fromResult(
          SubtitleSource.external,
          result,
        );
      }
      if (media != null && _video.selectedEmbeddedSubtitleTrackId != null) {
        await _video.selectEmbeddedSubtitleTrack(null);
      }
      if (!mounted) return;
      if (!widget.legacyStudio) {
        setState(() {
          if (media == null) _activeMovieTitle = selected.name;
          _navSection = VimpoNavSection.nowPlaying;
        });
      }
      if (media != null && dropped != null && !widget.legacyStudio) {
        _playerSession.subtitleImported(media);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              relocating
                  ? '已找回外挂字幕 · ${result.length} 句'
                  : '已导入字幕：${selected.name}',
            ),
          ),
        );
      }
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导入字幕失败：$error')));
    }
  }

  Future<void> _openProject() async {
    final PickedProjectFile? selected = await _pickProjectFile();
    if (!mounted || selected == null) return;
    final path = selected.path;
    if (path != null && _isTimeline(path)) {
      await _dropOnPlayer([path]);
      return;
    }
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
      if (!widget.legacyStudio &&
          project.mediaPath != null &&
          await _mediaFileExists(project.mediaPath)) {
        unawaited(_video.open(project.mediaPath!));
        setState(() {
          _independentProject = selected.path ?? 'project:${selected.name}';
          _activeSignature = null;
          _activeMediaPath = project.mediaPath!;
          _activeMovieTitle = selected.name;
          _playQueue = const [];
          _activeItemDirectory = null;
          _activeClips = <LibraryClip>[];
          _activeItemId = null;
          _navSection = VimpoNavSection.nowPlaying;
        });
        // 同一媒体的不同工程独立保存标记，不能回写原片记录。
        _restoreDirectClips(project.mediaPath!);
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

  Future<Set<String>> _removeMissingMedia(
    List<MediaItemRecord> selected,
  ) async {
    final section = _wallSection;
    final library = _currentLibraryPath;
    final items = selected.where((item) => item.missing).toList();
    final removed = <String>{};
    if (items.isEmpty) return removed;
    final (label, detail) = switch (section) {
      WallSection.library => (
        '移到废纸篓',
        '将所选条目的字幕、封面和片段标记移到废纸篓，并清除对应播放记录和收藏。保留原片，跳过已找回和仍含视频的条目。',
      ),
      WallSection.favorites => ('取消收藏', '保留播放记录、影视库条目和原片。'),
      _ => ('移除播放记录', '清除所选影片的观看进度，保留收藏、影视库条目和原片。'),
    };
    final confirmed = await _confirmDeleteMedia(
      title: switch (section) {
        WallSection.library => '将 ${items.length} 个失效条目移到废纸篓？',
        WallSection.favorites => '取消收藏 ${items.length} 个失效条目？',
        _ => '移除 ${items.length} 条失效播放记录？',
      },
      message: detail,
      confirmLabel: label,
    );
    if (confirmed != true || !mounted || library != _currentLibraryPath) {
      return removed;
    }

    if (section == WallSection.library) {
      if (_library.libraryPath != library) {
        await _library.open(library);
      } else {
        final known = _library.items.map((item) => item.id).toSet();
        if (items.any((item) => !known.contains(item.id))) {
          await _library.refresh();
        }
      }
      if (!mounted ||
          library != _currentLibraryPath ||
          _library.status != LibraryStatus.ready) {
        if (mounted) _showWorkflowError('影视库暂不可用，请重新连接后再试');
        return removed;
      }
      removed.addAll(
        await _library.removeMissingItems([
          for (final item in items)
            if (item.itemDirectory != null &&
                !_playerTranscribing.containsKey(item.watchKey) &&
                _autoTranscribe.taskFor(item.id)?.isTerminal != false)
              (
                id: item.id,
                directory: item.itemDirectory!,
                path: item.mediaPath,
              ),
        ], fileExists: _mediaFileExists),
      );
      if (!mounted) return removed;
      _detachRemovedMedia(removed);
      await _scanLibrary();
    } else {
      final missing = <String, WatchEntry>{};
      for (final item in items) {
        final previous = _history[item.watchKey];
        if (previous != null && !await _mediaFileExists(item.mediaPath)) {
          missing[item.watchKey] = previous;
        }
        if (!mounted || library != _currentLibraryPath) return removed;
      }
      final favorite = section == WallSection.favorites;
      setState(() {
        for (final entry in missing.entries) {
          final key = entry.key;
          final previous = entry.value;
          if (!identical(previous, _history[key])) continue;
          if (favorite ? !previous.favorite : previous.playedAt == 0) continue;
          final updated = favorite
              ? previous.toggleFavorite()
              : previous.copyWith(playedAt: 0, position: Duration.zero);
          if (!favorite && _recordingKey == key) _recordingKey = null;
          if (!updated.favorite &&
              updated.playedAt == 0 &&
              updated.subtitles.isEmpty &&
              updated.directSource == null) {
            _history.remove(key);
          } else {
            _history[key] = updated;
          }
          _directThumbnails?.forget(key);
          removed.add(key);
        }
      });
      _saveHistory();
      _refreshFileStatus();
    }
    if (mounted) {
      final skipped = items.length - removed.length;
      _wallFeedback(
        '已$label ${removed.length} 项${skipped == 0 ? '' : '，跳过 $skipped 项'}',
      );
    }
    return removed;
  }

  void _detachRemovedMedia(Set<String> keys) {
    if (keys.isEmpty) return;
    setState(() {
      _history.removeWhere((key, _) => keys.contains(key));
      _playQueue = _playQueue
          .where((entry) => !keys.contains(entry.watchKey))
          .toList();
      if (keys.contains(_recordingKey)) _recordingKey = null;
      if (keys.contains(_activeItemDirectory)) {
        // 已移出的条目不能再写入片段与抽帧。
        _activeItemDirectory = null;
        _activeItemId = null;
        _playQueue = const [];
        _activeClips = <LibraryClip>[];
      }
    });
    _saveHistory();
  }

  /// 影视墙卡片菜单「移到废纸篓」：确认后把条目目录交给 [LibraryController.removeItem]。
  ///
  /// 默认进系统废纸篓、可放回；没有废纸篓的平台（Windows / Android）再问一次是否
  /// 永久删除。链接入库的条目只删字幕、封面与片段标记，原视频文件不动；拷贝入库的
  /// 会连视频一起进废纸篓，确认框按 [LibraryController.holdsVideoFile] 区分说明。
  Future<void> _handleDeleteMediaRecord(MediaItemRecord item) async {
    if (_library.status != LibraryStatus.ready ||
        _library.itemById(item.id) == null) {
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
    _detachRemovedMedia({item.watchKey});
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
        title: Text(
          title,
          style: TextStyle(color: StudioColors.textPrimary, fontSize: 14),
        ),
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

  Future<void> _handleOpenMediaRecord(
    MediaItemRecord item, {
    List<MediaItemRecord> queue = const [],
    bool restart = true,
    bool restoreSubtitles = true,
  }) async {
    // 1. 资料库条目：目录里有 item.json（字幕、片段都在里面）。
    //    目录来自扫描时记下的 itemDirectory；id 是 UUID，不能当路径用。
    final Directory? bundleDir = _resolveBundleDirectory(item);
    if (bundleDir != null) {
      try {
        final VsasrProject project = await loadVimpoBundle(bundleDir);
        final String videoPath = project.mediaPath ?? item.mediaPath;
        if (!await _mediaFileExists(videoPath)) {
          throw StateError('找不到媒体文件：${item.title}');
        }
        if (!mounted) return;
        // 影视库条目只描述已有字幕，不能用其语言重置用户选择的模型和分句参数。
        await widget.controller.loadProject(
          VsasrProject(
            mediaPath: videoPath,
            config: widget.controller.config,
            result: project.result,
          ),
        );
        await _openWatchedFile(
          videoPath,
          _history[item.watchKey],
          restart: restart,
          restoreSubtitles: restoreSubtitles,
        );
        if (!mounted) return;
        if (_video.errorText != null) {
          _showWorkflowError('打开影片失败：${_video.errorText}');
          return;
        }
        final List<LibraryClip> clips = await _readClipsAt(bundleDir.path);
        if (!mounted || _video.filePath != videoPath) return;
        setState(() {
          _activeMediaPath = videoPath;
          _independentProject = null;
          _activeSignature = item.mediaSignature;
          _activeMovieTitle = item.title;
          _activeItemDirectory = bundleDir.path;
          _playQueue = queue;
          _activeItemId = item.id;
          _activeClips = clips;
          _navSection = VimpoNavSection.nowPlaying;
        });
        if (restoreSubtitles) unawaited(_restoreSubtitles(videoPath));
        // 下载来的条目记着来源网页：先把 yt-dlp 找出来，播放器的「联网补画面」才有工具可用。
        if (_library.itemById(item.id)?.remoteSource?.hasPageUrl ?? false) {
          _ensureYtDlpResolved();
        }
        return;
      } catch (error) {
        if (!mounted) return;
        final String message = error.toString().replaceFirst(
          RegExp(r'^(Bad state: |Exception: )+'),
          '',
        );
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开影视条目失败：$message')));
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
        await _openWatchedFile(
          item.mediaPath,
          _history[item.watchKey],
          restart: restart,
          restoreSubtitles: restoreSubtitles,
        );
        if (!mounted) return;
        setState(() {
          _independentProject = null;
          _activeSignature = item.mediaSignature;
          _activeMediaPath = item.mediaPath;
          _activeMovieTitle = item.title;
          _playQueue = queue;
          // 不属于任何资料库条目：清掉上一个条目的目录、来源与片段，
          // 否则抽帧会写进别人的目录、片段也会存到别人的 item.json 里。
          _activeItemDirectory = null;
          _activeItemId = null;
          _activeClips = <LibraryClip>[];
          _navSection = VimpoNavSection.nowPlaying;
        });
        _restoreDirectClips(item.mediaPath);
        // 如果该媒体还没有字幕结果，启动识别
        if (widget.controller.result == null ||
            widget.controller.filePath != item.mediaPath) {
          unawaited(widget.controller.transcribeFile(item.mediaPath));
        }
        return;
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开视频文件失败：$error')));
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

  Future<List<LibraryClip>> _readClipsAt(String directory) async {
    await _clipOperations;
    final clips =
        (await _readLibraryItemAt(directory))?.clips ?? const <LibraryClip>[];
    final inherited = _history[directory]?.directSource;
    if (inherited == null) return clips;
    try {
      final original = await _settingsRepository.loadDirectClips(inherited);
      final known = clips
          .map((clip) => (clip.start, clip.end, clip.label))
          .toSet();
      return [
        for (final clip in original)
          if (!known.contains((clip.start, clip.end, clip.label))) clip,
        ...clips,
      ];
    } on Object {
      if (mounted) _showWorkflowError('未能读取原片的本机片段，已保留原记录');
      return clips;
    }
  }

  // 加载、连续保存、再次打开使用同一顺序。快速切换 A → B → A 时，
  // 只有最近一次打开才能更新界面，之前排队的保存仍写回原文件的记录。
  void _restoreDirectClips(String path) {
    if (path.isEmpty || isNetworkMediaSource(path)) return;
    final generation = ++_directClipGeneration;
    final clipKey = _independentProject ?? path;
    bool current() => mounted &&
        generation == _directClipGeneration &&
        _activeMediaPath == path &&
        _activeItemDirectory == null;
    _clipOperations = _clipOperations.then((_) async {
      if (!current()) return;
      try {
        final saved = await _settingsRepository.loadDirectClips(clipKey);
        if (current() && saved.isNotEmpty) {
          // 读取过程中用户可能已新标记了片段。
          setState(() => _activeClips = [...saved, ..._activeClips]);
        }
      } on Object catch (error) {
        if (current()) _showWorkflowError('无法读取本机片段：$error');
      }
    });
  }

  /// 库内片段写回 item.json，直接打开的影片单独在本机保存标记。
  Future<bool> _saveActiveClip(LibraryClip clip) async {
    final path = _activeMediaPath;
    if (path == null || path.isEmpty || isNetworkMediaSource(path)) {
      _showWorkflowError('请先打开本地影片再保存片段');
      return false;
    }
    final directory = _activeItemDirectory;
    final clipKey = _independentProject ?? path;
    final generation = _directClipGeneration;
    final settings = _settingsRepository;
    final title = _activeMovieTitle ?? LibraryItem.titleFromPath(path);
    bool current() =>
        mounted &&
        _activeMediaPath == path &&
        _activeItemDirectory == directory &&
        _directClipGeneration == generation;
    // 在队列内读写同一条目，防止快速保存时较早的快照覆盖新片段。
    bool saved = false;
    _clipOperations = _clipOperations.then((_) async {
      try {
        if (directory == null) {
          await settings.appendDirectClip(clipKey, clip);
        } else {
          final previous = await _readLibraryItemAt(directory);
          if (previous == null &&
              await File(p.join(directory, 'item.json')).exists()) {
            throw const FormatException('无法读取原片段记录，已保留原文件');
          }
          final item =
              previous ??
              LibraryItem(
                id: LibraryItem.newId(
                  '$path@${DateTime.now().microsecondsSinceEpoch}',
                ),
                title: title,
                createdAt: DateTime.now().toUtc(),
                linkedVideo: path,
              );
          await const MediaLibraryStore().saveItemAt(
            directory,
            item.copyWith(clips: [...item.clips, clip]),
          );
        }
        saved = true;
        if (current()) setState(() => _activeClips = [..._activeClips, clip]);
      } on Object catch (error) {
        if (mounted) {
          _showWorkflowError(
            directory == null
                ? '《${p.basename(path)}》片段未能保存到本机：$error'
                : '《$title》片段未能写入资料库：$error',
          );
        }
      }
    });
    await _clipOperations;
    return saved;
  }

  Future<bool> _mediaFileExists(String? path) async {
    if (path == null) return false;
    final String? normalized = _workflow.normalizeRecentProjectPath(path);
    if (normalized == null) return false;
    return widget.mediaFileExists?.call(normalized) ??
        AndroidMediaDocuments.available(normalized);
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
    final normalized = await _pickReplacement();
    if (!mounted || normalized == null) return;
    if (!await _mediaFileExists(normalized)) {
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
        await _workflow.projectSaved(project);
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
    String? selectedFormat,
    ValueChanged<String>? onSaved,
  }) async {
    final String? format = selectedFormat ?? await showDialog<String>(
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
      if (saved != null && mounted) {
        if (onSaved != null) {
          onSaved(saved);
        } else {
          messenger.showSnackBar(SnackBar(content: Text('已导出到 $saved')));
        }
      }
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败：$error')));
    }
  }

  Future<void> _exportFile({String? format}) async {
    final source = widget.controller.filePath ?? 'subtitle';
    final result = widget.controller.result;
    if (result == null || result.isEmpty) return;
    await _export(
      render: (value) => renderSubtitles(result, value),
      baseName: p.basenameWithoutExtension(source),
      selectedFormat: format,
      onSaved: widget.legacyStudio || _video.filePath != source ? null : (saved) {
        setState(() => _subtitleStorage[result] = '已导出文件');
        if (source == _video.filePath && identical(widget.controller.result, result)) {
          _playerSession.subtitleImported(source, text: '已导出 · ${p.basename(saved)}');
        }
      },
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
      _selectSection(VimpoNavSection.settings);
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

  Future<void> _loadTranslationTarget() async {
    try {
      final settings = await _settingsRepository.loadTranslationApiSettings();
      // 首次读取可能晚于用户在设置中保存的新选择。
      if (_translationTarget == null) {
        _setTranslationTarget(settings.targetLanguage);
      }
    } on Object {
      // 启动不依赖翻译服务，手动翻译会重新读取配置并提示错误。
    }
  }

  void _setTranslationTarget(String value) {
    if (!mounted || value == _translationTarget) return;
    setState(() => _translationTarget = value);
  }

  Future<void> _chooseTranslationLanguage() async {
    final target = _translationTarget ?? kDefaultTranslationTargetLanguage;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择译文语言'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('只修改下次翻译的目标，不发送字幕或替换已有译文。',
                style: TextStyle(fontSize: 12)),
          ),
          for (final code in const ['zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'yue'])
            SimpleDialogOption(
              key: Key('translationTarget-$code'),
              onPressed: () => Navigator.pop(ctx, code),
              child: Row(
                children: [
                  Expanded(child: Text(translationTargetLabel(code))),
                  if (translationTargetLabel(code) == translationTargetLabel(target))
                    const Icon(Icons.check_rounded, size: 18),
                ],
              ),
            ),
          const Divider(),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'preferences'),
            child: const Text('翻译偏好…'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'preferences') {
      await _openPlayerSettings(initialTab: VimpoSettingsTab.translate);
      return;
    }
    try {
      await _settingsRepository.saveTranslationTargetLanguage(choice);
      _setTranslationTarget(choice);
    } on Object {
      if (mounted) _showWorkflowError('译文语言未能保存，请重试');
    }
  }

  void _showTranslationSetup() {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('尚未配置翻译服务，本机字幕可继续使用。'),
      action: SnackBarAction(
        label: '连接服务',
        onPressed: () => _openPlayerSettings(initialTab: VimpoSettingsTab.ai),
      ),
    ));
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
      _setTranslationTarget(settings.targetLanguage);
      final String? apiKey = await repository.translationSecrets.readApiKey();
      if (!mounted) return;
      if (apiKey == null || apiKey.trim().isEmpty) {
        _showTranslationSetup();
        return;
      }
      if (!identical(result, widget.controller.result)) return;
      final replacing =
          result.unalignedTranslationCount != null ||
          result.segments.any((s) => s.translation?.trim().isNotEmpty ?? false);
      final media = _recognitionKey;
      final confirmed = await confirmThirdPartyTranslation(
        context,
        settings: settings,
        count: result.segments.where((s) => s.text.trim().isNotEmpty).length,
        replacing: replacing,
        saveToLibrary: _activeItemDirectory != null,
      );
      if (!confirmed ||
          !mounted ||
          media != _recognitionKey ||
          !identical(result, widget.controller.result)) {
        return;
      }
      final TranslationProvider provider =
          widget.translationProviderFactory?.call(apiKey) ??
          ApiTranslationProvider.fromSettings(
            apiKey: apiKey,
            settings: settings,
          );
      final TranscriptionResult? translated;
      try {
        translated = await widget.controller.translateCurrentResult(
          provider,
          replaceExisting: replacing,
          targetLanguage: settings.targetLanguage,
          contextWindowSize: settings.contextWindowSize,
        );
      } finally {
        if (provider is ClosableTranslationProvider) provider.close();
      }
      if (!mounted ||
          media != _recognitionKey ||
          translated == null ||
          !identical(translated, widget.controller.result)) {
        return;
      }
      if (media != null) _queueSubtitles[media] = translated;
      setState(() => _subtitleStorage[translated!] = '译文待导出');
      await _persistActiveTranslation(settings.targetLanguage);
    } on Object catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('翻译失败：${describeTranslationError(error)}')),
      );
    }
  }

  String? get _recognitionKey =>
      _independentProject ?? _activeItemDirectory ?? _activeMediaPath;

  AudioStreamSelection? get _recognitionAudio =>
      Platform.isMacOS ? _video.audioStream : const AudioStreamSelection();

  void _rememberAudioChoice() {
    final key = _recognitionKey;
    final audio = _recognitionAudio;
    if (!Platform.isMacOS ||
        key == null ||
        audio == null ||
        _independentProject != null ||
        _video.isRemote ||
        _video.filePath != _activeMediaPath ||
        _video.switchingAudio) {
      return;
    }
    final automatic = _video.audioTrackId == null;
    final entry =
        _history[key] ??
        WatchEntry(
          direct: _activeItemDirectory == null,
          mediaSignature: _activeSignature,
          itemId: _activeItemId,
        );
    if (audio.index == entry.audioTrackIndex &&
        automatic == entry.autoAudioTrack) {
      return;
    }
    _history[key] = entry.copyWith(
      audioTrackIndex: audio.index,
      autoAudioTrack: automatic,
    );
    _saveHistory();
  }

  void _observeAudioChoice() {
    if (!mounted || !Platform.isMacOS) return;
    if (_video.busy) {
      _lastAudioChoice = null;
      return;
    }
    if (_video.switchingAudio) return;
    final path = _video.filePath;
    final key = _recognitionKey;
    final stream = _recognitionAudio;
    if (path == null || stream == null) return;
    final choice = (
      index: stream.index,
      automatic: _video.audioTrackId == null,
    );
    final previous = _lastAudioChoice;
    if (previous == choice || _video.isRemote) return;
    _lastAudioChoice = choice;
    if (previous == null || path != _activeMediaPath || key == null) return;
    _rememberAudioChoice();
    if (previous.index == choice.index) return;
    _recognitionErrors.remove(key);
    final task = _playerTranscribing[key];
    if (task != null && task.audioTrackIndex != choice.index) {
      task.cancelled = true;
      _playerTranscribing.remove(key);
      unawaited(task.cancelForeground?.call());
    }
    setState(() {});
    // 工程和手动导入的外挂属于用户，切换配音不替换它们。
    if (_independentProject != null ||
        _playbackSubtitles.external != null ||
        _activeSubtitleSource == SubtitleSource.external) {
      return;
    }
    ++_subtitleLoad;
    final c = widget.controller;
    if (c.stage == JobStage.translating && c.filePath == path) {
      unawaited(c.cancelCurrentTask());
    }
    final result = c.result;
    if (result != null &&
        !result.isEmpty &&
        !identical(result, _generatedSubtitles)) {
      // 保留库内原文、译文和未导出的校对；已缓存的识别稿按对应配置重新读盘。
      _trackDocuments[previous.index] = (result, _activeSubtitleSource);
    }
    _queueSubtitles.remove(key);
    _generatedSubtitles = null;
    _activeSubtitleSource = null;
    if (result != null) c.clearResult(keepMedia: true);
    _playerSession.subtitleImported(
      path,
      text: '已切换音轨 ${stream.index + 1}${task == null ? '' : ' · 已取消原音轨识别'}',
    );
    unawaited(_restoreSubtitles(path, sameMedia: true));
  }

  // 应用配置会先关闭旧识别器，再检查新模型。等检查完成才恢复，避免忙碌时漏读。
  void _observeModelChoice() {
    final c = widget.controller;
    if (_observedModelId == c.config.modelId) return;
    if (!c.modelReady || c.busy) {
      _observedModelId = null;
      return;
    }
    _observedModelId = c.config.modelId;
    unawaited(_refreshCaptions());
    final path = _video.filePath;
    if (path == null ||
        path != _activeMediaPath ||
        _video.isRemote ||
        _video.switchingAudio ||
        _recognitionAudio == null ||
        _independentProject != null ||
        _playbackSubtitles.external != null ||
        _activeSubtitleSource == SubtitleSource.external ||
        _playerTranscribing.containsKey(_recognitionKey) ||
        c.result?.isEmpty == false) {
      return;
    }
    unawaited(_restoreSubtitles(path, sameMedia: true));
  }

  Future<void> _restoreSubtitles(String path, {bool sameMedia = false}) {
    final reading = _readPlayerSubtitles(path, sameMedia: sameMedia);
    _pendingSubtitleRestore = reading;
    return reading.whenComplete(() {
      if (identical(_pendingSubtitleRestore, reading)) {
        _pendingSubtitleRestore = null;
      }
    });
  }

  Future<void> _restoreMediaDraft(String path) async {
    final key = _recognitionKey;
    if (key == null || widget.controller.busy) return;
    final previous = widget.controller.result;
    bool current() =>
        mounted &&
        _video.filePath == path &&
        key == _recognitionKey &&
        !widget.controller.busy &&
        identical(previous, widget.controller.result);
    try {
      final draft = await _workflow.subtitleDraftFor(path, excluding: previous);
      if (!mounted || !current()) return;
      if (draft == null || draft.isEmpty) {
        _showWorkflowError('未找到这部影片的字幕草稿');
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('恢复这部影片的字幕草稿？'),
          content: Text('${draft.length} 句 · 仅替换当前文稿，原字幕文件和本机草稿都会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('恢复字幕草稿'),
            ),
          ],
        ),
      );
      if (confirmed != true || !current()) return;
      ++_subtitleLoad;
      _queueSubtitles[key] = draft;
      _activeSubtitleSource = SubtitleSource.loaded;
      _subtitleIssues.remove(key);
      widget.controller.applyImportedResult(
        draft,
        mediaPath: path,
        markProjectChange: false,
      );
      _rememberSubtitles(_playbackSubtitles.copyWith(mode: 'bilingual'));
      if (_video.selectedEmbeddedSubtitleTrackId != null) {
        await _video.selectEmbeddedSubtitleTrack(null);
      }
      if (mounted && key == _recognitionKey) {
        _playerSession.subtitleImported(
          path,
          text: '已恢复字幕草稿 · ${draft.length} 句',
        );
      }
    } on Object {
      if (mounted) _showWorkflowError('读取字幕草稿失败，原文件已保留');
    }
  }

  Future<void> _readPlayerSubtitles(
    String path, {
    required bool sameMedia,
  }) async {
    final request = ++_subtitleLoad;
    if (!_switchingQueueItem && !sameMedia) _queueSubtitles.clear();
    final key = _recognitionKey;
    final c = widget.controller;
    final audio = _recognitionAudio;
    _rememberAudioChoice();
    // 库内单份原文对应旧版的第一条音轨。恢复其他音轨时保留原文供切回。
    if (!sameMedia &&
        _activeItemDirectory != null &&
        audio != null &&
        audio.index != 0 &&
        c.result?.isEmpty == false &&
        _playbackSubtitles.external == null &&
        !c.busy) {
      _trackDocuments[0] = (c.result!, SubtitleSource.library);
      c.clearResult(keepMedia: true);
    }
    final previous = c.result;
    final manual = _queueSubtitles[key];
    _activeSubtitleSource = previous?.isEmpty == false
        ? _activeItemDirectory != null
              ? SubtitleSource.library
              : SubtitleSource.loaded
        : null;
    _subtitleIssues.remove(key);
    if (widget.legacyStudio ||
        key == null ||
        c.busy ||
        path != _video.filePath ||
        _playerTranscribing.containsKey(key)) {
      return;
    }
    final link = _playbackSubtitles.external;
    bool current() =>
        mounted &&
        request == _subtitleLoad &&
        key == _recognitionKey &&
        path == _video.filePath &&
        (link != null || audio?.index == _recognitionAudio?.index) &&
        !c.busy &&
        identical(previous, c.result);

    // 手动选择优先于库内轨或识别缓存。丢失和变更不能静默改用另一份文稿。
    if (link != null) {
      try {
        final restored = await link.load();
        if (!current()) return;
        final result =
            manual ??
            (previous?.isEmpty == false && _activeItemDirectory == null
                ? previous!
                : restored);
        _activeSubtitleSource = SubtitleSource.external;
        c.applyImportedResult(
          result,
          mediaPath: path,
          markProjectChange: false,
        );
        _playerSession.subtitleImported(
          path,
          text: '已恢复外挂字幕 · ${result.length} 句',
        );
      } on Object catch (error) {
        if (!current()) return;
        final changed = error is FormatException;
        final issue = changed ? '外挂字幕已变更' : '外挂字幕失效';
        setState(() {
          _subtitleIssues[key] = issue;
          _captions[key] = SubtitleAvailability(
            changed
                ? SubtitleSource.externalChanged
                : SubtitleSource.externalMissing,
          );
        });
        if (manual != null) {
          c.applyImportedResult(
            manual,
            mediaPath: path,
            markProjectChange: false,
          );
        }
        _playerSession.subtitleImported(path, text: '$issue · 请在字幕设置中重新选择');
      }
      return;
    }
    if (manual != null) {
      _activeSubtitleSource = SubtitleSource.loaded;
      c.applyImportedResult(manual, mediaPath: path, markProjectChange: false);
      _playerSession.subtitleImported(
        path,
        text: '已恢复外挂字幕 · ${manual.length} 句',
      );
      return;
    }
    if (previous?.segments.isNotEmpty == true || audio == null) return;
    final document = _trackDocuments.remove(audio.index);
    if (document != null) {
      _activeSubtitleSource = document.$2;
      c.applyImportedResult(
        document.$1,
        mediaPath: path,
        markProjectChange: false,
      );
      return;
    }
    final scope = localSubtitleCacheScope(c.config);
    try {
      final cached = await widget.subtitleCache.forAudioTrack(audio.index).read(
        path,
        configurationScope: scope,
      );
      if (!current() ||
          scope != localSubtitleCacheScope(c.config) ||
          cached == null ||
          cached.isEmpty ||
          cached.segments.any((s) => !s.isFinal)) {
        return;
      }
      _recognitionErrors.remove(key);
      _generatedSubtitles = cached;
      _activeSubtitleSource = SubtitleSource.cache;
      final track = _video.audioTracks.length > 1
          ? '音轨 ${audio.index + 1} · '
          : '';
      final text = '$track已复用本地字幕 · ${cached.length} 句';
      c.applyImportedResult(
        cached,
        mediaPath: path,
        statusText: text,
        markProjectChange: false,
      );
      _playerSession.subtitleImported(path, text: text);
    } on Object {
      // 读缓存失败时照常播放，用户仍可识别或导入。
    }
  }

  /// 在影院和工作室共用预览、确认替换和一次撤销。局部结果不作为整片缓存。
  Future<void> _recognizeRange(Duration start, Duration? end) async {
    final c = widget.controller;
    final path = _video.filePath;
    final key = _recognitionKey;
    final audio = _recognitionAudio;
    if (audio == null || _video.switchingAudio) return;
    if (path == null || c.busy || _playerTranscribing.containsKey(key)) return;
    if (!c.modelReady) return _openModelSettings();
    final seconds = _video.duration.inMicroseconds / 1000000;
    if (seconds <= 0) return _showWorkflowError('等待播放器读取影片时长后重试');
    ++_subtitleLoad;
    final previous = c.result;
    final embedded = _video.selectedEmbeddedSubtitleTrackId;
    final original =
        previous ??
        TranscriptionResult(duration: seconds, language: c.language);
    final change = await showDialog<RangeReplacement>(
      context: context,
      builder: (_) => RangeRetranscriptionDialog(
        controller: c,
        audioTrack: audio,
        audioTrackName: _video.recognitionTrackName,
        mediaPath: path,
        initial: original,
        mediaDuration: seconds,
        position: start.inMicroseconds / 1000000,
        initialEnd: end == null ? null : end.inMicroseconds / 1000000,
      ),
    );
    if (change == null ||
        !mounted ||
        key != _recognitionKey ||
        audio.index != _recognitionAudio?.index ||
        path != _video.filePath) {
      return;
    }
    if (c.busy || !identical(c.result, previous)) {
      return _showWorkflowError('字幕已变化，请重新预览选区');
    }
    try {
      final editor =
          _currentTimingEditor() ??
          (_timingEditor = SubtitleEditorController(initial: original));
      _timingPath = path;
      editor.replaceRange(
        change.start,
        change.end,
        change.segments,
        mediaDuration: math.max(seconds, original.duration),
      );
      _recognitionErrors.remove(key);
      _subtitleStorage[editor.result] = '修改待导出';
      c.applyImportedResult(
        editor.result,
        mediaPath: path,
        statusText: '选区识别已应用，可撤销',
      );
      if (embedded != null &&
          _video.selectedEmbeddedSubtitleTrackId == embedded) {
        unawaited(_video.selectEmbeddedSubtitleTrack(null));
      }
      _playerSession.subtitleImported(path, text: '已更新选区 · 可撤销');
    } on Object catch (error) {
      _showWorkflowError('无法应用选区字幕：$error');
    }
  }

  /// 等当前片的缓存读取结束，避免在结果即将出现时弹出下载提示。
  Future<bool> _preparePlayerModel() async {
    final c = widget.controller;
    final path = _video.filePath;
    final key = _recognitionKey;
    final previous = c.result;
    final audio = _recognitionAudio;
    if (audio == null || _video.switchingAudio) return false;
    if (path == null || key == null || _showingModelSetup) return false;
    bool current() => mounted &&
        _navSection == VimpoNavSection.nowPlaying &&
        audio.index == _recognitionAudio?.index &&
        path == _video.filePath &&
        key == _recognitionKey &&
        identical(previous, c.result);
    _showingModelSetup = true;
    try {
      await _pendingSubtitleRestore;
      if (!current() || c.busy || _playerTranscribing.containsKey(key)) {
        return false;
      }
      await c.scanLocalModel();
      if (!current() || c.busy) return false;
      if (c.modelReady) return true;
      await _video.pause();
      if (!current() || !mounted) return false;
      final action = await showDialog<PlayerModelAction>(
        context: context,
        builder: (_) => PlayerModelSetup(
          controller: c,
          repository: _settingsRepository,
          title: _activeMovieTitle ?? p.basename(path),
          destination: previous?.isEmpty == false
              ? '重新识别只替换当前文稿，保留原字幕文件。'
              : _activeItemDirectory == null || audio.index != 0
              ? '完成后缓存到本机，可另行导出字幕文件。'
              : '完成后写入影视库，可另行导出字幕文件。',
        ),
      );
      await _pendingSubtitleRestore;
      if (!current()) return false;
      if (action == PlayerModelAction.importFile) {
        await _importSubtitle();
        return false;
      }
      return action == PlayerModelAction.recognize && c.modelReady;
    } finally {
      _showingModelSetup = false;
    }
  }

  /// 影院手动识别共用后台调度。只向当前媒体投递预览，完成前不修改项目。
  Future<void> _transcribeActiveMedia() async {
    final c = widget.controller;
    final path = _activeMediaPath ?? c.filePath;
    final audio = _recognitionAudio;
    if (audio == null || _video.switchingAudio) return;
    if (path == null || c.busy || isNetworkMediaSource(path)) return;
    if (widget.legacyStudio) {
      await c.transcribeFile(path);
      return;
    }
    if (!c.modelReady) {
      if (!await _preparePlayerModel() ||
          !mounted ||
          audio.index != _recognitionAudio?.index ||
          path != _video.filePath) {
        return;
      }
    }
    final directory = _activeItemDirectory;
    final itemId = _activeItemId;
    final project = _independentProject;
    // 库内只有一份原文，其他配音仅写各自的本机缓存。
    final writeLibrary =
        directory != null && itemId != null && audio.index == 0;
    final prefix = _video.audioTracks.length > 1
        ? '音轨 ${audio.index + 1} · '
        : '';
    final key = project ?? directory ?? path;
    if (_playerTranscribing.containsKey(key) || path != _video.filePath) return;
    final title = _activeMovieTitle ?? p.basename(path);
    final task = PlayerRecognition(
      path: path,
      original: c.result,
      duration: _video.duration,
      audioTrackIndex: audio.index,
    );
    final embedded = _video.selectedEmbeddedSubtitleTrackId;
    final scope = localSubtitleCacheScope(c.config);
    ++_subtitleLoad;
    setState(() {
      _recognitionErrors.remove(key);
      _lastPlayerReport = null;
      _playerTranscribing[key] = task;
    });

    bool cancelled() => !mounted || task.cancelled;
    bool current() =>
        !cancelled() &&
        key == _recognitionKey &&
        path == _video.filePath &&
        audio.index == _recognitionAudio?.index;
    bool changed() => current() && !task.canPresent(c.result);
    void update(TranscriptionResult partial) {
      if (cancelled()) return;
      if (current() && _video.duration > Duration.zero) {
        task.duration = _video.duration;
      }
      task.update(partial, _playerWorker?.processedAudio ?? Duration.zero);
      if (writeLibrary) {
        _autoTranscribe.taskFor(itemId)?.progress = task.progress;
      }
      if (current()) setState(() {});
    }

    try {
      final media = File(path);
      final initial = await media.stat();
      if (cancelled()) return;
      Future<bool> beforeSave(TranscriptionResult result) async {
        if (result.isEmpty || result.text.trim().isEmpty) {
          throw StateError(RecognitionFailure.noSpeech.message);
        }
        if (result.segments.any((s) => !s.isFinal)) {
          throw StateError('识别未完成，请重试');
        }
        final now = await media.stat();
        if (initial.type != now.type ||
            initial.size != now.size ||
            initial.modified != now.modified) {
          throw StateError('媒体文件已更改，请重新打开后识别');
        }
        if (cancelled()) return false;
        task.saving = true;
        if (current()) setState(() {});
        return !task.hasOriginal && !changed();
      }

      final TranscriptionResult result;
      String? note;
      if (writeLibrary) {
        _handledAutoTaskIds.add(itemId);
        final output = await _autoTranscribe.transcribeNow(
          itemId: itemId,
          itemDirectory: directory,
          videoPath: path,
          title: title,
          onUpdate: update,
          isCancelled: cancelled,
          beforeSave: beforeSave,
        );
        if (cancelled()) return;
        if (output == null) {
          if (current()) {
            _playerSession.subtitleImported(path, text: '已在后台识别这部影片');
          }
          return;
        }
        result = output.result;
        note = output.note;
        unawaited(_scanLibrary());
      } else {
        result = await _transcribeForPlayer(
          path,
          audioTrack: audio,
          onUpdate: update,
          isCancelled: cancelled,
        );
        if (cancelled()) return;
        await beforeSave(result);
      }
      if (cancelled()) return;
      if (task.hasOriginal) {
        if (!current() || changed() || c.busy) return;
        try {
          await _workflow.backupTranscript(c.projectSnapshot);
        } on Object {
          throw StateError('未能备份当前文稿，已保留原文与译文。请检查可用空间后重试。');
        }
        if (cancelled() || !current() || changed() || c.busy) return;
      }
      var cached = false;
      if (project == null &&
          !changed() &&
          initial.type == FileSystemEntityType.file) {
        cached = await _cachePlayerSubtitles(path, result, scope, audio.index);
        if (!cached) {
          note ??= !writeLibrary ? '未能缓存，请导出字幕' : '字幕已写入影视库，未保存额外缓存';
        }
      }
      if (cancelled()) return;
      final destination = task.hasOriginal
          ? '已更新当前文稿 · 可撤销'
          : project != null
          ? '工程识别完成'
          : note ?? (writeLibrary ? '已写入影视库' : '已缓存到本机');
      final summary = '$prefix$destination · ${result.subtitleCount}';
      if (directory != null || !current()) {
        _messageCenter.push(
          title: '字幕识别',
          body: '《$title》$summary',
          level: note == null ? AppMessageLevel.success : AppMessageLevel.info,
        );
      }
      if (!current()) return;
      if (changed() || c.busy) {
        _playerSession.subtitleImported(path, text: '已保留你更新的字幕');
        return;
      }
      if (task.hasOriginal) {
        // 仅在用户确认重新识别后替换当前视图，不覆盖导入文件或影视库里的原轨。
        final original = task.original!;
        final editor =
            _currentTimingEditor() ??
            (_timingEditor = SubtitleEditorController(initial: original));
        _timingPath = path;
        editor.replaceTranscript(result);
        _subtitleStorage[editor.result] = cached ? '仅缓存到本机' : '修改待导出';
        c.applyEditedResult(editor.result);
      } else {
        _generatedSubtitles = cached ? result : null;
        c.applyImportedResult(
          result,
          mediaPath: path,
          statusText: summary,
          markProjectChange: !cached && !result.isEmpty,
        );
      }
      // 在识别成功前保留原来的内嵌轨。期间用户切轨时尊重最新选择。
      if (embedded != null &&
          _video.selectedEmbeddedSubtitleTrackId == embedded) {
        unawaited(_video.selectEmbeddedSubtitleTrack(null));
      }
      _activeSubtitleSource = !task.hasOriginal && writeLibrary && note == null
          ? SubtitleSource.library
          : cached
          ? SubtitleSource.cache
          : SubtitleSource.loaded;
      _subtitleIssues.remove(key);
      _queueSubtitles.remove(key);
      if (_playbackSubtitles.external != null ||
          _playbackSubtitles.embeddedId != null ||
          _playbackSubtitles.mode == 'off') {
        _rememberSubtitles(
          _playbackSubtitles.copyWith(clearExternal: true, mode: 'bilingual'),
        );
      }
      _playerSession.subtitleImported(path, text: summary);
    } on Object catch (error) {
      if (cancelled() || changed()) return;
      final failure = RecognitionFailure.from(error);
      // 启动时只检查文件是否存在。若加载发现损坏，重试应回到模型准备，
      // 不能在后台默默重下，或一再对同一份坏文件发起识别。
      if (failure == RecognitionFailure.model &&
          scope == localSubtitleCacheScope(c.config)) {
        await c.refreshModel(verify: true);
        if (cancelled() || changed()) return;
      }
      _recognitionErrors[key] = failure.message;
      _backgroundTasks.recordFailure(
        title: '字幕识别',
        message: '《$title》识别失败',
        filePath: path,
      );
      if (current()) _playerSession.subtitleImported(path, text: '识别失败 · 可重试');
    } finally {
      if (identical(_playerTranscribing[key], task)) {
        _playerTranscribing.remove(key);
      }
      if (mounted) {
        setState(() {});
        // 识别进行期间推迟的引用合并，在写回后重新核对。
        if (key == path &&
            _scannedLibraryItems.any(
              (item) => p.equals(item.mediaPath, path),
            )) {
          unawaited(_scanLibrary());
        }
      }
    }
  }

  Future<bool> _cachePlayerSubtitles(
    String path,
    TranscriptionResult result,
    String scope, [
    int audioTrackIndex = 0,
  ]) async {
    try {
      await widget.subtitleCache
          .forAudioTrack(audioTrackIndex)
          .write(path, result, configurationScope: scope);
      if (mounted) unawaited(_trimSubtitleCache(path));
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _trimSubtitleCache(String path) async {
    try {
      await widget.subtitleCache.trimToMaxBytes(
        kDefaultVideoSubtitleCacheMaxBytes,
        protectedMediaPaths: {
          path,
          ?_video.filePath,
          for (final job in _playerTranscribing.values) job.path,
        },
      );
    } on Object {
      // 缓存整理失败不影响已完成的字幕。
    } finally {
      if (mounted) unawaited(_refreshCaptions());
    }
  }

  Future<void> _managePlayerCache() async {
    final cache = widget.subtitleCache;
    final scope = localSubtitleCacheScope(widget.controller.config);
    try {
      final summary = await cache.inspect(configurationScope: scope);
      final directory = await cache.directoryPath();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => VideoSubtitleCacheDialog(
          cache: cache,
          initialSummary: summary,
          cacheDirectory: directory,
          configurationScope: scope,
          protectedMediaPaths: {
            ?_video.filePath,
            for (final task in _playerTranscribing.values) task.path,
          },
        ),
      );
    } on Object {
      if (mounted) _showWorkflowError('暂时无法读取本地字幕缓存');
    } finally {
      if (mounted) unawaited(_refreshCaptions());
    }
  }

  /// 播放器里手动翻译完成后，把译文轨写回当前影视库条目；直接打开的文件
  /// 没有条目，跳过。
  Future<void> _persistActiveTranslation(String targetLanguage) async {
    if (_recognitionAudio?.index != 0) return;
    final String? directory = _activeItemDirectory;
    final String? itemId = _activeItemId;
    final TranscriptionResult? result = widget.controller.result;
    final String? path = _activeMediaPath ?? widget.controller.filePath;
    if (!mounted || directory == null || itemId == null) return;
    if (result == null || path == null) return;
    final String title = _activeMovieTitle ?? p.basename(path);
    final ({bool ok, String? message}) saved = await _autoTranscribe
        .saveTranslated(
          itemId: itemId,
          itemDirectory: directory,
          videoPath: path,
          title: title,
          result: result,
          targetLanguage: targetLanguage,
        );
    if (!mounted) return;
    if (saved.ok && saved.message == null) {
      setState(() => _subtitleStorage[result] = '已写入影视库');
    }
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
  Future<TranslationProvider?> _resolveStudioTranslationProvider([
    TranslationApiSettings? saved,
  ]) async {
    final Future<TranslationProvider?> Function()? resolver =
        widget.translationProviderResolver;
    if (resolver != null) return resolver();
    final AppSettingsRepository repository = _settingsRepository;
    final String? apiKey = await repository.translationSecrets.readApiKey();
    if (apiKey == null) return null;
    final settings = saved ?? await repository.loadTranslationApiSettings();
    return widget.translationProviderFactory?.call(apiKey) ??
        ApiTranslationProvider.fromSettings(apiKey: apiKey, settings: settings);
  }

  /// AI 挑精彩片段：用设置里的翻译端点与模型；没配 Key 或配置坏了就退回规则打分。
  Future<HighlightSuggestions> _suggestHighlights(
    TranscriptionResult result,
    Duration duration,
  ) async {
    final AppSettingsRepository repository = _settingsRepository;
    final HighlightSettings highlight = await repository
        .loadHighlightSettings();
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
    final settings = await _settingsRepository.loadTranslationApiSettings();
    if (!mounted || !identical(result, widget.controller.result)) return;
    final TranslationProvider? provider =
        await _resolveStudioTranslationProvider(settings);
    if (provider == null) {
      if (mounted) _showTranslationSetup();
      return;
    }
    final window = settings.contextWindowSize.clamp(0, 5);
    final Segment targetSeg = result.segments[index];
    final List<String> contextBefore = index > 0
        ? result.segments
              .sublist(math.max(0, index - window), index)
              .map((s) => s.text)
              .toList()
        : const <String>[];
    final List<String> contextAfter = index < result.segments.length - 1
        ? result.segments
              .sublist(index + 1, math.min(result.segments.length, index + 1 + window))
              .map((s) => s.text)
              .toList()
        : const <String>[];
    try {
      if (!mounted || !identical(result, widget.controller.result)) return;
      final confirmed = await confirmThirdPartyTranslation(
        context,
        settings: settings,
        sentence: index + 1,
        replacing: targetSeg.translation?.trim().isNotEmpty ?? false,
      );
      if (!confirmed ||
          !mounted ||
          !identical(result, widget.controller.result)) {
        return;
      }
      final List<String> translated = await translateTexts(
        provider,
        <String>[targetSeg.text],
        from: targetSeg.language.trim().isEmpty ? null : targetSeg.language,
        to: settings.targetLanguage,
        contextBefore: contextBefore,
        contextAfter: contextAfter,
      );
      if (translated.isNotEmpty &&
          mounted &&
          identical(widget.controller.result, result)) {
        final List<Segment> updated = List<Segment>.from(result.segments);
        updated[index] = updated[index].copyWith(translation: translated.first);
        final next = result.copyWith(
          segments: updated,
          translationLanguage: result.languageAfterPartialTranslation(
            settings.targetLanguage,
            replacingIndex: index,
          ),
        );
        _subtitleStorage[next] = '译文待导出';
        widget.controller.applyEditedResult(next);
        final key = _recognitionKey;
        if (key != null) _queueSubtitles[key] = next;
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
    final String fileName =
        '${p.basenameWithoutExtension(videoPath)}_hardsub.mp4';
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
    final String outputPath = saved.isScheme('file')
        ? saved.toFilePath()
        : saved.toString();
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('正在压制硬字幕视频…')));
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('硬字幕视频压制完成：$outputPath')));
      }
    } on Object catch (error) {
      final String message = error is HardSubtitleEncodeException
          ? error.message
          : '$error';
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
    final confirmed = await confirmThirdPartyTranslation(
      context, settings: settings, batch: true,
    );
    if (!confirmed || !mounted) return;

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
      _showWorkflowError(_download.toolsMessage ?? '未找到 yt-dlp，请先在下载页部署组件');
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
        availability: SubtitleAvailability.unknown,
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

  Future<void> _openPlayerSettings({
    VimpoSettingsTab initialTab = VimpoSettingsTab.general,
  }) async {
    await _video.pause();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: StudioColors.background,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: SizedBox(
          width: 780,
          height: 620,
          child: Column(
            children: [
              Expanded(
                child: VimpoSettingsHubView(
                  initialTab: initialTab,
                  onDirectThumbnailsChanged: _setDirectThumbnails,
                  onManageSubtitleCache: _managePlayerCache,
                  controller: widget.controller,
                  repository: _settingsRepository,
                  currentLibraryPath: _currentLibraryPath,
                  currentVersion: widget.appVersion ?? '',
                  uiLanguage: widget.uiLanguage,
                  onUiLanguageChanged: widget.onUiLanguageChanged,
                  onTargetLanguageSaved: _setTranslationTarget,
                ),
              ),
              Divider(height: 1, color: StudioColors.glassBorder),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('完成'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openModelSettings() {
    if (_navSection == VimpoNavSection.nowPlaying || widget.legacyStudio) {
      unawaited(_openPlayerSettings(initialTab: VimpoSettingsTab.speech));
      return;
    }
    final settings = _librarySettings.currentState;
    if (_navSection == VimpoNavSection.settings && settings != null) {
      settings.showModels();
    } else {
      _selectSection(VimpoNavSection.settings, tab: VimpoSettingsTab.speech);
    }
  }

  MediaItemRecord _localPlaylistItem(String path) => MediaItemRecord(
    id: path,
    title: p.basename(path),
    mediaPath: path,
    duration: _history[path]?.duration ?? Duration.zero,
  );

  List<MediaItemRecord> _playerPlaylist() {
    if (_playQueue.isNotEmpty) return _playQueue;
    final path = _activeMediaPath;
    if (path == null || path.isEmpty) return const [];
    return [
      MediaItemRecord(
        id: _activeItemId ?? _activeStreamSource?.pageUrl ?? path,
        title: _activeMovieTitle ?? mediaSourceLabel(path),
        mediaPath: path,
        itemDirectory: _activeItemDirectory,
        duration: _video.duration,
      ),
    ];
  }

  Future<void> _loadQueueAutoplay() async {
    try {
      final enabled = await _settingsRepository.loadQueueAutoplay();
      if (mounted && _queueAutoplay == null) {
        setState(() => _queueAutoplay = enabled);
      }
    } on Object {
      // 偏好不可用时沿用单项播放。
    }
  }

  Future<void> _setQueueAutoplay(bool enabled) async {
    setState(() => _queueAutoplay = enabled);
    try {
      await _settingsRepository.saveQueueAutoplay(enabled);
    } on Object {
      if (mounted) _showWorkflowError('连续播放仅在本次运行中生效');
    }
  }

  void _changePlaylist(List<MediaItemRecord> items) {
    if (_switchingQueueItem || _video.busy || items.isEmpty) return;
    final active = _activeItemDirectory ?? _activeMediaPath;
    final previous = _playerPlaylist();
    final index = previous.indexWhere((item) => item.watchKey == active);
    if (index >= 0 && !items.any((item) => item.watchKey == active)) {
      // 移除当前项时优先播后继，移除队尾时播前一项。打开失败则保留原队列。
      unawaited(
        _playFromPlaylist(
          items[math.min(index, items.length - 1)],
          queue: items,
        ),
      );
      return;
    }
    _trimQueueSubtitles(items);
    setState(() => _playQueue = items);
  }

  void _trimQueueSubtitles(List<MediaItemRecord> items) {
    if (_queueSubtitles.isEmpty) return;
    final keep = items.map((item) => item.watchKey).toSet();
    _queueSubtitles.removeWhere((key, _) => !keep.contains(key));
  }

  Future<void> _appendToPlaylist() async {
    final active = _activeMediaPath;
    if (active == null) return;
    try {
      final paths = await _pickImportFiles(forPlaylist: true);
      if (!mounted || active != _activeMediaPath || paths.isEmpty) return;
      _appendPlaylistFiles(paths);
    } on Object catch (error) {
      if (mounted) _showWorkflowError('追加到播放列表失败：$error');
    }
  }

  void _appendPlaylistFiles(List<String> paths) {
    if (_video.busy || _switchingQueueItem || paths.isEmpty) return;
    final queue = _playerPlaylist();
    final seen = {for (final item in queue) p.normalize(item.mediaPath)};
    final added = <MediaItemRecord>[];
    String ext(String path) =>
        p.extension(path).toLowerCase().replaceFirst('.', '');
    for (final path in paths) {
      if (kSupportedAudioExtensions.contains(ext(path)) &&
          seen.add(p.normalize(path))) {
        added.add(_localPlaylistItem(path));
      }
    }
    if (added.isEmpty) {
      if (paths.every((file) => kSubtitleImportFormats.contains(ext(file)))) {
        unawaited(_dropOnPlayer(paths));
        return;
      }
      _showWorkflowError('所选文件已在列表中或格式不支持');
      return;
    }
    setState(() => _playQueue = [...queue, ...added]);
  }

  Future<void> _playFromPlaylist(
    MediaItemRecord item, {
    List<MediaItemRecord>? queue,
  }) async {
    if (_switchingQueueItem) return;
    if (widget.controller.busy || _video.busy) {
      _showWorkflowError('当前任务进行中，请稍后切换影片');
      return;
    }
    _switchingQueueItem = true;
    final skipped = <String>{};
    try {
      final key = _recognitionKey;
      final current = widget.controller.result;
      if (key != null && _queueSubtitles.containsKey(key) && current != null) {
        _queueSubtitles[key] = current;
      }
      // 文件也可能在开始播放后才被移走。沿切换方向跳过，保留可用条目的顺序。
      final items = queue ?? _playQueue;
      var index = items.indexWhere((other) => other.watchKey == item.watchKey);
      final currentIndex = items.indexWhere((other) => other.watchKey == key);
      final step = index < currentIndex ? -1 : 1;
      while (index >= 0 && index < items.length && index != currentIndex) {
        final next = items[index];
        if (isNetworkMediaSource(next.mediaPath) ||
            (await _mediaFileExists(next.mediaPath) &&
                (next.itemDirectory == null ||
                    await Directory(next.itemDirectory!).exists()))) {
          break;
        }
        skipped.add(next.watchKey);
        index += step;
      }
      if (!mounted) return;
      if (skipped.isNotEmpty) {
        setState(
          () => _playQueue = _playQueue
              .where((entry) => !skipped.contains(entry.watchKey))
              .toList(),
        );
        if (index < 0 || index >= items.length) return;
        item = items[index];
      }
      await _openQueueItem(
        item,
        skipped.isEmpty
            ? items
            : items
                  .where((entry) => !skipped.contains(entry.watchKey))
                  .toList(),
      );
      if (mounted) _trimQueueSubtitles(_playQueue);
    } finally {
      _switchingQueueItem = false;
      if (skipped.isNotEmpty &&
          mounted &&
          _navSection == VimpoNavSection.nowPlaying) {
        _playerSession.filesSkipped(skipped.length);
      }
    }
  }

  Future<void> _openQueueItem(
    MediaItemRecord item,
    List<MediaItemRecord> queue,
  ) async {
    if (item.itemDirectory == null) {
      if (isNetworkMediaSource(item.mediaPath)) {
        await _openNetworkStream(item.id, queue: queue);
        return;
      }
      if (!item.mediaPath.endsWith('.vsasr.json')) {
        if (!await _mediaFileExists(item.mediaPath)) {
          if (mounted) _showWorkflowError('找不到本地文件：${item.title}');
          return;
        }
        if (mounted) {
          await _playLocalFile(source: item.mediaPath, queue: queue);
        }
        return;
      }
    }
    _trackPlayback(flush: true);
    await _playFromWall(item, queue: queue);
  }

  Widget _buildVimpoPlayerView(TranscribeController c) {
    final String activeMovieTitle = _resolveActiveMovieTitle(c);

    // 当前条目正在后台手动识别时，播放器显示识别中与进度文案；主控制器
    // 并不忙，播放、切换影片、导入字幕都不受影响。
    final key = _recognitionKey;
    final path = _video.filePath;
    final pending = _playerTranscribing[key];
    final task =
        pending?.path == path &&
            pending?.audioTrackIndex == _recognitionAudio?.index
        ? pending
        : null;
    final playerTranscribing = task != null;
    final preparingModel =
        c.stage == JobStage.preparingModel || c.stage == JobStage.managingModel;
    final mediaStatus = !preparingModel &&
        c.stage != JobStage.checkingModel &&
        (widget.legacyStudio || c.filePath == path);
    final foreground = mediaStatus && c.busy;
    final display =
        task != null &&
            !task.cancelled &&
            task.canPresent(c.result) &&
            task.preview?.segments.isNotEmpty == true
        ? task.preview
        : c.result;
    final canRecognize =
        !c.busy &&
        _recognitionAudio != null &&
        !playerTranscribing &&
        (_activeMediaPath ?? c.filePath) != null &&
        !isNetworkMediaSource(_activeMediaPath ?? c.filePath);
    final timing = _currentTimingEditor();
    _playerSession.onUndoTiming = !c.busy && timing?.canUndo == true
        ? () => _restorePlayerTiming(redo: false)
        : null;
    _playerSession.onRedoTiming = !c.busy && timing?.canRedo == true
        ? () => _restorePlayerTiming(redo: true)
        : null;
    final local =
        _independentProject == null &&
        path != null &&
        path == _activeMediaPath &&
        !_video.isRemote;
    _playerSession
      ..subtitleMedia = local ? path : null
      ..subtitlePreferences = local
          ? _playbackSubtitles
          : const PlaybackSubtitles()
      ..onSubtitlePreferences = local ? _rememberSubtitles : null
      ..subtitleIssue = local ? _subtitleIssues[key] : null
      ..subtitleSource =
          local && display?.isEmpty == false && _activeSubtitleSource != null
          ? SubtitleAvailability(_activeSubtitleSource!).sourceName
          : null
      ..subtitleStorage = local && display?.isEmpty == false && task == null
          ? _subtitleStorage[display!] ?? switch (_activeSubtitleSource) {
              SubtitleSource.cache => '仅缓存到本机',
              SubtitleSource.library => '已写入影视库',
              SubtitleSource.external => '外挂字幕',
              _ => null,
            }
          : null
      ..onRestoreSubtitleDraft = local && _workflow.hasSubtitleDraft(path)
          ? () => unawaited(_restoreMediaDraft(path))
          : null;
    final report = _lastPlayerReport;
    final failure = _recognitionErrors[key];
    _playerSession.onDiagnostics =
        task == null &&
            report != null &&
            report.path == path &&
            report.audioTrackIndex == _recognitionAudio?.index &&
            (report.runtimeInfo == null ||
                report.runtimeInfo!.modelId == c.config.modelId) &&
            (report.completed || failure != null)
        ? () => showDialog<void>(
            context: context,
            builder: (_) =>
                PlayerRecognitionDetails(report: report, failure: failure),
          )
        : null;
    _playerSession.syncState(
      videoTitle: activeMovieTitle,
      result: display,
      isTranscribing: foreground || playerTranscribing,
      progress: task != null
          ? task.progress
          : foreground ? c.progress : null,
      statusText: task?.status ?? (mediaStatus ? c.statusText : ''),
      sourceLanguage: subtitleLanguageName(display?.language ?? c.language),
      targetLanguage: translationTargetLabel(
        _translationTarget ?? kDefaultTranslationTargetLanguage,
      ),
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
      recognition: task,
      recognitionError: failure,
      onCancelRecognition: task == null || task.saving || task.cancelled
          ? null
          : () {
              if (!identical(_playerTranscribing[_recognitionKey], task) ||
                  task.path != _video.filePath ||
                  task.saving ||
                  task.cancelled) {
                return;
              }
              setState(() => task.cancelled = true);
              unawaited(task.cancelForeground?.call());
              _playerSession.subtitleImported(task.path, text: '识别已取消');
            },
      onRecognizeRange: canRecognize && !widget.legacyStudio
          ? (start, end) => unawaited(_recognizeRange(start, end))
          : null,
      onTranscribe: canRecognize
          ? () {
              if (key == _recognitionKey && path == _video.filePath) {
                unawaited(_transcribeActiveMedia());
              }
            }
          : null,
      onRemoteSourceChanged: _activeItemId == null
          ? _updateStreamSource
          : (RemoteSourceRef ref) {
              unawaited(_library.setRemoteSource(_activeItemId!, ref));
            },
    );
    return VimpoPlayerView(
      session: _playerSession,
      progressLabel: playerTranscribing
          ? '本地识别中'
          : switch (c.stage) {
              JobStage.translating => '正在翻译',
              JobStage.decoding => '正在解码音频',
              JobStage.diarizing => '正在分析说话人',
              JobStage.checkingModel ||
              JobStage.preparingModel ||
              JobStage.managingModel => '正在准备模型',
              _ => '本地识别中',
            },
      modelReady: c.modelReady,
      onModelSettings: widget.legacyStudio ? null : _openModelSettings,
      onPrepareModel: widget.legacyStudio ? null : _preparePlayerModel,
      recognitionLanguage: kLanguageLabels[c.language],
      modelProgressLabel: preparingModel ? c.modelProgressLabel : null,
      modelStatus: c.modelStatus,
      playlist: _playerPlaylist(),
      onPlayItem: _playFromPlaylist,
      onAppendMedia: _appendToPlaylist,
      onAppendFiles: _appendPlaylistFiles,
      onPlaylistChanged: _changePlaylist,
      queueAutoplay: _queueAutoplay ?? false,
      onQueueAutoplayChanged: _setQueueAutoplay,
      onDropFiles: widget.legacyStudio ? null : _dropOnPlayer,
      favorite: _history[key]?.favorite ?? false,
      onFavorite:
          key == null ||
              _independentProject != null ||
              isNetworkMediaSource(key)
          ? null
          : () => _toggleFavorite(key, direct: _activeItemDirectory == null),
    );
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
        final bool hasActiveMedia =
            (_activeMediaPath != null) ||
            (c.filePath != null) ||
            (c.result != null && c.result!.segments.isNotEmpty);

        final bool isTestingLegacyTabs =
            widget.legacyStudio || (live != null && widget.video == null);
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
            case VimpoNavSection.recent:
            case VimpoNavSection.resume:
            case VimpoNavSection.favorites:
            case VimpoNavSection.localImport:
              // 本地播放不依赖识别模型，空库也可以直接打开文件。
              {
                final List<MediaItemRecord> candidateItems =
                    _libraryOffline || _scannedLibraryItems.isNotEmpty
                    ? _scannedLibraryItems
                    : _buildMediaRecords(_workflow.recentProjects);
                // 彻底过滤掉任何非真实的默认假影片（如 VoiceSmallASR 00:00）
                final List<MediaItemRecord> displayItems =
                    _mergeAutoTranscribeProgress(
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
                  key: PageStorageKey((_currentLibraryPath, _navSection)),
                  directThumbnails: _directThumbnails,
                  items: displayItems,
                  searchFocus: _wallSearch.putIfAbsent(
                    _navSection,
                    () => FocusNode(),
                  ),
                  missingFiles: _missingDirect,
                  captions: _wallCaptions(),
                  showStart: _navSection == VimpoNavSection.allVideos,
                  recoveryNotice: _wallNotice(),
                  onOpenDrafts:
                      _workflow.draftCount > 0 &&
                          _workflow.recoveryPreview == null
                      ? () => _workflow.reviewDraft(_showProjectRecoveryPrompt)
                      : null,
                  libraryTitle: _navSection == VimpoNavSection.localImport
                      ? '本地影片'
                      : '全部影片',
                  onImportMedia: () =>
                      _openCommand(StartupAction.libraryImport),
                  onPlayLocal: _openForPlayback,
                  onPlayStream: _openStreamPanel,
                  openFileFocus: _openFileFocus,
                  openUrlFocus: _openUrlFocus,
                  onModels: _openModelSettings,
                  modelReady: c.modelReady,
                  onOpenMedia: _playFromWall,
                  onPlayQueue: _playFromWall,
                  onRestart: (item) =>
                      unawaited(_playFromWall(item, restart: true)),
                  history: _history,
                  section: _wallSection,
                  listView: _listView,
                  onSection: (section) => _selectSection(switch (section) {
                    WallSection.library => VimpoNavSection.allVideos,
                    WallSection.resume => VimpoNavSection.resume,
                    WallSection.recent => VimpoNavSection.recent,
                    WallSection.favorites => VimpoNavSection.favorites,
                  }),
                  onLayout: () => _setWallLayout(!_listView),
                  onFavorite: (item) =>
                      _toggleFavorite(item.watchKey, allowUndo: true),
                  onForget: _forgetPlayback,
                  onRecognize: _recognizeLibraryItem,
                  onRelocate: (item) =>
                      _recoverMedia(item, MissingMediaAction.locate),
                  onRetry: (item) =>
                      _recoverMedia(item, MissingMediaAction.retry),
                  onReadSubtitles: (item) =>
                      _recoverMedia(item, MissingMediaAction.subtitles),
                  onOpenBatch: _openBatch,
                  onOpenProject: () => _openCommand(StartupAction.project),
                  onPasteLink: _handlePasteLink,
                  onDropMedia: _handleDropMedia,
                  onDeleteMedia: _handleDeleteMediaRecord,
                  onRemoveMissing:
                      _wallSection == WallSection.library && !_library.canTrash
                      ? null
                      : _removeMissingMedia,
                  extraActions: <Widget>[
                    _LanguagePicker(
                      controller: c,
                      enabled: !(live?.busy ?? false),
                    ),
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
                      tooltip: context.ui('打开已有项目'),
                      icon: const Icon(CupertinoIcons.doc, size: 16),
                      onPressed: _openProject,
                    ),
                    IconButton(
                      key: const Key('openBatchProcessing'),
                      tooltip: '批量处理',
                      icon: Icon(
                        Icons.queue_rounded,
                        size: 16,
                        color: StudioColors.warmTextTertiary,
                      ),
                      onPressed: _openBatch,
                    ),
                    IconButton(
                      key: const Key('importSubtitle'),
                      tooltip: '导入字幕',
                      icon: Icon(
                        Icons.subtitles_outlined,
                        size: 16,
                        color: StudioColors.warmTextTertiary,
                      ),
                      onPressed: _importSubtitle,
                    ),
                  ],
                );
              }
              break;
            case VimpoNavSection.settings:
              content = VimpoSettingsHubView(
                key: _librarySettings,
                onDirectThumbnailsChanged: _setDirectThumbnails,
                initialTab: _settingsEntry,
                onManageSubtitleCache: _managePlayerCache,
                controller: c,
                repository: widget.settings ?? AppSettingsRepository(),
                currentLibraryPath: _currentLibraryPath,
                currentVersion: widget.appVersion ?? '',
                uiLanguage: widget.uiLanguage,
                onUiLanguageChanged: widget.onUiLanguageChanged,
                onTargetLanguageSaved: _setTranslationTarget,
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
              _showSidebar
                  ? Icons.view_sidebar_rounded
                  : Icons.view_sidebar_outlined,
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
                  key: ValueKey<VimpoNavSection>(_navSection),
                  child: content,
                ),
              );
        final Widget contentWithErrors =
            c.modelReady &&
                c.modelError == null &&
                (c.errorText != null || c.statusText == '解码失败') &&
                !showTopAppBar
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    color: StudioColors.errorSubtle,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.error_outline,
                          size: 16,
                          color: StudioColors.error,
                        ),
                        const SizedBox(width: 8),
                        if (c.statusText.isNotEmpty)
                          Text(
                            c.statusText,
                            style: TextStyle(
                              color: StudioColors.error,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                        const SizedBox(width: 6),
                        if (c.errorText != null)
                          Expanded(
                            child: Text(
                              c.errorText!,
                              style: TextStyle(
                                color: StudioColors.error,
                                fontSize: 12,
                              ),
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
            : _navSection == VimpoNavSection.nowPlaying
            ? contentWithErrors
            : CallbackShortcuts(
                bindings: {
                  if (_workflow.recoveryPreview != null)
                    const SingleActivator(LogicalKeyboardKey.escape):
                        _workflow.postponeDraft,
                  for (final mac in [true, false]) ...{
                    if (_wallSearch.containsKey(_navSection)) ...{
                      SingleActivator(
                        LogicalKeyboardKey.keyF,
                        meta: mac,
                        control: !mac,
                      ): _findInLibrary,
                      SingleActivator(
                        LogicalKeyboardKey.digit1,
                        meta: mac,
                        control: !mac,
                      ): () =>
                          _setWallLayout(false),
                      SingleActivator(
                        LogicalKeyboardKey.digit2,
                        meta: mac,
                        control: !mac,
                      ): () =>
                          _setWallLayout(true),
                    },
                    SingleActivator(
                      LogicalKeyboardKey.keyO,
                      meta: mac,
                      control: !mac,
                    ): _openForPlayback,
                    SingleActivator(
                      LogicalKeyboardKey.keyO,
                      meta: mac,
                      control: !mac,
                      shift: true,
                    ): _openStreamPanel,
                    SingleActivator(
                      LogicalKeyboardKey.comma,
                      meta: mac,
                      control: !mac,
                    ): _openSettings,
                  },
                },
                child: Focus(
                  focusNode: _libraryFocus,
                  autofocus: true,
                  child: contentWithErrors,
                ),
              );

        final hideNavigation =
            Platform.isAndroid && MediaQuery.viewInsetsOf(context).bottom > 0;
        final page = Scaffold(
          backgroundColor: StudioColors.background,
          body: ColoredBox(
            color: StudioColors.background,
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final bool isWide = constraints.maxWidth >= 840;
                _syncSidebarForWidth(constraints.maxWidth);
                // 非 legacy：播放页隐藏导航，其余页面侧栏常驻，窄窗只是收成图标导轨，设置入口不丢；
                // legacy：沿用旧行为，窄窗整个藏起，用顶栏开关找回。
                final bool showSidebar = isTestingLegacyTabs
                    ? isWide && _showSidebar
                    : _navSection != VimpoNavSection.nowPlaying;

                if (showSidebar) {
                  final mobile = Platform.isAndroid && !isTestingLegacyTabs;
                  final window = MediaQuery.sizeOf(context);
                  final rail =
                      !mobile ||
                      window.width >= 600 ||
                      window.width > window.height;
                  // 旋转只更新 Flex 方向，保留搜索焦点、滚动位置和设置页签。
                  return Flex(
                    direction: rail ? Axis.horizontal : Axis.vertical,
                    verticalDirection: rail
                        ? VerticalDirection.down
                        : VerticalDirection.up,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (!mobile || !hideNavigation)
                        VimpoSidebar(
                          mobileAxis: !mobile
                              ? null
                              : rail
                              ? Axis.vertical
                              : Axis.horizontal,
                          libraryName: _currentLibraryPath.isEmpty
                              ? '影视库'
                              : p.basenameWithoutExtension(_currentLibraryPath),
                          currentSection: _navSection,
                          onSectionChanged: _selectSection,
                          videoCount:
                              _libraryOffline || _scannedLibraryItems.isNotEmpty
                              ? _scannedLibraryItems.length
                              : _workflow.recentProjects.length,
                          hasActiveMedia: hasActiveMedia,
                          activeMediaTitle: _resolveActiveMovieTitle(c),
                          isPlaying: _video.playing,
                          isTranscribing: c.busy,
                          onSwitchLibrary: _handleSwitchLibrary,
                          onModels: isTestingLegacyTabs
                              ? null
                              : _openModelSettings,
                          onFeedback: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('感谢支持 VoiceSmallASR！'),
                              ),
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
        if (!Platform.isAndroid) return page;
        final playingPage = _navSection == VimpoNavSection.nowPlaying;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: playingPage || Theme.of(context).brightness == Brightness.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: ColoredBox(
            color: playingPage ? Colors.black : StudioColors.background,
            child: SafeArea(
              child: PopScope(
                canPop:
                    isTestingLegacyTabs ||
                    playingPage ||
                    _navSection == VimpoNavSection.allVideos,
                onPopInvokedWithResult: (popped, _) {
                  if (popped || !mounted || playingPage || isTestingLegacyTabs) {
                    return;
                  }
                  _selectSection(
                    _navSection == VimpoNavSection.settings ||
                            _navSection == VimpoNavSection.downloads
                        ? _returnSection
                        : VimpoNavSection.allVideos,
                  );
                },
                child: page,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    if (!widget.legacyStudio) {
      WidgetsBinding.instance.removeObserver(this);
      if (Platform.isMacOS) _fileMenu.setMethodCallHandler(null);
      _video.removeListener(_trackPlayback);
      _video.removeListener(_observeAudioChoice);
      widget.controller.removeListener(_observeModelChoice);
      unawaited(_workflow.endSession());
    }
    _directThumbnails?.clear();
    _libraryFocus.dispose();
    _openFileFocus.dispose();
    _openUrlFocus.dispose();
    for (final node in _wallSearch.values) {
      node.dispose();
    }
    _timingEditor?.dispose();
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
        child:
            widget.children[_currentIndex.clamp(0, widget.children.length - 1)],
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
          ModeSwitchBar(hasLive: live != null, hasVideo: video != null),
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
