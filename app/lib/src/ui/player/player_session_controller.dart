/// 播放器会话状态中心：统一收敛媒体、字幕、识别进度与播放器操作，
/// 消除顶层壳层向播放器透传 40+ 个参数的耦合。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/player/player_recognition.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/settings/app_settings.dart'
    show ReaderPreferences;
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/video/audio_peaks.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/watermark.dart';

class PlayerSessionController extends ChangeNotifier {
  PlayerSessionController({
    required this.playback,
    String videoTitle = '当前影片',
    TranscriptionResult? result,
    bool isTranscribing = false,
    double? progress,
    String statusText = '',
    String sourceLanguage = '未知语种',
    String targetLanguage = '简体中文',
    String? itemDirectory,
    List<LibraryClip> clips = const <LibraryClip>[],
    RemoteSourceRef? remoteSource,
    String? ytDlpPath,
    this.directUrlResolver,
    this.audioPeaksLoader,
    TimelineEditorController? editor,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
    this.onBack,
    this.onOpenLocalFile,
    this.onTimingChanged,
    this.onUndoTiming,
    this.onRedoTiming,
    this.onTranscribe,
    this.onTranslate,
    this.onChooseTranslationLanguage,
    this.onExportFormat,
    this.onExport,
    this.onSaveProject,
    this.onDiagnostics,
    this.onHistory,
    bool historyAvailable = false,
    List<String> recentProjects = const <String>[],
    this.onOpenRecentProject,
    this.onSettings,
    this.onSaveClip,
    this.onSuggestHighlights,
    this.onRetranslateSegment,
    this.onImportSubtitle,
    this.onEncodeHardSubtitles,
    this.onRemoteSourceChanged,
    this.pickEditorSourceFile,
    this.pickEditorProjectFile,
    this.pickEditorSubtitleFile,
    this.pickEditorExportPath,
    this.onOpenNetworkStream,
    this.shouldFullscreenOnOpen,
    this.loadReaderPreferences,
    this.saveReaderPreferences,
    this.loadSubtitleStyle,
    this.onSubtitleStyleChanged,
  }) {
    _videoTitle = videoTitle;
    _result = result;
    _isTranscribing = isTranscribing;
    _progress = progress;
    _statusText = statusText;
    _sourceLanguage = sourceLanguage;
    _targetLanguage = targetLanguage;
    _itemDirectory = itemDirectory;
    _clips = clips;
    _remoteSource = remoteSource;
    _ytDlpPath = ytDlpPath;
    _editor = editor;
    _watermark = watermark;
    _watermarkFontFile = watermarkFontFile;
    _historyAvailable = historyAvailable;
    _recentProjects = recentProjects;
  }

  final VideoPlaybackController playback;
  final DirectUrlResolver? directUrlResolver;
  final Future<AudioPeaks> Function(String path)? audioPeaksLoader;

  VoidCallback? onBack;
  VoidCallback? onOpenLocalFile;
  void Function(int index, double start, double end)? onTimingChanged;
  VoidCallback? onUndoTiming;
  VoidCallback? onRedoTiming;
  VoidCallback? onTranscribe;
  PlayerRecognition? recognition;
  String? recognitionError;
  VoidCallback? onCancelRecognition;
  void Function(Duration start, Duration? end)? onRecognizeRange;
  VoidCallback? onTranslate;
  VoidCallback? onChooseTranslationLanguage;
  ValueChanged<String>? onExportFormat;
  String? subtitleStorage;
  VoidCallback? onExport;
  VoidCallback? onSaveProject;
  VoidCallback? onDiagnostics;
  VoidCallback? onHistory;
  ValueChanged<String>? onOpenRecentProject;
  VoidCallback? onSettings;

  /// 写入成功后才允许播放器清空标记并回放。
  Future<bool> Function(LibraryClip)? onSaveClip;
  Future<HighlightSuggestions> Function(TranscriptionResult, Duration)?
  onSuggestHighlights;
  void Function(int index)? onRetranslateSegment;
  VoidCallback? onImportSubtitle;
  VoidCallback? onEncodeHardSubtitles;
  ValueChanged<RemoteSourceRef>? onRemoteSourceChanged;
  Future<String?> Function()? pickEditorSourceFile;
  Future<String?> Function()? pickEditorProjectFile;
  Future<String?> Function()? pickEditorSubtitleFile;
  Future<String?> Function(String suggestedName)? pickEditorExportPath;
  ValueChanged<String>? onOpenNetworkStream;
  Future<bool> Function(String mediaPath)? shouldFullscreenOnOpen;
  String? subtitleMedia;
  PlaybackSubtitles subtitlePreferences = const PlaybackSubtitles();
  ValueChanged<PlaybackSubtitles>? onSubtitlePreferences;
  String? subtitleIssue;
  String? subtitleSource;
  VoidCallback? onRestoreSubtitleDraft;
  Future<ReaderPreferences?> Function()? loadReaderPreferences;
  Future<void> Function(ReaderPreferences)? saveReaderPreferences;
  Future<SubtitleStyle> Function()? loadSubtitleStyle;
  ValueChanged<SubtitleStyle>? onSubtitleStyleChanged;

