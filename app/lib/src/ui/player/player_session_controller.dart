/// 播放器会话状态中心：统一收敛媒体、字幕、识别进度与播放器操作，
/// 消除顶层壳层向播放器透传 40+ 个参数的耦合。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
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
    String sourceLanguage = '中文',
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
    this.onTranscribe,
    this.onTranslate,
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
    this.pickEditorExportPath,
    this.onOpenNetworkStream,
    this.shouldFullscreenOnOpen,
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
  VoidCallback? onTranscribe;
  VoidCallback? onTranslate;
  VoidCallback? onExport;
  VoidCallback? onSaveProject;
  VoidCallback? onDiagnostics;
  VoidCallback? onHistory;
  ValueChanged<String>? onOpenRecentProject;
  VoidCallback? onSettings;
  ValueChanged<LibraryClip>? onSaveClip;
  Future<HighlightSuggestions> Function(TranscriptionResult, Duration)?
  onSuggestHighlights;
  void Function(int index)? onRetranslateSegment;
  VoidCallback? onImportSubtitle;
  VoidCallback? onEncodeHardSubtitles;
  ValueChanged<RemoteSourceRef>? onRemoteSourceChanged;
  Future<String?> Function()? pickEditorSourceFile;
  Future<String?> Function(String suggestedName)? pickEditorExportPath;
  ValueChanged<String>? onOpenNetworkStream;
  Future<bool> Function(String mediaPath)? shouldFullscreenOnOpen;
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
    this.onRemoteSourceChanged = onRemoteSourceChanged;
  }
}
