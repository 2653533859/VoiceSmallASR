/// 影院播放视口、悬浮文稿与工作室检查器。
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollDirection;
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/subtitle_line_split.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';
import 'package:vsasr_app/src/video/video_timeline.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/player/android_playback_gestures.dart';
import 'package:vsasr_app/src/ui/player/cinema_controls.dart';
import 'package:vsasr_app/src/ui/player/cinema_scrubber.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/ui/player/audio_waveform.dart';
import 'package:vsasr_app/src/ui/subtitle_labels.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/audio_peaks.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/player_open_view.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_dialogs.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_top_bar.dart';
import 'package:vsasr_app/src/video/watermark.dart';

export 'package:vsasr_app/src/ui/player/vimpo_player_top_bar.dart'
    show VimpoPlayerMode;

part 'cinema_panels.dart';
part 'cinema_multitasking.dart';
part 'transcript_reader.dart';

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
    this.sourceLanguage = '未知语种',
    this.targetLanguage = '简体中文',
    this.onBack,
    this.favorite = false,
    this.onFavorite,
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
    this.progressLabel = '本地识别中',
    this.progress,
    this.onTranscribe,
    this.onSettings,
    this.onModelSettings,
    this.onPrepareModel,
    this.recognitionLanguage,
    this.modelProgressLabel,
    this.modelStatus,
    this.modelReady = true,
    this.playlist = const [],
    this.onPlayItem,
    this.onAppendMedia,
    this.onAppendFiles,
    this.onPlaylistChanged,
    this.queueAutoplay = false,
    this.onQueueAutoplayChanged,
    this.onDropFiles,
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
    this.pickEditorProjectFile,
    this.pickEditorSubtitleFile,
    this.pickEditorExportPath,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
    this.onOpenNetworkStream,
    this.shouldFullscreenOnOpen,
  }) : assert(
         session != null || controller != null,
         'Either session or controller must be provided',
       );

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
  final bool favorite;
  final VoidCallback? onFavorite;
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
  final String progressLabel;
  final double? progress;
  final VoidCallback? onTranscribe;
  final VoidCallback? onSettings;
  final VoidCallback? onModelSettings;
  final Future<bool> Function()? onPrepareModel;
  final String? recognitionLanguage;
  final String? modelProgressLabel;
  final String? modelStatus;
  final bool modelReady;
  final List<MediaItemRecord> playlist;
  final ValueChanged<MediaItemRecord>? onPlayItem;
  final VoidCallback? onAppendMedia;
  final ValueChanged<List<String>>? onAppendFiles;
  final ValueChanged<List<MediaItemRecord>>? onPlaylistChanged;
  final bool queueAutoplay;
  final ValueChanged<bool>? onQueueAutoplayChanged;
  final ValueChanged<List<String>>? onDropFiles;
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
  final Future<String?> Function()? pickEditorProjectFile;
  final Future<String?> Function()? pickEditorSubtitleFile;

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

