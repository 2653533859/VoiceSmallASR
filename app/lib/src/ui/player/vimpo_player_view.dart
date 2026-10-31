/// Vimpo 1:1 像素级播放视口与专业侧栏抽屉（对齐 Vimpo PlayerWindow 规范）。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/studio/studio_inspector.dart';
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
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/remote_refill.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/video/watermark.dart';

enum VimpoPlayerMode { cinema, studio, edit }
enum VimpoSidebarTab { transcript, clips, style }

class VimpoPlayerView extends StatefulWidget {
  const VimpoPlayerView({
    super.key,
    required this.controller,
    this.result,
    required this.videoTitle,
    this.initialMode = VimpoPlayerMode.cinema,
    this.sourceLanguage = '日本語',
    this.targetLanguage = '简体中文',
    this.onBack,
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
  });

  final VideoPlaybackController controller;
  final TranscriptionResult? result;
  final String videoTitle;
  final VimpoPlayerMode initialMode;
  final String sourceLanguage;
  final String targetLanguage;
  final VoidCallback? onBack;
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
  final String? itemDirectory;
  final List<LibraryClip> clips;
  final ValueChanged<LibraryClip>? onSaveClip;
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

  /// 多轨剪辑工程。剪辑是播放器内的一个模式（影院/工作室之外的第三格）；
  /// 为空时工具栏不显示「剪辑」胶囊。
  final TimelineEditorController? editor;

  /// 剪辑模式里选素材（视频/音频）的路径选择回调。
  final Future<String?> Function()? pickEditorSourceFile;

  /// 剪辑模式里问导出落盘路径（给建议文件名）。为空时导出按钮禁用。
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
  bool _sidebarOpen = true;
  VimpoSidebarTab _activeTab = VimpoSidebarTab.transcript;
  VideoSubtitleDisplayMode _subtitleDisplayMode = VideoSubtitleDisplayMode.bilingual;
  StudioStyleConfig _studioStyle = const StudioStyleConfig();
  final ScrollController _transcriptScroll = ScrollController();
  int? _lastActiveIndex;
  FrameSetMeta? _frames;

  SubtitleStyle get _effectiveSubtitleStyle {
    return SubtitleStyle(
      fontSize: _studioStyle.fontSize,
      textColor: 0xFFFFFFFF,
      backgroundColor: _studioStyle.hasBackgroundBox ? 0x99000000 : 0x00000000,
      position: SubtitlePosition.bottom,
    );
  }
  String? _framesDirectory;

  /// 已发起抽帧的（条目目录, 视频路径）。同一媒体只抽一次，换了才重抽。
  String? _framesRequestedDirectory;
  String? _framesRequestedVideo;
  final ClipMarker _clipMarker = ClipMarker();

  /// 只有声音时的波形。按媒体路径缓存，来回切不重复解码。
  final AudioPeakCache _peakCache = AudioPeakCache();
  AudioPeaks _peaks = AudioPeaks.empty;
  bool _peaksLoading = false;
  String? _peaksPath;
  int _peaksGeneration = 0;

  /// 当前媒体的网页来源。解析出的新直链也会更新到这份副本上。
  RemoteSourceRef? _remoteSource;
  bool _refillingPicture = false;
  String? _refillError;

  /// 自动续播的闸门：一段播放里最多自动重解析两次。
  final RefillGuard _refillGuard = RefillGuard();
  StreamSubscription<String>? _playbackErrorSubscription;

  @override
  void initState() {
    super.initState();
    _remoteSource = widget.remoteSource;
    widget.controller.addListener(_onPlaybackUpdate);
    _playbackErrorSubscription = widget.controller.playbackErrors.listen(
      _onPlaybackError,
    );
    _clipMarker.addListener(_onMarkerUpdate);
    _maybeLoadFrames();
    _onVideoChanged();
  }

