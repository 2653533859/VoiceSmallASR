/// Vimpo 1:1 像素级播放视口与专业侧栏抽屉（对齐 Vimpo PlayerWindow 规范）。
library;

import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';
import 'package:vsasr_app/src/video/video_timeline.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';
import 'package:vsasr_app/src/ui/player/highlight_scrubber.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/player/audio_waveform.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/audio_peaks.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_dialogs.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_top_bar.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/video/watermark.dart';

export 'package:vsasr_app/src/ui/player/vimpo_player_top_bar.dart'
    show VimpoPlayerMode;

enum VimpoSidebarTab { transcript, clips, style }

class VimpoPlayerView extends StatefulWidget {
  const VimpoPlayerView({
    super.key,
    this.session,
    this.controller,
    this.result,
    this.videoTitle = '当前影片',
    this.initialMode = VimpoPlayerMode.cinema,
    this.initialSubtitleStyle,
    this.loadSubtitleStyle,
    this.onSubtitleStyleChanged,
    this.sourceLanguage = '日本語',
    this.targetLanguage = '简体中文',
    this.onBack,
    this.onOpenLocalFile,
    this.onTimingChanged,
    this.onTranslate,
    this.onExport,
    this.onSaveProject,
    this.onDiagnostics,
    this.onHistory,
    this.historyAvailable = false,
    this.recentProjects = const <String>[],
    this.onOpenRecentProject,
    this.isTranscribing = false,
    this.progress,
    this.onTranscribe,
    this.onSettings,
    this.statusText = '',
    this.itemDirectory,
    this.clips = const <LibraryClip>[],
    this.onSaveClip,
    this.onSuggestHighlights,
    this.onRetranslateSegment,
    this.onImportSubtitle,
    this.onEncodeHardSubtitles,
    this.remoteSource,
    this.onRemoteSourceChanged,
    this.ytDlpPath,
    this.directUrlResolver,
    this.audioPeaksLoader,
    this.editor,
    this.pickEditorSourceFile,
    this.pickEditorExportPath,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
    this.onOpenNetworkStream,
    this.shouldFullscreenOnOpen,
  }) : assert(session != null || controller != null,
            'Either session or controller must be provided');

  final PlayerSessionController? session;
  final VideoPlaybackController? controller;
  final TranscriptionResult? result;
  final String videoTitle;
  final VimpoPlayerMode initialMode;

  /// 字幕样式初值；为空时用 [SubtitleStyle] 的默认值，随后会被
  /// [loadSubtitleStyle] 读到的持久化样式覆盖。
  final SubtitleStyle? initialSubtitleStyle;

  /// 读取设置里持久化的字幕样式；为空表示不读取。
  final Future<SubtitleStyle> Function()? loadSubtitleStyle;

  /// 字幕样式变化回调（用于持久化）；播放器不关心存到哪里。
  final ValueChanged<SubtitleStyle>? onSubtitleStyleChanged;

  final String sourceLanguage;
  final String targetLanguage;
  final VoidCallback? onBack;
  final VoidCallback? onOpenLocalFile;
  final void Function(int index, double start, double end)? onTimingChanged;
  final VoidCallback? onTranslate;
  final VoidCallback? onExport;
  final VoidCallback? onSaveProject;
  final VoidCallback? onDiagnostics;
  final VoidCallback? onHistory;
  final bool historyAvailable;
  final List<String> recentProjects;
  final ValueChanged<String>? onOpenRecentProject;
  final bool isTranscribing;
  final double? progress;
  final VoidCallback? onTranscribe;
  final VoidCallback? onSettings;
  final String statusText;

  /// 新媒体打开后要不要自动进全屏：收到媒体路径，返回 true 就进。为空表示从不。
  /// 「设置是否打开、这个媒体是否已经自动进过」由外层判断，播放器只管执行。
  final Future<bool> Function(String mediaPath)? shouldFullscreenOnOpen;
  final String? itemDirectory;
  final List<LibraryClip> clips;
  final ValueChanged<LibraryClip>? onSaveClip;

  /// AI 挑精彩片段：拿当前稿子与总时长换一组候选片段；为空时面板只给提示。
  final Future<HighlightSuggestions> Function(TranscriptionResult, Duration)?
      onSuggestHighlights;
  final void Function(int index)? onRetranslateSegment;
  final VoidCallback? onImportSubtitle;
  final VoidCallback? onEncodeHardSubtitles;

  /// 当前媒体的网页来源：「只有声音」时用它联网补画面。
  final RemoteSourceRef? remoteSource;

  /// 解析出新的直链后写回资料库条目；不属于资料库的文件为 null。
  final ValueChanged<RemoteSourceRef>? onRemoteSourceChanged;

  /// yt-dlp 可执行文件路径；没注入解析器时用它现造一个。
  final String? ytDlpPath;

  /// 测试注入的直链解析器替身。
  final DirectUrlResolver? directUrlResolver;

  /// 测试注入的波形加载器替身。
  final Future<AudioPeaks> Function(String path)? audioPeaksLoader;

  /// 多轨剪辑工程。剪辑不再是独立模式，工作室模式下从顶部工具栏进入；
  /// 为空时工作室模式不显示「多轨剪辑」入口。
  final TimelineEditorController? editor;

  /// 多轨剪辑页里选素材（视频/音频）的路径选择回调。
  final Future<String?> Function()? pickEditorSourceFile;

  /// 多轨剪辑页里问导出落盘路径（给建议文件名）。为空时导出按钮禁用。
  final Future<String?> Function(String suggestedName)? pickEditorExportPath;

  /// 导出成片时叠加的文字水印（默认关闭，来自设置）。
  final WatermarkSettings watermark;

  /// drawtext 要的字体文件路径；为空表示这个环境叠不了水印。
  final String watermarkFontFile;

  /// 打开网络地址（mp4 直链 / HLS）。为空时不显示入口。
  final ValueChanged<String>? onOpenNetworkStream;

  @override
  State<VimpoPlayerView> createState() => _VimpoPlayerViewState();
}

class _VimpoPlayerViewState extends State<VimpoPlayerView> {
  late VimpoPlayerMode _mode = widget.initialMode;

  VideoPlaybackController get _controller =>
      widget.session?.playback ?? widget.controller!;
  String get _videoTitle => widget.session?.videoTitle ?? widget.videoTitle;
  TranscriptionResult? get _result => widget.session?.result ?? widget.result;
  bool get _isTranscribing =>
      widget.session?.isTranscribing ?? widget.isTranscribing;
  double? get _progress => widget.session?.progress ?? widget.progress;
  String get _statusText => widget.session?.statusText ?? widget.statusText;
  String get _sourceLanguage =>
      widget.session?.sourceLanguage ?? widget.sourceLanguage;
  String get _targetLanguage =>
      widget.session?.targetLanguage ?? widget.targetLanguage;
  String? get _itemDirectory =>
      widget.session?.itemDirectory ?? widget.itemDirectory;
  List<LibraryClip> get _clips => widget.session?.clips ?? widget.clips;
  RemoteSourceRef? get _sessionRemoteSource =>
      widget.session?.remoteSource ?? widget.remoteSource;
  String? get _ytDlpPath => widget.session?.ytDlpPath ?? widget.ytDlpPath;
  DirectUrlResolver? get _directUrlResolver =>
      widget.session?.directUrlResolver ?? widget.directUrlResolver;
  Future<AudioPeaks> Function(String path)? get _audioPeaksLoader =>
      widget.session?.audioPeaksLoader ?? widget.audioPeaksLoader;
  TimelineEditorController? get _editor =>
      widget.session?.editor ?? widget.editor;
  WatermarkSettings get _watermark =>
      widget.session?.watermark ?? widget.watermark;
  String get _watermarkFontFile =>
      widget.session?.watermarkFontFile ?? widget.watermarkFontFile;
  bool get _historyAvailable =>
      widget.session?.historyAvailable ?? widget.historyAvailable;
  List<String> get _recentProjects =>
      widget.session?.recentProjects ?? widget.recentProjects;
  VoidCallback? get _onBack => widget.session?.onBack ?? widget.onBack;
  VoidCallback? get _onOpenLocalFile =>
      widget.session?.onOpenLocalFile ?? widget.onOpenLocalFile;
  void Function(int index, double start, double end)? get _onTimingChanged =>
      widget.session?.onTimingChanged ?? widget.onTimingChanged;
  VoidCallback? get _onTranscribe =>
      widget.session?.onTranscribe ?? widget.onTranscribe;
  VoidCallback? get _onTranslate =>
      widget.session?.onTranslate ?? widget.onTranslate;
  VoidCallback? get _onExport => widget.session?.onExport ?? widget.onExport;
  VoidCallback? get _onSaveProject =>
      widget.session?.onSaveProject ?? widget.onSaveProject;
  VoidCallback? get _onDiagnostics =>
      widget.session?.onDiagnostics ?? widget.onDiagnostics;
  VoidCallback? get _onHistory => widget.session?.onHistory ?? widget.onHistory;
  ValueChanged<String>? get _onOpenRecentProject =>
      widget.session?.onOpenRecentProject ?? widget.onOpenRecentProject;
  VoidCallback? get _onSettings =>
      widget.session?.onSettings ?? widget.onSettings;
  ValueChanged<LibraryClip>? get _onSaveClip =>
      widget.session?.onSaveClip ?? widget.onSaveClip;
  Future<HighlightSuggestions> Function(TranscriptionResult, Duration)?
  get _onSuggestHighlights =>
      widget.session?.onSuggestHighlights ?? widget.onSuggestHighlights;
  void Function(int index)? get _onRetranslateSegment =>
      widget.session?.onRetranslateSegment ?? widget.onRetranslateSegment;
  VoidCallback? get _onImportSubtitle =>
      widget.session?.onImportSubtitle ?? widget.onImportSubtitle;
  VoidCallback? get _onEncodeHardSubtitles =>
      widget.session?.onEncodeHardSubtitles ?? widget.onEncodeHardSubtitles;
  ValueChanged<RemoteSourceRef>? get _onRemoteSourceChanged =>
      widget.session?.onRemoteSourceChanged ?? widget.onRemoteSourceChanged;
  Future<String?> Function()? get _pickEditorSourceFile =>
      widget.session?.pickEditorSourceFile ?? widget.pickEditorSourceFile;
  Future<String?> Function(String suggestedName)? get _pickEditorExportPath =>
      widget.session?.pickEditorExportPath ?? widget.pickEditorExportPath;
  ValueChanged<String>? get _onOpenNetworkStream =>
      widget.session?.onOpenNetworkStream ?? widget.onOpenNetworkStream;
  Future<bool> Function(String mediaPath)? get _shouldFullscreenOnOpen =>
      widget.session?.shouldFullscreenOnOpen ?? widget.shouldFullscreenOnOpen;
  Future<SubtitleStyle> Function()? get _loadSubtitleStyle =>
      widget.session?.loadSubtitleStyle ?? widget.loadSubtitleStyle;
  ValueChanged<SubtitleStyle>? get _onSubtitleStyleChanged =>
      widget.session?.onSubtitleStyleChanged ?? widget.onSubtitleStyleChanged;
  bool _sidebarOpen = true;