  late String _videoTitle;
  TranscriptionResult? _result;
  late bool _isTranscribing;
  double? _progress;
  late String _statusText;
  late String _sourceLanguage;
  late String _targetLanguage;
  String? _itemDirectory;
  late List<LibraryClip> _clips;
  RemoteSourceRef? _remoteSource;
  String? _ytDlpPath;
  TimelineEditorController? _editor;
  late WatermarkSettings _watermark;
  late String _watermarkFontFile;
  late bool _historyAvailable;
  late List<String> _recentProjects;

  String get videoTitle => _videoTitle;
  ({String path, String text})? _subtitleNotice;

  /// 外部打开媒体和字幕时，载入可能早于播放器首帧。提示仅交给对应影片一次。
  void subtitleImported(String media, {String text = '已载入字幕'}) {
    _subtitleNotice = (path: media, text: text);
    notifyListeners();
  }

  int _skippedFiles = 0;

  void filesSkipped(int count) {
    _skippedFiles = count;
    notifyListeners();
  }

  int takeSkippedFiles() {
    final count = _skippedFiles;
    _skippedFiles = 0;
    return count;
  }

  String? takeSubtitleNotice() {
    final notice = _subtitleNotice;
    _subtitleNotice = null;
    return notice?.path == playback.filePath ? notice?.text : null;
  }

  TranscriptionResult? get result => _result;
  bool get isTranscribing => _isTranscribing;
  double? get progress => _progress;
  String get statusText => _statusText;
  String get sourceLanguage => _sourceLanguage;
  String get targetLanguage => _targetLanguage;
  String? get itemDirectory => _itemDirectory;
  List<LibraryClip> get clips => _clips;
  RemoteSourceRef? get remoteSource => _remoteSource;
  String? get ytDlpPath => _ytDlpPath;
  TimelineEditorController? get editor => _editor;
  WatermarkSettings get watermark => _watermark;
  String get watermarkFontFile => _watermarkFontFile;
  bool get historyAvailable => _historyAvailable;
  List<String> get recentProjects => _recentProjects;

  /// 同步外部状态快照；仅当关键状态变化时通知订阅方。
  void syncState({
    required String videoTitle,
    required TranscriptionResult? result,
    required bool isTranscribing,
    required double? progress,
    required String statusText,
    required String sourceLanguage,
    required String targetLanguage,
    required String? itemDirectory,
    required List<LibraryClip> clips,
    required RemoteSourceRef? remoteSource,
    required String? ytDlpPath,
    required TimelineEditorController? editor,
    required WatermarkSettings watermark,
    required String watermarkFontFile,
    required bool historyAvailable,
    required List<String> recentProjects,
    VoidCallback? onTranscribe,
    PlayerRecognition? recognition,
    String? recognitionError,
    VoidCallback? onCancelRecognition,
    void Function(Duration start, Duration? end)? onRecognizeRange,
    ValueChanged<RemoteSourceRef>? onRemoteSourceChanged,
  }) {
    _videoTitle = videoTitle;
    _result = result;
    _isTranscribing = isTranscribing;
    _progress = progress;
    _statusText = statusText;
    _sourceLanguage = sourceLanguage;
    _targetLanguage = targetLanguage;
    _itemDirectory = itemDirectory;
    _clips = clips;
    _remoteSource = remoteSource;
    _ytDlpPath = ytDlpPath;
    _editor = editor;
    _watermark = watermark;
    _watermarkFontFile = watermarkFontFile;
    _historyAvailable = historyAvailable;
    _recentProjects = recentProjects;
    this.onTranscribe = onTranscribe;
    this.recognition = recognition;
    this.recognitionError = recognitionError;
    this.onCancelRecognition = onCancelRecognition;
    this.onRecognizeRange = onRecognizeRange;
    this.onRemoteSourceChanged = onRemoteSourceChanged;
  }
}