enum _SelectionPlayback { once, loop }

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
  String get _currentLanguages {
    final result = _result;
    if (result == null || result.isEmpty) return '暂无文稿';
    final original = _trackSource == '未知语种'
        ? subtitleLanguageName(_sourceLanguage)
        : _trackSource;
    final target = subtitleLanguageName(result.translationLanguage);
    final translated =
        _subtitleModes.contains(VideoSubtitleDisplayMode.translation) ||
        result.unalignedTranslationCount != null;
    if (!translated) return original;
    if (!_subtitleModes.contains(VideoSubtitleDisplayMode.original)) {
      return target;
    }
    if (original == target && target == '未知语种') return '双语（语种未知）';
    return _effectiveSubtitleStyle.bilingualOrder ==
            SubtitleBilingualOrder.translationFirst
        ? '$target / $original'
        : '$original / $target';
  }

  // 仅改变推荐动作。同语种校对、简繁转换和混合语种仍可以从文稿菜单明确发起。
  bool get _chooseTargetFirst {
    if (widget.session?.onChooseTranslationLanguage == null) return false;
    final source = _trackSource == '未知语种'
        ? subtitleLanguageName(_sourceLanguage)
        : _trackSource;
    if (source == '中文') {
      final code = _result?.language.trim().toLowerCase().replaceAll('_', '-');
      final traditional = const {'zh-tw', 'zh-hk', 'zh-hant'}.contains(code);
      return _targetLanguage == (traditional ? '繁体中文' : '简体中文');
    }
    return _targetLanguage == switch (source) {
      '英语' => '英文',
      '日语' => '日文',
      '韩语' => '韩文',
      _ => source,
    };
  }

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
  VoidCallback? get _onUndoTiming => widget.session?.onUndoTiming;
  VoidCallback? get _onRedoTiming => widget.session?.onRedoTiming;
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
  Future<bool> Function(LibraryClip)? get _onSaveClip {
    if (_controller.isRemote) return null;
    final persist = widget.session?.onSaveClip;
    if (persist != null) return persist;
    final save = widget.onSaveClip;
    if (save == null) return null;
    return (clip) async {
      save(clip);
      return true;
    };
  }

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
  // 影院阅读方式独立于工作室分栏。窄窗先看当前句，展开后才显示完整检查器。
  bool _sidebarOpen = true;
  double? _readerWidth;
  SubtitleStyle? _previousCustomStyle;
  bool _readerModified = false;
  bool _dockReader = true;
  bool _expandedReader = false;
  bool _narrowReader = false;
  Size? _lastTranscriptSize;
  bool _scrollingCaption = false;
  bool _originalWhileReading = false;
  bool get _canReadBilingual =>
      _mode == VimpoPlayerMode.cinema &&
      _panel == _CinemaPanel.transcript &&
      _overlayMode == VideoSubtitleDisplayMode.bilingual &&
      _result?.unalignedTranslationCount == null;

  void _toggleReadingOriginal() {
    setState(() => _originalWhileReading = !_originalWhileReading);
    _showOsd(
      CupertinoIcons.captions_bubble,
      _readingOriginal ? '画面仅原文 · 文稿保留双语' : '画面恢复双语',
    );
  }

  bool get _readingOriginal => _originalWhileReading && _canReadBilingual;

  Record? _captionKey;
  CinemaCaptionLayout? _captionLayout;

  CinemaCaptionLayout? _measureCaption(
    Segment? current,
    String? embeddedText,
    SubtitleStyle style,
    VideoSubtitleDisplayMode mode,
    double width,
  ) {
    final key = (
      embeddedText ?? current,
      style,
      mode,
      width,
      MediaQuery.textScalerOf(context),
      MediaQuery.boldTextOf(context),
      MediaQuery.highContrastOf(context),
      Directionality.of(context),
      Localizations.maybeLocaleOf(context),
      Theme.of(context).textTheme.bodyMedium,
    );
    if (_captionKey != key) {
      _captionKey = key;
      _captionLayout = CinemaCaptionLayout.measure(
        context,
        current: current,
        embeddedText: embeddedText,
        mode: mode,
        style: style,
        width: width,
      );
    }
    return _captionLayout;
  }
  bool _showSubtitleTiming = false;
  _CinemaPanel? _panel;
  _QuickTab _quickTab = _QuickTab.video;
  Offset? _controlsAnchor;
  Offset? _dragOffset;
  int _rotation = 0;
  double? _aspectRatio;
  BoxFit _videoFit = BoxFit.contain;
  static const _window = MethodChannel('vsasr/player_window');
  bool _nativeWindow = false;
  bool _needsWindowFit = false;
  Timer? _windowFitTimer;
  Record? _systemPlayback;
  Record? _nativeControls;
  final _systemClock = Stopwatch();
  Duration _systemPosition = Duration.zero;
  String _pinMode = 'off';
  bool _mini = false;
  bool _miniPinned = true;
  bool _miniTranscript = false;
  int _miniRequest = 0;
  bool _miniAfterFullscreen = false;
  String _picture = 'off';
  String _pictureCaption = '';

  bool get _audioWindow =>
      _controller.isLocalAudioOnly && !_controller.usingPictureOverride;
  bool _dropping = false;

  /// 当前字幕叠加样式；初值来自参数，随后被持久化样式覆盖。
  late SubtitleStyle _subtitleStyle =
      widget.initialSubtitleStyle ?? const SubtitleStyle();

  /// 样式变化的落盘防抖：拖字号滑杆时不会每一帧都写设置。
  Timer? _styleSaveDebounce;

  /// macOS 切换 NSWindow，Android 原地隐藏系统栏，其他平台使用全屏路由。
  bool _isFullscreen = false;

  /// media_kit 的全屏开关句柄；由 VideoSurface 的 overlay 构建时回传。
  Future<void> Function()? _fullscreenToggle;

  /// 等着自动进全屏的媒体路径：外层已经点头、但全屏句柄还没回传时先记着。
  String? _pendingAutoFullscreenPath;

  /// 文字颜色色板：白、暖黄、浅绿、天蓝、绯粉。
  static const _subtitleTextColors = <int, String>{
    0xFFFFFFFF: '白色',
    0xFFFFF176: '暖黄',
    0xFFB9F6CA: '浅绿',
    0xFF81D4FA: '天蓝',
    0xFFFF8A80: '珊瑚红',
  };

  /// 侧栏响应式收起：记录最近一次布局的宽窄与是否已校准。
  bool _lastSidebarWide = true;
  bool _sidebarSynced = false;

  /// 当前收起是不是自动发生的（窄窗口），回到宽窗口只恢复自动收起的。
  bool _sidebarAutoCollapsed = false;
  double _studioSidebarWidth = 334;
  double? _studioTimelineHeight;
  GlobalKey<StudioTimelineState> _studioTimeline = GlobalKey();
  bool _hideMonitorSubtitles = false;
  VimpoSidebarTab _activeTab = VimpoSidebarTab.transcript;
  VideoSubtitleDisplayMode _subtitleDisplayMode =
      VideoSubtitleDisplayMode.bilingual;
  late List<VideoSubtitleDisplayMode> _subtitleModes;
  late String _trackSource;
  final _transcriptScroll = ScrollController(keepScrollOffset: false);
  var _readerOrigin = (split: 0, anchor: 0.0);
  var _readerViewport = UniqueKey();
  Segment? _lastActive;
  final _sentenceAnchor = GlobalKey();
  Segment? _loopSentence;
  _SelectionPlayback? _selectionPlayback;
  LibraryClip? _playbackRange;
  Timer? _selectionTimer;
  LibraryClip? _savingClip;
  int _selectionRevision = 0;
  Duration _subtitleOffset = Duration.zero;
  String? _preferenceMedia;
  PlaybackSubtitles? _appliedPreferences;
  SubtitleBilingualOrder? _globalOrder;
  String? _restoringEmbedded;

  SubtitleBilingualOrder _orderFor(PlaybackSubtitles pref) =>
      switch (pref.translationFirst) {
        true => SubtitleBilingualOrder.translationFirst,
        false => SubtitleBilingualOrder.originalFirst,
        null => _globalOrder ?? _subtitleStyle.bilingualOrder,
      };

  void _syncPlaybackSubtitles() {
    final session = widget.session;
    final path = _controller.filePath;
    if (session == null ||
        session.onSubtitlePreferences == null ||
        path != session.subtitleMedia) {
      return;
    }
    final pref = session.subtitlePreferences;
    if (path != _preferenceMedia || !identical(pref, _appliedPreferences)) {
      _preferenceMedia = path;
      _appliedPreferences = pref;
      _globalOrder ??= _subtitleStyle.bilingualOrder;
      _subtitleOffset = Duration(milliseconds: pref.offsetMs);
      _subtitleDisplayMode =
          VideoSubtitleDisplayMode.values
              .where((m) => m.name == pref.mode)
              .firstOrNull ??
          VideoSubtitleDisplayMode.bilingual;
      _subtitleStyle = _subtitleStyle.copyWith(bilingualOrder: _orderFor(pref));
      _restoringEmbedded = null;
    }
    final id = pref.embeddedId;
    if (id != null &&
        !_controller.busy &&
        _restoringEmbedded != id &&
        _controller.selectedEmbeddedSubtitleTrackId != id &&
        _controller.embeddedSubtitleTracks.any((track) => track.id == id)) {
      _restoringEmbedded = id;
      unawaited(_controller.selectEmbeddedSubtitleTrack(id));
    }
  }

  void _savePlaybackSubtitles({String? embeddedId}) {
    final session = widget.session;
    if (session == null ||
        session.onSubtitlePreferences == null ||
        session.subtitleMedia != _controller.filePath) {
      return;
    }
    final next = session.subtitlePreferences.copyWith(
      offsetMs: _subtitleOffset.inMilliseconds,
      mode: embeddedId == null ? _subtitleDisplayMode.name : null,
      embeddedId: embeddedId,
      translationFirst:
          _subtitleStyle.bilingualOrder ==
          SubtitleBilingualOrder.translationFirst,
    );
    session.subtitlePreferences = next;
    _appliedPreferences = next;
    session.onSubtitlePreferences!(next);
  }

  SubtitleStyle get _sharedStyle =>
      widget.session?.onSubtitlePreferences == null || _globalOrder == null
      ? _subtitleStyle
      : _subtitleStyle.copyWith(bilingualOrder: _globalOrder);

  Duration _cueTime(double seconds) {
    final time =
        Duration(microseconds: (seconds * 1000000).round()) + _subtitleOffset;
    if (time.isNegative) return Duration.zero;
    final length = _controller.duration;
    return length > Duration.zero && time > length ? length : time;
  }

  void _adjustSubtitleOffset(int milliseconds) {
    setState(() {
      _subtitleOffset = Duration(
        milliseconds: milliseconds == 0
            ? 0
            : (_subtitleOffset.inMilliseconds + milliseconds).clamp(
                -60000,
                60000,
              ),
      );
      _loopSentence = null;
    });
    _savePlaybackSubtitles(
      embeddedId: _controller.selectedEmbeddedSubtitleTrackId,
    );
  }

  void _stepSentence(int step) {
    final segments = _result?.segments;
    if (segments == null || segments.isEmpty || _controller.filePath == null) {
      return;
    }
    final current = _currentSubtitle;
    final position = _controller.position;
    final int index;
    if (current != null) {
      index = segments.indexOf(current) + step;
    } else if (step > 0) {
      index = segments.indexWhere((s) => _cueTime(s.start) > position);
    } else {
      index = segments.lastIndexWhere((s) => _cueTime(s.start) < position);
    }
    if (index < 0 || index >= segments.length) {
      _showOsd(CupertinoIcons.text_alignleft, step < 0 ? '已到第一句' : '已到最后一句');
      return;
    }
    if (_readingAway || _matches != null) _returnToCurrent();
    unawaited(_jumpToSentence(segments[index], loop: _loopSentence != null));
  }

  Future<void> _jumpToSentence(Segment sentence, {bool loop = false}) async {
    if (_controller.filePath == null || _controller.busy) return;
    if (loop && identical(_loopSentence, sentence)) {
      setState(() => _loopSentence = null);
      return;
    }
    final start = _cueTime(sentence.start);
    if (start >= _cueTime(sentence.end)) {
      _showOsd(CupertinoIcons.time, '该句超出播放范围');
      return;
    }
    _stopPreview();
    if (loop) setState(() => _loopSentence = sentence);
    await _controller.seek(start);
    if (mounted &&
        loop &&
        identical(_loopSentence, sentence) &&
        !_controller.playing &&
        _controller.errorText == null) {
      await _controller.playOrPause();
    }
  }

  void _checkSelectionPlayback({required bool finished}) {
    _selectionTimer?.cancel();
    final range = _playbackRange;
    if (_selectionPlayback == null || range == null) return;
    final start = range.start;
    final end = range.end;
    final position = _controller.position;
    if (_controller.errorText != null ||
        (_controller.seeking && (position < start || position >= end))) {
      _selectionPlayback = null;
      return;
    }
    // 文件末尾后端先发暂停、再发完成，末帧时间也可能略小于容器时长。
    if (finished && !_controller.seeking) {
      if (_selectionPlayback == _SelectionPlayback.loop) {
        unawaited(_startRange(range, _SelectionPlayback.loop));
      } else {
        _selectionPlayback = null;
        _playbackRange = null;
      }
      return;
    }
    if (!_controller.playing || _controller.seeking) return;
    // 进度通知有节流，临近出点时按倍速补一次定时，避免多播一段。
    final delay = (end - position) * (1 / _controller.rate);
    if (delay <= Duration.zero) {
      unawaited(_finishSelection());
    } else if (delay <= const Duration(milliseconds: 500)) {
      _selectionTimer = Timer(delay, _finishSelection);
    }
  }

  Future<void> _finishSelection() async {
    final mode = _selectionPlayback;
    final range = _playbackRange;
    if (mode == null || range == null) return;
    final controller = _controller;
    if (!controller.playing || controller.seeking) return;
    if (mode == _SelectionPlayback.loop) {
      await controller.seek(range.start);
      return;
    }
    final end = range.end;
    _selectionPlayback = null;
    await controller.pause();
    // 暂停落点受音视频缓冲影响，校准到标记时避免覆盖用户的新操作。
    if (mounted &&
        identical(controller, _controller) &&
        identical(_playbackRange, range) &&
        _selectionPlayback == null &&
        _loopSentence == null &&
        controller.errorText == null &&
        !controller.seeking) {
      await controller.seek(end);
    }
  }

  Future<void> _playSelection(
    _SelectionPlayback mode, {
    LibraryClip? clip,
  }) async {
    final requested = clip ?? _clipMarker.toClip();
    if (requested == null || _controller.busy) return;
    final length = _controller.duration;
    final range = length > Duration.zero && requested.end > length
        ? LibraryClip(
            start: requested.start,
            end: length,
            label: requested.label,
          )
        : requested;
    if (range.start.isNegative ||
        range.end <= range.start ||
        (_controller.duration > Duration.zero &&
            range.start >= _controller.duration)) {
      _showMarkerToast('片段超出当前影片时长');
      return;
    }
    // 单帧的出点已经是下一帧。直接停在入点，避免极短回放闪到选区外。
    final fps = _controller.frameRate;
    if (_mode == VimpoPlayerMode.studio &&
        mode == _SelectionPlayback.once &&
        !_controller.isLocalAudioOnly &&
        fps != null &&
        fps > 0) {
      final grid = FrameStepper(frameRate: fps);
      if (grid.frameCount(range.end - range.start) == 1) {
        _stopPreview(pause: true);
        _showMarkerToast('单帧预览 · 帧 ${grid.frameIndex(range.start)}');
        await _controller.seek(range.start);
        return;
      }
    }
    if (mode == _SelectionPlayback.loop && _selectionPlayback == mode) {
      _stopPreview(pause: true);
      return;
    }
    _selectionRevision++;
    setState(() {
      _loopSentence = null;
      _playbackRange = range;
      _selectionPlayback = mode;
    });
    await _startRange(range, mode);
  }

  Future<void> _startRange(LibraryClip range, _SelectionPlayback mode) async {
    await _controller.seek(range.start);
    if (mounted &&
        identical(_playbackRange, range) &&
        _selectionPlayback == mode &&
        !_controller.playing &&
        _controller.errorText == null) {
      await _controller.playOrPause();
    }
  }

  void _checkSentenceLoop() {
    final sentence = _loopSentence;
    if (sentence == null) return;
    final position = _controller.position;
    final start = _cueTime(sentence.start);
    final end = _cueTime(sentence.end);
    if (_controller.errorText != null ||
        end <= start ||
        (_controller.seeking && (position < start || position >= end))) {
      _loopSentence = null;
    } else if (_controller.playing && !_controller.seeking && position >= end) {
      unawaited(_controller.seek(start));
    }
  }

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
  int _pictureGeneration = 0;
  bool _refillingPicture = false;
  String? _refillError;

  /// 自动续播的闸门：一段播放里最多自动重解析两次。
  final RefillGuard _refillGuard = RefillGuard();
  StreamSubscription<String>? _playbackErrorSubscription;
  bool _oscVisible = true;
  bool _controlsHidden = false;
  bool _controlsFading = false;
  Offset _hiddenPointerTravel = Offset.zero;
  bool _oscHovered = false;
  bool _browsingControls = false;
  final _rateMenu = MenuController();
  bool _previewingProgress = false;
  Axis? _panAxis;
  Duration? _panTarget;
  Duration _panStart = Duration.zero;
  double _panVolume = 0;
  bool _wasPlaying = false;
  bool _wasCompleted = false;
  final _queueScroll = ScrollController();
  Timer? _oscHideTimer;
  String? _osdText;
  IconData? _osdIcon;
  Timer? _osdTimer;
  final TextEditingController _transcriptSearch = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _searchExpanded = false;
  bool _nativeSearchActive = false;
  List<int>? _matches;
  int _matchPosition = -1;
  bool _readingAway = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isMacOS) unawaited(_connectWindow());
    _wasPlaying = _controller.playing;
    _wasCompleted = _controller.completed;
    if (_wasPlaying) _revealOsc();
    _remoteSource = _sessionRemoteSource;
    _lastSessionRemoteSource = _sessionRemoteSource;
    _lastSessionResult = _result;
    _subtitleModes = _modesFor(_result);
    if (_controller.filePath == null && _result != null) {
      _panel = _CinemaPanel.transcript;
    }
    widget.session?.addListener(_onSessionUpdate);
    _controller.addListener(_onPlaybackUpdate);
    _playbackErrorSubscription = _controller.playbackErrors.listen(
      _onPlaybackError,
    );
    _clipMarker.addListener(_onMarkerUpdate);
    // 键盘快捷键挂全局硬件键盘监听：media_kit 的全屏路由不在本页的
    // Focus 树里，只挂页内 Focus 的话进全屏后就收不到按键了。
    HardwareKeyboard.instance.addHandler(_onPlayerKeyEvent);
    _searchFocus.addListener(_refreshSearchBar);
    _transcriptSearch.addListener(_syncSearchShortcuts);
    unawaited(_hydrateSubtitleStyle());
    unawaited(_hydrateReaderPreferences());
    _maybeLoadFrames();
    _onVideoChanged();
    _showSessionNotice();
  }

  void _showSessionNotice() {
    final text = widget.session?.takeSubtitleNotice();
    final skipped = widget.session?.takeSkippedFiles() ?? 0;
    if (skipped > 0) {
      _showOsd(CupertinoIcons.forward_end, '已跳过 $skipped 个失效文件');
    } else if (text != null) {
      _showOsd(CupertinoIcons.captions_bubble, text);
    }
  }

  void _syncSessionChanges() {
    final RemoteSourceRef? nextRemote = _sessionRemoteSource;
    if (nextRemote != _lastSessionRemoteSource) {
      _lastSessionRemoteSource = nextRemote;
      _remoteSource = nextRemote;
      _resetPictureRequest();
    }
    final TranscriptionResult? nextResult = _result;
    if (!identical(nextResult, _lastSessionResult)) {
      _lastSessionResult = nextResult;
      _subtitleModes = _modesFor(nextResult);
      if (_matches != null) _refreshMatches(preserve: true);
      if (_controller.filePath == null && nextResult != null) {
        _panel = _CinemaPanel.transcript;
        _activeTab = VimpoSidebarTab.transcript;
      }
      // 增量识别追加新台词时，已经定稿的句子仍沿用原对象。
      if (_loopSentence != null &&
          nextResult?.segments.contains(_loopSentence) != true) {
        _loopSentence = null;
      }
      if (_lastActive != null &&
          nextResult?.segments.contains(_lastActive) != true) {
        _lastActive = null;
      }
      // 换了稿子（重转写/切媒体），旧的 AI 建议作废。
      _clipSuggestions = null;
      _clipSuggestError = null;
      _clipSuggestLoading = false;
    }
  }

  void _onSessionUpdate() {
    if (!mounted) return;
    _showSessionNotice();
    setState(() {
      _syncSessionChanges();
    });
    _syncNativePlayback();
  }

  @override
  void didUpdateWidget(covariant VimpoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_mini &&
        _panel == _CinemaPanel.playlist &&
        oldWidget.playlist.length != widget.playlist.length) {
      unawaited(
        _window.invokeMethod<bool>('setMiniPlaylist', widget.playlist.length),
      );
    }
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
      _resetPictureRequest();
      prevPlayback.removeListener(_onPlaybackUpdate);
      if (_mode == VimpoPlayerMode.studio) {
        prevPlayback.setFrameReview(false);
        nextPlayback.setFrameReview(true);
      }
      _wasCompleted = nextPlayback.completed;
      nextPlayback.addListener(_onPlaybackUpdate);
      unawaited(_playbackErrorSubscription?.cancel());
      _playbackErrorSubscription = nextPlayback.playbackErrors.listen(
        _onPlaybackError,
      );
    }
    _syncSessionChanges();
    _maybeLoadFrames();
    _onVideoChanged();
    _syncNativePlayback();
  }

  @override
  void dispose() {
    _queueScroll.dispose();
    if (_mode == VimpoPlayerMode.studio) _controller.setFrameReview(false);
    _peaksGeneration++;
    _windowFitTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onPlayerKeyEvent);
    if (Platform.isAndroid && _isFullscreen) {
      unawaited(_window.invokeMethod<void>('setFullscreen', false));
    }
    if (_nativeWindow) {
      _window.setMethodCallHandler(null);
      // 恢复片库尺寸时 AppKit 会等待新画面，页面直接卸载时也要安排重绘。
      WidgetsBinding.instance.scheduleFrame();
      unawaited(_window.invokeMethod<void>('playerActive', false));
    }
    if (_styleSaveDebounce?.isActive == true) {
      _onSubtitleStyleChanged?.call(_sharedStyle);
    }
    _styleSaveDebounce?.cancel();
    _selectionTimer?.cancel();
    _oscHideTimer?.cancel();
    _osdTimer?.cancel();
    _transcriptSearch.removeListener(_syncSearchShortcuts);
    _searchFocus.removeListener(_refreshSearchBar);
    _searchFocus.dispose();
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
    _selectionRevision++;
    _selectionTimer?.cancel();
    _playbackRange = null;
    if (mounted) setState(() => _selectionPlayback = null);
  }

  /// 不清空标记，手动定位后可以继续精修原选区。
  void _stopPreview({bool pause = false}) {
    _selectionRevision++;
    _selectionTimer?.cancel();
    _playbackRange = null;
    if (_selectionPlayback != null || _loopSentence != null) {
      setState(() {
        _selectionPlayback = null;
        _loopSentence = null;
      });
    }
    if (pause) unawaited(_controller.pause());
  }

  void _stepFrame(int frames) {
    _stopPreview();
    unawaited(_controller.stepFrames(frames));
  }

  void _studioSeek(Duration target) {
    _stopPreview();
    unawaited(_controller.seek(target));
  }

  void _previewOnce() {
    if (_selectionPlayback == _SelectionPlayback.once) {
      _stopPreview(pause: true);
    } else {
      unawaited(_playSelection(_SelectionPlayback.once));
    }
  }

  /// 只在原影片、原选区仍有效时回放。写入失败保留入出点，允许重试。
  Future<void> _saveClipFromMarker() async {
    if (_savingClip != null) return;
    if (_controller.isRemote) {
      _showMarkerToast('请先打开本地影片再保存片段');
      return;
    }
    final save = _onSaveClip;
    if (save == null) {
      _showMarkerToast('当前播放未关联资料库，片段无法保存');
      return;
    }
    final clip = _clipMarker.toClip();
    if (clip == null) {
      _showMarkerToast('先在当前位置按 I 和 O 划出入点与出点，再存片段');
      return;
    }
    final revision = _selectionRevision;
    setState(() => _savingClip = clip);
    try {
      final saved = await save(clip);
      if (!mounted ||
          !saved ||
          _savingClip != clip ||
          revision != _selectionRevision) {
        return;
      }
      _clipMarker.clear();
      _showMarkerToast(
        widget.session == null
            ? '已存为片段'
            : _itemDirectory == null
            ? '片段已保存到本机'
            : '已添加至精彩片段',
      );
      unawaited(_playSelection(_SelectionPlayback.once, clip: clip));
    } on Object catch (error) {
      if (mounted && _savingClip == clip) {
        _showMarkerToast('保存失败，选区已保留 · $error');
      }
    } finally {
      if (mounted && _savingClip == clip) setState(() => _savingClip = null);
    }
  }

  // 部分后端把逐帧落点回报为整毫秒。仅补齐帧边界处的舍入误差，
  // 保留自由拖选、音频和片尾的原始时间。
  Duration _markerTime(Duration value) {
    final fps = _controller.frameRate;
    if (fps == null ||
        !fps.isFinite ||
        fps <= 0 ||
        _controller.isLocalAudioOnly) {
      return value;
    }
    return FrameStepper(frameRate: fps)
        .alignReportedTime(value, _controller.duration);
  }

  /// I 键或时间轴入点手柄。越过出点时重新划区间。
  void _setClipInPoint([Duration? value]) {
    final position = _markerTime(value ?? _controller.position);
    final Duration? outPoint = _clipMarker.markOut;
    if (outPoint != null && position >= outPoint) {
      _clipMarker.clear();
    }
    if (_clipMarker.setIn(position)) {
      _showMarkerToast('已设入点 ${formatEditTimecode(position)}');
    }
  }

  /// O 键：在当前位置打出点；位置早于已设的入点时视为重新划区间。
  void _setClipOutPoint([Duration? value]) {
    final position = _markerTime(value ?? _controller.position);
    final Duration? inPoint = _clipMarker.markIn;
    if (inPoint != null && position <= inPoint) {
      _clipMarker.clear();
    }
    if (_clipMarker.setOut(position)) {
      _showMarkerToast('已设出点 ${formatEditTimecode(position)}');
    }
  }

  void _showMarkerToast(String message) =>
      _showOsd(CupertinoIcons.bookmark, message);

  /// 条目目录、视频路径齐全且时长已知时抽帧；换了媒体先清掉旧帧再抽。
  ///
  /// 时长必须等后端报上来：open() 刚返回时 duration 还是 0，按 0 抽出来的帧
  /// 间隔退化成 1 秒、只覆盖片头，而且会被写进缓存反复复用。
  void _maybeLoadFrames() {
    final String? dir = _itemDirectory;
    final String? video = _controller.filePath;
    if (dir == null ||
        video == null ||
        _controller.isLocalAudioOnly ||
        _controller.isRemote) {
      if (_framesRequestedVideo != null) {
        _framesRequestedDirectory = null;
        _framesRequestedVideo = null;
        _clearFrames();
      }
      return;
    }
    if (dir == _framesRequestedDirectory && video == _framesRequestedVideo) {
      return;
    }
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
      meta = await TimelineFrameLoader(extractor: const FfmpegFrameExtractor())
          .load(itemDirectory: dir, videoPath: video, duration: duration);
    } catch (_) {
      meta = null;
    }
    if (!mounted) return;
    // 期间又换了媒体：这份结果已经过期，丢掉。
    if (dir != _framesRequestedDirectory || video != _framesRequestedVideo) {
      return;
    }
    setState(() {
      _frames = meta;
      _framesDirectory = meta == null
          ? null
          : p.join(dir, kFramesDirectoryName);
    });
  }

  void _onPlaybackUpdate() {
    if (!mounted) return;
    final bool isPlaying = _controller.playing;
    if (isPlaying != _wasPlaying && (isPlaying || _controlsHidden)) {
      _revealOsc();
    }
    _wasPlaying = isPlaying;
    _maybeLoadFrames();
    _onVideoChanged();
    final finished = !_wasCompleted && _controller.completed;
    _wasCompleted = _controller.completed;
    if (finished) _onPlaybackCompleted();
    _checkSentenceLoop();
    _checkSelectionPlayback(finished: finished);
    _syncNativePlayback();
    setState(() {});
  }

  // 仅在查询或文稿变更时过滤，播放时钟更新不再逐行扫描整部影片。
  void _refreshMatches({bool preserve = false}) {
    final query = _transcriptSearch.text.trim().toLowerCase();
    final segments = _result?.segments ?? const <Segment>[];
    final previous = preserve && _matchPosition >= 0
        ? _matches![_matchPosition]
        : -1;
    _matches = query.isEmpty
        ? null
        : [
            for (final (i, s) in segments.indexed)
              if (s.text.toLowerCase().contains(query) ||
                  (s.translation ?? '').toLowerCase().contains(query))
                i,
          ];
    _matchPosition = previous < 0 ? -1 : _matches?.indexOf(previous) ?? -1;
    _lastActive = null;
    if (!preserve) {
      _readingAway = false;
      _readerOrigin = (split: 0, anchor: 0.0);
      _readerViewport = UniqueKey();
    }
  }

  bool get _searchComposing {
    final range = _transcriptSearch.value.composing;
    return range.isValid && !range.isCollapsed;
  }

  void _syncSearchShortcuts() {
    if (!_nativeWindow || !mounted) return;
    final active = _searchFocus.hasFocus && !_searchComposing;
    if (active == _nativeSearchActive) return;
    _nativeSearchActive = active;
    unawaited(_window.invokeMethod<void>('transcriptSearchActive', active));
  }

  void _refreshSearchBar() {
    _syncSearchShortcuts();
    if (!mounted || _searchExpanded == _searchFocus.hasFocus) return;
    setState(() => _searchExpanded = _searchFocus.hasFocus);
  }

  void _focusTranscriptSearch() {
    if (_isTextFieldFocused() && !_searchFocus.hasFocus) return;
    if (_mode == VimpoPlayerMode.studio) {
      _sidebarOpen = true;
      _sidebarAutoCollapsed = false;
    }
    // ⌘F 第一次布局就使用完整输入框，避免平台输入法接入时再切换尺寸。
    _searchExpanded = true;
    _selectSidebarTab(VimpoSidebarTab.transcript);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _searchFocus.context == null) return;
      _searchFocus.requestFocus();
      _transcriptSearch.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _transcriptSearch.text.length,
      );
    });
  }

  void _moveMatch(int step) {
    final matches = _matches;
    if (_searchComposing ||
        matches == null ||
        matches.isEmpty ||
        _controller.busy) {
      return;
    }
    final next = _matchPosition < 0
        ? (step < 0 ? matches.length - 1 : 0)
        : (_matchPosition + step) % matches.length;
    _chooseMatch(next);
    unawaited(_jumpToSentence(_result!.segments[matches[next]]));
  }

  void _chooseMatch(int position) {
    if (_matches == null) return;
    setState(() {
      _matchPosition = position;
      _lastActive = null;
    });
  }

  void _returnToCurrent() {
    _searchFocus.unfocus();
    _transcriptSearch.clear();
    setState(_refreshMatches);
  }

  /// 近处按实际行高滚动。跨段时从目标句向两侧布局，不逐行测量途经的台词。
  void _followSentence(
    List<Segment> segments,
    Segment sentence, [
    bool positioned = false,
  ]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_transcriptScroll.hasClients ||
          !identical(_lastActive, sentence)) {
        return;
      }
      final row = _sentenceAnchor.currentContext?.findRenderObject();
      if (row is RenderBox && row.hasSize) {
        // 反向列表的滚动原点在底部，按句子在视口中的实际位置对齐。
        final viewport = RenderAbstractViewport.of(row);
        final top = row.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final position = _transcriptScroll.position;
        final inset = math.max(
          0.0,
          position.viewportDimension - row.size.height,
        );
        final target = (position.pixels + top - inset * .42).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((target - position.pixels).abs() < .5) return;
        if (!_controller.playing || MediaQuery.disableAnimationsOf(context)) {
          position.jumpTo(target);
        } else {
          unawaited(
            position.animateTo(
              target,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            ),
          );
        }
      } else if (!positioned) {
        final index = _matches == null
            ? segments.indexOf(sentence)
            : _matchPosition;
        final count = _matches?.length ?? segments.length;
        if (index < 0 || index >= count) return;
        setState(() {
          // 把较长的一侧留在视口内，靠近首尾时也不会留下半屏空白。
          _readerOrigin = index < count / 2
              ? (split: index, anchor: 0.0)
              : (split: index + 1, anchor: 1.0);
          _readerViewport = UniqueKey();
        });
        _followSentence(segments, sentence, true);
      }
    });
  }

  /// 媒体路径变化时刷新波形与来源记录。
  ///
  /// 挂在控制器监听上而不是各个打开入口：打开媒体有资料库跳转、
  /// 拖入文件等好多条路径，只有控制器是它们的共同终点。
  void _onVideoChanged() {
    final String? path = _controller.filePath;
    if (path == _peaksPath) {
      _syncPlaybackSubtitles();
      return;
    }
    _previewingProgress = false;
    _panTarget = null;
    _rotation = 0;
    _aspectRatio = null;
    _videoFit = BoxFit.contain;
    _transcriptSearch.clear();
    _refreshMatches();
    _showSubtitleTiming = false;
    _controlsHidden = false;
    _controlsFading = false;
    _searchExpanded = false;
    _expandedReader = false;
    _originalWhileReading = false;
    if (_mini && _panel == _CinemaPanel.playlist) _closePanel();
    _panel = null;
    _miniTranscript = false;
    _peaksPath = path;
    if (_mode == VimpoPlayerMode.studio) _controller.setFrameReview(true);
    _studioTimeline = GlobalKey();
    _hideMonitorSubtitles = false;
    _systemPlayback = null;
    _nativeControls = null;
    if (_nativeWindow) {
      if (_mini && !_audioWindow) unawaited(_setMini(false));
      if (_picture != 'off' && (_audioWindow || path == null)) {
        unawaited(_window.invokeMethod<void>('stopPicture'));
      }
      if (path == null) {
        _pinMode = 'off';
        WidgetsBinding.instance.scheduleFrame();
      }
      unawaited(_window.invokeMethod<void>('playerActive', path != null));
    }
    _savingClip = null;
    _selectionTimer?.cancel();
    _clipMarker.clear();
    _loopSentence = null;
    _selectionPlayback = null;
    _playbackRange = null;
    _lastActive = null;
    _subtitleOffset = Duration.zero;
    _preferenceMedia = null;
    _appliedPreferences = null;
    _syncPlaybackSubtitles();
    _peaksGeneration++;
    _resetPictureRequest();
    _requestAutoFullscreen(path);
    if (!mounted) return;
    setState(() {
      _peaks = AudioPeaks.empty;
      _peaksLoading = false;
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
  // 网页解析可能晚于换片完成，旧请求不能修改新媒体的画面、元数据或等待状态。
  void _resetPictureRequest() {
    _pictureGeneration++;
    _refillingPicture = false;
    _refillError = null;
    _refillGuard.reset();
  }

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
    final generation = _pictureGeneration;
    setState(() {
      _refillingPicture = true;
      _refillError = null;
    });
    try {
      final RemoteSourceRef resolved = await resolver.resolve(
        ref,
        withPicture: true,
      );
      if (!mounted || generation != _pictureGeneration) return;
      final bool ok = await _controller.usePictureOverride(resolved.directUrl);
      if (!mounted || generation != _pictureGeneration) return;
      if (!ok) {
        setState(() {
          _refillError = _controller.restoredLocalAudio
              ? null
              : context.ui(_controller.errorText ?? '画面打不开');
        });
        return;
      }
      _remoteSource = resolved;
      _onRemoteSourceChanged?.call(resolved);
    } on Object catch (error) {
      if (!mounted || generation != _pictureGeneration) return;
      setState(() => _refillError = '$error');
    } finally {
      if (mounted && generation == _pictureGeneration) {
        setState(() => _refillingPicture = false);
      }
    }
  }

  /// 切回本地文件：只有声音时画面收起来，声音仍是本地音轨。
  Future<void> _useLocalPicture() async {
    final generation = _pictureGeneration;
    final bool ok = await _controller.usePictureOverride(null);
    if (!mounted || generation != _pictureGeneration) return;
    setState(() {
      _refillError = ok
          ? null
          : (_controller.errorText ?? context.ui('切回本地失败'));
    });
  }

  /// 让用户填来源网页地址，补上「早年入库、没记来源」的条目。
  Future<void> _editRemoteSource() async {
    final generation = _pictureGeneration;
    final String? pageUrl = await showDialog<String>(
      context: context,
      builder: (BuildContext context) =>
          RemoteSourceDialog(initialValue: _remoteSource?.pageUrl ?? ''),
    );
    if (pageUrl == null || !mounted || generation != _pictureGeneration) return;
    final RemoteSourceRef next = RemoteSourceRef(pageUrl: pageUrl);
    setState(() {
      _remoteSource = next;
      _refillError = null;
    });
    _onRemoteSourceChanged?.call(next);
  }

  /// 波形下面那行小字：说明只有声音，以及波形画到哪。
  String? _waveformHint() {
    if (_controller.restoredLocalAudio) return context.ui('联网补画面失败，已恢复本地音频');
    if (_peaksLoading) return context.ui('只有声音 · 正在生成波形…');
    if (_peaks.isEmpty) return context.ui('只有声音，没有画面');
    final Duration total = _controller.duration;
    if (total > Duration.zero &&
        _peaks.covered < total - const Duration(seconds: 2)) {
      return context.ui('只有声音 · 波形只画了前 %1', <Object>[
        formatPeakTickLabel(_peaks.covered),
      ]);
    }
    return _mode == VimpoPlayerMode.cinema ? null : context.ui('只有声音 · 波形覆盖全片');
  }

  /// 画面来源条：说明现在是本地音轨还是联网画面，并给出切换入口。
  Widget _buildPictureSourceBar(VideoPlaybackController video) {
    final bool online = video.usingPictureOverride;
    final RemoteSourceRef? ref = _remoteSource;
    final DirectUrlResolver? resolver = _resolver;
    // 普通本地音频没有关联网页，给文稿让出原本放置不可用操作的第二行。
    if (!online &&
        (ref == null || !ref.hasPageUrl) &&
        !_refillingPicture &&
        _refillError == null &&
        !video.restoredLocalAudio) {
      return Row(
        key: const Key('videoPictureSource'),
        children: [
          Icon(
            CupertinoIcons.waveform,
            size: 14,
            color: StudioColors.textSecondary,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              context.ui('本地音频'),
              style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            key: const Key('videoPictureSourceEdit'),
            onPressed: _editRemoteSource,
            child: Text(context.ui('填写来源')),
          ),
        ],
      );
    }
    final String stateText;
    if (_refillingPicture) {
      stateText = context.ui('正在解析直链…');
    } else if (_refillError != null) {
      stateText = _refillError!;
    } else if (video.restoredLocalAudio) {
      stateText = context.ui('联网补画面失败，已恢复本地音频');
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
    final minutes = m < 60
        ? '$m'
        : '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
    return '$minutes:${rem.toString().padLeft(2, '0')}';
  }

  void _toggleControls() {
    if ((_controller.playing && !_slimControls) ||
        _mini ||
        _controller.filePath == null) {
      return;
    }
    if (!_showOsc) {
      _revealOsc();
    } else {
      if (_rateMenu.isOpen) _rateMenu.close();
      _hideControls(manual: true);
    }
  }

  void _hideControls({bool manual = false}) {
    _oscHideTimer?.cancel();
    setState(() {
      _controlsFading =
          _slimControls && !MediaQuery.disableAnimationsOf(context);
      _controlsHidden = manual;
      _hiddenPointerTravel = Offset.zero;
      _oscVisible = false;
      _oscHovered = false;
      _browsingControls = false;
    });
  }

  void _revealOsc({bool keepVisible = false}) {
    if (!mounted) return;
    if (!_oscVisible || _controlsHidden || _controlsFading) {
      setState(() {
        _oscVisible = true;
        _controlsHidden = false;
        _controlsFading = false;
      });
    }
    _oscHideTimer?.cancel();
    _browsingControls = keepVisible;
    if (!_browsingControls && _controller.playing && !_oscHovered) {
      _oscHideTimer = Timer(const Duration(milliseconds: 2500), () {
        if (!mounted) return;
        if (_controller.playing &&
            !_oscHovered &&
            _oscVisible &&
            !_previewingProgress) {
          _hideControls();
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

  void _retryNetworkPlayback() {
    if (_controller.busy || !_controller.networkFailed) return;
    final index = _playlistIndex;
    if (_hasPlaylist && index >= 0) {
      // 复用当前队列条目，网页来源可重新解析，不丢失前后待播项。
      widget.onPlayItem!(widget.playlist[index]);
    } else {
      _onOpenNetworkStream?.call(
        _remoteSource?.pageUrl ?? _controller.filePath!,
      );
    }
  }

  void _playPause() {
    if (_controller.networkFailed) return _retryNetworkPlayback();
    final play = !_controller.playing;
    unawaited(_controller.playOrPause());
    _showOsd(
      play ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
      play ? '播放' : '暂停',
    );
  }

  void _toggleMute() {
    final mute = !_controller.muted;
    unawaited(_controller.toggleMute());
    _showOsd(
      mute ? CupertinoIcons.speaker_slash_fill : CupertinoIcons.speaker_2_fill,
      mute ? '静音' : '音量 ${_controller.volume.round()}%',
    );
  }

  void _seekBy(int seconds) {
    _stopPreview();
    unawaited(
      _controller.seek(_controller.position + Duration(seconds: seconds)),
    );
    _showOsd(
      seconds >= 0 ? CupertinoIcons.forward_fill : CupertinoIcons.backward_fill,
      '${seconds > 0 ? "+" : ""}${seconds}s',
    );
  }

  Future<void> _jumpToTime() async {
    if (_controller.duration <= Duration.zero) return;
    final path = _controller.filePath;
    final target = await showDialog<Duration>(
      context: context,
      builder: (_) => JumpToTimeDialog(
        position: _controller.position,
        duration: _controller.duration,
      ),
    );
    if (!mounted || target == null || path != _controller.filePath) return;
    _stopPreview();
    await _controller.seek(target);
    _showOsd(CupertinoIcons.time, formatVideoDuration(target));
  }

  String? get _recognitionTrackName => _controller.recognitionTrackName;

  Future<void> _startTranscription() async {
    if (_onTranscribe == null || _isTranscribing) return;
    final path = _controller.filePath;
    final audioIndex = _controller.audioStream?.index;
    if (_controller.switchingAudio || _controller.noAudio) return;
    final current = _result;
    if (current != null &&
        current.segments.isNotEmpty &&
        widget.session != null) {
      final translated = current.unalignedTranslationCount != null ||
          current.segments.any((s) => s.translation?.trim().isNotEmpty ?? false);
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _recognitionTrackName == null
                ? '重新识别整部影片？'
                : '重新识别$_recognitionTrackName？',
          ),
          scrollable: true,
          content: Text(
            '当前文稿 · $_currentLanguages · ${current.subtitleCount}\n\n'
            '识别成功后会替换全部原文、时间码和手动校对内容。'
            '${translated ? '当前译文会从新稿中移除，需要重新翻译。' : ''}\n\n'
            '可在文稿菜单撤销，或从字幕设置恢复原稿。'
            '外挂文件和影视库原轨保留，取消或失败不会替换文稿。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保留当前字幕'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('重新识别'),
            ),
          ],
        ),
      );
      if (replace != true ||
          !mounted ||
          path != _controller.filePath ||
          audioIndex != _controller.audioStream?.index ||
          !identical(_result, current)) {
        return;
      }
    }
    final prepare = widget.onPrepareModel;
    if (prepare != null) {
      final ready = await prepare();
      // 缓存命中或模型就绪会在下一帧同步到会话，先读取更新后的文稿。
      if (!mounted || _controller.filePath != path) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _controller.filePath != path) return;
      if (!identical(current, _result)) {
        if (_result?.isEmpty == false) {
          _selectSidebarTab(VimpoSidebarTab.transcript);
        }
        return;
      }
      if (!ready) return;
    } else if (!widget.modelReady && widget.onModelSettings != null) {
      widget.onModelSettings!();
      return;
    }
    if (_controller.switchingAudio ||
        audioIndex != _controller.audioStream?.index) {
      return;
    }
    if (widget.session == null &&
        _controller.selectedEmbeddedSubtitleTrackId != null) {
      unawaited(_controller.selectEmbeddedSubtitleTrack(null));
    }
    if (_subtitleDisplayMode == VideoSubtitleDisplayMode.off) {
      setState(() => _subtitleDisplayMode = VideoSubtitleDisplayMode.bilingual);
    }
    // 快捷设置可能已滚动到列表底部，改在文稿的固定区域展示进度与取消。
    if (_panel == _CinemaPanel.settings) {
      _selectSidebarTab(VimpoSidebarTab.transcript);
    }
    _onTranscribe?.call();
  }

  void _useEmbeddedCaption(String id) {
    _restoringEmbedded = id;
    _savePlaybackSubtitles(embeddedId: id);
    unawaited(_controller.selectEmbeddedSubtitleTrack(id));
  }

  // 仅在文稿变化时检查内容，长片播放时不必逐帧遍历上千条字幕。
  List<VideoSubtitleDisplayMode> _modesFor(TranscriptionResult? result) {
    _trackSource = subtitleSourceLabel(result);
    bool original = false;
    bool translated = false;
    for (final segment in result?.segments ?? const <Segment>[]) {
      original = original || segment.text.trim().isNotEmpty;
      translated = translated || (segment.translation?.trim().isNotEmpty ?? false);
      if (original && translated) break;
    }
    return [
      VideoSubtitleDisplayMode.off,
      if (original && translated) VideoSubtitleDisplayMode.bilingual,
      if (original) VideoSubtitleDisplayMode.original,
      if (translated) VideoSubtitleDisplayMode.translation,
    ];
  }

  VideoSubtitleDisplayMode get _documentMode {
    if (_subtitleModes.contains(_subtitleDisplayMode)) return _subtitleDisplayMode;
    return _subtitleModes.last;
  }

  VideoSubtitleDisplayMode get _overlayMode =>
      _controller.selectedEmbeddedSubtitleTrackId == null
      ? _documentMode
      : VideoSubtitleDisplayMode.off;

  String get _captionLabel => _readingOriginal
      ? '画面仅原文'
      : _controller.selectedEmbeddedSubtitleTrackId != null
      ? '内嵌字幕'
      : switch (_documentMode) {
          VideoSubtitleDisplayMode.bilingual => '双语字幕',
          VideoSubtitleDisplayMode.original => '原文字幕',
          VideoSubtitleDisplayMode.translation => '纯译文',
          VideoSubtitleDisplayMode.off => '字幕关闭',
        };

  void _setSubtitleMode(VideoSubtitleDisplayMode mode) {
    if (_controller.selectedEmbeddedSubtitleTrackId != null) {
      unawaited(_controller.selectEmbeddedSubtitleTrack(null));
    }
    setState(() {
      _originalWhileReading = false;
      _subtitleDisplayMode = mode;
    });
    _savePlaybackSubtitles();
  }

  void _toggleSubtitleMode() {
    if (_readingOriginal) {
      _toggleReadingOriginal();
      return;
    }
    if (_controller.selectedEmbeddedSubtitleTrackId != null) {
      _setSubtitleMode(VideoSubtitleDisplayMode.off);
      _showOsd(CupertinoIcons.captions_bubble, '字幕关闭');
      return;
    }
    if (_subtitleModes.length == 1) {
      if (_mode == VimpoPlayerMode.cinema) {
        _selectQuickTab(_QuickTab.subtitles);
      } else {
        _selectSidebarTab(VimpoSidebarTab.transcript);
      }
      return;
    }
    final next = (_subtitleModes.indexOf(_documentMode) + 1) % _subtitleModes.length;
    _setSubtitleMode(_subtitleModes[next]);
    _showOsd(CupertinoIcons.captions_bubble, _captionLabel);
  }

  void _setSpeed(double rate) {
    unawaited(_controller.setRate(rate));
    _showOsd(CupertinoIcons.speedometer, cinemaRateLabel(rate));
  }

  void _adjustSpeed(int direction) {
    final current = _controller.rate;
    final next = direction > 0
        ? cinemaRates.where((rate) => rate > current).firstOrNull
        : cinemaRates.reversed.where((rate) => rate < current).firstOrNull;
    if (next != null) _setSpeed(next);
  }

  void _setVideoFit(BoxFit fit) => setState(() => _videoFit = fit);
  void _setAspectRatio(double? ratio) => setState(() => _aspectRatio = ratio);
  void _setRotation(int turns) => setState(() => _rotation = turns);

  bool get _hasPlaylist =>
      widget.onPlayItem != null && widget.playlist.isNotEmpty;

  void _onPlaybackCompleted() {
    if (!widget.queueAutoplay ||
        !_hasPlaylist ||
        widget.playlist.length < 2 ||
        _mode != VimpoPlayerMode.cinema ||
        _loopSentence != null ||
        _selectionPlayback != null ||
        _controller.seeking ||
        _controller.errorText != null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final index = _playlistIndex;
    if (index < 0) return;
    if (index == widget.playlist.length - 1) {
      _showOsd(CupertinoIcons.checkmark_circle, '播放列表已播完');
      return;
    }
    _openPlaylistIndex(index + 1);
  }

  int get _playlistIndex => widget.playlist.indexWhere(
    (item) => _itemDirectory != null
        ? item.itemDirectory == _itemDirectory
        : item.itemDirectory == null && item.mediaPath == _controller.filePath,
  );

  void _openPlaylistIndex(int index) {
    if (_controller.busy || index < 0 || index >= widget.playlist.length) {
      return;
    }
    _closePanel(restoreMini: index == _playlistIndex);
    if (index != _playlistIndex) {
      widget.onPlayItem?.call(widget.playlist[index]);
    }
  }

  void _closePanel({bool restoreMini = true}) {
    if (_panel == null) return;
    final returnToMini = _miniTranscript && restoreMini && _audioWindow;
    _miniTranscript = false;
    final closePlaylist = _mini && _panel == _CinemaPanel.playlist;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _panel = null;
      _expandedReader = false;
      _readingAway = false;
      _oscHovered = false;
    });
    // AppKit 调整窗口时会同步等候新画面。先 setState 请求重绘，再改高度。
    if (closePlaylist) {
      unawaited(_window.invokeMethod<bool>('setMiniPlaylist', 0));
    }
    if (returnToMini) unawaited(_setMini(true, forTranscript: true));
    _revealOsc();
  }

  void _setReaderExpanded(bool expanded, {bool timing = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _activeTab = VimpoSidebarTab.transcript;
      _expandedReader = expanded;
      _lastActive = null;
      if (timing) _showSubtitleTiming = true;
      if (!expanded) {
        _transcriptSearch.clear();
        _refreshMatches();
        _showSubtitleTiming = false;
      }
    });
  }

  void _toggleReaderDock() {
    setState(() => _dockReader = !_dockReader);
    unawaited(_saveReaderPreferences());
  }

  Future<void> _hydrateReaderPreferences() async {
    final load = widget.session?.loadReaderPreferences;
    if (load == null) return;
    try {
      final prefs = await load();
      if (!mounted || prefs == null || _readerModified) return;
      setState(() {
        _readerWidth = prefs.width;
        _dockReader = prefs.docked;
        _previousCustomStyle = prefs.customStyle;
      });
    } on Object {
      // 无法读取阅读偏好时仍能正常播放。
    }
  }

  Future<void> _saveReaderPreferences() async {
    _readerModified = true;
    try {
      await widget.session?.saveReaderPreferences?.call((
        width: _readerWidth,
        docked: _dockReader,
        customStyle: _previousCustomStyle,
      ));
    } on Object {
      // 保留当前窗口的布局，不因偏好写入失败打断播放。
    }
  }

  void _applyPreset(SubtitlePreset preset) {
    if (_subtitleStyle.matchingPreset == null) {
      _previousCustomStyle = _sharedStyle;
      unawaited(_saveReaderPreferences());
    }
    _updateSubtitleStyle(
      preset.style.copyWith(bilingualOrder: _subtitleStyle.bilingualOrder),
    );
  }

  void _togglePanel(_CinemaPanel panel) {
    if (_panel == panel) {
      _closePanel();
    } else {
      if (_mini && panel != _CinemaPanel.playlist) {
        unawaited(
          _setMini(false, forTranscript: panel == _CinemaPanel.transcript),
        );
      }
      setState(() {
        _panel = panel;
        _expandedReader = false;
        _lastActive = null;
        _previewingProgress = false;
      });
      // 和收起列表一样，须先安排下一帧，再通知 AppKit。
      if (_mini && panel == _CinemaPanel.playlist) {
        unawaited(
          _window.invokeMethod<bool>('setMiniPlaylist', widget.playlist.length),
        );
      }
      _revealOsc();
    }
  }

  void _selectQuickTab(_QuickTab tab) {
    if (_mini) unawaited(_setMini(false));
    setState(() {
      _quickTab = tab;
      _panel = _CinemaPanel.settings;
    });
  }

  void _selectSidebarTab(VimpoSidebarTab tab) {
    if (_mini) {
      unawaited(
        _setMini(false, forTranscript: tab == VimpoSidebarTab.transcript),
      );
    }
    setState(() {
      _activeTab = tab;
      _expandedReader = true;
      _lastActive = null;
      if (_mode == VimpoPlayerMode.cinema) _panel = _CinemaPanel.transcript;
    });
  }

  void _switchMode(VimpoPlayerMode mode) {
    _controller.setFrameReview(mode == VimpoPlayerMode.studio);
    _miniTranscript = false;
    if (_mini) unawaited(_setMini(false));
    if (_picture != 'off') unawaited(_window.invokeMethod<void>('stopPicture'));
    setState(() {
      _previewingProgress = false;
      _panel = null;
      _mode = mode;
      _oscHovered = false;
      _lastActive = null;
    });
    _revealOsc();
  }

  /// 读取持久化的字幕样式并覆盖初值；读不到就保持现状，不打断播放。
  Future<void> _hydrateSubtitleStyle() async {
    final Future<SubtitleStyle> Function()? loader = _loadSubtitleStyle;
    if (loader == null) return;
    try {
      final SubtitleStyle style = await loader();
      if (!mounted) return;
      _globalOrder = style.bilingualOrder;
      final pref = _appliedPreferences;
      setState(
        () => _subtitleStyle = pref == null
            ? style
            : style.copyWith(bilingualOrder: _orderFor(pref)),
      );
    } on Object {
      // 设置读失败不影响播放，用已有样式继续。
    }
  }

  /// 更新字幕样式并防抖落盘（拖滑杆时不会每一帧都写设置）。
  void _updateSubtitleStyle(SubtitleStyle next) {
    if (next == _subtitleStyle) return;
    final orderChanged = _subtitleStyle.bilingualOrder != next.bilingualOrder;
    setState(() => _subtitleStyle = next);
    if (orderChanged) {
      _savePlaybackSubtitles(
        embeddedId: _controller.selectedEmbeddedSubtitleTrackId,
      );
    }
    final ValueChanged<SubtitleStyle>? save = _onSubtitleStyleChanged;
    if (save == null) return;
    _styleSaveDebounce?.cancel();
    _styleSaveDebounce = Timer(const Duration(milliseconds: 400), () {
      save(_sharedStyle);
    });
  }

  /// 打开多轨剪辑页。剪辑不再占播放器的一个模式，改从工作室的工具栏
  /// 进入；推一个自带返回栏的路由，播放器本体留在下面。
  void _openMultiTrackEditor({LibraryClip? saved, bool insert = false}) {
    final editor = _editor;
    if (editor == null || ModalRoute.of(context)?.isCurrent != true) return;
    final path = _controller.isRemote ? null : _controller.filePath;
    final selection = _clipMarker.toClip();
    final candidates = <TimelineClip>[];
    if (path != null && path.isNotEmpty) {
      void add(LibraryClip clip, String id, [String? name]) {
        if (clip.start.isNegative || clip.end <= clip.start) return;
        final item = TimelineClip.fromLibraryClip(
          id: id,
          sourcePath: path,
          clip: clip,
          frameRate: _controller.frameRate,
          aspectRatio: _controller.displayAspectRatio,
        );
        candidates.add(
          item.copyWith(
            label: clip.label?.trim().isNotEmpty == true
                ? clip.label!.trim()
                : name == null
                ? p.basenameWithoutExtension(path)
                : '${p.basenameWithoutExtension(path)} · $name',
          ),
        );
      }

      if (selection != null) {
        add(selection, 'selection');
      }
      for (var i = _clips.length - 1; i >= 0; i--) {
        add(_clips[i], 'saved-$i', '片段 ${i + 1}');
        if (identical(_clips[i], saved) &&
            candidates.lastOrNull?.id == 'saved-$i') {
          candidates.insert(0, candidates.removeLast());
        }
      }
    }
    _stopPreview(pause: _controller.playing);
    showTimelineEditor(
      context,
      EditorPage(
        controller: editor,
        currentMedia: path,
        currentDuration: _controller.duration,
        currentFrameRate: _controller.frameRate,
        currentAspectRatio: _controller.displayAspectRatio,
        sourceClips: candidates,
        promptInsert: insert,
        pickProjectFile:
            widget.session?.pickEditorProjectFile ??
            widget.pickEditorProjectFile,
        pickSubtitleFile:
            widget.session?.pickEditorSubtitleFile ??
            widget.pickEditorSubtitleFile,
        pickSourceFile: _pickEditorSourceFile,
        pickExportPath: _pickEditorExportPath,
        watermark: _watermark,
        watermarkFontFile: _watermarkFontFile,
      ),
    );
  }

  void _handleMenuCommand(Object? action) {
    if (_controller.filePath == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final cinema = _mode == VimpoPlayerMode.cinema;
    if (action == 'toggleControls') {
      if (cinema) _toggleControls();
      return;
    }
    _revealOsc();
    switch (action) {
      case 'resetControls':
        if (cinema) _resetControls();
      case 'picture':
        unawaited(_togglePicture());
      case 'pin':
        unawaited(_togglePin());
      case 'pinPlaying':
        unawaited(_togglePin(whilePlaying: true));
      case 'play':
        _playPause();
      case 'previousItem':
      case 'nextItem':
        if (_hasPlaylist && !_isTextFieldFocused()) {
          _openPlaylistIndex(_playlistIndex + (action == 'nextItem' ? 1 : -1));
        }
      case 'saveClip':
        if (!_isTextFieldFocused()) _saveClipFromMarker();
      case 'back':
        _seekBy(-5);
      case 'forward':
        _seekBy(5);
      case 'jump':
        unawaited(_jumpToTime());
      case 'previousFrame':
        _stepFrame(-1);
      case 'nextFrame':
        _stepFrame(1);
      case 'slower':
        _adjustSpeed(-1);
      case 'normal':
        _setSpeed(1);
      case 'faster':
        _adjustSpeed(1);
      case 'mute':
        _toggleMute();
      case 'playlist':
        if (!cinema) _switchMode(VimpoPlayerMode.cinema);
        _togglePanel(_CinemaPanel.playlist);
      case 'options':
      case 'captions':
        if (!cinema) _switchMode(VimpoPlayerMode.cinema);
        _selectQuickTab(
          action == 'captions' ? _QuickTab.subtitles : _QuickTab.video,
        );
      case 'mode':
        _switchMode(cinema ? VimpoPlayerMode.studio : VimpoPlayerMode.cinema);
      case 'fullscreen':
        unawaited(_toggleFullscreen());
      case 'fitVideo':
        _fitVideo(requested: true);
      case 'findTranscript':
        _focusTranscriptSearch();
      case 'previousMatch':
      case 'nextMatch':
        if (_searchFocus.hasFocus) {
          _moveMatch(action == 'previousMatch' ? -1 : 1);
        }
      case 'transcript':
      case 'style':
        if (!cinema) _sidebarOpen = true;
        _selectSidebarTab(
          action == 'style'
              ? VimpoSidebarTab.style
              : VimpoSidebarTab.transcript,
        );
      case 'display':
        _toggleSubtitleMode();
      case 'import':
        _onImportSubtitle?.call();
      case 'export':
        _onExport?.call();
    }
  }

  void _scheduleWindowFit() {
    if (!_nativeWindow ||
        _isFullscreen ||
        _picture != 'off' ||
        _mini ||
        !_needsWindowFit ||
        _rateMenu.isOpen ||
        _windowFitTimer != null ||
        _controller.busy ||
        (!_audioWindow && _controller.displayAspectRatio == null)) {
      return;
    }
    // 换片时 mpv 会先回报上一个解码尺寸，再补发新文件的旋转信息。
    // 合并这一小段内的通知，只按最新的画面尺寸调整一次。
    _windowFitTimer = Timer(const Duration(milliseconds: 150), () {
      _windowFitTimer = null;
      // 刚从片库打开就点倍速时，窗口尺寸变化会关闭 MenuAnchor。
      // 保留这一次适配请求，菜单收起后再按最新视频尺寸执行。
      if (mounted && _needsWindowFit && !_rateMenu.isOpen) _fitVideo();
    });
  }

  void _fitVideo({bool requested = false}) {
    if (!_nativeWindow || _controller.busy || _mini || _picture != 'off') {
      return;
    }
    final ratio = _aspectRatio ?? _controller.displayAspectRatio;
    if (!_audioWindow && ratio == null) return;
    _windowFitTimer?.cancel();
    _windowFitTimer = null;
    _needsWindowFit = false;
    if (_isFullscreen || (!requested && _mode != VimpoPlayerMode.cinema)) {
      return;
    }
    if (_audioWindow) {
      unawaited(_window.invokeMethod<bool>('fitAudio'));
    } else if (ratio != null) {
      unawaited(
        _window.invokeMethod<bool>('fitVideo', {
          'ratio': _rotation.isOdd ? 1 / ratio : ratio,
          'requested': requested,
        }),
      );
    }
  }

  // 系统按速率自行推进进度。只在状态变化、跳转或时钟漂移时更新，
  // 不把解码器每一次位置通知都发给 macOS。
  void _syncNativePlayback() {
    if (!_nativeWindow) return;
    final video = _controller;
    final path = video.filePath;
    if (path == null || video.busy) return;
    if (_mini && !_audioWindow) unawaited(_setMini(false));
    // 主窗口被最小化时 Flutter 可能不再绘制，仍由播放时钟驱动画中画字幕。
    if (_picture != 'off') _syncPictureCaption(_currentSubtitle);
    _scheduleWindowFit();
    final state = (
      path,
      video.playing,
      video.duration,
      video.rate,
      video.seeking,
      video.textureId,
      _audioWindow,
      widget.playlist,
      _itemDirectory,
      _hasPlaylist,
    );
    final expected =
        _systemPosition +
        (video.playing ? _systemClock.elapsed * video.rate : Duration.zero);
    if (_systemPlayback == state &&
        (video.position - expected).abs() <=
            (video.playing ? const Duration(seconds: 1) : Duration.zero)) {
      return;
    }
    _systemPlayback = state;
    _systemClock
      ..reset()
      ..start();
    _systemPosition = video.position;
    final index = _hasPlaylist ? _playlistIndex : -1;
    final title = video.isRemote ? Uri.tryParse(path)?.host : p.basename(path);
    unawaited(
      _window.invokeMethod<void>('nowPlaying', {
        'title': title == null || title.isEmpty ? 'VoiceSmallASR' : title,
        'audio': _audioWindow,
        'texture': video.textureId,
        'playing': video.playing,
        'rate': video.rate,
        'position': video.position.inMilliseconds / 1000,
        'duration': video.duration.inMilliseconds / 1000,
        'previous': index > 0,
        'next': index >= 0 && index + 1 < widget.playlist.length,
      }),
    );
  }

  Future<void> _handleRemoteCommand(Object? message) async {
    if (message is! Map || _controller.filePath == null || _controller.busy) {
      return;
    }
    final action = message['action'];
    switch (action) {
      case 'play':
      case 'pause':
      case 'toggle':
        if (action == 'toggle' || (action == 'play') != _controller.playing) {
          _playPause();
        }
      case 'previousItem':
      case 'nextItem':
        if (_hasPlaylist &&
            _playlistIndex >= 0 &&
            ModalRoute.isCurrentOf(context) == true) {
          _openPlaylistIndex(_playlistIndex + (action == 'nextItem' ? 1 : -1));
        }
      case 'back':
      case 'forward':
      case 'seek':
        final seconds = message['seconds'];
        if (seconds is! num || !seconds.isFinite) return;
        final time = Duration(milliseconds: (seconds * 1000).round());
        await _controller.seek(
          action == 'seek' ? time : _controller.position + time,
        );
    }
    _revealOsc();
  }

  /// macOS 由原生窗口回报真实全屏状态，系统绿灯和菜单操作也能同步。
  Future<void> _connectWindow() async {
    try {
      final state = await _window.invokeMethod<bool>('isFullscreen');
      if (!mounted || state == null) return;
      _window.setMethodCallHandler((call) async {
        if (!mounted) return;
        if (call.method == 'command') {
          _handleMenuCommand(call.arguments);
        } else if (call.method == 'remoteCommand') {
          await _handleRemoteCommand(call.arguments);
        } else if (call.method == 'pictureChanged') {
          _onPictureChanged(call.arguments);
        } else if (call.method == 'fullscreenFailed') {
          _showOsd(
            CupertinoIcons.exclamationmark_circle,
            call.arguments == 'enter'
                ? context.ui('未能进入全屏')
                : context.ui('未能退出全屏'),
          );
        } else if (call.method == 'fullscreenChanged') {
          setState(() => _isFullscreen = call.arguments == true);
          if (_miniAfterFullscreen) {
            _miniAfterFullscreen = false;
            if (!_isFullscreen && _audioWindow) unawaited(_setMini(true));
          }
          if (!_isFullscreen) _scheduleWindowFit();
          _revealOsc();
        }
      });
      setState(() {
        _nativeWindow = true;
        _isFullscreen = state;
      });
      unawaited(
        _window.invokeMethod<void>(
          'playerActive',
          _controller.filePath != null,
        ),
      );
      _syncSearchShortcuts();
      _tryAutoFullscreen();
      _syncNativePlayback();
    } on MissingPluginException {
      // 组件测试和未注册窗口通道的宿主继续使用 VideoSurface 返回的开关。
    }
  }

  Future<void> _togglePin({bool whilePlaying = false}) async {
    if (!_nativeWindow || _controller.filePath == null || _isFullscreen) return;
    if (_mini) {
      final pinned = await _window.invokeMethod<bool>(
        'setPinned',
        !_miniPinned,
      );
      if (mounted && pinned != null) setState(() => _miniPinned = pinned);
      return;
    }
    final requested = whilePlaying ? 'playing' : 'always';
    final mode = await _window.invokeMethod<String>(
      'setPinMode',
      _pinMode == requested ? 'off' : requested,
    );
    if (!mounted || mode == null) return;
    setState(() => _pinMode = mode);
    _showOsd(CupertinoIcons.pin, switch (mode) {
      'playing' => '仅播放时置顶',
      'always' => _picture == 'off' ? '窗口已置顶' : '退出$_pictureName后置顶',
      _ => '已取消置顶',
    });
  }

  String get _pictureName => _picture == 'floating' ? '视频小窗' : '画中画';

  String get _pictureLabel => _audioWindow
      ? '音频迷你播放器'
      : switch (_picture) {
          'starting' => '取消进入画中画',
          'active' || 'floating' => '退出$_pictureName',
          _ => '进入画中画',
        };

  Future<void> _togglePicture() async {
    if (!_nativeWindow || _controller.filePath == null || _controller.busy) {
      return;
    }
    if (_mini) return _setMini(false);
    if (_picture != 'off') {
      await _window.invokeMethod<void>('stopPicture');
      return;
    }
    if (_mode != VimpoPlayerMode.cinema) _switchMode(VimpoPlayerMode.cinema);
    if (_audioWindow) {
      if (_isFullscreen) {
        _miniAfterFullscreen = true;
        await _toggleFullscreen();
      } else {
        await _setMini(true);
      }
      return;
    }
    final id = _controller.textureId;
    if (id == null) {
      _showOsd(CupertinoIcons.rectangle_on_rectangle, '等待视频画面就绪');
      return;
    }
    _syncNativePlayback();
    _pictureCaption = _captionForPicture(_currentSubtitle);
    setState(() => _picture = 'starting');
    final started = await _window.invokeMethod<bool>('startPicture', {
      'texture': id,
      'caption': _pictureCaption,
    });
    if (mounted && started != true) _onPictureChanged('unavailable');
  }

  Segment? get _currentSubtitle => activeSegment(
    _result?.segments ?? const <Segment>[],
    _controller.position - _subtitleOffset,
  );

  String _captionForPicture(Segment? current) =>
      _controller.embeddedSubtitleText ??
      (current == null
          ? ''
          : subtitleTextForSegment(
              current,
              _overlayMode,
              order: _subtitleStyle.bilingualOrder,
            ));

  void _syncPictureCaption(Segment? current) {
    final text = _captionForPicture(current);
    if (_pictureCaption == text) return;
    _pictureCaption = text;
    unawaited(_window.invokeMethod<void>('pictureCaption', text));
  }

  void _onPictureChanged(Object? state) {
    setState(() {
      _picture = switch (state) {
        'active' => 'active',
        'floating' => 'floating',
        _ => 'off',
      };
    });
    if (_picture == 'off') _scheduleWindowFit();
    if (state == 'floating') {
      _showOsd(CupertinoIcons.rectangle_on_rectangle, '系统画中画未响应，已打开视频小窗');
    } else if (state == 'unavailable') {
      _showOsd(CupertinoIcons.rectangle_on_rectangle, '当前画面无法使用画中画，可选择窗口置顶');
    }
    _revealOsc();
  }

  Future<void> _setMini(bool enabled, {bool forTranscript = false}) async {
    if (enabled == _mini) return;
    if (enabled || _panel == _CinemaPanel.playlist) {
      _closePanel(restoreMini: false);
    }
    // T 和 Esc 可以在同一帧连续到达。仅让最后一次原生切换的回执更新界面。
    final request = ++_miniRequest;
    _miniTranscript = !enabled && forTranscript;
    setState(() => _mini = enabled);
    final active = await _window.invokeMethod<bool>(
      forTranscript ? 'setMiniForTranscript' : 'setMini',
      enabled,
    );
    if (!mounted || request != _miniRequest) return;
    if (_mini != (active == true)) setState(() => _mini = active == true);
    if (mounted && _mini && !_audioWindow) await _setMini(false);
    if (mounted && !_mini) _scheduleWindowFit();
  }

  Future<void> _toggleFullscreen() async {
    if (Platform.isAndroid) {
      // 不另开只含视频纹理的页面，保留字幕、控制栏和系统返回的层级。
      setState(() => _isFullscreen = !_isFullscreen);
      try {
        await _window.invokeMethod<void>('setFullscreen', _isFullscreen);
      } on PlatformException {
        if (mounted) setState(() => _isFullscreen = !_isFullscreen);
      }
      return;
    }
    if (_nativeWindow) {
      _miniTranscript = false;
      if (_mini) await _setMini(false);
      await _window.invokeMethod<void>('toggleFullscreen');
      return;
    }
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
    _windowFitTimer?.cancel();
    _windowFitTimer = null;
    if (_mini || _picture != 'off') {
      _needsWindowFit = path != null;
      return;
    }
    // 全屏里换片也要通知外层记录新路径，等普通窗口可见后再按新媒体适配。
    final alreadyFullscreen = _isFullscreen;
    _needsWindowFit = path != null && alreadyFullscreen;
    final Future<bool> Function(String mediaPath)? decide =
        _shouldFullscreenOnOpen;
    if (path == null) return;
    if (_audioWindow || decide == null) {
      _needsWindowFit = true;
      return;
    }
    unawaited(() async {
      bool enter;
      try {
        enter = await decide(path);
      } on Object {
        enter = false;
      }
      if (!mounted || _controller.filePath != path ||
          alreadyFullscreen || _isFullscreen) {
        return;
      }
      if (!enter) {
        _needsWindowFit = true;
        _scheduleWindowFit();
        return;
      }
      _pendingAutoFullscreenPath = path;
      _tryAutoFullscreen();
    }());
  }

  /// 句柄与决定都齐了才真的切；句柄是在 build 里回传的，推到下一帧再切。
  void _tryAutoFullscreen() {
    final String? path = _pendingAutoFullscreenPath;
    if (path == null ||
        _isFullscreen ||
        (!_nativeWindow && _fullscreenToggle == null)) {
      return;
    }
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
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final key = event.logicalKey;
    final command =
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;
    if (ModalRoute.of(context)?.isCurrent == true) {
      // 组合键也可能由 Flutter 直接收到，避免把系统全屏键当成文稿查找。
      if (_nativeWindow &&
          key == LogicalKeyboardKey.keyF &&
          HardwareKeyboard.instance.isMetaPressed &&
          HardwareKeyboard.instance.isControlPressed &&
          !shift &&
          !HardwareKeyboard.instance.isAltPressed) {
        if (isDown) unawaited(_toggleFullscreen());
        return true;
      }
      if (command &&
          !shift &&
          key == LogicalKeyboardKey.keyF &&
          (_searchFocus.hasFocus || !_isTextFieldFocused())) {
        if (isDown) _focusTranscriptSearch();
        return true;
      }
      if (_searchFocus.hasFocus) {
        if (_searchComposing) return false;
        final enter =
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter;
        // 编辑搜索词时方向键留给输入框，只有明确的查找命令才定位影片。
        if ((!command && enter) || (command && key == LogicalKeyboardKey.keyG)) {
          if (isDown) _moveMatch(shift ? -1 : 1);
          return true;
        }
        if (key == LogicalKeyboardKey.escape) {
          if (isDown) _searchFocus.unfocus();
          return true;
        }
        return false;
      }
    }
    // 输入框和上层路由保留自己的按键。
    if (!_isFullscreen || _nativeWindow) {
      if (_isTextFieldFocused()) {
        if (isDown &&
            event.logicalKey == LogicalKeyboardKey.escape &&
            _panel != null &&
            ModalRoute.of(context)?.isCurrent == true) {
          FocusManager.instance.primaryFocus?.unfocus();
          return true;
        }
        return false;
      }
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return false;
    }

    final VideoPlaybackController controller = _controller;
    if (command) {
      if (!isDown) return false;
      if (_nativeWindow && shift && key == LogicalKeyboardKey.keyP) {
        unawaited(_togglePicture());
      } else if (_nativeWindow && shift && key == LogicalKeyboardKey.keyT) {
        unawaited(_togglePin());
      } else if (key == LogicalKeyboardKey.keyO &&
          shift &&
          _onOpenNetworkStream != null) {
        unawaited(_openNetworkStream());
      } else if (key == LogicalKeyboardKey.keyO &&
          !shift &&
          _onOpenLocalFile != null) {
        _onOpenLocalFile!();
      } else if (_mode == VimpoPlayerMode.studio &&
          key == LogicalKeyboardKey.keyZ) {
        final change = shift ? _onRedoTiming : _onUndoTiming;
        if (change == null) return false;
        change();
      } else if (key == LogicalKeyboardKey.keyB) {
        _saveClipFromMarker();
      } else if (key == LogicalKeyboardKey.keyJ &&
          controller.duration > Duration.zero) {
        unawaited(_jumpToTime());
      } else if (key == LogicalKeyboardKey.comma && _onSettings != null) {
        _onSettings!();
      } else if (key == LogicalKeyboardKey.arrowRight && _hasPlaylist) {
        _openPlaylistIndex(_playlistIndex + 1);
      } else if (key == LogicalKeyboardKey.arrowLeft && _hasPlaylist) {
        _openPlaylistIndex(_playlistIndex - 1);
      } else {
        return false;
      }
      return true;
    }
    if (HardwareKeyboard.instance.isAltPressed) {
      if ((key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight) &&
          (_result?.isEmpty == false)) {
        if (isDown) _stepSentence(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        return true;
      }
      return false;
    }
    // Tab 仍交给 Flutter 遍历焦点。鼠标移动或恢复播放时再启动淡出计时。
    if (key == LogicalKeyboardKey.tab &&
        _mode == VimpoPlayerMode.cinema &&
        !_mini &&
        controller.filePath != null) {
      _revealOsc(keepVisible: true);
      return false;
    }
    if (_mode == VimpoPlayerMode.cinema &&
        (_result?.isEmpty == false) &&
        _controller.selectedEmbeddedSubtitleTrackId == null &&
        (key == LogicalKeyboardKey.keyZ ||
            key == LogicalKeyboardKey.keyX ||
            key == LogicalKeyboardKey.keyC)) {
      final delta = key == LogicalKeyboardKey.keyZ
          ? -100
          : key == LogicalKeyboardKey.keyX
          ? 100
          : 0;
      _adjustSubtitleOffset(delta);
      _showOsd(
        CupertinoIcons.clock,
        delta == 0 ? '字幕偏移已复位' : '字幕$_offsetLabel',
      );
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      // 一次按下只退一层，长按的重复事件不能继续关闭窗口或退出全屏。
      return !isDown || _dismissPlayerLayer();
    }
    if (controller.filePath == null) return false;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      _seekBy(
        (key == LogicalKeyboardKey.arrowRight ? 1 : -1) * (shift ? 30 : 5),
      );
      return true;
    }
    if (key == LogicalKeyboardKey.keyJ || key == LogicalKeyboardKey.keyL) {
      _seekBy(key == LogicalKeyboardKey.keyJ ? -10 : 10);
      return true;
    }
    if (key == LogicalKeyboardKey.bracketLeft) {
      _stepFrame(-1);
      return true;
    }
    if (key == LogicalKeyboardKey.bracketRight) {
      _stepFrame(1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(controller.adjustVolume(5));
      _showOsd(
        CupertinoIcons.speaker_2_fill,
        '音量 ${controller.volume.round()}%',
      );
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(controller.adjustVolume(-5));
      _showOsd(
        controller.volume <= 0
            ? CupertinoIcons.speaker_slash_fill
            : CupertinoIcons.speaker_1_fill,
        controller.volume <= 0 ? '静音' : '音量 ${controller.volume.round()}%',
      );
      return true;
    }
    // 以下按键只在按下时响应一次，长按连发会疯狂切换状态。
    if (!isDown) return false;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _playPause();
      return true;
    }
    if (_mode == VimpoPlayerMode.studio &&
        _studioTimeline.currentState != null) {
      final timeline = _studioTimeline.currentState!;
      // macOS 辅助键盘可能只传来大写字符，没有独立的 Shift 按下事件。
      // 大写锁定下的普通 I 仍只标记入点。
      final uppercaseI =
          Platform.isMacOS &&
          event.character == 'I' &&
          !HardwareKeyboard.instance.lockModesEnabled.contains(
            KeyboardLockMode.capsLock,
          );
      if (key == LogicalKeyboardKey.keyI && (shift || uppercaseI)) {
        timeline.selectFrame();
        return true;
      }
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        timeline.zoom(true);
        return true;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        timeline.zoom(false);
        return true;
      }
      if (key == LogicalKeyboardKey.keyZ && _clipMarker.hasFullRange) {
        timeline.fitSelection();
        return true;
      }
      if (key == LogicalKeyboardKey.keyN) {
        timeline.toggleSnap();
        return true;
      }
    }
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
      return true;
    }
    if (_mode == VimpoPlayerMode.studio &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        (_clipMarker.hasFullRange ||
            _selectionPlayback == _SelectionPlayback.once)) {
      _previewOnce();
      return true;
    }
    if (key == LogicalKeyboardKey.keyB && _clipMarker.hasFullRange) {
      unawaited(_playSelection(_SelectionPlayback.loop));
      return true;
    }
    if (key == LogicalKeyboardKey.keyV) {
      _toggleSubtitleMode();
      return true;
    }
    if (_mode == VimpoPlayerMode.cinema) {
      if (key == LogicalKeyboardKey.keyH &&
          !_mini &&
          (_slimControls || !controller.playing)) {
        _toggleControls();
        return true;
      }
      if (key == LogicalKeyboardKey.keyS) {
        _togglePanel(_CinemaPanel.settings);
        return true;
      }
      if (key == LogicalKeyboardKey.keyP && _hasPlaylist) {
        _togglePanel(_CinemaPanel.playlist);
        return true;
      }
      if (key == LogicalKeyboardKey.keyT) {
        _togglePanel(_CinemaPanel.transcript);
        return true;
      }
    }
    if (key == LogicalKeyboardKey.keyI) {
      _setClipInPoint();
      return true;
    }
    if (key == LogicalKeyboardKey.keyO) {
      _setClipOutPoint();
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
    return false;
  }

  void _copyAllTranscript() {
    final List<Segment> segments = _result?.segments ?? const <Segment>[];
    final String fullText = segments
        .map(
          (s) => subtitleTextForSegment(
            s,
            VideoSubtitleDisplayMode.bilingual,
            order: _effectiveSubtitleStyle.bilingualOrder,
          ),
        )
        .join('\n\n');
    unawaited(Clipboard.setData(ClipboardData(text: fullText)));
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已复制完整字幕文稿到剪贴板')));
  }

  // 系统返回和 Esc 共用逐层退出逻辑，不让返回手势直接结束 Activity。
  bool _dismissPlayerLayer() {
    if (_rateMenu.isOpen) {
      _rateMenu.close();
    } else if (_mode == VimpoPlayerMode.studio &&
        (_studioTimeline.currentState?.cancelEdit() ?? false)) {
      return true;
    } else if (!_miniTranscript &&
        _panel == _CinemaPanel.transcript &&
        _narrowReader &&
        _expandedReader) {
      _setReaderExpanded(false);
    } else if (_panel != null) {
      _closePanel();
    } else if (_mode == VimpoPlayerMode.studio &&
        !_lastSidebarWide &&
        _sidebarOpen) {
      setState(() => _sidebarOpen = false);
    } else if (_selectionPlayback != null || _loopSentence != null) {
      _stopPreview(pause: _selectionPlayback != null);
    } else if (_mini) {
      unawaited(_setMini(false));
    } else if (_controlsHidden && _slimControls) {
      _revealOsc();
    } else if (_isFullscreen) {
      unawaited(_toggleFullscreen());
    } else if (_browsingControls && _controller.playing) {
      _revealOsc();
    } else {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final append = _panel == _CinemaPanel.playlist
        ? widget.onAppendFiles
        : null;
    // 顶栏与时间轴按钮取得焦点后，空格仍只交给播放器处理；
    // 避免同时触发 Material 的 ActivateIntent，回车仍可激活按钮。
    final player = Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        if (_controller.filePath != null)
          const SingleActivator(LogicalKeyboardKey.space):
              const DoNothingAndStopPropagationIntent(),
      },
      child: widget.onDropFiles == null
          ? _buildPlayer()
          : DropTarget(
              onDragEntered: (_) => setState(() => _dropping = true),
              onDragExited: (_) => setState(() => _dropping = false),
              onDragDone: (event) {
                setState(() => _dropping = false);
                (append ?? widget.onDropFiles!)(
                  event.files.map((file) => file.path).toList(),
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildPlayer(),
                  if (_dropping)
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black54,
                        child: Center(
                          child: CinemaMaterial(
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: Text(
                                append == null ? '松开以播放媒体或载入字幕' : '松开以追加到播放列表',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
    if (!Platform.isAndroid || _onBack == null) return player;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_dismissPlayerLayer()) _onBack?.call();
      },
      child: player,
    );
  }

  // 只在影院控件状态改变时同步 AppKit，不跟随每次播放进度通知。
  void _syncNativeControls() {
    if (!_nativeWindow || _controller.filePath == null) return;
    final active =
        _mode == VimpoPlayerMode.cinema &&
        _slimControls &&
        !_mini &&
        _picture == 'off' &&
        !_controller.networkFailed &&
        ModalRoute.isCurrentOf(context) == true;
    final hidden = active && !_showOsc;
    final hideButtons = hidden && _panel == null && !_isFullscreen;
    final moved = active && _controlsAnchor != null;
    final next = (active, hidden, hideButtons, moved);
    if (_nativeControls == next) return;
    _nativeControls = next;
    unawaited(
      _window.invokeMethod<void>('playerControls', {
        'active': active,
        'hidden': hidden,
        'hideButtons': hideButtons,
        'moved': moved,
      }),
    );
  }

  Widget _buildPlayer() {
    _syncNativeControls();
    if (_mini) return _buildMiniPlayer();
    final current = _currentSubtitle;
    if (_picture != 'off') _syncPictureCaption(current);
    final cinema = _mode == VimpoPlayerMode.cinema;
    final empty = _controller.filePath == null && _result == null;
    return Scaffold(
      backgroundColor: cinema ? Colors.black : StudioColors.background,
      body: LayoutBuilder(
        builder: (context, box) {
          if (cinema) {
            return _buildCinemaSurface(current, box.biggest, empty: empty);
          }
          _syncSidebar(box.biggest);
          return Column(
            children: [
              _buildTopBar(),
              if (_controller.isRemote && !_controller.networkFailed)
                _streamNotice(),
              Expanded(child: _buildStudioSurface(current, empty: empty)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopBar({String? feedback, bool showLoop = false}) {
    final cinema = _mode == VimpoPlayerMode.cinema;
    final open = cinema ? _panel == _CinemaPanel.transcript : _sidebarOpen;
    final totalSec = _controller.duration.inMilliseconds / 1000;
    return VimpoPlayerTopBar(
      videoTitle: feedback ?? _videoTitle,
      onMenuVisibilityChanged: Platform.isAndroid && cinema
          ? (open) => _revealOsc(keepVisible: open)
          : null,
      titleAction: showLoop && feedback == null ? _loopAction() : null,
      mode: _mode,
      onModeChanged: _switchMode,
      sidebarOpen: open,
      onToggleSidebar: () {
        if (cinema) {
          _togglePanel(_CinemaPanel.transcript);
        } else {
          setState(() {
            _sidebarOpen = !_sidebarOpen;
            _sidebarAutoCollapsed = false;
            _lastActive = null;
          });
        }
      },
      fullscreen: _isFullscreen,
      totalSeconds: totalSec,
      segmentCount: _result?.length ?? 0,
      sourceLanguage: _sourceLanguage,
      targetLanguage: _targetLanguage,
      onBack: _onBack,
      favorite: widget.favorite,
      onFavorite: widget.onFavorite,
      onOpenLocalFile: _onOpenLocalFile,
      onOpenNetworkStream: _onOpenNetworkStream == null
          ? null
          : _openNetworkStream,
      onImportSubtitle: _onImportSubtitle,
      onEncodeHardSubtitles: _onEncodeHardSubtitles,
      onExport: _onExport,
      onSaveProject: _onSaveProject,
      recentProjects: _recentProjects,
      onOpenRecentProject: _onOpenRecentProject,
      onDiagnostics: _onDiagnostics,
      historyAvailable: _historyAvailable,
      onHistory: _onHistory,
      showMultiTrackEditor: _editor != null && !cinema,
      onOpenMultiTrackEditor: _openMultiTrackEditor,
      onSettings: _onSettings,
      onPin: _nativeWindow && cinema && !_isFullscreen ? _togglePin : null,
      onPinPlaying: _nativeWindow && cinema && !_isFullscreen
          ? () => _togglePin(whilePlaying: true)
          : null,
      pinned: _pinMode == 'always',
      pinPlaying: _pinMode == 'playing',
      onPicture: _nativeWindow && cinema ? _togglePicture : null,
      pictureLabel: _pictureLabel,
      pictureActive: _picture != 'off',
      onOpenPlaylist: cinema && _hasPlaylist
          ? () => _togglePanel(_CinemaPanel.playlist)
          : null,
      onJump: _controller.duration > Duration.zero ? _jumpToTime : null,
      onHideControls:
          cinema &&
              (_slimControls || !_controller.playing) &&
              _controller.filePath != null
          ? _toggleControls
          : null,
      onTranscribe: (_result?.length ?? 0) == 0 &&
              !_isTranscribing &&
              !_previewingProgress &&
              !open
          ? widget.modelProgressLabel != null
              ? widget.onModelSettings
              : _onTranscribe != null ? _startTranscription : null
          : null,
      modelProgressLabel: widget.modelProgressLabel,
      transcribing: _isTranscribing,
      modelReady: widget.modelReady,
      recognitionFailed: widget.session?.recognitionError != null,
      onShowProgress: () {
        _selectSidebarTab(VimpoSidebarTab.transcript);
        if (!cinema) {
          setState(() {
            _sidebarOpen = true;
            _sidebarAutoCollapsed = false;
          });
        }
      },
      progress: _progress,
      onShowInfo: () => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('影片信息', style: TextStyle(fontSize: 16)),
          content: SelectableText(
            '$_videoTitle\n时长  ${_formatSeconds(totalSec)}\n字幕  ${_result?.subtitleCount ?? '0 句'}\n文稿  $_currentLanguages\n下次翻译为$_targetLanguage',
            style: const TextStyle(fontSize: 13, height: 1.7),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyPlayer() => PlayerOpenView(
    cinema: true,
    onOpenLocal: _onOpenLocalFile,
    onOpenStream: _onOpenNetworkStream == null ? null : _openNetworkStream,
    onLibrary: _onBack,
    onModels: widget.onModelSettings,
    modelReady: widget.modelReady,
  );

  Widget _streamNotice() => Container(
    key: const Key('videoStreamNotice'),
    alignment: Alignment.centerLeft,
    color: StudioColors.chromePanel,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Text(
      context.ui('网络串流不支持抽帧、保存片段、字幕缓存和本地识别'),
      style: TextStyle(fontSize: 12, color: StudioColors.textSecondary),
    ),
  );

  Widget _loopBadge(double top) =>
      Positioned(left: 14, top: top, child: _loopAction());

  Widget _loopAction() => ActionChip(
    key: const Key('cinemaLoopAction'),
    avatar: const Icon(Icons.repeat_one_rounded, size: 16),
    label: Text(_loopSentence != null ? '单句循环 ×' : 'A–B 循环 ×'),
    onPressed: () => setState(() {
      _loopSentence = null;
      _selectionPlayback = null;
    }),
  );

  void _syncSidebar(Size size) {
    final isWide =
        size.width >= 700 && (!Platform.isMacOS || size.height >= 350);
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

  bool get _showOsc =>
      !_controlsHidden &&
      (!_controller.playing ||
          MediaQuery.accessibleNavigationOf(context) ||
          _oscVisible ||
          _oscHovered ||
          _rateMenu.isOpen ||
          _previewingProgress);

  void _updatePan(PointerPanZoomUpdateEvent event) {
    if (_controller.filePath == null ||
        _previewingProgress ||
        event.scale != 1) {
      return;
    }
    final Offset pan = event.pan;
    if (_panAxis == null && pan.distance < 6) return;
    _panAxis ??= pan.dx.abs() > pan.dy.abs() ? Axis.horizontal : Axis.vertical;
    _revealOsc();
    if (_panAxis == Axis.vertical) {
      _changeVolume(_panVolume - pan.dy / 3);
    } else if (_controller.duration > Duration.zero) {
      final int ms = (_panStart.inMilliseconds + pan.dx * 100).round().clamp(
        0,
        _controller.duration.inMilliseconds,
      );
      _panTarget = Duration(milliseconds: ms);
      _showOsd(CupertinoIcons.time, _formatSeconds(ms / 1000));
    }
  }

  void _changeVolume(double volume) {
    unawaited(_controller.setVolume(volume));
    _showOsd(
      CupertinoIcons.speaker_2_fill,
      '音量 ${_controller.volume.round()}%',
    );
  }

  void _setControlsHovered(bool hovered) {
    _oscHovered = hovered;
    if (!hovered && _controlsHidden) return;
    _revealOsc();
  }

  void _onStageHover(PointerHoverEvent event) {
    // 手动净屏后忽略指针微抖，移动鼠标、Tab 或再按 H 都能立即唤回。
    if (_controlsHidden && _slimControls) {
      _hiddenPointerTravel += event.delta;
      if (_hiddenPointerTravel.distance < 6 && event.localPosition.dy > 44) {
        return;
      }
    }
    _revealOsc();
  }

  void _resetControls() {
    _dragOffset = null;
    setState(() => _controlsAnchor = null);
  }

  bool get _slimControls => Platform.isMacOS && !_audioWindow;

  void _moveControls(Size size, Offset delta) {
    final reading = _panel == _CinemaPanel.transcript;
    final rect = CinemaControls.bounds(
      size,
      _controlsAnchor,
      reading: reading,
      slim: _slimControls,
    );
    final travel = CinemaControls.movement(
      size,
      reading: reading,
      slim: _slimControls,
    );
    final raw = (_dragOffset ?? rect.topLeft - const Offset(12, 48)) + delta;
    final point = Offset(
      raw.dx.clamp(0.0, travel.dx),
      raw.dy.clamp(0.0, travel.dy),
    );
    _dragOffset = point;
    setState(
      () => _controlsAnchor = Offset(
        (point.dx - travel.dx / 2).abs() < 10 ? .5 : point.dx / travel.dx,
        travel.dy == 0 ? 1 : point.dy / travel.dy,
      ),
    );
  }

  void _toggleTouchControls() {
    if (!_controller.playing) {
      _toggleControls();
    } else if (!_showOsc || MediaQuery.accessibleNavigationOf(context)) {
      _revealOsc();
    } else {
      _hideControls();
    }
  }

  Widget _stageGestures({required Size size, required Widget child}) {
    final video = _controller;
    if (Platform.isAndroid) {
      return AndroidPlaybackGestures(
        key: const Key('cinemaStage'),
        size: size,
        source: _panel != null || video.busy || video.networkFailed
            ? null
            : video.filePath,
        position: video.position,
        duration: video.duration,
        volume: video.volume,
        onTap: _panel != null ? _closePanel : _toggleTouchControls,
        onPlayPause: () {
          _revealOsc();
          _playPause();
        },
        onSeekBy: _seekBy,
        onSeek: (target) {
          _stopPreview();
          unawaited(video.seek(target));
        },
        onVolume: _changeVolume,
        child: child,
      );
    }
    return GestureDetector(
      key: const Key('cinemaStage'),
      behavior: HitTestBehavior.opaque,
      onPanStart:
          _nativeWindow &&
              !_isFullscreen &&
              _panel == null &&
              !video.isLocalAudioOnly
          ? (event) {
              if (event.kind == PointerDeviceKind.mouse) {
                unawaited(_window.invokeMethod<void>('dragWindow'));
              }
            }
          : null,
      onTap: _panel != null
          ? _closePanel
          : video.filePath == null
          ? null
          : () {
              _revealOsc();
              _playPause();
            },
      onDoubleTap: _panel != null || video.filePath == null
          ? null
          : _toggleFullscreen,
      onSecondaryTap: () => _togglePanel(_CinemaPanel.settings),
      child: child,
    );
  }

  Widget _buildCinemaSurface(
    Segment? current,
    Size size, {
    required bool empty,
  }) {
    final video = _controller;
    final reading = _panel == _CinemaPanel.transcript;
    final gap = (size.width * (reading ? .011 : .014)).clamp(8.0, 18.0);
    final innerWidth = math.max(0.0, size.width - gap * 2);
    // 留出回差，拖动窗口经过临界宽度时不反复切换文稿形态。
    final mobile = Platform.isAndroid;
    final narrow = mobile
        ? innerWidth < 566 || size.height > size.width
        : reading
        ? size.width < (_narrowReader ? 694 : 668) ||
              size.height > size.width * (_narrowReader ? 1.12 : 1.18)
        : innerWidth < 608 || size.height > size.width * 1.18;
    _narrowReader = reading && narrow;
    final previewReader =
        _narrowReader &&
        !_expandedReader &&
        !_showSubtitleTiming &&
        _matches == null &&
        _activeTab == VimpoSidebarTab.transcript &&
        video.filePath != null;
    final short = size.height < 406;
    final hasText = _result?.segments.isNotEmpty == true;
    final stacked = _panel != null && narrow;
    final bottomPanel = stacked && (previewReader || !short);
    final minWidth = math.min(mobile || reading ? 260.0 : 300.0, innerWidth);
    final maxWidth = stacked
        ? innerWidth
        : math.min(
            540.0,
            math.max(minWidth, innerWidth - (reading && !mobile ? 380 : 308)),
          );
    final preferred = (size.width * .305).clamp(262.0, 384.0);
    final width = stacked
        ? math.min(innerWidth, 540.0)
        : (mobile
                  ? (size.width * .43).clamp(260.0, 364.0)
                  : reading
                  ? _readerWidth ?? preferred
                  : 350.0)
              .clamp(minWidth, maxWidth);
    final panelWidth = _panel == null || stacked ? 0.0 : width + gap * 2;
    final docked =
        !stacked && _panel != null && (mobile || reading && _dockReader);
    final verticalGap = stacked ? gap : math.max(gap, (size.height - 860) / 2);
    final panelHeight = previewReader
        ? short
              ? 44.0
              : !hasText
              ? 52.0
              : size.height >= 700
              ? 202.0
              : 148.0
        : bottomPanel
        ? math.min(size.height * (mobile ? .5 : .62), size.height - 202)
        : size.height - verticalGap * 2;
    final reserved = bottomPanel ? panelHeight + gap : 0.0;
    final available = Size(
      math.max(0, size.width - panelWidth),
      math.max(0, size.height - reserved),
    );
    final hasRoom =
        (!stacked || bottomPanel) && (_panel == null || available.width >= 308);
    final show = (_showOsc || empty) && hasRoom;
    final controls = CinemaControls.bounds(
      available,
      _controlsAnchor,
      reading: reading,
      mobile: Platform.isAndroid,
      slim: _slimControls,
    );
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final loop =
        _loopSentence != null || _selectionPlayback == _SelectionPlayback.loop;
    final style = _effectiveSubtitleStyle;
    final hasControls =
        !empty &&
        !video.networkFailed &&
        hasRoom &&
        available.width >= 178 &&
        available.height >= 124;
    final audio = _audioWindow && hasRoom;
    final titleHeight = (show || audio) && available.height >= 172
        ? (Platform.isAndroid ? 52.0 : 44.0)
        : 0.0;

    // 画面位置只取决于原片几何和布局。上下句、悬停和浮条显隐均不移动视频。
    final ratio = _aspectRatio ?? video.displayAspectRatio;
    final viewportWidth = size.width - (docked ? panelWidth : 0);
    final fittedRatio =
        ratio != null && _videoFit == BoxFit.contain && !video.isLocalAudioOnly
        ? (_rotation.isOdd ? 1 / ratio : ratio)
        : null;
    // 手机上让画面避开整个底部面板。桌面只在竖片与文稿重叠时收缩。
    final inset =
        bottomPanel &&
            (mobile || reading && fittedRatio != null && fittedRatio < 1)
        ? reserved
        : 0.0;
    final letterbox = fittedRatio == null
        ? 0.0
        : math.max(0.0, size.height - inset - viewportWidth / fittedRatio);
    final center = letterbox / 2;
    // 按默认字号预留双语字幕和间距。窄屏下方有文稿时给五行长句留位。
    final captionSpace = bottomPanel
        ? 154.0
        : available.height <= 560
        ? 86.0
        : 102.0;
    final shift = (docked || (bottomPanel && (reading || mobile)))
        ? (reserved - inset + controls.height + captionSpace - center).clamp(
            0.0,
            letterbox * (short ? .38 : .31),
          )
        : 0.0;
    final align = center == 0 ? 0.0 : -shift / center;
    final alignment = switch (_rotation % 4) {
      1 => Alignment(align, 0),
      2 => Alignment(0, -align),
      3 => Alignment(-align, 0),
      _ => Alignment(0, align),
    };
    final pictureBottom = size.height - inset - center - shift;
    final mode = _readingOriginal && current?.text.trim().isNotEmpty == true
        ? VideoSubtitleDisplayMode.original
        : _overlayMode;
    final embeddedText = video.embeddedSubtitleText;
    final localCue = embeddedText == null ? current : null;
    final caption = _measureCaption(
      localCue,
      embeddedText,
      style,
      mode,
      available.width,
    );
    // 手机端仍由播放器自行排版，拖动时也为中英两行留出空间。
    final embedded = mobile && video.selectedEmbeddedSubtitleTrackId != null;
    final height = caption?.height ?? (embedded ? 72.0 : 0.0);
    final spacing = reading ? 7.0 : (available.height * .026).clamp(5.0, 16.0);
    final above = controls.top - titleHeight;
    final below = available.height - controls.bottom;
    final needed = height + spacing * 2;
    final drawBelow = switch (style.position) {
      // 音频还要放波形。无台词时不能把整条波形挤到控制栏下方的空隙。
      _ when audio => below > above,
      SubtitlePosition.bottom => below >= needed || below > above,
      SubtitlePosition.center => below > above,
      SubtitlePosition.top => above < needed && below > above,
    };
    // 音频播放时保持标题和波形位置稳定，控制栏淡出不挪动当前台词。
    final avoidBar = hasControls && (show || audio || _controlsFading);
    // Mac 视频先固定字幕，其他布局仍在同侧预留预览高度。
    final freeAbove = above - (drawBelow ? 0 : needed);
    final freeBelow = below - (drawBelow ? needed : 0);
    final previewBelow = freeBelow > freeAbove;
    final previewRoom = math.max(0.0, math.max(freeAbove, freeBelow) - 6);
    final previewSpace =
        !_slimControls &&
            _previewingProgress &&
            previewBelow == drawBelow &&
            previewRoom >= 52
        ? video.isLocalAudioOnly || video.isRemote || previewRoom < 84
              ? 52.0
              : math.min(previewRoom, 136.0)
        : 0.0;
    var top = avoidBar && drawBelow
        ? controls.bottom + spacing + previewSpace
        : titleHeight;
    var bottom = avoidBar && !drawBelow
        ? size.height - controls.top + spacing + previewSpace
        : reserved + (reserved > 0 ? spacing : 0);
    final subtitleHeight = math.max(0.0, size.height - top - bottom);
    if (style.position == SubtitlePosition.bottom) {
      // 默认底距含旧版控制栏占位。保留手调底距，在黑边较大时紧贴画面。
      final manual =
          style.matchingPreset == null &&
          style.bottomMargin != SubtitleStyle.defaults.bottomMargin;
      final preferredMargin = manual
          ? style.bottomMargin
          : math.max(14.0, size.height - pictureBottom - height - 8);
      bottom += (preferredMargin - bottom).clamp(
        0.0,
        math.max(0.0, subtitleHeight - height),
      );
    } else if (style.position == SubtitlePosition.top) {
      top += math.min(12.0, math.max(0.0, subtitleHeight - height));
    }
    final captionArea = Rect.fromLTRB(
      0,
      top,
      available.width,
      size.height - bottom,
    );
    final preview = _slimControls
        ? CinemaScrubber.placePreview(
            controls: controls,
            top: titleHeight,
            bottom: available.height,
            caption: caption == null || captionArea.isEmpty
                ? null
                : style.position.alignment.inscribe(
                    Size(available.width, math.min(height, captionArea.height)),
                    captionArea,
                  ),
          )
        : null;
    bool scrollableCaption(Offset point) =>
        embeddedText == null &&
        height > size.height - top - bottom &&
        point.dy >= top &&
        point.dy <= size.height - bottom &&
        point.dx < available.width;

    final loopInTitle =
        loop &&
        titleHeight > 0 &&
        (controls.top < 110 ||
            _previewingProgress ||
            style.position == SubtitlePosition.top ||
            size.height - bottom - height < 110);
    final compactNotice =
        show &&
        (available.height < 320 ||
            _previewingProgress ||
            controls.top < 146 ||
            (caption != null &&
                (style.position != SubtitlePosition.bottom ||
                    size.height - bottom - height < (loop ? 178 : 134))));
    return MouseRegion(
      cursor: show || _panel != null
          ? MouseCursor.defer
          : SystemMouseCursors.none,
      onHover: _onStageHover,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (empty)
            _emptyPlayer()
          else
            Listener(
              onPointerPanZoomStart: (event) {
                _scrollingCaption = scrollableCaption(event.localPosition);
                _panAxis = null;
                _panTarget = null;
                _panStart = video.position;
                _panVolume = video.volume;
              },
              onPointerPanZoomUpdate: (event) {
                if (!_scrollingCaption) _updatePan(event);
              },
              onPointerPanZoomEnd: (_) {
                final target = _panTarget;
                _panTarget = null;
                if (target != null) unawaited(video.seek(target));
              },
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent ||
                    video.filePath == null ||
                    scrollableCaption(event.localPosition)) {
                  return;
                }
                final delta = event.scrollDelta;
                if (delta.dx.abs() > delta.dy.abs()) {
                  unawaited(
                    video.seek(
                      video.position +
                          Duration(milliseconds: (-delta.dx * 100).round()),
                    ),
                  );
                  _showOsd(
                    CupertinoIcons.time,
                    formatVideoDuration(video.position),
                  );
                } else {
                  _changeVolume(video.volume - delta.dy / 3);
                }
                _revealOsc();
              },
              child: _stageGestures(
                size: size,
                child: Padding(
                  padding: EdgeInsets.only(
                    right: docked ? panelWidth : 0,
                    bottom: inset,
                  ),
                  child: VideoSurface(
                    key: const Key('cinemaViewport'),
                    onRetryNetwork: _retryNetworkPlayback,
                    backgroundColor: Colors.black,
                    controller: video,
                    showEmbeddedSubtitles: embeddedText == null,
                    current: localCue,
                    onSubtitleTap: localCue == null
                        ? null
                        : () => _jumpToSentence(localCue),
                    onSubtitleDoubleTap: localCue == null
                        ? null
                        : () => _jumpToSentence(localCue, loop: true),
                    style: style,
                    cinemaCaption: caption,
                    videoAlignment: alignment,
                    subtitleInsets: EdgeInsets.only(
                      right: hasRoom && !docked ? panelWidth : 0,
                      top: top,
                      bottom: bottom - inset,
                    ),
                    displayMode: mode,
                    fit: _videoFit,
                    // Android 切回「原始」时显式传回片源比例。传 null 会保留上一次覆盖值。
                    aspectRatio: mobile ? ratio : _aspectRatio,
                    quarterTurns: _rotation,
                    onFullscreenReady: _onFullscreenReady,
                    backdrop: audio
                        ? _audioBackdrop(
                            area: Rect.fromLTRB(
                              0,
                              top,
                              available.width,
                              size.height - bottom,
                            ),
                            captionHeight:
                                hasText && mode != VideoSubtitleDisplayMode.off
                                ? math.max(height, 44.0)
                                : 0,
                            position: style.position,
                          )
                        : null,
                    controls: null,
                  ),
                ),
              ),
            ),
          if ((_picture == 'active' || _picture == 'floating') && hasRoom)
            Positioned.fill(
              right: panelWidth,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(color: Color(0xff141416)),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (size.height >= 340) ...[
                        const Icon(
                          CupertinoIcons.rectangle_on_rectangle,
                          size: 40,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          video.playing
                              ? '正在使用$_pictureName播放'
                              : '$_pictureName已暂停',
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      Tooltip(
                        message: '$_pictureLabel (⇧⌘P)',
                        child: TextButton(
                          key: const Key('pictureReturn'),
                          onPressed: _togglePicture,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.white12,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                          ),
                          child: const Text('返回播放器'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (titleHeight > 0)
            Positioned(
              top: 0,
              left: 0,
              right: panelWidth,
              key: const Key('cinemaTitleBar'),
              child: MouseRegion(
                onEnter: (_) => _setControlsHovered(true),
                onExit: (_) => _setControlsHovered(false),
                child: Column(
                  children: [
                    Semantics(
                      container: true,
                      explicitChildNodes: true,
                      child: _buildTopBar(
                        feedback: compactNotice ? _osdText : null,
                        showLoop: loopInTitle,
                      ),
                    ),
                    if (video.isRemote && !video.networkFailed) _streamNotice(),
                  ],
                ),
              ),
            ),
          if (loop && !loopInTitle && hasRoom && available.height >= 240)
            _loopBadge(show ? 56 : 16),
          if (_osdText != null &&
              hasRoom &&
              !empty &&
              !compactNotice &&
              available.height >= 280)
            Positioned(
              top:
                  (show ? (video.isRemote ? 94.0 : 56.0) : 18.0) +
                  (loop ? 44 : 0),
              left: 14,
              child: IgnorePointer(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.max(0.0, available.width - 28),
                  ),
                  child: CinemaMaterial(
                    key: const Key('cinemaNotice'),
                    radius: 10,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_osdIcon != null)
                                Icon(_osdIcon, size: 17, color: Colors.white),
                              const SizedBox(width: 9),
                              Flexible(
                                child: Text(
                                  _osdText!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: reading ? 14 : 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (!show) ...[
                            const SizedBox(height: 4),
                            Text(
                              '${formatVideoDuration(video.position)} / ${formatVideoDuration(video.duration)}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontFeatures: StudioTypography.tabularFigures,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (hasControls)
            Positioned.fromRect(
              key: const Key('cinemaControlsPosition'),
              rect: controls,
              child: IgnorePointer(
                ignoring: !show,
                child: AnimatedOpacity(
                  key: const Key('playerOscOpacity'),
                  // 淡出时保留语义节点，避免系统丢失正在访问的播放控件。
                  alwaysIncludeSemantics: true,
                  opacity: show ? 1 : 0,
                  onEnd: () {
                    // 淡出完全结束后字幕才可回到底部，避免短暂压在半透明按钮下。
                    if (!show && _controlsFading) {
                      setState(() => _controlsFading = false);
                    }
                  },
                  duration: reducedMotion
                      ? Duration.zero
                      : Duration(milliseconds: show ? 125 : 220),
                  curve: show ? Curves.easeOutCubic : Curves.easeInOut,
                  child: AnimatedSlide(
                    offset: show ? Offset.zero : const Offset(0, .06),
                    duration: reducedMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: MouseRegion(
                      onEnter: (_) => _setControlsHovered(true),
                      onExit: (_) => _setControlsHovered(false),
                      child: Listener(
                        onPointerDown: (_) {
                          _dragOffset = null;
                          if (Platform.isAndroid) _revealOsc();
                        },
                        onPointerUp: (_) => _dragOffset = null,
                        child: CinemaControls(
                          mobile: Platform.isAndroid,
                          video: video,
                          onMove: (delta) => _moveControls(available, delta),
                          onReset: _resetControls,
                          onSeekBy: _seekBy,
                          onPlayPause: _playPause,
                          onMute: _toggleMute,
                          onVolume: _changeVolume,
                          onRate: _setSpeed,
                          rateMenu: _rateMenu,
                          onRateMenuClosed: _scheduleWindowFit,
                          onJump: _jumpToTime,
                          onCaptions: _toggleSubtitleMode,
                          captionLabel:
                              _subtitleModes.length == 1 &&
                                  video.selectedEmbeddedSubtitleTrackId == null
                              ? (Platform.isAndroid ? '字幕与识别' : '字幕与识别 (V)')
                              : (Platform.isAndroid
                                    ? '$_captionLabel · 切换字幕'
                                    : '$_captionLabel · 切换字幕 (V)'),
                          onQuickSettings: () =>
                              _togglePanel(_CinemaPanel.settings),
                          onPlaylist: _hasPlaylist
                              ? () => _togglePanel(_CinemaPanel.playlist)
                              : null,
                          onFullscreen: _toggleFullscreen,
                          fullscreen: _isFullscreen,
                          scrubber: CinemaScrubber(
                            key: ValueKey(video.filePath),
                            previewBelow: preview?.below ?? previewBelow,
                            previewRoom: preview?.room ?? previewRoom,
                            previewOffset: preview?.offset,
                            localVideo: video.isRemote || video.isLocalAudioOnly
                                ? null
                                : video.filePath,
                            frames: _frames,
                            directory: _framesDirectory,
                            onPreview: (active) {
                              setState(() => _previewingProgress = active);
                              if (!_controlsHidden) _revealOsc();
                            },
                            duration: video.duration,
                            position: video.position,
                            clips: _clips,
                            onSeek: (pos) => unawaited(video.seek(pos)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_panel != null)
            Positioned(
              key: const Key('cinemaPanelPosition'),
              height: math.max(0, panelHeight),
              bottom: verticalGap,
              right: stacked ? (size.width - width) / 2 : gap,
              width: width,
              child: TweenAnimationBuilder<double>(
                key: const Key('cinemaPanel'),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                tween: Tween(begin: 1, end: 0),
                builder: (_, offset, child) => Transform.translate(
                  offset: stacked
                      ? Offset(0, 12 * offset)
                      : Offset(18 * offset, 0),
                  child: Opacity(opacity: 1 - offset, child: child),
                ),
                child: CinemaMaterial(
                  radius: 16,
                  tint: StudioColors.chromePanel.withValues(alpha: .88),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        switch (_panel!) {
                          _CinemaPanel.transcript =>
                            previewReader
                                ? _readerPreview(
                                    current,
                                    short: short,
                                    panelWidth: width,
                                    panelHeight: panelHeight,
                                  )
                                : _transcriptPanel(current),
                          _CinemaPanel.settings => _quickSettings(),
                          _CinemaPanel.playlist => _playlistPanel(),
                        },
                        if (!mobile &&
                            reading &&
                            !stacked &&
                            maxWidth > minWidth)
                          Positioned(
                            left: 0,
                            top: 24,
                            bottom: 24,
                            width: 9,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeLeftRight,
                              child: GestureDetector(
                                key: const Key('readerResize'),
                                behavior: HitTestBehavior.opaque,
                                onDoubleTap: () {
                                  setState(() => _readerWidth = null);
                                  unawaited(_saveReaderPreferences());
                                },
                                onHorizontalDragEnd: (_) =>
                                    unawaited(_saveReaderPreferences()),
                                onHorizontalDragUpdate: (event) => setState(() {
                                  _readerModified = true;
                                  final start = (_readerWidth ?? width).clamp(
                                    minWidth,
                                    maxWidth,
                                  );
                                  _readerWidth = (start - event.delta.dx).clamp(
                                    minWidth,
                                    maxWidth,
                                  );
                                  _lastActive = null;
                                }),
                                child: Center(
                                  child: Container(
                                    width: 3,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(2),
                                      color: StudioColors.textPrimary
                                          .withValues(alpha: .17),
                                    ),
                                  ),
                                ),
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
      ),
    );
  }

  Widget _studioDivider({
    required bool vertical,
    required ValueChanged<double> onDrag,
    required VoidCallback onReset,
  }) {
    return MouseRegion(
      cursor: vertical
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: Tooltip(
        message: vertical ? '拖动调整文稿宽度 · 双击还原' : '拖动调整时间轴高度 · 双击还原',
        child: GestureDetector(
          key: Key(vertical ? 'studioSidebarResize' : 'studioTimelineResize'),
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (details) =>
              onDrag(vertical ? details.delta.dx : details.delta.dy),
          onDoubleTap: onReset,
          child: Container(
            color: StudioColors.chromePanel,
            width: vertical ? 8 : double.infinity,
            height: vertical ? double.infinity : 8,
            alignment: Alignment.center,
            child: Container(
              width: vertical ? 3 : 38,
              height: vertical ? 38 : 3,
              decoration: BoxDecoration(
                color: StudioColors.chromeOutlineStrong,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStudioSurface(Segment? current, {required bool empty}) {
    return LayoutBuilder(
      builder: (context, box) {
        final overlay = box.maxWidth < 700;
        final maxSide = math.min(520.0, box.maxWidth - 360);
        final side = overlay
            ? math.min(334.0, box.maxWidth)
            : _studioSidebarWidth.clamp(292.0, maxSide);
        // 低矮窗口优先让两排剪辑按钮留在首屏。缩小窗口只限制显示高度，
        // 不覆盖用户在大窗口中拖出的时间轴高度。
        final short = Platform.isMacOS && !empty && box.maxHeight < 420;
        final available = box.maxHeight - 8; // 除去可拖动的分隔线
        final minHeight = short ? (available * .45).clamp(73.0, 160.0) : 160.0;
        final maxHeight = short
            ? math.max(
                minHeight,
                _sidebarOpen && !overlay
                    ? math.min(available * .60, available - 160)
                    : available * .60,
              )
            : (box.maxHeight - 192).clamp(160.0, 440.0);
        final preferred = short
            ? available * .56
            : (box.maxHeight * .45).clamp(226.0, 298.0);
        final height = (_studioTimelineHeight ?? preferred).clamp(
          minHeight,
          maxHeight,
        );
        final monitorHeight = empty ? box.maxHeight : available - height;
        final extendPanel = short && _sidebarOpen && monitorHeight < 158;
        final inspector = _sidebarOpen
            ? Material(
                key: const Key('studioInspector'),
                color: StudioColors.chromePanel,
                child: _transcriptPanel(current),
              )
            : null;
        final surface = Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    right: _sidebarOpen && !overlay ? side + 8 : 0,
                    child: RepaintBoundary(
                      key: const Key('studioMonitor'),
                      child: ColoredBox(
                        color: Colors.black,
                        child: empty
                            ? _emptyPlayer()
                            : _studioMonitor(current, monitorHeight),
                      ),
                    ),
                  ),
                  if (_sidebarOpen && !overlay)
                    Positioned(
                      right: side,
                      top: 0,
                      bottom: 0,
                      child: _studioDivider(
                        vertical: true,
                        onDrag: (delta) => setState(
                          () => _studioSidebarWidth = (side - delta).clamp(
                            292.0,
                            maxSide,
                          ),
                        ),
                        onReset: () =>
                            setState(() => _studioSidebarWidth = 334),
                      ),
                    ),
                  if (inspector != null && !extendPanel)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: side,
                      child: inspector,
                    ),
                ],
              ),
            ),
            if (!empty) ...[
              _studioDivider(
                vertical: false,
                onDrag: (delta) => setState(
                  () => _studioTimelineHeight = (height - delta).clamp(
                    minHeight,
                    maxHeight,
                  ),
                ),
                onReset: () => setState(() => _studioTimelineHeight = null),
              ),
              _buildStudioTimeline(height),
            ],
          ],
        );
        if (extendPanel && inspector != null) {
          // 极矮的监看区放不下文稿搜索和列表，展开时借用轨道区域。
          return Stack(
            fit: StackFit.expand,
            children: [
              surface,
              Positioned(
                right: 0,
                top: 0,
                bottom: box.maxHeight >= 210 ? 40 : 0,
                width: side,
                child: inspector,
              ),
            ],
          );
        }
        if (short || box.maxHeight >= 352 || empty) return surface;
        // 极矮窗口也保留可以操作的轨道和文稿区域。
        return SingleChildScrollView(
          child: SizedBox(height: 352, child: surface),
        );
      },
    );
  }

  Widget _studioMonitor(Segment? segment, double height) {
    final current = _hideMonitorSubtitles ? null : segment;
    final compact = Platform.isMacOS && height < 200;
    // 影院的底距可能比整个监看区还高。只限制此处的显示副本，
    // 窗口极矮时给双语保留两行文字的空间。
    final style = _effectiveSubtitleStyle;
    final margin = compact ? math.min(8.0, height * .05) : height * .45;
    final inset = compact
        ? math.min(height * .56, math.max(height * .28, height - 48))
        : 0.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: VideoSurface(
            onRetryNetwork: _retryNetworkPlayback,
            controller: _controller,
            current: current,
            onSubtitleTap: current == null
                ? null
                : () => _jumpToSentence(current),
            onSubtitleDoubleTap: current == null
                ? null
                : () => _jumpToSentence(current, loop: true),
            style: Platform.isMacOS && style.bottomMargin > margin
                ? style.copyWith(bottomMargin: margin)
                : style,
            compactSubtitles: compact,
            subtitleInsets: switch (style.position) {
              SubtitlePosition.bottom => EdgeInsets.only(top: inset),
              SubtitlePosition.top => EdgeInsets.only(bottom: inset),
              SubtitlePosition.center => EdgeInsets.symmetric(
                vertical: inset / 2,
              ),
            },
            showEmbeddedSubtitles: !_hideMonitorSubtitles,
            displayMode: _hideMonitorSubtitles
                ? VideoSubtitleDisplayMode.off
                : _overlayMode,
            quarterTurns: 0,
            onFullscreenReady: _onFullscreenReady,
            // 只有声音、且还没联网补上画面时才铺波形；补上画面后
            // 波形让位，别挡住真正的画面。
            backdrop:
                _controller.isLocalAudioOnly &&
                    !_controller.usingPictureOverride
                ? AudioWaveform(
                    peaks: _peaks,
                    position: _controller.position,
                    duration: _controller.duration,
                    loading: _peaksLoading,
                    onSeek: _studioSeek,
                    hint: _waveformHint(),
                  )
                : null,
            controls: null,
          ),
        ),
        if (_osdText != null && _osdIcon != CupertinoIcons.bookmark)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .76),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Text(
                      _osdText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
              ),
            ),
          )
        else if (_loopSentence != null ||
            _selectionPlayback == _SelectionPlayback.loop)
          _loopBadge(12),
      ],
    );
  }

  Widget _buildStudioTimeline(double height) {
    return StudioTimeline(
      key: _studioTimeline,
      height: height,
      feedback: _controller.locatingFrame
          ? context.ui('正在定位画面…')
          : _osdIcon == CupertinoIcons.bookmark
          ? _osdText
          : null,
      subtitlesHidden: _hideMonitorSubtitles,
      onToggleSubtitles:
          _controller.selectedEmbeddedSubtitleTrackId == null &&
              (_overlayMode == VideoSubtitleDisplayMode.off ||
                  (_result?.segments.isEmpty ?? true))
          ? null
          : () =>
                setState(() => _hideMonitorSubtitles = !_hideMonitorSubtitles),
      frames: _frames,
      framesDirectory: _framesDirectory,
      mediaPath: _controller.isRemote ? null : _controller.filePath,
      clips: _clips,
      savingClip: _savingClip != null,
      playingSelection: _selectionPlayback == _SelectionPlayback.once,
      onStepFrame: _stepFrame,
      onJumpToTime: _jumpToTime,
      onRangeChanged: _clipMarker.setRange,
      onPlayClip: (clip) => _playSelection(_SelectionPlayback.once, clip: clip),
      controlled: true,
      subtitleOffset: _subtitleOffset,
      onSaveClip: _onSaveClip == null ? null : _saveClipFromMarker,
      onAddToEditor: _editor == null || _controller.isRemote
          ? null
          : () => _openMultiTrackEditor(insert: true),
      onLoopSelection: _clipMarker.hasFullRange
          ? () => _playSelection(_SelectionPlayback.loop)
          : null,
      loopSelection: _selectionPlayback == _SelectionPlayback.loop,
      onPreviewSelection:
          _clipMarker.hasFullRange ||
              _selectionPlayback == _SelectionPlayback.once
          ? _previewOnce
          : null,
      onUndo: _onUndoTiming,
      onRedo: _onRedoTiming,
      controller: _controller,
      segments: _result?.segments ?? const <Segment>[],
      duration: _controller.duration.inMicroseconds / 1e6,
      onSeek: _studioSeek,
      onTimingChanged: _isTranscribing ? null : _onTimingChanged,
      inPoint: _clipMarker.markIn != null
          ? _clipMarker.markIn!.inMicroseconds / 1000000.0
          : null,
      outPoint: _clipMarker.markOut != null
          ? _clipMarker.markOut!.inMicroseconds / 1000000.0
          : null,
      onInPointChanged: (sec) {
        if (sec == null) {
          _clipMarker.clear();
        } else {
          _setClipInPoint(Duration(microseconds: (sec * 1e6).round()));
        }
      },
      onOutPointChanged: (sec) {
        if (sec != null) {
          _setClipOutPoint(Duration(microseconds: (sec * 1e6).round()));
        }
      },
    );
  }

  Widget _readerToolbar({required bool compact}) {
    final ink = StudioColors.textPrimary;
    final hasOffset = _subtitleOffset != Duration.zero;
    final condensed =
        _mode == VimpoPlayerMode.cinema &&
        !compact &&
        !_searchExpanded &&
        _matches == null;
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide.none,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 12, 6),
      child: Column(
        children: [
          if (!compact && !condensed && (_matches == null || _narrowReader))
            _trackInfo(),
          Row(
            // 焦点/查询变化会增减上方的语言行，保持输入法和正在编辑的输入框。
            key: const Key('readerSearchRow'),
            children: [
              if (condensed) Expanded(child: _trackInfo(inline: true)),
              Flexible(
                key: const Key('readerFind'),
                fit: FlexFit.tight,
                flex: condensed ? 0 : 1,
                child: SizedBox(
                  width: condensed ? 30 : null,
                  height: 30,
                  child: Tooltip(
                    message: condensed ? '查找台词或译文 (⌘F)' : '',
                    excludeFromSemantics: true,
                    child: Semantics(
                      label: '查找台词或译文',
                      child: TextField(
                        key: const Key('transcriptSearchField'),
                        controller: _transcriptSearch,
                        focusNode: _searchFocus,
                        textInputAction: TextInputAction.search,
                        onEditingComplete: () {},
                        onSubmitted: (_) => _moveMatch(1),
                        onChanged: (_) => setState(_refreshMatches),
                        style: TextStyle(fontSize: 12.5, color: ink),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          hint: condensed
                              ? null
                              : const ExcludeSemantics(child: Text('搜索台词或译文')),
                          hintStyle: TextStyle(
                            fontSize: 12.5,
                            color: StudioColors.textSecondary,
                          ),
                          fillColor: condensed
                              ? Colors.transparent
                              : ink.withValues(alpha: .07),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 7,
                          ),
                          border: field,
                          enabledBorder: field,
                          focusedBorder: field.copyWith(
                            borderSide: BorderSide(
                              color: StudioColors.primaryBright,
                            ),
                          ),
                          prefixIconConstraints: const BoxConstraints.tightFor(
                            width: 30,
                          ),
                          prefixIcon: Icon(
                            CupertinoIcons.search,
                            size: 16,
                            color: StudioColors.textSecondary,
                          ),
                          suffixIconConstraints: const BoxConstraints.tightFor(
                            width: 28,
                          ),
                          suffixIcon: condensed
                              ? null
                              : _transcriptSearch.text.isEmpty
                              ? Center(
                                  child: Text(
                                    Platform.isMacOS ? '⌘F' : '⌃F',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: StudioColors.textMuted,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  tooltip: '清除搜索',
                                  padding: EdgeInsets.zero,
                                  icon: const Icon(
                                    CupertinoIcons.xmark_circle_fill,
                                    size: 15,
                                    semanticLabel: '清除搜索',
                                  ),
                                  onPressed: _returnToCurrent,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: condensed ? 1 : 6),
              Tooltip(
                message: '字幕偏移 · $_offsetLabel',
                child: TextButton(
                  key: const Key('readerTiming'),
                  style: TextButton.styleFrom(
                    foregroundColor: _showSubtitleTiming || hasOffset
                        ? StudioColors.primaryBright
                        : StudioColors.warmTextSecondary,
                    backgroundColor: _showSubtitleTiming
                        ? StudioColors.primary.withValues(alpha: .15)
                        : null,
                    minimumSize: const Size(30, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  onPressed: () => setState(
                    () => _showSubtitleTiming = !_showSubtitleTiming,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        CupertinoIcons.clock,
                        size: 17,
                        semanticLabel: '字幕偏移',
                      ),
                      if (hasOffset && !_showSubtitleTiming && !condensed) ...[
                        const SizedBox(width: 4),
                        Text(
                          _offsetLabel,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              PopupMenuButton<VoidCallback>(
                key: const Key('readerActions'),
                tooltip: '文稿操作',
                padding: EdgeInsets.zero,
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  if (!_isTranscribing && widget.session?.subtitleStorage != null)
                    PopupMenuItem<VoidCallback>(
                      enabled: false,
                      height: 28,
                      child: Text(widget.session!.subtitleStorage!,
                          style: const TextStyle(fontSize: 11.5)),
                    ),
                  if (!_isTranscribing && _onUndoTiming != null)
                    _readerAction('readerUndo', CupertinoIcons.arrow_counterclockwise,
                        '撤销字幕修改', _onUndoTiming!),
                  if (!_isTranscribing && _onRedoTiming != null)
                    _readerAction('readerRedo', CupertinoIcons.arrow_clockwise,
                        '重做字幕修改', _onRedoTiming!),
                  if (!_isTranscribing && widget.session?.onChooseTranslationLanguage != null)
                    _readerAction('readerLanguage', CupertinoIcons.globe,
                        '选择译文语言…', widget.session!.onChooseTranslationLanguage!),
                  if (!_isTranscribing && _onTranslate != null &&
                      _subtitleModes.contains(VideoSubtitleDisplayMode.original) &&
                      ((_canReadBilingual && !compact) || _chooseTargetFirst))
                    _readerAction(
                      'translateSubtitle',
                      CupertinoIcons.arrow_clockwise,
                      _canReadBilingual
                          ? '重新翻译为$_targetLanguage…'
                          : '仍翻译为$_targetLanguage…',
                      _onTranslate!,
                    ),
                  if (_onImportSubtitle != null)
                    _readerAction(
                      'importTranscript',
                      CupertinoIcons.folder,
                      '导入字幕文件…',
                      _onImportSubtitle!,
                    ),
                  if (_onExport != null)
                    _readerAction(
                      'exportSubtitle',
                      CupertinoIcons.arrow_up_doc,
                      '导出字幕',
                      _onExport!,
                    ),
                  if (_onSaveProject != null)
                    _readerAction(
                      'saveProject',
                      CupertinoIcons.tray_arrow_down,
                      '保存项目',
                      _onSaveProject!,
                    ),
                  _readerAction(
                    'copyTranscript',
                    CupertinoIcons.doc_on_doc,
                    '复制完整字幕文稿',
                    _copyAllTranscript,
                  ),
                ],
                child: SizedBox.square(
                  dimension: 30,
                  child: Icon(
                    CupertinoIcons.ellipsis_circle,
                    size: 17,
                    semanticLabel: '文稿操作',
                    color: StudioColors.warmTextSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (_matches != null || _readingAway) _searchNavigation(),
          if (_showSubtitleTiming) _timingControls(),
        ],
      ),
    );
  }

  Widget _buildTranscriptTabContent(Segment? current, {required bool compact}) {
    final segments = _result?.segments ?? const <Segment>[];
    final embedded = _controller.selectedEmbeddedSubtitleTrackId != null;
    final recognizing = widget.session?.recognition != null;
    final failure = widget.session?.recognitionError;
    final language = widget.recognitionLanguage;
    final track = _recognitionTrackName;
    final localOnly =
        _itemDirectory == null ||
        track != null && _controller.audioStream?.index != 0;
    final recognitionHint = _controller.noAudio
        ? '影片没有音轨，可以导入字幕文件'
        : _controller.audioStream == null
        ? '暂时无法确定音轨，请在音频设置中选择音轨'
        : widget.modelProgressLabel ?? failure ??
        (!widget.modelReady
            ? '首次使用需准备模型，也可以直接导入字幕'
            : language == null
            ? null
            : '本机处理  ·  $language\n'
              '${localOnly ? '完成后缓存到本机' : '完成后写入影视库'}，可另行导出');
    return Column(
      children: [
        if (segments.isNotEmpty) _readerToolbar(compact: compact),
        // 展开全文后保持画面和跟读栏的双语顺序。
        // 已有字幕时后台重识别不隐藏列表，只在底部状态行提示识别中。
        if (recognizing && segments.isEmpty)
          Expanded(
            child: Center(
              child: Text(
                '正在进行离线语音识别\n台词会逐句显示在这里',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: StudioColors.textSecondary,
                ),
              ),
            ),
          )
        else if (_isTranscribing && segments.isEmpty)
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: _progress?.clamp(0.0, 1.0),
                        color: StudioColors.primary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _progress != null
                          ? '语音识别中 ${(_progress! * 100).round()}%'
                          : '正在进行离线语音识别…',
                      style: TextStyle(
                        fontSize: 13,
                        color: StudioColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _statusText.trim().isNotEmpty
                          ? _statusText
                          : '稍候片刻，字幕将自动同步呈现',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: StudioColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (segments.isEmpty)
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      failure == null
                          ? CupertinoIcons.captions_bubble
                          : CupertinoIcons.exclamationmark_circle,
                      size: 32,
                      color: StudioColors.textSecondary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _controller.filePath == null
                          ? '打开影片后查看文稿'
                          : failure != null
                          ? '本地识别未完成'
                          : embedded
                          ? '已启用内嵌字幕'
                          : '当前影片暂无字幕',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: StudioColors.textPrimary,
                      ),
                    ),
                    if (embedded && failure == null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _controller.isRemote
                            ? '内嵌字幕随画面显示，暂不提供逐句文稿。'
                            : _onTranscribe == null
                            ? '导入字幕后可查找台词、逐句跳转。'
                            : '识别或导入字幕后可查找台词、逐句跳转。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: StudioColors.textSecondary,
                        ),
                      ),
                    ],
                    if (_controller.filePath != null &&
                        !_controller.isRemote) ...[
                      if (recognitionHint != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          track == null
                              ? recognitionHint
                              : '$track\n$recognitionHint',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: StudioColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (_onTranscribe != null)
                        FilledButton.icon(
                          key: const Key('readerRecognize'),
                          onPressed: _startTranscription,
                          icon: const Icon(CupertinoIcons.waveform, size: 15),
                          label: Text(
                            !widget.modelReady && widget.onModelSettings != null
                                ? '准备识别模型…'
                                : failure == null
                                ? '开始识别字幕'
                                : '重试识别',
                          ),
                        ),
                      if (failure != null &&
                          widget.session?.onDiagnostics != null)
                        TextButton(
                          onPressed: widget.session!.onDiagnostics,
                          child: const Text('识别详情…'),
                        ),
                      if (failure != null &&
                          widget.modelReady &&
                          widget.onModelSettings != null)
                        TextButton(
                          onPressed: widget.onModelSettings,
                          child: const Text('调整识别设置…'),
                        ),
                      if (widget.session?.onRecognizeRange != null &&
                          widget.modelReady)
                        TextButton(
                          onPressed: _recognizeSelection,
                          child: const Text('只识别选区…'),
                        ),
                      if (_onImportSubtitle != null)
                        TextButton(
                          onPressed: _onImportSubtitle,
                          child: const Text('导入字幕文件'),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else
          Expanded(child: _transcriptRows(segments, current)),
        // 低矮窗口展开时间偏移时，把底部统计行的空间留给当前台词。
        if (recognizing || (failure != null && segments.isNotEmpty))
          _recognitionStatus(compact: compact)
        else if (segments.isNotEmpty &&
            !(compact &&
                (_showSubtitleTiming || _matches != null || _readingAway)))
          _readerFooter(segments.length, compact: compact),
      ],
    );
  }

  Widget _transcriptRows(List<Segment> segments, Segment? current) {
    final matches = _matches;
    final searchTarget = matches != null && _matchPosition >= 0
        ? segments[matches[_matchPosition]]
        : null;
    if (matches != null && matches.isEmpty) {
      return Center(
        child: Text(
          '没有匹配的台词',
          style: TextStyle(color: StudioColors.textSecondary),
        ),
      );
    }
    final tracked = matches != null
        ? searchTarget
        : _readingAway
        ? null
        : current;
    if (!identical(tracked, _lastActive)) {
      _lastActive = tracked;
      if (tracked != null) _followSentence(segments, tracked);
    }
    return NotificationListener<UserScrollNotification>(
      key: const Key('readerLines'),
      onNotification: (event) {
        if (event.direction != ScrollDirection.idle &&
            matches == null &&
            !_readingAway) {
          setState(() => _readingAway = true);
        }
        return false;
      },
      child: _readerList(
        itemCount: matches?.length ?? segments.length,
        itemBuilder: (context, pos) {
          final index = matches?[pos] ?? pos;
          final s = segments[index];
          final start = _cueTime(s.start).inMicroseconds / 1000000;
          final end = _cueTime(s.end).inMicroseconds / 1000000;
          final language = s.language.trim();
          final active = identical(s, current);
          return _TranscriptLine(
            key: ValueKey('readerLine$index'),
            anchor: identical(s, tracked) ? _sentenceAnchor : null,
            selected: identical(s, searchTarget),
            query: _transcriptSearch.text.trim(),
            segment: s,
            order: _effectiveSubtitleStyle.bilingualOrder,
            index: index,
            active: active,
            looping: identical(s, _loopSentence),
            time: _formatSeconds(start),
            detail:
                '${formatTimestamp(start, sep: '.')} → ${formatTimestamp(end, sep: '.')}'
                '${language.isEmpty ? '' : '  ·  $language'}',
            onJump: () {
              _chooseMatch(pos);
              _jumpToSentence(s);
            },
            onLoop: () {
              _chooseMatch(pos);
              _jumpToSentence(s, loop: true);
            },
            onRetranslate: _onRetranslateSegment == null || _isTranscribing
                ? null
                : () => _onRetranslateSegment?.call(index),
          );
        },
      ),
    );
  }

  Widget _readerFooter(int count, {required bool compact}) {
    // 紧凑模式省去独立标题行，把轨道和计数留在已有的底栏。
    final inlineTracks = compact && !_isTranscribing;
    final reading =
        _mode == VimpoPlayerMode.cinema && !compact && !_isTranscribing;
    final splitAction = reading && _canReadBilingual;
    final step =
        reading &&
        _matches == null &&
        !_searchExpanded &&
        count > 1 &&
        _controller.filePath != null;
    final target = '下次翻译为$_targetLanguage';
    final storage = widget.session?.subtitleStorage;
    final choose = _chooseTargetFirst && !_canReadBilingual;
    final quickExport = widget.session?.onExportFormat;
    final translated =
        _subtitleModes.contains(VideoSubtitleDisplayMode.translation) ||
        _result?.unalignedTranslationCount != null;
    final canTranslate =
        _onTranslate != null &&
        _subtitleModes.contains(VideoSubtitleDisplayMode.original);
    final progress = _progress?.clamp(0.0, 1.0);
    final style = TextStyle(
      color: StudioColors.textSecondary,
      fontSize: 11.5,
      fontFeatures: StudioTypography.tabularFigures,
    );
    final duration = _formatSeconds(
      _controller.duration.inMicroseconds / 1000000,
    );
    final stats = '${_result?.subtitleCount ?? '$count 句'}  ·  $duration';
    final String label;
    if (_isTranscribing) {
      label = progress == null
          ? widget.progressLabel
          : '${widget.progressLabel}  ${(progress * 100).round()}%';
    } else {
      label = storage ?? (translated && canTranslate
          ? target
          : _statusText.trim().isEmpty
          ? '单击定位 · 双击循环'
          : _statusText);
    }
    return Container(
      key: const Key('readerFooter'),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: StudioColors.glassBorder, width: .6),
        ),
      ),
      padding: EdgeInsets.symmetric(horizontal: reading ? 8 : 14, vertical: 5),
      child: Column(
        children: [
          if (_isTranscribing)
            LinearProgressIndicator(
              minHeight: 2,
              value: progress,
              borderRadius: BorderRadius.circular(2),
              color: StudioColors.primaryBright,
              backgroundColor: StudioColors.chromeFill,
            ),
          SizedBox(
            height: 28,
            child: Row(
              children: [
                if (_isTranscribing) ...[
                  Icon(
                    CupertinoIcons.waveform,
                    size: 15,
                    color: StudioColors.primaryBright,
                  ),
                  const SizedBox(width: 6),
                ],
                if (splitAction) ...[
                  Expanded(child: _readingModeButton()),
                  if (storage != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 3),
                      child: Text(storage, key: const Key('readerStatus'), style: style),
                    ),
                ]
                else if (inlineTracks)
                  Expanded(child: _trackInfo(inline: true))
                else
                  Expanded(
                    child: Tooltip(
                      message: storage != null
                          ? '$storage · $stats\n${storage == '仅缓存到本机' ? '导出 SRT 或 VTT 文件后可在其他播放器使用' : _statusText}'
                          : _statusText.trim().isEmpty
                          ? stats
                          : '$_statusText\n$stats',
                      child: Text(
                        label,
                        key: const Key('readerStatus'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ),
                if (step) ..._cueSteps(),
                if (!reading) const SizedBox(width: 8),
                if (_isTranscribing ||
                    (!canTranslate && !inlineTracks && !reading))
                  Flexible(
                    child: Text(
                      stats,
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else if (canTranslate && choose)
                  TextButton(
                    key: const Key('chooseTranslationLanguage'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      foregroundColor: StudioColors.primaryBright,
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: widget.session!.onChooseTranslationLanguage,
                    child: const Text(
                      '选择译文语言',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  )
                else if (canTranslate && !splitAction)
                  Tooltip(
                    message: translated
                        ? '重新翻译为$_targetLanguage'
                        : '翻译为$_targetLanguage',
                    child: TextButton.icon(
                      key: const Key('translateSubtitle'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        foregroundColor: StudioColors.primaryBright,
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _onTranslate,
                      icon: storage != null && reading ? null : Icon(
                        translated
                            ? CupertinoIcons.arrow_clockwise
                            : CupertinoIcons.globe,
                        size: 14,
                      ),
                      label: Text(
                        !translated
                            ? '翻译为$_targetLanguage'
                            : inlineTracks
                            ? '重译为$_targetLanguage'
                            : '重新翻译',
                        style: TextStyle(fontSize: reading ? 11 : 12),
                      ),
                    ),
                  ),
                if (!_isTranscribing && quickExport != null && !inlineTracks)
                  _quickExport(quickExport),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _restoreClipRange(LibraryClip clip) {
    final duration = _controller.duration;
    final end = duration > Duration.zero && clip.end > duration
        ? duration
        : clip.end;
    if (clip.start.isNegative || end <= clip.start || _controller.busy) {
      _showMarkerToast('片段超出当前影片时长');
      return;
    }
    _stopPreview(pause: true);
    if (_mode != VimpoPlayerMode.studio) _switchMode(VimpoPlayerMode.studio);
    _clipMarker.setRange(clip.start, end);
    unawaited(_controller.seek(clip.start));
    final path = _controller.filePath;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && path == _controller.filePath) {
        _studioTimeline.currentState?.fitSelection();
      }
    });
  }

  Widget _buildClipsTabContent() {
    if (_controller.isRemote) {
      return Center(
        child: Text(
          context.ui('请先打开本地影片再保存片段'),
          style: TextStyle(fontSize: 12, color: StudioColors.warmTextTertiary),
        ),
      );
    }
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
                Icon(
                  CupertinoIcons.bookmark_fill,
                  color: StudioColors.primary,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${formatEditTimecode(markIn!)} – ${formatEditTimecode(markOut!)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: StudioColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.session?.onRecognizeRange != null)
                  IconButton(
                    key: const Key('recognizeMarkedRange'),
                    tooltip: '识别选区…',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(CupertinoIcons.waveform, size: 16),
                    onPressed: _recognizeSelection,
                  ),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: StudioColors.primary,
                    foregroundColor: StudioColors.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                  onPressed: _savingClip == null ? _saveClipFromMarker : null,
                  child: const Text(
                    '存为片段',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: clips.isNotEmpty
              ? ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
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
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: StudioColors.textPrimary,
                            ),
                          ),
                          leading: Icon(
                            CupertinoIcons.play_circle,
                            size: 22,
                            color: StudioColors.primary,
                          ),
                          minLeadingWidth: 24,
                          horizontalTitleGap: 8,
                          contentPadding: const EdgeInsets.only(
                            left: 10,
                            right: 2,
                          ),
                          subtitle: Text(
                            '${formatEditTimecode(clip.start)} – ${formatEditTimecode(clip.end)}',
                            style: TextStyle(
                              fontSize: 11,
                              color: StudioColors.warmTextTertiary,
                              fontFamily: 'monospace',
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_editor != null && !_controller.isRemote)
                                IconButton(
                                  key: ValueKey('clipAddToEditor$i'),
                                  tooltip: '将片段 ${i + 1} 加入剪辑',
                                  onPressed: () => _openMultiTrackEditor(
                                    saved: clip,
                                    insert: true,
                                  ),
                                  icon: const Icon(
                                    Icons.playlist_add_rounded,
                                    size: 19,
                                  ),
                                ),
                              IconButton(
                                key: ValueKey('clipRestore$i'),
                                tooltip: '载入工作室选区，可另存新片段',
                                onPressed: () => _restoreClipRange(clip),
                                icon: Icon(
                                  Icons.content_cut_rounded,
                                  semanticLabel: '将片段 ${i + 1} 载入工作室选区',
                                  size: 16,
                                ),
                              ),
                            ],
                          ),
                          onTap: () => _playSelection(_SelectionPlayback.once, clip: clip),
                        ),
                      ),
                    );
                  },
                )
              : (_result?.segments.isNotEmpty ?? false)
              ? _buildHighlightSuggestionList()
              : Center(
                  child: Text(
                    '按 I 设置入点，按 O 设置出点，保存后在这里回放。',
                    style: TextStyle(
                      fontSize: 12,
                      color: StudioColors.warmTextTertiary,
                    ),
                  ),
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
    if (suggestions == null &&
        !_clipSuggestLoading &&
        !_clipMarker.hasFullRange) {
      children.insert(
        0,
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 6),
          child: Text(
            '按 I 设置入点，按 O 设置出点。保存后可在这里回放片段。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: StudioColors.textSecondary,
            ),
          ),
        ),
      );
    }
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
                  onPressed: () => _onSaveClip?.call(suggestion.toClip()),
                ),
                onTap: () => unawaited(_controller.seek(suggestion.start)),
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
          Row(
            children: [
              Expanded(
                child: Text(
                  '字幕排版图层',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: StudioColors.textPrimary,
                  ),
                ),
              ),
              if (_canReadBilingual) Flexible(child: _readingModeButton()),
            ],
          ),
          const SizedBox(height: 8),
          // 字号和配色由预设控制，原译顺序继续沿用当前影片。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: SubtitlePreset.values
                .map((SubtitlePreset item) {
                  return ChoiceChip(
                    key: ValueKey('subtitlePreset${item.name}'),
                    showCheckmark: false,
                    selectedColor: StudioColors.primary,
                    backgroundColor: StudioColors.chromeFill,
                    label: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (preset == item) ...[
                          Icon(
                            CupertinoIcons.check_mark,
                            size: 12,
                            color: StudioColors.onPrimary,
                          ),
                          const SizedBox(width: 3),
                        ],
                        Text(
                          item.label,
                          style: TextStyle(
                            fontSize: 11,
                            color: preset == item
                                ? StudioColors.onPrimary
                                : StudioColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    visualDensity: VisualDensity.compact,
                    selected: preset == item,
                    onSelected: (bool _) => _applyPreset(item),
                  );
                })
                .toList(growable: false),
          ),
          if (preset == null)
            _styleSectionLabel('正在使用自定义样式')
          else if (_previousCustomStyle case final custom?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('restoreSubtitleCustom'),
                onPressed: () => _updateSubtitleStyle(
                  custom.copyWith(bilingualOrder: style.bilingualOrder),
                ),
                icon: const Icon(
                  CupertinoIcons.arrow_counterclockwise,
                  size: 14,
                ),
                label: const Text('恢复上次自定义样式', style: TextStyle(fontSize: 12)),
              ),
            ),
          const SizedBox(height: 10),
          _styleSectionLabel('双语排布'),
          SegmentedButton<SubtitleBilingualOrder>(
            segments: SubtitleBilingualOrder.values
                .map(
                  (SubtitleBilingualOrder order) =>
                      ButtonSegment<SubtitleBilingualOrder>(
                        value: order,
                        label: Text(
                          order.label,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                )
                .toList(growable: false),
            selected: <SubtitleBilingualOrder>{style.bilingualOrder},
            onSelectionChanged: (Set<SubtitleBilingualOrder> selected) {
              _updateSubtitleStyle(
                style.copyWith(bilingualOrder: selected.first),
              );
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
                    child: Text(
                      option.label,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                )
                .toList(growable: false),
            onChanged: (String? family) {
              _updateSubtitleStyle(
                style.copyWith(
                  fontFamily: family,
                  clearFontFamily: family == null,
                ),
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
            onChanged: (bool val) =>
                _updateSubtitleStyle(style.copyWith(bold: val)),
          ),
          const SizedBox(height: 10),
          _styleSectionLabel('文字颜色'),
          _colorDotRow(
            label: '原文颜色',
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
                        secondaryBold: style.effectiveSecondaryBold,
                        secondaryOutlineWidth:
                            style.effectiveSecondaryOutlineWidth,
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
            _styleSwitchRow(
              title: '译文加粗',
              value: style.effectiveSecondaryBold,
              onChanged: (val) =>
                  _updateSubtitleStyle(style.copyWith(secondaryBold: val)),
            ),
            _styleSectionLabel(
              '译文描边 (${style.effectiveSecondaryOutlineWidth.toStringAsFixed(1)} px)',
            ),
            Slider(
              key: const Key('subtitleSecondaryOutline'),
              value: style.effectiveSecondaryOutlineWidth.clamp(0, 6),
              max: 6,
              divisions: 12,
              onChanged: (val) => _updateSubtitleStyle(
                style.copyWith(secondaryOutlineWidth: val),
              ),
            ),
            _styleSectionLabel('译文颜色'),
            _colorDotRow(
              label: '译文颜色',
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
            onChanged: (bool val) =>
                _updateSubtitleStyle(style.copyWith(boxEnabled: val)),
          ),
          if (style.boxEnabled) ...[
            _styleSectionLabel('底框深浅'),
            Slider(
              key: const Key('subtitleBoxAlpha'),
              value: clampSubtitleValue(
                ((style.backgroundColor >> 24) & 0xFF) / 255.0,
                0.2,
                1.0,
              ),
              min: 0.2,
              max: 1.0,
              activeColor: StudioColors.primary,
              onChanged: (double val) {
                final int alpha = (val * 255).round().clamp(0, 255);
                _updateSubtitleStyle(
                  style.copyWith(
                    backgroundColor:
                        (alpha << 24) | (style.backgroundColor & 0x00FFFFFF),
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
                outlineWidth: val
                    ? (style.outlineWidth > 0 ? style.outlineWidth : 2.0)
                    : 0.0,
              ),
            ),
          ),
          if (style.outlineWidth > 0) ...[
            _styleSectionLabel(
              '描边粗细 (${style.outlineWidth.toStringAsFixed(1)})',
            ),
            Slider(
              key: const Key('subtitleOutlineWidth'),
              value: clampSubtitleValue(style.outlineWidth, 0.5, 6),
              min: 0.5,
              max: 6,
              activeColor: StudioColors.primary,
              onChanged: (double val) =>
                  _updateSubtitleStyle(style.copyWith(outlineWidth: val)),
            ),
          ],
          const SizedBox(height: 14),
          _styleSectionLabel('位置'),
          SegmentedButton<SubtitlePosition>(
            segments: SubtitlePosition.values
                .map(
                  (SubtitlePosition pos) => ButtonSegment<SubtitlePosition>(
                    value: pos,
                    label: Text(
                      pos.label,
                      style: const TextStyle(fontSize: 11),
                    ),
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
              onChanged: (double val) =>
                  _updateSubtitleStyle(style.copyWith(bottomMargin: val)),
            ),
          ],
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// 五色色点行；原文与译文两处共用。
  Widget _colorDotRow({
    required String label,
    required int selected,
    required ValueChanged<int> onPick,
  }) {
    return Wrap(
      spacing: 10,
      children: [
        for (final color in _subtitleTextColors.entries)
          Semantics(
            label: '$label，${color.value}',
            selected: selected == color.key,
            button: true,
            child: Tooltip(
              message: color.value,
              excludeFromSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onPick(color.key),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Color(color.key),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected == color.key
                          ? StudioColors.primary
                          : StudioColors.chromeOutlineStrong,
                      width: selected == color.key ? 2.5 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _styleSectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: StudioColors.textPrimary,
        ),
      ),
    );
  }

  Widget _styleSwitchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(
        title,
        style: TextStyle(fontSize: 12, color: StudioColors.textPrimary),
      ),
      value: value,
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeTrackColor: StudioColors.primary,
      onChanged: onChanged,
    );
  }
}