  /// 当前字幕叠加样式；初值来自参数，随后被持久化样式覆盖。
  late SubtitleStyle _subtitleStyle =
      widget.initialSubtitleStyle ?? const SubtitleStyle();

  /// 样式变化的落盘防抖：拖字号滑杆时不会每一帧都写设置。
  Timer? _styleSaveDebounce;

  /// 播放器是否处于全屏（media_kit 全屏路由），Esc 只在全屏时退。
  bool _isFullscreen = false;

  /// media_kit 的全屏开关句柄；由 VideoSurface 的 overlay 构建时回传。
  Future<void> Function()? _fullscreenToggle;

  /// 等着自动进全屏的媒体路径：外层已经点头、但全屏句柄还没回传时先记着。
  String? _pendingAutoFullscreenPath;

  /// 文字颜色色板：白、暖黄、浅绿、天蓝、绯粉。
  static const List<int> _subtitleTextColors = <int>[
    0xFFFFFFFF,
    0xFFFFF176,
    0xFFB9F6CA,
    0xFF81D4FA,
    0xFFFF8A80,
  ];

  /// 侧栏响应式收起：记录最近一次布局的宽窄与是否已校准。
  bool _lastSidebarWide = true;
  bool _sidebarSynced = false;

  /// 当前收起是不是自动发生的（窄窗口），回到宽窗口只恢复自动收起的。
  bool _sidebarAutoCollapsed = false;
  VimpoSidebarTab _activeTab = VimpoSidebarTab.transcript;
  VideoSubtitleDisplayMode _subtitleDisplayMode = VideoSubtitleDisplayMode.bilingual;
  final ScrollController _transcriptScroll = ScrollController();
  int? _lastActiveIndex;
  FrameSetMeta? _frames;

  /// 当前生效的字幕样式（工作室与影院共用，也是硬字幕导出的同一份）。
  SubtitleStyle get _effectiveSubtitleStyle => _subtitleStyle;
  String? _framesDirectory;

  /// 已发起抽帧的（条目目录, 视频路径）。同一媒体只抽一次，换了才重抽。
  String? _framesRequestedDirectory;
  String? _framesRequestedVideo;
  final ClipMarker _clipMarker = ClipMarker();

  /// AI 挑精彩片段的最近一次结果与过程状态。
  HighlightSuggestions? _clipSuggestions;
  bool _clipSuggestLoading = false;
  String? _clipSuggestError;

  /// 只有声音时的波形。按媒体路径缓存，来回切不重复解码。
  final AudioPeakCache _peakCache = AudioPeakCache();
  AudioPeaks _peaks = AudioPeaks.empty;
  bool _peaksLoading = false;
  String? _peaksPath;
  int _peaksGeneration = 0;

  /// 当前媒体的网页来源。解析出的新直链也会更新到这份副本上。
  RemoteSourceRef? _remoteSource;
  RemoteSourceRef? _lastSessionRemoteSource;
  TranscriptionResult? _lastSessionResult;
  String? _lastVideoPath;
  bool _refillingPicture = false;
  String? _refillError;

  /// 自动续播的闸门：一段播放里最多自动重解析两次。
  final RefillGuard _refillGuard = RefillGuard();
  StreamSubscription<String>? _playbackErrorSubscription;
  bool _dismissedCaptionPrompt = false;
  bool _oscVisible = true;
  bool _oscHovered = false;
  bool _wasPlaying = false;
  Timer? _oscHideTimer;
  String? _osdText;
  IconData? _osdIcon;
  Timer? _osdTimer;
  final TextEditingController _transcriptSearch = TextEditingController();

  @override
  void initState() {
    super.initState();
    _wasPlaying = _controller.playing;
    _remoteSource = _sessionRemoteSource;
    _lastSessionRemoteSource = _sessionRemoteSource;
    _lastSessionResult = _result;
    _lastVideoPath = _controller.filePath;
    widget.session?.addListener(_onSessionUpdate);
    _controller.addListener(_onPlaybackUpdate);
    _playbackErrorSubscription = _controller.playbackErrors.listen(
      _onPlaybackError,
    );
    _clipMarker.addListener(_onMarkerUpdate);
    // 键盘快捷键挂全局硬件键盘监听：media_kit 的全屏路由不在本页的
    // Focus 树里，只挂页内 Focus 的话进全屏后就收不到按键了。
    HardwareKeyboard.instance.addHandler(_onPlayerKeyEvent);
    unawaited(_hydrateSubtitleStyle());
    _maybeLoadFrames();
    _onVideoChanged();
  }

  void _syncSessionChanges() {
    final RemoteSourceRef? nextRemote = _sessionRemoteSource;
    if (nextRemote != _lastSessionRemoteSource) {
      _lastSessionRemoteSource = nextRemote;
      _remoteSource = nextRemote;
      _refillGuard.reset();
      _refillError = null;
    }
    final TranscriptionResult? nextResult = _result;
    if (!identical(nextResult, _lastSessionResult)) {
      _lastSessionResult = nextResult;
      // 换了稿子（重转写/切媒体），旧的 AI 建议作废。
      _clipSuggestions = null;
      _clipSuggestError = null;
      _clipSuggestLoading = false;
    }
    final String? nextPath = _controller.filePath;
    if (nextPath != _lastVideoPath) {
      _lastVideoPath = nextPath;
      _dismissedCaptionPrompt = false;
    }
  }

  void _onSessionUpdate() {
    if (!mounted) return;
    setState(() {
      _syncSessionChanges();
    });
  }