  @override
  void didUpdateWidget(covariant VimpoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 不能拿 oldWidget.controller.filePath 比：父级复用同一个控制器实例，
    // 两边读到的是同一个当前值，永远相等。换媒体由 _maybeLoadFrames 按记录的路径判断。
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onPlaybackUpdate);
      widget.controller.addListener(_onPlaybackUpdate);
      unawaited(_playbackErrorSubscription?.cancel());
      _playbackErrorSubscription = widget.controller.playbackErrors.listen(
        _onPlaybackError,
      );
    }
    if (widget.remoteSource != oldWidget.remoteSource) {
      _remoteSource = widget.remoteSource;
      _refillGuard.reset();
      if (mounted) setState(() => _refillError = null);
    }
    _maybeLoadFrames();
    _onVideoChanged();
  }

  @override
  void dispose() {
    _peaksGeneration++;
    widget.controller.removeListener(_onPlaybackUpdate);
    unawaited(_playbackErrorSubscription?.cancel());
    _clipMarker.removeListener(_onMarkerUpdate);
    _clipMarker.dispose();
    _transcriptScroll.dispose();
    super.dispose();
  }

  void _onMarkerUpdate() {
    if (mounted) setState(() {});
  }

  /// 条目目录、视频路径齐全且时长已知时抽帧；换了媒体先清掉旧帧再抽。
  ///
  /// 时长必须等后端报上来：open() 刚返回时 duration 还是 0，按 0 抽出来的帧
  /// 间隔退化成 1 秒、只覆盖片头，而且会被写进缓存反复复用。
  void _maybeLoadFrames() {
    final String? dir = widget.itemDirectory;
    final String? video = widget.controller.filePath;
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
    if (widget.controller.duration <= Duration.zero) return;
    _framesRequestedDirectory = dir;
    _framesRequestedVideo = video;
    unawaited(_loadFrames(dir, video, widget.controller.duration));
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
    _maybeLoadFrames();
    _onVideoChanged();
    final List<Segment> segments = widget.result?.segments ?? const <Segment>[];
    final Segment? current = activeSegment(segments, widget.controller.position);
    if (current != null && current.index != _lastActiveIndex) {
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
    final String? path = widget.controller.filePath;
    if (path == _peaksPath) return;
    _peaksPath = path;
    _peaksGeneration++;
    _refillGuard.reset();
    if (!mounted) return;
    setState(() {
      _peaks = AudioPeaks.empty;
      _peaksLoading = false;
      _refillError = null;
    });
    if (path == null || widget.controller.isRemote || !isAudioOnlyFile(path)) {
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
        widget.audioPeaksLoader ?? loadAudioPeaks;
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
    if (!widget.controller.usingPictureOverride) {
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
    final DirectUrlResolver? injected = widget.directUrlResolver;
    if (injected != null) return injected;
    final String executable = (widget.ytDlpPath ?? '').trim();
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
      final bool ok = await widget.controller.usePictureOverride(
        resolved.directUrl,
      );
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _refillError = widget.controller.errorText ?? context.ui('画面打不开');
        });
        return;
      }
      _remoteSource = resolved;
      widget.onRemoteSourceChanged?.call(resolved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _refillError = '$error');
    } finally {
      if (mounted) setState(() => _refillingPicture = false);
    }
  }

  /// 切回本地文件：只有声音时画面收起来，声音仍是本地音轨。
  Future<void> _useLocalPicture() async {
    final bool ok = await widget.controller.usePictureOverride(null);
    if (!mounted) return;
    setState(() {
      _refillError = ok
          ? null
          : (widget.controller.errorText ?? context.ui('切回本地失败'));
    });
  }

  /// 让用户填来源网页地址，补上「早年入库、没记来源」的条目。
  Future<void> _editRemoteSource() async {
    final String? pageUrl = await showDialog<String>(
      context: context,
      builder: (BuildContext context) =>
          _RemoteSourceDialog(initialValue: _remoteSource?.pageUrl ?? ''),
    );
    if (pageUrl == null || !mounted) return;
    final RemoteSourceRef next = RemoteSourceRef(pageUrl: pageUrl);
    setState(() {
      _remoteSource = next;
      _refillError = null;
    });
    widget.onRemoteSourceChanged?.call(next);
  }

  /// 波形下面那行小字：说明只有声音，以及波形画到哪。
  String _waveformHint() {
    if (_peaksLoading) return context.ui('只有声音 · 正在生成波形…');
    if (_peaks.isEmpty) return context.ui('只有声音，没有画面');
    final Duration total = widget.controller.duration;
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
        child: Row(
          children: <Widget>[
            Icon(
              online ? Icons.cloud_done_outlined : Icons.graphic_eq,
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
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _refillError == null
                      ? StudioColors.textMuted
                      : theme.colorScheme.error,
                ),
              ),
            ),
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
      ),
    );
  }

  /// 直接播一个网络地址（mp4 直链或 m3u8 都行）。
  Future<void> _openNetworkStream() async {
    final String? url = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => const _NetworkStreamDialog(),
    );
    if (url == null || !mounted) return;
    widget.onOpenNetworkStream?.call(url);
  }

  String _formatSeconds(double seconds) {
    final int s = seconds.floor();
    final int m = s ~/ 60;
    final int rem = s % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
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
  }

  void _toggleSpeed() {
    final double cur = widget.controller.rate;
    final double next = cur >= 2.0 ? 1.0 : (cur == 1.0 ? 1.25 : (cur == 1.25 ? 1.5 : 2.0));
    unawaited(widget.controller.setRate(next));
  }

  void _copyAllTranscript() {
    final List<Segment> segments = widget.result?.segments ?? const <Segment>[];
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
    final double currentSec = widget.controller.position.inMicroseconds / 1000000.0;
    final double totalSec = widget.controller.duration.inMicroseconds / 1000000.0;
    final List<Segment> segments = widget.result?.segments ?? const <Segment>[];
    final Segment? current = activeSegment(segments, widget.controller.position);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: <Widget>[
          // 顶部标题与模式胶囊栏
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            color: const Color(0xFF141210),
            child: Row(
              children: <Widget>[
                if (widget.onBack != null)
                  IconButton(
                    key: const Key('playerBackButton'),
                    tooltip: '返回影视库',
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 14, color: Color(0xFF9E968F)),
                    onPressed: widget.onBack,
                  ),
                Expanded(
                  child: Text(
                    widget.videoTitle,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFEDEDED),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // 居中模式胶囊：[ 影院 | 工作室 ]
                Container(
                  height: 32,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF26211E),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF332D29), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildModePill(
                        mode: VimpoPlayerMode.cinema,
                        label: '影院',
                        icon: Icons.movie_outlined,
                      ),
                      _buildModePill(
                        mode: VimpoPlayerMode.studio,
                        label: '工作室',
                        icon: Icons.tune_rounded,
                      ),
                      if (widget.editor != null)
                        _buildModePill(
                          mode: VimpoPlayerMode.edit,
                          label: '剪辑',
                          icon: Icons.edit_rounded,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (widget.onOpenNetworkStream != null)
                          IconButton(
                            key: const Key('videoOpenStream'),
                            tooltip: '打开网络地址',
                            icon: const Icon(Icons.wifi_tethering, size: 18, color: Color(0xFF9E968F)),
                            onPressed: _openNetworkStream,
                          ),
                        if (widget.onImportSubtitle != null)
                          IconButton(
                            tooltip: '导入字幕',
                            icon: const Icon(Icons.subtitles_outlined, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onImportSubtitle,
                          ),
                        if (widget.onEncodeHardSubtitles != null)
                          IconButton(
                            tooltip: '压制硬字幕',
                            icon: const Icon(Icons.movie_filter_outlined, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onEncodeHardSubtitles,
                          ),
                        if (widget.onExport != null)
                          IconButton(
                            key: const Key('playerExportButton'),
                            tooltip: '导出字幕',
                            icon: const Icon(Icons.download_rounded, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onExport,
                          ),
                        if (widget.onSaveProject != null)
                          IconButton(
                            key: const Key('playerSaveButton'),
                            tooltip: '保存项目',
                            icon: const Icon(Icons.save_outlined, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onSaveProject,
                          ),
                        if (widget.recentProjects.isNotEmpty)
                          PopupMenuButton<String>(
                            key: const Key('recentProjects'),
                            tooltip: '最近项目',
                            icon: const Icon(Icons.history_rounded, size: 18, color: Color(0xFF9E968F)),
                            onSelected: widget.onOpenRecentProject,
                            itemBuilder: (BuildContext context) {
                              return widget.recentProjects.map((String path) {
                                final String name = path.split('/').last.split('\\').last;
                                return PopupMenuItem<String>(
                                  value: path,
                                  child: Text(name, style: const TextStyle(fontSize: 12)),
                                );
                              }).toList();
                            },
                          ),
                        if (widget.onDiagnostics != null)
                          IconButton(
                            key: const Key('performanceDiagnostics'),
                            tooltip: '性能诊断报告',
                            icon: const Icon(Icons.speed_rounded, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onDiagnostics,
                          ),
                        if (widget.historyAvailable && widget.onHistory != null)
                          IconButton(
                            key: const Key('performanceHistory'),
                            tooltip: '性能历史',
                            icon: const Icon(Icons.timeline_rounded, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onHistory,
                          ),
                        if (widget.onSettings != null)
                          IconButton(
                            tooltip: '设置',
                            icon: const Icon(Icons.settings_outlined, size: 18, color: Color(0xFF9E968F)),
                            onPressed: widget.onSettings,
                          ),
                        IconButton(
                          tooltip: '影片信息',
                          icon: const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF9E968F)),
                          onPressed: () {
                            showDialog<void>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: const Color(0xFF211D1A),
                                title: const Text('影片信息', style: TextStyle(color: Color(0xFFEDEDED), fontSize: 14)),
                                content: Text(
                                  '标题: ${widget.videoTitle}\n时长: ${_formatSeconds(totalSec)}\n字幕: ${widget.result?.length ?? 0} 句\n语言: ${widget.sourceLanguage} → ${widget.targetLanguage}',
                                  style: const TextStyle(color: Color(0xFF9E968F), fontSize: 12),
                                ),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          tooltip: _sidebarOpen ? '收起侧栏' : '展开侧栏',
                          icon: Icon(
                            _sidebarOpen ? Icons.view_sidebar_rounded : Icons.view_sidebar_outlined,
                            size: 18,
                            color: _sidebarOpen ? const Color(0xFFD97706) : const Color(0xFF9E968F),
                          ),
                          onPressed: () => setState(() => _sidebarOpen = !_sidebarOpen),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // 网络串流的说明条：需要本地文件的能力（抽帧、片段、字幕缓存、识别）都不可用
          if (widget.controller.isRemote)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: const Color(0xFF191614),
              alignment: Alignment.centerLeft,
              child: const Text(
                '网络串流：抽帧、片段标记、字幕缓存与自动识别都需要本地文件，当前不可用',
                key: Key('videoStreamNotice'),
                style: TextStyle(fontSize: 12, color: Color(0xFF9E968F)),
              ),
            ),

          // 主视口区域
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 视口主体 (影院 or 工作室)
                Expanded(
                  child: _mode == VimpoPlayerMode.cinema
                      ? _buildCinemaSurface(current, currentSec, totalSec)
                      : _mode == VimpoPlayerMode.studio || widget.editor == null
                          ? _buildStudioSurface(current, currentSec, totalSec)
                          : EditorPage(
                              controller: widget.editor!,
                              pickSourceFile: widget.pickEditorSourceFile,
                              pickExportPath: widget.pickEditorExportPath,
                              watermark: widget.watermark,
                              watermarkFontFile: widget.watermarkFontFile,
                            ),
                ),

                // 右侧专业抽屉 (文稿 / 精彩片段 / 字幕样式)
                // 剪辑模式下收起：那是工程编辑界面，不是看片。
                if (_sidebarOpen && _mode != VimpoPlayerMode.edit)
                  Container(
                    width: 340,
                    decoration: const BoxDecoration(
                      color: Color(0xFF191614),
                      border: Border(
                        left: BorderSide(color: Color(0xFF26211E), width: 1),
                      ),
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
                              color: const Color(0xFF24201D),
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
                        if (widget.controller.filePath != null &&
                            (widget.controller.isLocalAudioOnly ||
                                widget.controller.usingPictureOverride))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: _buildPictureSourceBar(widget.controller),
                          ),

                        // 内容呈现区
                        Expanded(
                          child: switch (_activeTab) {
                            VimpoSidebarTab.transcript => _buildTranscriptTabContent(),
                            VimpoSidebarTab.clips => _buildClipsTabContent(),
                            VimpoSidebarTab.style => _buildStyleTabContent(),
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModePill({
    required VimpoPlayerMode mode,
    required String label,
    required IconData icon,
  }) {
    final bool active = _mode == mode;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _mode = mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: BoxDecoration(
          color: active ? const Color(0xFFD97706) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? const Color(0xFF141210) : const Color(0xFF9E968F),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarTabPill(VimpoSidebarTab tab, String label) {
    final bool active = _activeTab == tab;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _activeTab = tab),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? const Color(0xFF382A1C) : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: active ? Border.all(color: const Color(0x60D97706), width: 0.8) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? const Color(0xFFFFFBEB) : const Color(0xFF9E968F),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCinemaSurface(Segment? current, double currentSec, double totalSec) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 底层视频画面与字幕
        VideoSurface(
          controller: widget.controller,
          current: current,
          style: _effectiveSubtitleStyle,
          displayMode: _subtitleDisplayMode,
          quarterTurns: 0,
          // 只有声音、且还没联网补上画面时才铺波形；补上画面后
          // 波形让位，别挡住真正的画面。
          backdrop: widget.controller.isLocalAudioOnly &&
                  !widget.controller.usingPictureOverride
              ? AudioWaveform(
                  peaks: _peaks,
                  position: widget.controller.position,
                  duration: widget.controller.duration,
                  loading: _peaksLoading,
                  onSeek: (Duration target) =>
                      unawaited(widget.controller.seek(target)),
                  hint: _waveformHint(),
                )
              : null,
          controls: null,
        ),

        // 居中大播放按钮 (暂停状态时可见)
        if (!widget.controller.playing)
          Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(36),
              onTap: () => unawaited(widget.controller.playOrPause()),
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1.5),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 44,
                  color: Colors.white,
                ),
              ),
            ),
          ),

        // 底部悬浮 HUD 控制栏
        Positioned(
          left: 16,
          right: 16,
          bottom: 16,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: const Color(0xCC181512),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x40332D29), width: 1),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  IconButton(
                    icon: Icon(
                      widget.controller.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    onPressed: () => unawaited(widget.controller.playOrPause()),
                  ),
                  IconButton(
                    tooltip: '上一帧 ([)',
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 18),
                    onPressed: () => unawaited(widget.controller.stepFrames(-1)),
                  ),
                  IconButton(
                    tooltip: '下一帧 (])',
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 18),
                    onPressed: () => unawaited(widget.controller.stepFrames(1)),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${_formatSeconds(currentSec)} / ${_formatSeconds(totalSec)}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: Color(0xFFEDEDED),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 200,
                    child: HighlightScrubber(
                      duration: widget.controller.duration,
                      position: widget.controller.position,
                      clips: widget.clips,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      onSeek: (Duration pos) => unawaited(widget.controller.seek(pos)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 语言药丸
                  InkWell(
                    key: const Key('videoSubtitleLoadMode'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: _toggleSubtitleMode,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF26211E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(Icons.chat_bubble_outline_rounded, size: 12, color: Color(0xFFD97706)),
                          const SizedBox(width: 4),
                          Text(
                            switch (_subtitleDisplayMode) {
                              VideoSubtitleDisplayMode.bilingual => '中文 · 双语',
                              VideoSubtitleDisplayMode.original => '原声字幕',
                              VideoSubtitleDisplayMode.translation => '纯译文',
                              VideoSubtitleDisplayMode.off => '字幕关闭',
                            },
                            style: const TextStyle(fontSize: 10.5, color: Color(0xFFEDEDED), fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 倍速
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _toggleSpeed,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF26211E),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${widget.controller.rate.toStringAsFixed(widget.controller.rate == 1.0 ? 0 : 2)}x',
                        style: const TextStyle(fontSize: 11, color: Color(0xFFEDEDED), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 全屏
                  IconButton(
                    tooltip: '全屏播放',
                    icon: const Icon(Icons.fullscreen_rounded, size: 20, color: Colors.white),
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStudioSurface(Segment? current, double currentSec, double totalSec) {
    return Column(
      children: <Widget>[
        // 上部视频监视
        Expanded(
          child: VideoSurface(
            controller: widget.controller,
            current: current,
            style: _effectiveSubtitleStyle,
            displayMode: _subtitleDisplayMode,
            quarterTurns: 0,
            // 只有声音、且还没联网补上画面时才铺波形；补上画面后
            // 波形让位，别挡住真正的画面。
            backdrop: widget.controller.isLocalAudioOnly &&
                    !widget.controller.usingPictureOverride
                ? AudioWaveform(
                    peaks: _peaks,
                    position: widget.controller.position,
                    duration: widget.controller.duration,
                    loading: _peaksLoading,
                    onSeek: (Duration target) =>
                        unawaited(widget.controller.seek(target)),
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
          decoration: const BoxDecoration(
            color: Color(0xFF141210),
            border: Border(
              top: BorderSide(color: Color(0xFF26211E)),
              bottom: BorderSide(color: Color(0xFF26211E)),
            ),
          ),
          child: FrameTimeline(
            duration: widget.controller.duration,
            position: widget.controller.position,
            frames: _frames,
            framesDirectory: _framesDirectory,
            clips: widget.clips,
            markIn: _clipMarker.markIn,
            markOut: _clipMarker.markOut,
            frameHeight: 48,
            onSeek: (Duration pos) => unawaited(widget.controller.seek(pos)),
          ),
        ),
        // 下部常驻多轨时间轴
        StudioTimeline(
          controller: widget.controller,
          segments: widget.result?.segments ?? const <Segment>[],
          duration: totalSec,
          onSeek: (Duration pos) => unawaited(widget.controller.seek(pos)),
          onTimingChanged: widget.onTimingChanged,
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
    final double totalSec = widget.controller.duration.inMicroseconds / 1000000.0;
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
                  color: const Color(0xFF24201D),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0xFF332D29), width: 0.8),
                ),
                child: Text(
                  '${widget.targetLanguage} · ${widget.sourceLanguage}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFB5ACA2),
                  ),
                ),
              ),
              if (widget.onTranslate != null)
                TextButton.icon(
                  key: const Key('translateSubtitle'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: const Icon(Icons.translate_rounded, size: 12, color: Color(0xFFD97706)),
                  label: const Text('翻译为中文', style: TextStyle(fontSize: 11, color: Color(0xFFD97706))),
                  onPressed: widget.onTranslate,
                ),
              if (widget.onExport != null)
                TextButton.icon(
                  key: const Key('exportSubtitle'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: const Icon(Icons.file_upload_outlined, size: 12, color: Color(0xFF9E968F)),
                  label: const Text('导出字幕', style: TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                  onPressed: widget.onExport,
                ),
              if (widget.onSaveProject != null)
                TextButton.icon(
                  key: const Key('saveProject'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  icon: const Icon(Icons.save_outlined, size: 12, color: Color(0xFF9E968F)),
                  label: const Text('保存项目', style: TextStyle(fontSize: 11, color: Color(0xFF9E968F))),
                  onPressed: widget.onSaveProject,
                ),
              IconButton(
                tooltip: '复制完整字幕文稿',
                icon: const Icon(Icons.copy_rounded, size: 13, color: Color(0xFF9E968F)),
                onPressed: _copyAllTranscript,
              ),
            ],
          ),
        ),
        const Divider(color: Color(0xFF26211E), height: 1),
        // 逐字稿行列表 (左侧时间码，右侧上译文下原文)
        if (widget.isTranscribing)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFD97706)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.progress != null
                        ? '语音识别中 ${(widget.progress! * 100).toInt()}%'
                        : '正在进行离线语音识别…',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFEDEDED), fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.statusText.trim().isNotEmpty ? widget.statusText : '稍候片刻，字幕将自动同步呈现',
                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF9E968F)),
                  ),
                ],
              ),
            ),
          )
        else if (widget.result == null || widget.result!.segments.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.subtitles_off_outlined, size: 36, color: Color(0xFF6B635B)),
                  const SizedBox(height: 10),
                  const Text('当前视频暂无字幕分段', style: TextStyle(fontSize: 12, color: Color(0xFF9E968F))),
                  if (widget.onTranscribe != null) ...<Widget>[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: widget.onTranscribe,
                      icon: const Icon(Icons.transcribe_rounded, size: 14, color: Color(0xFFD97706)),
                      label: const Text('开始识别字幕', style: TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED))),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF38322D)),
                        backgroundColor: const Color(0xFF211D1A),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          Expanded(
            child: ListView.separated(
              controller: _transcriptScroll,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: widget.result!.segments.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (BuildContext context, int index) {
                final Segment s = widget.result!.segments[index];
              final bool isActive = index == _lastActiveIndex;
              final String timecode = _formatSeconds(s.start);
              final String trans = s.translation ?? '';

              return InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  unawaited(widget.controller.seek(
                    Duration(microseconds: (s.start * 1000000).round()),
                  ));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: isActive ? const Color(0xFF29221D) : Colors.transparent,
                    borderRadius: BorderRadius.circular(6),
                    border: isActive ? Border.all(color: const Color(0x60D97706), width: 0.8) : null,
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
                            color: isActive ? const Color(0xFFF59E0B) : const Color(0xFF6B635B),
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
                                color: isActive ? Colors.white : const Color(0xFFD4CDC5),
                                height: 1.3,
                              ),
                            ),
                            if (trans.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 2),
                              Text(
                                s.text,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF7A7269),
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
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontFamily: 'monospace',
                                    color: Color(0xFF6B635B),
                                  ),
                                ),
                                if (s.language.trim().isNotEmpty) ...<Widget>[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF211D1A),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      s.language == 'yue' ? '粤语' : s.language,
                                      style: const TextStyle(fontSize: 9, color: Color(0xFF9E968F)),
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
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.copy_rounded, color: Color(0xFF6B635B)),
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
                          if (widget.onRetranslateSegment != null)
                            IconButton(
                              tooltip: '单句重新翻译',
                              iconSize: 15,
                              constraints: const BoxConstraints(maxWidth: 26, maxHeight: 26),
                              padding: EdgeInsets.zero,
                              icon: const Icon(Icons.refresh_rounded, color: Color(0xFF6B635B)),
                              onPressed: () => widget.onRetranslateSegment?.call(index),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const Divider(color: Color(0xFF26211E), height: 1),
        // 底部统计与状态栏
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: const Color(0xFF141210),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${widget.result?.segments.length ?? 0} 段　音频 ${(widget.result != null && widget.result!.duration > 0 ? widget.result!.duration : totalSec).toStringAsFixed(2)}s',
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF7A7269), fontFamily: 'monospace'),
                    ),
                    Text(
                      widget.statusText.trim().isNotEmpty
                          ? widget.statusText
                          : (widget.isTranscribing
                              ? '识别中…'
                              : (widget.result != null
                                  ? '识别完成：${widget.result!.segments.length} 段'
                                  : '就绪')),
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF9E968F)),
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
    final List<LibraryClip> clips = widget.clips;
    final Duration? markIn = _clipMarker.markIn;
    final Duration? markOut = _clipMarker.markOut;

    return Column(
      children: <Widget>[
        if (_clipMarker.hasFullRange)
          Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF2B221B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFD97706), width: 0.8),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.bookmark_add_rounded, color: Color(0xFFD97706), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '当前区间: ${formatClipTimestamp(markIn!)} - ${formatClipTimestamp(markOut!)}',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFFEDEDED), fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: const Color(0xFF141210),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  onPressed: () {
                    final LibraryClip? newClip = _clipMarker.toClip();
                    if (newClip != null) {
                      widget.onSaveClip?.call(newClip);
                      _clipMarker.clear();
                    }
                  },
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
                        color: const Color(0xFF211D1A),
                        borderRadius: BorderRadius.circular(8),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            clip.label ?? '精彩片段 ${i + 1}',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED)),
                          ),
                          subtitle: Text(
                            '${formatClipTimestamp(clip.start)} - ${formatClipTimestamp(clip.end)} (${((clip.end - clip.start).inMilliseconds / 1000).toStringAsFixed(1)}s)',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F), fontFamily: 'monospace'),
                          ),
                          trailing: const Icon(Icons.play_circle_outline_rounded, size: 20, color: Color(0xFFD97706)),
                          onTap: () {
                            unawaited(widget.controller.seek(clip.start));
                          },
                        ),
                      ),
                    );
                  },
                )
              : (widget.result?.segments.isNotEmpty ?? false)
                  ? ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: widget.result!.segments.length > 5 ? 5 : widget.result!.segments.length,
                      itemBuilder: (BuildContext context, int i) {
                        final Segment s = widget.result!.segments[i];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: const Color(0xFF211D1A),
                            borderRadius: BorderRadius.circular(8),
                            child: ListTile(
                              dense: true,
                              title: Text(
                                '精彩片段 ${i + 1}',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED)),
                              ),
                              subtitle: Text(
                                '${_formatSeconds(s.start)} - ${_formatSeconds(s.end)}\n${s.text}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF9E968F)),
                              ),
                              trailing: const Icon(Icons.play_circle_outline_rounded, size: 20, color: Color(0xFFD97706)),
                              onTap: () {
                                unawaited(widget.controller.seek(
                                  Duration(microseconds: (s.start * 1000000).round()),
                                ));
                              },
                            ),
                          ),
                        );
                      },
                    )
                  : const Center(
                      child: Text('暂无片段标记', style: TextStyle(fontSize: 12, color: Color(0xFF9E968F))),
                    ),
        ),
      ],
    );
  }

  Widget _buildStyleTabContent() {
    return Material(
      color: const Color(0xFF191614),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Text(
              '字幕排版图层',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED)),
            ),
            const SizedBox(height: 8),
            SegmentedButton<SubtitleStackOrder>(
              segments: const <ButtonSegment<SubtitleStackOrder>>[
                ButtonSegment<SubtitleStackOrder>(value: SubtitleStackOrder.originalOnTop, label: Text('原文在上', style: TextStyle(fontSize: 11))),
                ButtonSegment<SubtitleStackOrder>(value: SubtitleStackOrder.translationOnTop, label: Text('译文在上', style: TextStyle(fontSize: 11))),
              ],
              selected: <SubtitleStackOrder>{_studioStyle.order},
              onSelectionChanged: (Set<SubtitleStackOrder> sel) {
                setState(() => _studioStyle = _studioStyle.copyWith(order: sel.first));
              },
            ),
            const SizedBox(height: 16),
            Text(
              '字号大小 (${_studioStyle.fontSize.toInt()} px)',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFEDEDED)),
            ),
            Slider(
              value: _studioStyle.fontSize,
              min: 16,
              max: 48,
              activeColor: const Color(0xFFD97706),
              onChanged: (double val) {
                setState(() => _studioStyle = _studioStyle.copyWith(fontSize: val));
              },
            ),
            SwitchListTile(
              title: const Text('半透明文字底框', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
              value: _studioStyle.hasBackgroundBox,
              activeTrackColor: const Color(0xFFD97706),
              onChanged: (bool val) => setState(() => _studioStyle = _studioStyle.copyWith(hasBackgroundBox: val)),
            ),
            SwitchListTile(
              title: const Text('文字黑色描边', style: TextStyle(fontSize: 12, color: Color(0xFFEDEDED))),
              value: _studioStyle.hasStroke,
              activeTrackColor: const Color(0xFFD97706),
              onChanged: (bool val) => setState(() => _studioStyle = _studioStyle.copyWith(hasStroke: val)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 填「来源网页」的对话框：早年入库的条目没有记录来源，补上才能联网补画面。
class _RemoteSourceDialog extends StatefulWidget {
  const _RemoteSourceDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_RemoteSourceDialog> createState() => _RemoteSourceDialogState();
}

class _RemoteSourceDialogState extends State<_RemoteSourceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    if (!isNetworkMediaSource(value)) {
      setState(
        () => _errorText = context.ui('请填完整网页地址，要以 http:// 或 https:// 开头'),
      );
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.ui('来源网页')),
      content: TextField(
        key: const Key('videoRemoteSourceUrl'),
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: context.ui('原始视频页面'),
          helperText: context.ui('联网补画面时用它重新解析直链，直链本身会过期'),
          helperMaxLines: 2,
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.ui('取消')),
        ),
        FilledButton(
          key: const Key('saveRemoteSource'),
          onPressed: _submit,
          child: Text(context.ui('保存')),
        ),
      ],
    );
  }
}

/// 打开网络地址对话框：校验 http/https，返回 trimmed 后的地址。
class _NetworkStreamDialog extends StatefulWidget {
  const _NetworkStreamDialog();

  @override
  State<_NetworkStreamDialog> createState() => _NetworkStreamDialogState();
}

class _NetworkStreamDialogState extends State<_NetworkStreamDialog> {
  late final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    final Uri? uri = Uri.tryParse(value);
    final String? scheme = uri?.scheme.toLowerCase();
    if (!isNetworkMediaSource(value)) {
      setState(() {
        _errorText = scheme == null || scheme.isEmpty
            ? '请填完整的地址，要以 http:// 或 https:// 开头'
            : '暂不支持 $scheme:// 地址';
      });
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('打开网络地址'),
      content: TextField(
        key: const Key('videoStreamUrl'),
        controller: _controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: '视频地址',
          helperText: '支持 mp4 直链与 m3u8（HLS）',
          helperMaxLines: 2,
          errorText: _errorText,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('播放')),
      ],
    );
  }
}
