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
enum VimpoPlayerMode { cinema, studio }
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
  @override
  State<VimpoPlayerView> createState() => _VimpoPlayerViewState();
}

class _VimpoPlayerViewState extends State<VimpoPlayerView> {
  late VimpoPlayerMode _mode = widget.initialMode;
  bool _sidebarOpen = true;
  VimpoSidebarTab _activeTab = VimpoSidebarTab.transcript;
  VideoSubtitleDisplayMode _subtitleDisplayMode = VideoSubtitleDisplayMode.bilingual;
  final SubtitleStyle _subtitleStyle = const SubtitleStyle();
  StudioStyleConfig _studioStyle = const StudioStyleConfig();
  final ScrollController _transcriptScroll = ScrollController();
  int? _lastActiveIndex;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPlaybackUpdate);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onPlaybackUpdate);
    _transcriptScroll.dispose();
    super.dispose();
  }

  void _onPlaybackUpdate() {
    if (!mounted) return;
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
                    ],
                  ),
                ),
                const Spacer(),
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

          // 主视口区域
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 视口主体 (影院 or 工作室)
                Expanded(
                  child: _mode == VimpoPlayerMode.cinema
                      ? _buildCinemaSurface(current, currentSec, totalSec)
                      : _buildStudioSurface(current, currentSec, totalSec),
                ),

                // 右侧专业抽屉 (文稿 / 精彩片段 / 字幕样式)
                if (_sidebarOpen)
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
          style: _subtitleStyle,
          displayMode: _subtitleDisplayMode,
          quarterTurns: 0,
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
                    width: 140,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                        activeTrackColor: const Color(0xFFD97706),
                        inactiveTrackColor: const Color(0x40FFFFFF),
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        value: currentSec.clamp(0.0, totalSec > 0 ? totalSec : 1.0),
                        max: totalSec > 0 ? totalSec : 1.0,
                        onChanged: (double val) {
                          unawaited(widget.controller.seek(Duration(microseconds: (val * 1000000).round())));
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 语言药丸
                  InkWell(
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
            style: _subtitleStyle,
            displayMode: _subtitleDisplayMode,
            quarterTurns: 0,
            controls: null,
          ),
        ),
        // 下部常驻多轨时间轴
        StudioTimeline(
          controller: widget.controller,
          segments: widget.result?.segments ?? const <Segment>[],
          duration: totalSec,
          onSeek: (Duration pos) => unawaited(widget.controller.seek(pos)),
          onTimingChanged: widget.onTimingChanged,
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
    final List<Segment> segs = widget.result?.segments ?? const <Segment>[];
    if (segs.isEmpty) {
      return const Center(
        child: Text('暂无片段标记', style: TextStyle(fontSize: 12, color: Color(0xFF9E968F))),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: segs.length > 5 ? 5 : segs.length,
      itemBuilder: (BuildContext context, int i) {
        final Segment s = segs[i];
        return Material(
          color: const Color(0xFF211D1A),
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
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
        );
      },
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