  @override
  void didUpdateWidget(covariant VimpoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session?.removeListener(_onSessionUpdate);
      widget.session?.addListener(_onSessionUpdate);
    }
    final VideoPlaybackController prevPlayback =
        oldWidget.session?.playback ?? oldWidget.controller!;
    final VideoPlaybackController nextPlayback = _controller;
    // 不能拿 prevPlayback.filePath 比：父级复用同一个控制器实例，
    // 两边读到的是同一个当前值，永远相等。换媒体由 _maybeLoadFrames 按记录的路径判断。
    if (!identical(prevPlayback, nextPlayback)) {
      prevPlayback.removeListener(_onPlaybackUpdate);
      nextPlayback.addListener(_onPlaybackUpdate);
      unawaited(_playbackErrorSubscription?.cancel());
      _playbackErrorSubscription = nextPlayback.playbackErrors.listen(
        _onPlaybackError,
      );
    }
    _syncSessionChanges();
    _maybeLoadFrames();
    _onVideoChanged();
  }

  @override
  void dispose() {
    _peaksGeneration++;
    HardwareKeyboard.instance.removeHandler(_onPlayerKeyEvent);
    _styleSaveDebounce?.cancel();
    _oscHideTimer?.cancel();
    _osdTimer?.cancel();
    _transcriptSearch.dispose();
    widget.session?.removeListener(_onSessionUpdate);
    _controller.removeListener(_onPlaybackUpdate);
    unawaited(_playbackErrorSubscription?.cancel());
    _clipMarker.removeListener(_onMarkerUpdate);
    _clipMarker.dispose();
    _transcriptScroll.dispose();
    super.dispose();
  }

  void _onMarkerUpdate() {
    if (mounted) setState(() {});
  }

  /// ⌘B / Ctrl+B 与「存为片段」按钮共用：把当前区间存成片段。
  void _saveClipFromMarker() {
    final ValueChanged<LibraryClip>? save = _onSaveClip;
    if (save == null) {
      _showMarkerToast('当前播放未关联资料库，片段无法保存');
      return;
    }
    final LibraryClip? newClip = _clipMarker.toClip();
    if (newClip == null) {
      _showMarkerToast('先在当前位置按 I 和 O 划出入点与出点，再存片段');
      return;
    }
    save(newClip);
    _clipMarker.clear();
    _showMarkerToast('已存为片段');
  }

  /// I 键：在当前位置打入点；位置晚于已设的出点时视为重新划区间。
  void _setClipInPoint() {
    final Duration position = _controller.position;
    final Duration? outPoint = _clipMarker.markOut;
    if (outPoint != null && position >= outPoint) {
      _clipMarker.clear();
    }
    if (_clipMarker.setIn(position)) {
      _showMarkerToast('已设入点 ${formatClipTimestamp(position)}');
    }
  }

  /// O 键：在当前位置打出点；位置早于已设的入点时视为重新划区间。
  void _setClipOutPoint() {
    final Duration position = _controller.position;
    final Duration? inPoint = _clipMarker.markIn;
    if (inPoint != null && position <= inPoint) {
      _clipMarker.clear();
    }
    if (_clipMarker.setOut(position)) {
      _showMarkerToast('已设出点 ${formatClipTimestamp(position)}');
    }
  }

  void _showMarkerToast(String message) {
    // 连按 I/O/B 时立刻换成最新提示，不让上一条把它压在队列里等 1.4 秒。
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 1400),
        ),
      );
  }

  /// 条目目录、视频路径齐全且时长已知时抽帧；换了媒体先清掉旧帧再抽。
  ///
  /// 时长必须等后端报上来：open() 刚返回时 duration 还是 0，按 0 抽出来的帧
  /// 间隔退化成 1 秒、只覆盖片头，而且会被写进缓存反复复用。
  void _maybeLoadFrames() {
    final String? dir = _itemDirectory;
    final String? video = _controller.filePath;
    if (dir == null || video == null) {
      if (_framesRequestedVideo != null) {
        _framesRequestedDirectory = null;
        _framesRequestedVideo = null;
        _clearFrames();
      }
      return;
    }
    if (dir == _framesRequestedDirectory && video == _framesRequestedVideo) return;
    // 媒体换了：先把上一部的缩略图清掉，再等时长就绪。
    _clearFrames();
    if (_controller.duration <= Duration.zero) return;
    _framesRequestedDirectory = dir;
    _framesRequestedVideo = video;
    unawaited(_loadFrames(dir, video, _controller.duration));
  }

  /// 换媒体或抽帧失败时清掉旧帧，不让上一部片子的缩略图留在时间轴上。
  void _clearFrames() {
    if (_frames == null && _framesDirectory == null) return;
    if (!mounted) return;
    setState(() {
      _frames = null;
      _framesDirectory = null;
    });
  }

  Future<void> _loadFrames(String dir, String video, Duration duration) async {
    FrameSetMeta? meta;
    try {
      meta = await TimelineFrameLoader(
        extractor: const FfmpegFrameExtractor(),
      ).load(itemDirectory: dir, videoPath: video, duration: duration);
    } catch (_) {
      meta = null;
    }
    if (!mounted) return;
    // 期间又换了媒体：这份结果已经过期，丢掉。
    if (dir != _framesRequestedDirectory || video != _framesRequestedVideo) return;
    setState(() {
      _frames = meta;
      _framesDirectory = meta == null ? null : p.join(dir, kFramesDirectoryName);
    });
  }

  void _onPlaybackUpdate() {
    if (!mounted) return;
    final bool isPlaying = _controller.playing;
    if (isPlaying && !_wasPlaying) {
      _revealOsc();
    }
    _wasPlaying = isPlaying;
    _maybeLoadFrames();
    _onVideoChanged();
    final List<Segment> segments = _result?.segments ?? const <Segment>[];
    final Segment? current = activeSegment(segments, _controller.position);
    if (current != null &&
        current.index != _lastActiveIndex &&
        _transcriptSearch.text.trim().isEmpty) {
      _lastActiveIndex = current.index;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_transcriptScroll.hasClients) return;
        final int targetIndex = segments.indexOf(current);
        if (targetIndex >= 0) {
          final double viewport = _transcriptScroll.position.viewportDimension;
          final double targetOffset = ((targetIndex * 58.0) - (viewport / 2) + 29.0)
              .clamp(0.0, _transcriptScroll.position.maxScrollExtent);
          _transcriptScroll.animateTo(
            targetOffset,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
          );
        }
      });
    }
    setState(() {});
  }

  /// 媒体路径变化时刷新波形与来源记录。
  ///
  /// 挂在控制器监听上而不是各个打开入口：打开媒体有资料库跳转、
  /// 拖入文件等好多条路径，只有控制器是它们的共同终点。
  void _onVideoChanged() {
    final String? path = _controller.filePath;
    if (path == _peaksPath) return;
    _peaksPath = path;
    _peaksGeneration++;
    _refillGuard.reset();
    _requestAutoFullscreen(path);
    if (!mounted) return;
    setState(() {
      _peaks = AudioPeaks.empty;
      _peaksLoading = false;
      _refillError = null;
    });
    if (path == null || _controller.isRemote || !isAudioOnlyFile(path)) {
      return;
    }
    final AudioPeaks? cached = _peakCache.read(path);
    if (cached != null) {
      setState(() => _peaks = cached);
      return;
    }
    unawaited(_loadPeaks(path));
  }

  Future<void> _loadPeaks(String path) async {
    final int generation = ++_peaksGeneration;
    setState(() => _peaksLoading = true);
    final Future<AudioPeaks> Function(String path) loader =
        _audioPeaksLoader ?? loadAudioPeaks;
    final AudioPeaks peaks;
    try {
      peaks = await loader(path);
    } on Object {
      // 解不出来（没有解码器、文件损坏）就回到空波形，
      // 别把「正在生成波形」永远挂着。
      if (mounted && generation == _peaksGeneration) {
        setState(() => _peaksLoading = false);
      }
      return;
    }
    if (!mounted || generation != _peaksGeneration) return;
    _peakCache.write(path, peaks);
    setState(() {
      _peaks = peaks;
      _peaksLoading = false;
    });
  }

  /// 播放器报错时的续播判断：只有「联机画面」才需要重新解析直链。
  void _onPlaybackError(String message) {
    if (!mounted) return;
    final RefillNeed? need = refillNeedForPlaybackError(message);
    if (need == null) return;
    if (!_controller.usingPictureOverride) {
      // 本地文件报 4xx 之类，重解析直链也救不了，如实说明。
      setState(() => _refillError = message);
      return;
    }
    if (!_refillGuard.canAutoRefill(DateTime.now())) {
      setState(() => _refillError = context.ui('画面多次断开：%1', <Object>[message]));
      return;
    }
    unawaited(_refillPicture(auto: true));
  }

  /// 可用的直链解析器。没注入替身时按 yt-dlp 路径现造一个。
  DirectUrlResolver? get _resolver {
    final DirectUrlResolver? injected = _directUrlResolver;
    if (injected != null) return injected;
    final String executable = (_ytDlpPath ?? '').trim();
    if (executable.isEmpty) return null;
    return DirectUrlResolver(executable: executable);
  }

  /// 联网补画面（[auto] 为真表示由播放报错触发，受重试闸门限制）。
  Future<void> _refillPicture({bool auto = false}) async {
    if (_refillingPicture) return;
    final RemoteSourceRef? ref = _remoteSource;
    if (ref == null || !ref.hasPageUrl) {
      setState(() => _refillError = context.ui('还没有记录来源网页，先填写来源地址'));
      return;
    }
    final DirectUrlResolver? resolver = _resolver;
    if (resolver == null) {
      setState(() => _refillError = context.ui('没有找到 yt-dlp，装好组件后再试'));
      return;
    }
    if (auto) {
      if (!_refillGuard.canAutoRefill(DateTime.now())) return;
      _refillGuard.recordAttempt(DateTime.now());
    }
    setState(() {
      _refillingPicture = true;
      _refillError = null;
    });
    try {
      final RemoteSourceRef resolved = await resolver.resolve(
        ref,
        withPicture: true,
      );
      if (!mounted) return;
      final bool ok = await _controller.usePictureOverride(
        resolved.directUrl,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _refillError = _controller.errorText ?? context.ui('画面打不开');
        });
        return;
      }
      _remoteSource = resolved;
      _onRemoteSourceChanged?.call(resolved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _refillError = '$error');
    } finally {
      if (mounted) setState(() => _refillingPicture = false);
    }
  }

  /// 切回本地文件：只有声音时画面收起来，声音仍是本地音轨。
  Future<void> _useLocalPicture() async {
    final bool ok = await _controller.usePictureOverride(null);
    if (!mounted) return;
    setState(() {
      _refillError = ok
          ? null
          : (_controller.errorText ?? context.ui('切回本地失败'));
    });
  }

  /// 让用户填来源网页地址，补上「早年入库、没记来源」的条目。
  Future<void> _editRemoteSource() async {
    final String? pageUrl = await showDialog<String>(
      context: context,
      builder: (BuildContext context) =>
          RemoteSourceDialog(initialValue: _remoteSource?.pageUrl ?? ''),
    );
    if (pageUrl == null || !mounted) return;
    final RemoteSourceRef next = RemoteSourceRef(pageUrl: pageUrl);
    setState(() {
      _remoteSource = next;
      _refillError = null;
    });
    _onRemoteSourceChanged?.call(next);
  }

  /// 波形下面那行小字：说明只有声音，以及波形画到哪。
  String _waveformHint() {
    if (_peaksLoading) return context.ui('只有声音 · 正在生成波形…');
    if (_peaks.isEmpty) return context.ui('只有声音，没有画面');
    final Duration total = _controller.duration;
    if (total > Duration.zero &&
        _peaks.covered < total - const Duration(seconds: 2)) {
      return context.ui('只有声音 · 波形只画了前 %1', <Object>[
        formatPeakTickLabel(_peaks.covered),
      ]);
    }
    return context.ui('只有声音 · 波形覆盖全片');
  }

  /// 画面来源条：说明现在是本地音轨还是联网画面，并给出切换入口。
  Widget _buildPictureSourceBar(VideoPlaybackController video) {
    final bool online = video.usingPictureOverride;
    final RemoteSourceRef? ref = _remoteSource;
    final DirectUrlResolver? resolver = _resolver;
    final String stateText;
    if (_refillingPicture) {
      stateText = context.ui('正在解析直链…');
    } else if (_refillError != null) {
      stateText = _refillError!;
    } else if (online) {
      stateText = context.ui('画面来自联网直链，字幕与识别仍用本地音轨');
    } else if (ref == null || !ref.hasPageUrl) {
      stateText = context.ui('没有记录来源网页，只能听声音');
    } else if (resolver == null) {
      stateText = context.ui('没找到 yt-dlp，装好组件后可联网补画面');
    } else {
      stateText = describeRefillNeed(refillNeedFor(ref, now: DateTime.now()));
    }

    final ThemeData theme = Theme.of(context);
    return Card(
      key: const Key('videoPictureSource'),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        // 抽屉固定 340 宽，「标题 + 状态 + 两个按钮」一行放不下（英文更长），
        // 固定子项会把状态文字挤成 0 宽：第一行只放说明，按钮另起一行，
        // OverflowBar 在放不下时自动竖排。
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  online ? CupertinoIcons.cloud_fill : CupertinoIcons.waveform,
                  size: 16,
                  color: StudioColors.textMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  online ? context.ui('联网画面') : context.ui('只有声音'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stateText,
                    key: const Key('videoPictureSourceState'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _refillError == null
                          ? StudioColors.textMuted
                          : theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 4,
              overflowSpacing: 4,
              children: <Widget>[
                TextButton(
                  key: const Key('videoPictureSourceEdit'),
                  onPressed: _refillingPicture ? null : _editRemoteSource,
                  child: Text(
                    ref == null || !ref.hasPageUrl
                        ? context.ui('填写来源')
                        : context.ui('改来源'),
                  ),
                ),
                if (online)
                  TextButton(
                    key: const Key('videoLocalPicture'),
                    onPressed: _refillingPicture ? null : _useLocalPicture,
                    child: Text(context.ui('切回本地')),
                  )
                else
                  FilledButton.tonal(
                    key: const Key('videoRefillPicture'),
                    onPressed:
                        _refillingPicture ||
                            resolver == null ||
                            ref == null ||
                            !ref.hasPageUrl
                        ? null
                        : () => unawaited(_refillPicture()),
                    child: Text(context.ui('联网补画面')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 直接播一个网络地址（mp4 直链或 m3u8 都行）。
  Future<void> _openNetworkStream() async {
    final String? url = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => const NetworkStreamDialog(),
    );
    if (url == null || !mounted) return;
    _onOpenNetworkStream?.call(url);
  }

  String _formatSeconds(double seconds) {
    final int s = seconds.floor();
    final int m = s ~/ 60;
    final int rem = s % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
  }

  void _revealOsc() {
    if (!mounted) return;
    if (!_oscVisible) {
      setState(() => _oscVisible = true);
    }
    _oscHideTimer?.cancel();
    if (_controller.playing && !_oscHovered) {
      _oscHideTimer = Timer(const Duration(milliseconds: 2500), () {
        if (!mounted) return;
        if (_controller.playing && !_oscHovered && _oscVisible) {
          setState(() => _oscVisible = false);
        }
      });
    }
  }

  void _showOsd(IconData icon, String text) {
    if (!mounted) return;
    _osdTimer?.cancel();
    setState(() {
      _osdIcon = icon;
      _osdText = text;
    });
    _osdTimer = Timer(const Duration(milliseconds: 1100), () {
      if (!mounted) return;
      setState(() {
        _osdText = null;
        _osdIcon = null;
      });
    });
  }

  void _toggleSubtitleMode() {
    setState(() {
      _subtitleDisplayMode = switch (_subtitleDisplayMode) {
        VideoSubtitleDisplayMode.bilingual => VideoSubtitleDisplayMode.original,
        VideoSubtitleDisplayMode.original => VideoSubtitleDisplayMode.translation,
        VideoSubtitleDisplayMode.translation => VideoSubtitleDisplayMode.off,
        VideoSubtitleDisplayMode.off => VideoSubtitleDisplayMode.bilingual,
      };
    });
    final String label = switch (_subtitleDisplayMode) {
      VideoSubtitleDisplayMode.bilingual => '中文 · 双语',
      VideoSubtitleDisplayMode.original => '原声字幕',
      VideoSubtitleDisplayMode.translation => '纯译文',
      VideoSubtitleDisplayMode.off => '字幕关闭',
    };
    _showOsd(CupertinoIcons.captions_bubble, label);
  }

  /// 按档位表步进播放速度（键盘 < / >，对标 Vimpo）；已在两端时不再变。
  void _adjustSpeed(int direction) {
    const List<double> steps = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final double current = _controller.rate;
    int index = 0;
    for (int i = 1; i < steps.length; i++) {
      if ((steps[i] - current).abs() < (steps[index] - current).abs()) {
        index = i;
      }
    }
    final int next = index + direction;
    if (next < 0 || next >= steps.length) return;
    final double rate = steps[next];
    unawaited(_controller.setRate(rate));
    _showOsd(
      CupertinoIcons.speedometer,
      '${rate.toStringAsFixed(rate == 1.0 || rate == 2.0 ? 0 : 2)}x',
    );
  }

  /// 读取持久化的字幕样式并覆盖初值；读不到就保持现状，不打断播放。
  Future<void> _hydrateSubtitleStyle() async {
    final Future<SubtitleStyle> Function()? loader = _loadSubtitleStyle;
    if (loader == null) return;
    try {
      final SubtitleStyle style = await loader();
      if (!mounted) return;
      setState(() => _subtitleStyle = style);
    } on Object {
      // 设置读失败不影响播放，用已有样式继续。
    }
  }

  /// 更新字幕样式并防抖落盘（拖滑杆时不会每一帧都写设置）。
  void _updateSubtitleStyle(SubtitleStyle next) {
    if (next == _subtitleStyle) return;
    setState(() => _subtitleStyle = next);
    final ValueChanged<SubtitleStyle>? save = _onSubtitleStyleChanged;
    if (save == null) return;
    _styleSaveDebounce?.cancel();
    _styleSaveDebounce = Timer(const Duration(milliseconds: 400), () {
      save(_subtitleStyle);
    });
  }

  /// 打开多轨剪辑页。剪辑不再占播放器的一个模式，改从工作室的工具栏
  /// 进入；推一个自带返回栏的路由，播放器本体留在下面。
  void _openMultiTrackEditor() {
    final TimelineEditorController? editor = _editor;
    if (editor == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => Scaffold(
          backgroundColor: StudioColors.background,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  color: StudioColors.background,
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        key: const Key('multitrackBackButton'),
                        tooltip: '返回播放器',
                        icon: Icon(
                          CupertinoIcons.chevron_back,
                          size: 14,
                          color: StudioColors.warmTextTertiary,
                        ),
                        onPressed: () => Navigator.of(routeContext).maybePop(),
                      ),
                      Text(
                        '多轨剪辑',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: EditorPage(
                    controller: editor,
                    pickSourceFile: _pickEditorSourceFile,
                    pickExportPath: _pickEditorExportPath,
                    watermark: _watermark,
                    watermarkFontFile: _watermarkFontFile,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 切换全屏；句柄由 VideoSurface 的 overlay 构建时回传，拿不到就是还没铺画面。
  Future<void> _toggleFullscreen() async {
    final Future<void> Function()? toggle = _fullscreenToggle;
    if (toggle == null) return;
    _isFullscreen = !_isFullscreen;
    try {
      await toggle();
    } on Object {
      _isFullscreen = !_isFullscreen;
    }
  }

  void _onFullscreenReady(Future<void> Function() toggle) {
    _fullscreenToggle = toggle;
    _tryAutoFullscreen();
  }

  /// 媒体换了就问一次外层要不要自动进全屏。只有声音的文件不进：全屏只剩波形。
  void _requestAutoFullscreen(String? path) {
    _pendingAutoFullscreenPath = null;
    final Future<bool> Function(String mediaPath)? decide =
        _shouldFullscreenOnOpen;
    if (path == null || decide == null || _controller.isLocalAudioOnly) {
      return;
    }
    unawaited(() async {
      bool enter;
      try {
        enter = await decide(path);
      } on Object {
        enter = false;
      }
      if (!enter || !mounted || _controller.filePath != path) return;
      _pendingAutoFullscreenPath = path;
      _tryAutoFullscreen();
    }());
  }

  /// 句柄与决定都齐了才真的切；句柄是在 build 里回传的，推到下一帧再切。
  void _tryAutoFullscreen() {
    final String? path = _pendingAutoFullscreenPath;
    if (path == null || _isFullscreen || _fullscreenToggle == null) return;
    _pendingAutoFullscreenPath = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isFullscreen || _controller.filePath != path) {
        return;
      }
      unawaited(_toggleFullscreen());
    });
  }

  /// 焦点是否在文本输入里（打开「网络地址」这类对话框时不拦键）。
  bool _isTextFieldFocused() {
    final BuildContext? focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return false;
    return focused.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// 播放器键盘快捷键。挂全局硬件键盘监听：media_kit 的全屏路由不在本页
  /// 的 Focus 树里，只挂页内 Focus 进全屏后就收不到键。
  ///
  /// 空格/K 播放暂停、←/→ ±5 秒（Shift ±30 秒）、J/L ±10 秒、
  /// 方括号逐帧、< / > 调播放速度、↑/↓ 音量 ±5、M 静音、F 全屏、Esc 退出全屏。
  /// 对齐 Vimpo 的视频工作流：I/O 在当前位置打入点/出点，⌘B（Windows/Linux
  /// 为 Ctrl+B）把划好的区间存成片段；Vimpo 的 ⌘I 导入、⌘V 下载不适用于
  /// 本播放器，未映射。
  bool _onPlayerKeyEvent(KeyEvent event) {
    if (!mounted) return false;
    final bool isDown = event is KeyDownEvent;
    final bool isRepeat = event is KeyRepeatEvent;
    if (!isDown && !isRepeat) return false;
    // 全屏时不存在输入框和上层路由，直接放行；平时这两个守卫防止抢键。
    if (!_isFullscreen) {
      if (_isTextFieldFocused()) return false;
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return false;
    }

    final VideoPlaybackController controller = _controller;
    final bool shift = HardwareKeyboard.instance.isShiftPressed;
    final LogicalKeyboardKey key = event.logicalKey;

    Future<void> seekBy(int seconds) =>
        controller.seek(controller.position + Duration(seconds: seconds));

    // 允许长按连发的键：快进快退、逐帧与音量。
    if (key == LogicalKeyboardKey.arrowLeft) {
      final int delta = shift ? -30 : -5;
      unawaited(seekBy(delta));
      _showOsd(CupertinoIcons.gobackward_10, '${delta}s');
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final int delta = shift ? 30 : 5;
      unawaited(seekBy(delta));
      _showOsd(CupertinoIcons.goforward_10, '+${delta}s');
      return true;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      unawaited(seekBy(-10));
      _showOsd(CupertinoIcons.gobackward_10, '-10s');
      return true;
    }
    if (key == LogicalKeyboardKey.keyL) {
      unawaited(seekBy(10));
      _showOsd(CupertinoIcons.goforward_10, '+10s');
      return true;
    }
    if (key == LogicalKeyboardKey.bracketLeft) {
      unawaited(controller.stepFrames(-1));
      return true;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      unawaited(controller.stepFrames(1));
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(controller.adjustVolume(5));
      _showOsd(CupertinoIcons.speaker_2_fill, '音量 ${controller.volume.round()}%');
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(controller.adjustVolume(-5));
      _showOsd(
        controller.volume <= 0 ? CupertinoIcons.speaker_slash_fill : CupertinoIcons.speaker_1_fill,
        controller.volume <= 0 ? '静音' : '音量 ${controller.volume.round()}%',
      );
      return true;
    }
    // 以下按键只在按下时响应一次，长按连发会疯狂切换状态。
    if (!isDown) return false;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      final bool willPlay = !controller.playing;
      unawaited(controller.playOrPause());
      _showOsd(
        willPlay ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
        willPlay ? '播放' : '暂停',
      );
      return true;
    }
    if (key == LogicalKeyboardKey.keyM) {
      final bool willMute = !controller.muted;
      unawaited(controller.toggleMute());
      _showOsd(
        willMute ? CupertinoIcons.speaker_slash_fill : CupertinoIcons.speaker_2_fill,
        willMute ? '静音' : '音量 ${controller.volume.round()}%',
      );
      return true;
    }
    if (key == LogicalKeyboardKey.keyI) {
      _setClipInPoint();
      return true;
    }
    if (key == LogicalKeyboardKey.keyO) {
      _setClipOutPoint();
      return true;
    }
    if (key == LogicalKeyboardKey.keyB &&
        (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed)) {
      _saveClipFromMarker();
      return true;
    }
    if (key == LogicalKeyboardKey.comma || key == LogicalKeyboardKey.less) {
      _adjustSpeed(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.period || key == LogicalKeyboardKey.greater) {
      _adjustSpeed(1);
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      unawaited(_toggleFullscreen());
      return true;
    }
    if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      unawaited(_toggleFullscreen());
      return true;
    }
    return false;
  }

  void _copyAllTranscript() {
    final List<Segment> segments = _result?.segments ?? const <Segment>[];
    final String fullText = segments.map((Segment s) {
      final String trans = s.translation ?? '';
      return trans.isNotEmpty ? '${s.text}\n$trans' : s.text;
    }).join('\n\n');
    unawaited(Clipboard.setData(ClipboardData(text: fullText)));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制完整字幕文稿到剪贴板')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double currentSec = _controller.position.inMicroseconds / 1000000.0;
    final double totalSec = _controller.duration.inMicroseconds / 1000000.0;
    final List<Segment> segments = _result?.segments ?? const <Segment>[];
    final Segment? current = activeSegment(segments, _controller.position);
    return Scaffold(
      backgroundColor: StudioColors.background,
      body: Column(
        children: <Widget>[
          // 顶部 Apple Glass 工具栏
          VimpoPlayerTopBar(
            videoTitle: _videoTitle,
            mode: _mode,
            onModeChanged: (VimpoPlayerMode m) => setState(() => _mode = m),
            sidebarOpen: _sidebarOpen,
            onToggleSidebar: () => setState(() {
              _sidebarOpen = !_sidebarOpen;
              _sidebarAutoCollapsed = false;
            }),
            totalSeconds: totalSec,
            segmentCount: _result?.length ?? 0,
            sourceLanguage: _sourceLanguage,
            targetLanguage: _targetLanguage,
            onBack: _onBack,
            onOpenNetworkStream:
                _onOpenNetworkStream == null ? null : _openNetworkStream,
            onImportSubtitle: _onImportSubtitle,
            onEncodeHardSubtitles: _onEncodeHardSubtitles,
            onExport: _onExport,
            onSaveProject: _onSaveProject,
            recentProjects: _recentProjects,
            onOpenRecentProject: _onOpenRecentProject,
            onDiagnostics: _onDiagnostics,
            historyAvailable: _historyAvailable,
            onHistory: _onHistory,
            showMultiTrackEditor:
                _editor != null && _mode == VimpoPlayerMode.studio,
            onOpenMultiTrackEditor: _openMultiTrackEditor,
            onSettings: _onSettings,
            onShowInfo: () {
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: StudioColors.chromeCard,
                  title: Text(
                    '影片信息',
                    style: TextStyle(
                      color: StudioColors.textPrimary,
                      fontSize: 14,
                    ),
                  ),
                  content: Text(
                    '标题: $_videoTitle\n时长: ${_formatSeconds(totalSec)}\n字幕: ${_result?.length ?? 0} 句\n语言: $_sourceLanguage → $_targetLanguage',
                    style: TextStyle(
                      color: StudioColors.warmTextTertiary,
                      fontSize: 12,
                    ),
                  ),
                ),
              );
            },
          ),

          // 网络串流的说明条：需要本地文件的能力（抽帧、片段、字幕缓存、识别）都不可用
          if (_controller.isRemote)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: StudioColors.chromePanel,
              alignment: Alignment.centerLeft,
              child: Text(
                '网络串流：抽帧、片段标记、字幕缓存与自动识别都需要本地文件，当前不可用',
                key: Key('videoStreamNotice'),
                style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary),
              ),
            ),

          // 主视口区域：圆角悬浮舞台 + 柔和玻璃右侧抽屉
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  _syncSidebarForWidth(constraints.maxWidth);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // 视口主体 (影院 or 工作室) + 无字幕时的轻量生成引导
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: ColoredBox(
                            color: Colors.black,
                            child: Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            reverseDuration: Duration.zero,
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: KeyedSubtree(
                              key: ValueKey<VimpoPlayerMode>(_mode),
                              child: _mode == VimpoPlayerMode.cinema
                                  ? _buildCinemaSurface(current, currentSec, totalSec)
                                  : _buildStudioSurface(current, currentSec, totalSec),
                            ),
                          ),
                          if (_controller.filePath == null &&
                              _result == null &&
                              (_onOpenLocalFile != null ||
                                  _onOpenNetworkStream != null ||
                                  _onBack != null))
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 420),
                                child: AppleGlassSurface(
                                  borderRadius: BorderRadius.circular(18),
                                  padding: const EdgeInsets.all(24),
                                  blurSigma: 24,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        CupertinoIcons.play_circle,
                                        size: 40,
                                        color: StudioColors.primary,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        '准备播放',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: StudioColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '打开本地音视频、输入网络地址，或从片库选择影片',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: StudioColors.warmTextTertiary,
                                        ),
                                      ),
                                      const SizedBox(height: 18),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        alignment: WrapAlignment.center,
                                        children: <Widget>[
                                          if (_onOpenLocalFile != null)
                                            FilledButton.icon(
                                              key: const Key('playerQuickOpenLocal'),
                                              onPressed: _onOpenLocalFile,
                                              icon: const Icon(CupertinoIcons.folder_open, size: 15),
                                              label: const Text('打开本地文件'),
                                            ),
                                          if (_onOpenNetworkStream != null)
                                            OutlinedButton.icon(
                                              key: const Key('playerQuickOpenStream'),
                                              onPressed: _openNetworkStream,
                                              icon: const Icon(CupertinoIcons.wifi, size: 15),
                                              label: const Text('网络地址'),
                                            ),
                                          if (_onBack != null)
                                            OutlinedButton.icon(
                                              key: const Key('playerQuickOpenLibrary'),
                                              onPressed: _onBack,
                                              icon: const Icon(CupertinoIcons.film, size: 15),
                                              label: const Text('浏览片库'),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (_mode == VimpoPlayerMode.cinema &&
                              segments.isEmpty &&
                              _onTranscribe != null &&
                              !_isTranscribing &&
                              !_dismissedCaptionPrompt)
                            Positioned(
                              left: 20,
                              right: 20,
                              bottom: 72,
                              child: Center(
                                child: AppleGlassSurface(
                                  borderRadius: BorderRadius.circular(20),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  blurSigma: 20,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(
                                        CupertinoIcons.sparkles,
                                        size: 14,
                                        color: StudioColors.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '当前影片暂无字幕',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: StudioColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      FilledButton(
                                        key: const Key('stageGenerateSubtitles'),
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                        ),
                                        onPressed: _onTranscribe,
                                        child: const Text(
                                          '边播边生成字幕',
                                          style: TextStyle(fontSize: 11.5),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 24,
                                          minHeight: 24,
                                        ),
                                        tooltip: '关闭提示',
                                        icon: Icon(
                                          CupertinoIcons.xmark,
                                          size: 14,
                                          color: StudioColors.warmTextTertiary,
                                        ),
                                        onPressed: () => setState(
                                          () => _dismissedCaptionPrompt = true,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      ),
                      ),
                    ),

                    // 右侧专业抽屉 (Apple Glass 悬浮圆角磨砂抽屉：平滑展开/收起)
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.centerLeft,
                      child: !_sidebarOpen
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: SizedBox(
                                width: 330,
                                child: AppleGlassSurface(
                                  borderRadius: BorderRadius.circular(16),
                                  blurSigma: 24,
                                  border: Border.all(
                                    color: StudioColors.glassBorder,
                                    width: 0.9,
                                  ),
                                  child: Column(
                          children: <Widget>[
                            const SizedBox(height: 10),
                            // 顶部 3-Tab 胶囊分段器
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Container(
                                height: 32,
                                padding: const EdgeInsets.all(2.5),
                                decoration: BoxDecoration(
                                  color: StudioColors.borderSubtle,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    _buildSidebarTabPill(VimpoSidebarTab.transcript, '文稿'),
                                    _buildSidebarTabPill(VimpoSidebarTab.clips, '精彩片段'),
                                    _buildSidebarTabPill(VimpoSidebarTab.style, '字幕样式'),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),

                            // 只有声音，或正在用联网画面：给出画面来源条。
                            if (_controller.filePath != null &&
                                (_controller.isLocalAudioOnly ||
                                    _controller.usingPictureOverride))
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                                child: _buildPictureSourceBar(_controller),
                              ),

                            // 内容呈现区（平滑淡入切换）
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                reverseDuration: Duration.zero,
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                child: KeyedSubtree(
                                  key: ValueKey<VimpoSidebarTab>(_activeTab),
                                  child: switch (_activeTab) {
                                    VimpoSidebarTab.transcript =>
                                      _buildTranscriptTabContent(),
                                    VimpoSidebarTab.clips =>
                                      _buildClipsTabContent(),
                                    VimpoSidebarTab.style =>
                                      _buildStyleTabContent(),
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                        ),
                      ),
                      ),
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    );
  }

  /// 窄窗口（<700）自动收起右侧抽屉：只在进入窄窗的那一刻收起一次，
  /// 回到宽窗口自动恢复；用户手动开合后不再被自动逻辑覆盖。
  void _syncSidebarForWidth(double width) {
    final bool isWide = width >= 700;
    if (_sidebarSynced && isWide == _lastSidebarWide) return;
    _sidebarSynced = true;
    _lastSidebarWide = isWide;
    bool changed = false;
    if (!isWide && _sidebarOpen) {
      _sidebarOpen = false;
      _sidebarAutoCollapsed = true;
      changed = true;
    } else if (isWide && !_sidebarOpen && _sidebarAutoCollapsed) {
      _sidebarOpen = true;
      _sidebarAutoCollapsed = false;
      changed = true;
    }
    if (changed) {
      // 顶栏开关图标在本次布局前已构建，下一帧刷新。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Widget _buildSidebarTabPill(VimpoSidebarTab tab, String label) {
    final bool active = _activeTab == tab;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _activeTab = tab),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? StudioColors.primaryFocus : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: active ? Border.all(color: StudioColors.primaryWash, width: 0.8) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? StudioColors.onPrimarySubtle : StudioColors.warmTextTertiary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCinemaSurface(Segment? current, double currentSec, double totalSec) {
    final bool showOsc = !_controller.playing || _oscVisible || _oscHovered;
    return MouseRegion(
      onHover: (_) => _revealOsc(),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // 底层视频画面与字幕（IINA 风格：单击播放/暂停，双击全屏）
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _controller.filePath == null
                ? null
                : () {
                    _revealOsc();
                    unawaited(_controller.playOrPause());
                  },
            onDoubleTap: _controller.filePath == null
                ? null
                : () => unawaited(_toggleFullscreen()),
            child: VideoSurface(
              controller: _controller,
              current: current,
              style: _effectiveSubtitleStyle,
              displayMode: _subtitleDisplayMode,
              quarterTurns: 0,
              onFullscreenReady: _onFullscreenReady,
              // 只有声音、且还没联网补上画面时才铺波形；补上画面后
              // 波形让位，别挡住真正的画面。
              backdrop: _controller.isLocalAudioOnly &&
                      !_controller.usingPictureOverride
                  ? AudioWaveform(
                      peaks: _peaks,
                      position: _controller.position,
                      duration: _controller.duration,
                      loading: _peaksLoading,
                      onSeek: (Duration target) =>
                          unawaited(_controller.seek(target)),
                      hint: _waveformHint(),
                    )
                  : null,
              controls: null,
            ),
          ),

          // IINA 风格顶部中央毛玻璃 OSD 反馈胶囊
          if (_osdText != null)
            Positioned(
              top: 20,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: AppleGlassSurface(
                    borderRadius: BorderRadius.circular(20),
                    blurSigma: 20,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (_osdIcon != null) ...<Widget>[
                          Icon(_osdIcon, size: 15, color: StudioColors.primary),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          _osdText!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

        // 居中大播放按钮 (暂停状态时可见)
        if (!_controller.playing)
          Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(36),
              onTap: () {
                _revealOsc();
                unawaited(_controller.playOrPause());
              },
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1.5),
                ),
                child: const Icon(
                  CupertinoIcons.play_fill,
                  size: 38,
                  color: Colors.white,
                ),
              ),
            ),
          ),

        // 底部悬浮 HUD 控制栏（IINA 风格：播放静止自动淡出，悬停/暂停自动显示）
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: MouseRegion(
            onEnter: (_) {
              _oscHovered = true;
              _revealOsc();
            },
            onExit: (_) {
              _oscHovered = false;
              _revealOsc();
            },
            child: IgnorePointer(
              ignoring: !showOsc,
              child: AnimatedOpacity(
                key: const Key('playerOscOpacity'),
                opacity: showOsc ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: StudioColors.playerControlBar.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: StudioColors.playerDivider, width: 0.9),
                  ),
                  child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints hudBox) {
                final bool compactHud = hudBox.maxWidth < 460;
                return Row(
                  children: <Widget>[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 30, minHeight: 32),
                      icon: Icon(
                        _controller.playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
                        color: Colors.white,
                        size: 18,
                      ),
                      onPressed: () => unawaited(_controller.playOrPause()),
                    ),
                    if (!compactHud) ...<Widget>[
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                        tooltip: '上一帧 ([)',
                        icon: const Icon(CupertinoIcons.backward_end_fill, color: Colors.white, size: 15),
                        onPressed: () => unawaited(_controller.stepFrames(-1)),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                        tooltip: '下一帧 (])',
                        icon: const Icon(CupertinoIcons.forward_end_fill, color: Colors.white, size: 15),
                        onPressed: () => unawaited(_controller.stepFrames(1)),
                      ),
                    ],
                    const SizedBox(width: 4),
                    Text(
                      '${_formatSeconds(currentSec)} / ${_formatSeconds(totalSec)}',
                      style: StudioTypography.mono(
                        fontSize: compactHud ? 10 : 11,
                        color: StudioColors.playerText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(width: compactHud ? 4 : 8),
                    Expanded(
                      child: HighlightScrubber(
                        duration: _controller.duration,
                        position: _controller.position,
                        clips: _clips,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        onSeek: (Duration pos) => unawaited(_controller.seek(pos)),
                      ),
                    ),
                    SizedBox(width: compactHud ? 4 : 6),
                  // 语言药丸
                  InkWell(
                    key: const Key('videoSubtitleLoadMode'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: _toggleSubtitleMode,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: StudioColors.playerDivider.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(CupertinoIcons.captions_bubble, size: 12, color: StudioColors.primary),
                          const SizedBox(width: 4),
                          Text(
                            switch (_subtitleDisplayMode) {
                              VideoSubtitleDisplayMode.bilingual => '中文 · 双语',
                              VideoSubtitleDisplayMode.original => '原声字幕',
                              VideoSubtitleDisplayMode.translation => '纯译文',
                              VideoSubtitleDisplayMode.off => '字幕关闭',
                            },
                            style: const TextStyle(fontSize: 10.5, color: StudioColors.playerText, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // 静音/音量快捷按钮
                  if (!compactHud) ...<Widget>[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                      tooltip: _controller.muted ? '取消静音 (M)' : '静音 (M)',
                      icon: Icon(
                        _controller.muted
                            ? CupertinoIcons.speaker_slash_fill
                            : CupertinoIcons.speaker_2_fill,
                        color: _controller.muted
                            ? StudioColors.primary
                            : Colors.white,
                        size: 16,
                      ),
                      onPressed: () {
                        final bool willMute = !_controller.muted;
                        unawaited(_controller.toggleMute());
                        _showOsd(
                          willMute
                              ? CupertinoIcons.speaker_slash_fill
                              : CupertinoIcons.speaker_2_fill,
                          willMute ? '静音' : '音量 ${_controller.volume.round()}%',
                        );
                      },
                    ),
                    const SizedBox(width: 4),
                  ],
                  // 倍速菜单（0.5x ~ 2.0x）
                  PopupMenuButton<double>(
                    tooltip: '播放速度 (< / >)',
                    initialValue: _controller.rate,
                    onSelected: (double rate) {
                      unawaited(_controller.setRate(rate));
                      _showOsd(
                        CupertinoIcons.speedometer,
                        '${rate.toStringAsFixed(rate == 1.0 || rate == 2.0 ? 0 : 2)}x',
                      );
                    },
                    itemBuilder: (BuildContext context) {
                      const List<double> rates = <double>[
                        0.5,
                        0.75,
                        1.0,
                        1.25,
                        1.5,
                        2.0,
                      ];
                      return rates.map((double r) {
                        final String label =
                            '${r.toStringAsFixed(r == 1.0 || r == 2.0 ? 0 : 2)}x';
                        return PopupMenuItem<double>(
                          value: r,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                (_controller.rate - r).abs() < 0.01
                                    ? CupertinoIcons.checkmark_alt
                                    : CupertinoIcons.speedometer,
                                size: 14,
                                color: (_controller.rate - r).abs() < 0.01
                                    ? StudioColors.primary
                                    : StudioColors.warmTextTertiary,
                              ),
                              const SizedBox(width: 8),
                              Text(label, style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                        );
                      }).toList();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: StudioColors.playerDivider.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_controller.rate.toStringAsFixed(_controller.rate == 1.0 ? 0 : 2)}x',
                        style: const TextStyle(fontSize: 11, color: StudioColors.playerText, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 全屏 (F；Esc 退出)
                  IconButton(
                    tooltip: '全屏播放 (F)',
                    icon: const Icon(CupertinoIcons.fullscreen, size: 17, color: Colors.white),
                    onPressed: () => unawaited(_toggleFullscreen()),
                  ),
                ],
              );
              },
            ),
                ),
              ),
            ),
          ),
        ),
      ],
      ),
    );
  }

  Widget _buildStudioSurface(Segment? current, double currentSec, double totalSec) {
    return Column(
      children: <Widget>[
        // 上部视频监视
        Expanded(
          child: VideoSurface(
            controller: _controller,
            current: current,
            style: _effectiveSubtitleStyle,
            displayMode: _subtitleDisplayMode,
            quarterTurns: 0,
            onFullscreenReady: _onFullscreenReady,
            // 只有声音、且还没联网补上画面时才铺波形；补上画面后
            // 波形让位，别挡住真正的画面。
            backdrop: _controller.isLocalAudioOnly &&
                    !_controller.usingPictureOverride
                ? AudioWaveform(
                    peaks: _peaks,
                    position: _controller.position,
                    duration: _controller.duration,
                    loading: _peaksLoading,
                    onSeek: (Duration target) =>
                        unawaited(_controller.seek(target)),
                    hint: _waveformHint(),
                  )
                : null,
            controls: null,
          ),
        ),
        // 视频缩略图胶卷轨道 (对标 Vimpo TimelineFrames)
        Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          decoration: BoxDecoration(
            color: StudioColors.background,
            border: Border(
              top: BorderSide(color: StudioColors.chromeFill),
              bottom: BorderSide(color: StudioColors.chromeFill),
            ),
          ),
          child: FrameTimeline(
            duration: _controller.duration,
            position: _controller.position,
            frames: _frames,
            framesDirectory: _framesDirectory,
            clips: _clips,
            markIn: _clipMarker.markIn,
            markOut: _clipMarker.markOut,
            frameHeight: 48,
            onSeek: (Duration pos) => unawaited(_controller.seek(pos)),
          ),
        ),
        // 下部常驻多轨时间轴
        StudioTimeline(
          controller: _controller,
          segments: _result?.segments ?? const <Segment>[],
          duration: totalSec,
          onSeek: (Duration pos) => unawaited(_controller.seek(pos)),
          onTimingChanged: _onTimingChanged,
          inPoint: _clipMarker.markIn != null
              ? _clipMarker.markIn!.inMicroseconds / 1000000.0
              : null,
          outPoint: _clipMarker.markOut != null
              ? _clipMarker.markOut!.inMicroseconds / 1000000.0
              : null,
          onInPointChanged: (double? sec) {
            if (sec == null) {
              _clipMarker.clear();
            } else {
              _clipMarker.setIn(Duration(microseconds: (sec * 1000000).round()));
            }
          },
          onOutPointChanged: (double? sec) {
            if (sec != null) {
              _clipMarker.setOut(Duration(microseconds: (sec * 1000000).round()));
            }
          },
        ),
      ],
    );
  }

  Widget _buildTranscriptTabContent() {
    final double totalSec = _controller.duration.inMicroseconds / 1000000.0;
    return Column(
      children: <Widget>[
        // 工具栏：语言对标牌、快捷翻译、导出、保存与复制
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: StudioColors.borderSubtle,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: StudioColors.chromeOutlineStrong, width: 0.8),
                ),
                child: Text(
                  '$_targetLanguage · $_sourceLanguage',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: StudioColors.warmTextTertiary,
                  ),
                ),
              ),
              if (_onTranslate != null)
                TextButton.icon(
                  key: const Key('translateSubtitle'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: Icon(CupertinoIcons.globe, size: 12, color: StudioColors.primary),
                  label: Text('翻译为中文', style: TextStyle(fontSize: 11, color: StudioColors.primary)),
                  onPressed: _onTranslate,
                ),
              if (_onExport != null)
                TextButton.icon(
                  key: const Key('exportSubtitle'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: Icon(CupertinoIcons.arrow_up_doc, size: 12, color: StudioColors.warmTextTertiary),
                  label: Text('导出字幕', style: TextStyle(fontSize: 11, color: StudioColors.warmTextTertiary)),
                  onPressed: _onExport,
                ),
              if (_onSaveProject != null)
                TextButton.icon(
                  key: const Key('saveProject'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: Icon(CupertinoIcons.tray_arrow_down, size: 12, color: StudioColors.warmTextTertiary),
                  label: Text('保存项目', style: TextStyle(fontSize: 11, color: StudioColors.warmTextTertiary)),
                  onPressed: _onSaveProject,
                ),
              IconButton(
                tooltip: '复制完整字幕文稿',
                icon: Icon(CupertinoIcons.doc_on_doc, size: 13, color: StudioColors.warmTextTertiary),
                onPressed: _copyAllTranscript,
              ),
            ],
          ),
        ),
        Divider(color: StudioColors.chromeFill, height: 1),
        // 台词实时搜索（有字幕时展示）
        if (_result != null && _result!.segments.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
            child: SizedBox(
              height: 30,
              child: TextField(
                key: const Key('transcriptSearchField'),
                controller: _transcriptSearch,
                onChanged: (_) => setState(() {}),
                style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary),
                decoration: InputDecoration(
                  hintText: '搜索台词或译文…',
                  hintStyle: TextStyle(
                    fontSize: 11,
                    color: StudioColors.warmTextPlaceholder,
                  ),
                  prefixIcon: Icon(
                    CupertinoIcons.search,
                    size: 14,
                    color: StudioColors.warmTextFaint,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  suffixIcon: _transcriptSearch.text.isEmpty
                      ? null
                      : IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            CupertinoIcons.xmark,
                            size: 13,
                            color: StudioColors.warmTextFaint,
                          ),
                          onPressed: () {
                            _transcriptSearch.clear();
                            setState(() {});
                          },
                        ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 8,
                  ),
                  filled: true,
                  fillColor: StudioColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide(
                      color: StudioColors.glassBorder,
                      width: 0.8,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide(
                      color: StudioColors.glassBorder,
                      width: 0.8,
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 逐字稿行列表 (左侧时间码，右侧上译文下原文)
        // 已有字幕时后台重识别不隐藏列表，只在底部状态行提示识别中。
        if (_isTranscribing &&
            (_result == null || _result!.segments.isEmpty))
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(StudioColors.primary),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _progress != null
                        ? '语音识别中 ${(_progress! * 100).toInt()}%'
                        : '正在进行离线语音识别…',
                    style: TextStyle(fontSize: 12, color: StudioColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _statusText.trim().isNotEmpty ? _statusText : '稍候片刻，字幕将自动同步呈现',
                    style: TextStyle(fontSize: 10.5, color: StudioColors.warmTextTertiary),
                  ),
                ],
              ),
            ),
          )
        else if (_result == null || _result!.segments.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(CupertinoIcons.captions_bubble, size: 36, color: StudioColors.warmTextPlaceholder),
                  const SizedBox(height: 10),
                  Text('当前视频暂无字幕分段', style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary)),
                  if (_onTranscribe != null) ...<Widget>[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _onTranscribe,
                      icon: Icon(CupertinoIcons.waveform, size: 14, color: StudioColors.primary),
                      label: Text('开始识别字幕', style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary)),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: StudioColors.inputBorder),
                        backgroundColor: StudioColors.chromeCard,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          Expanded(
            child: Builder(
              builder: (BuildContext context) {
                final String q = _transcriptSearch.text.trim().toLowerCase();
                final List<({int index, Segment segment})> rows = <({int index, Segment segment})>[
                  for (int i = 0; i < _result!.segments.length; i++)
                    if (q.isEmpty ||
                        _result!.segments[i].text.toLowerCase().contains(q) ||
                        (_result!.segments[i].translation ?? '')
                            .toLowerCase()
                            .contains(q))
                      (index: i, segment: _result!.segments[i]),
                ];
                return ListView.separated(
                  controller: _transcriptScroll,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext context, int pos) {
                    final int index = rows[pos].index;
                    final Segment s = rows[pos].segment;
              final bool isActive = index == _lastActiveIndex;
              final String timecode = _formatSeconds(s.start);
              final String trans = s.translation ?? '';

              return InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  unawaited(_controller.seek(
                    Duration(microseconds: (s.start * 1000000).round()),
                  ));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: isActive ? StudioColors.primarySubtle : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: isActive ? Border.all(color: StudioColors.primaryWash, width: 0.8) : null,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // 左侧时间码
                      SizedBox(
                        width: 44,
                        child: Text(
                          timecode,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: isActive ? StudioColors.primaryBright : StudioColors.warmTextPlaceholder,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // 右侧双语字幕
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              trans.isNotEmpty ? trans : s.text,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: isActive ? StudioColors.textPrimary : StudioColors.warmTextSecondary,
                                height: 1.3,
                              ),
                            ),
                            if (trans.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 2),
                              Text(
                                s.text,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: StudioColors.warmTextFaint,
                                  height: 1.2,
                                ),
                              ),
                            ],
                            const SizedBox(height: 3),
                            Wrap(
                              spacing: 6,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Text(
                                  '${formatTimestamp(s.start, sep: '.')} → ${formatTimestamp(s.end, sep: '.')}',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontFamily: 'monospace',
                                    color: StudioColors.warmTextPlaceholder,
                                  ),
                                ),
                                if (s.language.trim().isNotEmpty) ...<Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: StudioColors.chromeCard,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      s.language == 'yue' ? '粤语' : s.language,
                                      style: TextStyle(fontSize: 9, color: StudioColors.warmTextTertiary),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      // 右侧快捷操作：复制单句与重新翻译
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          IconButton(
                            tooltip: '复制本句',
                            iconSize: 15,
                            constraints: const BoxConstraints(maxWidth: 26, maxHeight: 26),
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            padding: EdgeInsets.zero,
                            icon: Icon(CupertinoIcons.doc_on_doc, color: StudioColors.warmTextPlaceholder),
                            onPressed: () async {
                              final String copyText = trans.isNotEmpty ? '$trans\n${s.text}' : s.text;
                              await Clipboard.setData(ClipboardData(text: copyText));
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已复制本句字幕'),
                                    duration: Duration(milliseconds: 800),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              }
                            },
                          ),
                          if (_onRetranslateSegment != null)
                            IconButton(
                              tooltip: '单句重新翻译',
                              iconSize: 15,
                              constraints: const BoxConstraints(maxWidth: 26, maxHeight: 26),
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              padding: EdgeInsets.zero,
                              icon: Icon(CupertinoIcons.arrow_clockwise, color: StudioColors.warmTextPlaceholder),
                              onPressed: () => _onRetranslateSegment?.call(index),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
              },
            ),
        ),
        Divider(color: StudioColors.chromeFill, height: 1),
        // 底部统计与状态栏
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: StudioColors.background,
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${_result?.segments.length ?? 0} 段　音频 ${(_result != null && _result!.duration > 0 ? _result!.duration : totalSec).toStringAsFixed(2)}s',
                      style: TextStyle(fontSize: 10.5, color: StudioColors.warmTextFaint, fontFamily: 'monospace'),
                    ),
                    Text(
                      _statusText.trim().isNotEmpty
                          ? _statusText
                          : (_isTranscribing
                              ? '识别中…'
                              : (_result != null
                                  ? '识别完成：${_result!.segments.length} 段'
                                  : '就绪')),
                      style: TextStyle(fontSize: 10.5, color: StudioColors.warmTextTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildClipsTabContent() {
    final List<LibraryClip> clips = _clips;
    final Duration? markIn = _clipMarker.markIn;
    final Duration? markOut = _clipMarker.markOut;

    return Column(
      children: <Widget>[
        if (_clipMarker.hasFullRange)
          Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: StudioColors.primarySubtle,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: StudioColors.primary, width: 0.8),
            ),
            child: Row(
              children: <Widget>[
                Icon(CupertinoIcons.bookmark_fill, color: StudioColors.primary, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '当前区间: ${formatClipTimestamp(markIn!)} - ${formatClipTimestamp(markOut!)}',
                    style: TextStyle(fontSize: 11.5, color: StudioColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: StudioColors.primary,
                    foregroundColor: StudioColors.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: _saveClipFromMarker,
                  child: const Text('存为片段', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        Expanded(
          child: clips.isNotEmpty
              ? ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  itemCount: clips.length,
                  itemBuilder: (BuildContext context, int i) {
                    final LibraryClip clip = clips[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: StudioColors.chromeCard,
                        borderRadius: BorderRadius.circular(8),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            clip.label ?? '精彩片段 ${i + 1}',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: StudioColors.textPrimary),
                          ),
                          subtitle: Text(
                            '${formatClipTimestamp(clip.start)} - ${formatClipTimestamp(clip.end)} (${((clip.end - clip.start).inMilliseconds / 1000).toStringAsFixed(1)}s)',
                            style: TextStyle(fontSize: 11, color: StudioColors.warmTextTertiary, fontFamily: 'monospace'),
                          ),
                          trailing: Icon(CupertinoIcons.play_circle, size: 20, color: StudioColors.primary),
                          onTap: () {
                            unawaited(_controller.seek(clip.start));
                          },
                        ),
                      ),
                    );
                  },
                )
              : (_result?.segments.isNotEmpty ?? false)
                  ? _buildHighlightSuggestionList()
                  : Center(
                      child: Text('暂无片段标记', style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary)),
                    ),
        ),
      ],
    );
  }

  Future<void> _generateClipSuggestions() async {
    final Future<HighlightSuggestions> Function(TranscriptionResult, Duration)?
        suggest = _onSuggestHighlights;
    final TranscriptionResult? result = _result;
    if (suggest == null || result == null || result.segments.isEmpty) return;
    if (_clipSuggestLoading) return;
    setState(() {
      _clipSuggestLoading = true;
      _clipSuggestError = null;
    });
    final Duration videoDuration = _controller.duration;
    final Duration total = videoDuration > Duration.zero
        ? videoDuration
        : Duration(milliseconds: (result.duration * 1000).round());
    try {
      final HighlightSuggestions suggestions = await suggest(result, total);
      if (!mounted) return;
      setState(() {
        _clipSuggestions = suggestions;
        _clipSuggestLoading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _clipSuggestLoading = false;
        _clipSuggestError = '$error';
      });
    }
  }

  /// 「精彩片段」面板在没有手动片段时的 AI 挑选区。
  Widget _buildHighlightSuggestionList() {
    final HighlightSuggestions? suggestions = _clipSuggestions;
    final String? error = _clipSuggestError;
    final List<Widget> children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: StudioColors.primary,
            foregroundColor: StudioColors.onPrimary,
            minimumSize: const Size.fromHeight(34),
          ),
          onPressed: _onSuggestHighlights == null || _clipSuggestLoading
              ? null
              : () => unawaited(_generateClipSuggestions()),
          icon: const Icon(CupertinoIcons.sparkles, size: 15),
          label: Text(
            _clipSuggestLoading ? '正在挑选…' : 'AI 挑精彩片段',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    ];
    if (_onSuggestHighlights == null) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            '未接入 AI 服务：在设置里配置翻译 API 后可用；未配置时也可以先手动打点存片段。',
            style: TextStyle(fontSize: 11, color: StudioColors.warmTextFaint),
          ),
        ),
      );
    }
    if (error != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Text(
            '挑片段失败：$error',
            style: TextStyle(fontSize: 11.5, color: StudioColors.errorText),
          ),
        ),
      );
    }
    final String? note = suggestions?.note;
    if (note != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Text(
            note,
            style: TextStyle(
              fontSize: 11,
              color: StudioColors.warmTextQuaternary,
            ),
          ),
        ),
      );
    }
    if (suggestions != null) {
      if (suggestions.items.isEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(
              '没有挑出明显的高光片段，可以换个视频或手动标记。',
              style: TextStyle(
                fontSize: 11.5,
                color: StudioColors.warmTextTertiary,
              ),
            ),
          ),
        );
      }
      for (int i = 0; i < suggestions.items.length; i++) {
        final HighlightSuggestion suggestion = suggestions.items[i];
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: Material(
              color: StudioColors.chromeCard,
              borderRadius: BorderRadius.circular(8),
              child: ListTile(
                dense: true,
                title: Text(
                  suggestion.title ?? '精彩片段 ${i + 1}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: StudioColors.textPrimary,
                  ),
                ),
                subtitle: Text(
                  '${formatClipTimestamp(suggestion.start)} - ${formatClipTimestamp(suggestion.end)}'
                  ' (${(suggestion.duration.inMilliseconds / 1000).toStringAsFixed(1)}s)\n'
                  '${suggestion.reason}',
                  style: TextStyle(
                    fontSize: 11,
                    color: StudioColors.warmTextTertiary,
                  ),
                ),
                trailing: IconButton(
                  tooltip: '存为片段',
                  icon: Icon(
                    CupertinoIcons.bookmark,
                    size: 18,
                    color: StudioColors.primary,
                  ),
                  onPressed: () =>
                      _onSaveClip?.call(suggestion.toClip()),
                ),
                onTap: () =>
                    unawaited(_controller.seek(suggestion.start)),
              ),
            ),
          ),
        );
      }
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: children,
    );
  }

  Widget _buildStyleTabContent() {
    final SubtitleStyle style = _subtitleStyle;
    final SubtitlePreset? preset = style.matchingPreset;
    return Material(
      color: StudioColors.chromePanel,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: <Widget>[
          Text(
            '字幕排版图层',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.textPrimary),
          ),
          const SizedBox(height: 8),
          // 预设：应用预设等于整组换掉，之后继续微调就会脱离预设。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: SubtitlePreset.values.map((SubtitlePreset item) {
              return ChoiceChip(
                label: Text(item.label, style: const TextStyle(fontSize: 11)),
                visualDensity: VisualDensity.compact,
                selected: preset == item,
                onSelected: (bool _) => _updateSubtitleStyle(item.style),
              );
            }).toList(growable: false),
          ),
          const SizedBox(height: 14),
          _styleSectionLabel('双语排布'),
          SegmentedButton<SubtitleBilingualOrder>(
            segments: SubtitleBilingualOrder.values
                .map(
                  (SubtitleBilingualOrder order) => ButtonSegment<SubtitleBilingualOrder>(
                    value: order,
                    label: Text(order.label, style: const TextStyle(fontSize: 11)),
                  ),
                )
                .toList(growable: false),
            selected: <SubtitleBilingualOrder>{style.bilingualOrder},
            onSelectionChanged: (Set<SubtitleBilingualOrder> selected) {
              _updateSubtitleStyle(style.copyWith(bilingualOrder: selected.first));
            },
          ),
          const SizedBox(height: 14),
          _styleSectionLabel('字体'),
          DropdownButton<String?>(
            key: const Key('subtitleFontFamily'),
            isExpanded: true,
            value: style.fontFamily,
            dropdownColor: StudioColors.chromeCard,
            style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
            items: kSubtitleFontOptions
                .map(
                  (SubtitleFontOption option) => DropdownMenuItem<String?>(
                    value: option.family,
                    child: Text(option.label, style: const TextStyle(fontSize: 12)),
                  ),
                )
                .toList(growable: false),
            onChanged: (String? family) {
              _updateSubtitleStyle(
                style.copyWith(fontFamily: family, clearFontFamily: family == null),
              );
            },
          ),
          const SizedBox(height: 14),
          _styleSectionLabel('字号大小 (${style.fontSize.round()} px)'),
          Slider(
            key: const Key('subtitleFontSize'),
            value: clampSubtitleValue(style.fontSize, 12, 48),
            min: 12,
            max: 48,
            activeColor: StudioColors.primary,
            onChanged: (double val) {
              _updateSubtitleStyle(style.copyWith(fontSize: val));
            },
          ),
          _styleSwitchRow(
            title: '加粗',
            value: style.bold,
            onChanged: (bool val) => _updateSubtitleStyle(style.copyWith(bold: val)),
          ),
          const SizedBox(height: 10),
          _styleSectionLabel('文字颜色'),
          _colorDotRow(
            selected: style.textColor,
            onPick: (int colorValue) =>
                _updateSubtitleStyle(style.copyWith(textColor: colorValue)),
          ),
          const SizedBox(height: 6),
          // 译文单独样式（对齐 Vimpo 的 primary/secondary 分开设置）。
          // 开关打开时把当前值显式化，视觉不变，从此可独立调整。
          _styleSwitchRow(
            title: '译文单独样式',
            value: style.hasSecondaryOverride,
            onChanged: (bool val) {
              _updateSubtitleStyle(
                val
                    ? style.copyWith(
                        secondaryFontSize: style.effectiveSecondaryFontSize,
                        secondaryTextColor: style.effectiveSecondaryTextColor,
                      )
                    : style.copyWith(clearSecondary: true),
              );
            },
          ),
          if (style.hasSecondaryOverride) ...[
            _styleSectionLabel(
              '译文字号 (${style.effectiveSecondaryFontSize.round()} px)',
            ),
            Slider(
              key: const Key('subtitleSecondaryFontSize'),
              value: clampSubtitleValue(
                style.effectiveSecondaryFontSize,
                12,
                48,
              ),
              min: 12,
              max: 48,
              activeColor: StudioColors.primary,
              onChanged: (double val) {
                _updateSubtitleStyle(style.copyWith(secondaryFontSize: val));
              },
            ),
            _styleSectionLabel('译文颜色'),
            _colorDotRow(
              selected: style.effectiveSecondaryTextColor,
              onPick: (int colorValue) => _updateSubtitleStyle(
                style.copyWith(secondaryTextColor: colorValue),
              ),
            ),
            const SizedBox(height: 6),
          ],
          _styleSwitchRow(
            title: '半透明文字底框',
            value: style.boxEnabled,
            onChanged: (bool val) => _updateSubtitleStyle(style.copyWith(boxEnabled: val)),
          ),
          if (style.boxEnabled) ...[
            _styleSectionLabel('底框深浅'),
            Slider(
              key: const Key('subtitleBoxAlpha'),
              value: clampSubtitleValue(((style.backgroundColor >> 24) & 0xFF) / 255.0, 0.2, 1.0),
              min: 0.2,
              max: 1.0,
              activeColor: StudioColors.primary,
              onChanged: (double val) {
                final int alpha = (val * 255).round().clamp(0, 255);
                _updateSubtitleStyle(
                  style.copyWith(
                    backgroundColor: (alpha << 24) | (style.backgroundColor & 0x00FFFFFF),
                  ),
                );
              },
            ),
          ],
          _styleSwitchRow(
            title: '文字黑色描边',
            value: style.outlineWidth > 0,
            onChanged: (bool val) => _updateSubtitleStyle(
              style.copyWith(
                outlineWidth: val ? (style.outlineWidth > 0 ? style.outlineWidth : 2.0) : 0.0,
              ),
            ),
          ),
          if (style.outlineWidth > 0) ...[
            _styleSectionLabel('描边粗细 (${style.outlineWidth.toStringAsFixed(1)})'),
            Slider(
              key: const Key('subtitleOutlineWidth'),
              value: clampSubtitleValue(style.outlineWidth, 0.5, 6),
              min: 0.5,
              max: 6,
              activeColor: StudioColors.primary,
              onChanged: (double val) => _updateSubtitleStyle(style.copyWith(outlineWidth: val)),
            ),
          ],
          const SizedBox(height: 14),
          _styleSectionLabel('位置'),
          SegmentedButton<SubtitlePosition>(
            segments: SubtitlePosition.values
                .map(
                  (SubtitlePosition pos) => ButtonSegment<SubtitlePosition>(
                    value: pos,
                    label: Text(pos.label, style: const TextStyle(fontSize: 11)),
                  ),
                )
                .toList(growable: false),
            selected: <SubtitlePosition>{style.position},
            onSelectionChanged: (Set<SubtitlePosition> selected) {
              _updateSubtitleStyle(style.copyWith(position: selected.first));
            },
          ),
          if (style.position == SubtitlePosition.bottom) ...[
            const SizedBox(height: 10),
            _styleSectionLabel('距底部 (${style.bottomMargin.round()} px)'),
            Slider(
              key: const Key('subtitleBottomMargin'),
              value: clampSubtitleValue(style.bottomMargin, 8, 240),
              min: 8,
              max: 240,
              activeColor: StudioColors.primary,
              onChanged: (double val) => _updateSubtitleStyle(style.copyWith(bottomMargin: val)),
            ),
          ],
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// 五色色点行；原文与译文两处共用。
  Widget _colorDotRow({
    required int selected,
    required ValueChanged<int> onPick,
  }) {
    return Wrap(
      spacing: 10,
      children: _subtitleTextColors.map((int colorValue) {
        final bool isSelected = selected == colorValue;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onPick(colorValue),
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Color(colorValue),
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected
                    ? StudioColors.primary
                    : StudioColors.chromeOutlineStrong,
                width: isSelected ? 2.5 : 1,
              ),
            ),
          ),
        );
      }).toList(growable: false),
    );
  }

  Widget _styleSectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.textPrimary),
      ),
    );
  }

  Widget _styleSwitchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(title, style: TextStyle(fontSize: 12, color: StudioColors.textPrimary)),
      value: value,
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeTrackColor: StudioColors.primary,
      onChanged: onChanged,
    );
  }
}
