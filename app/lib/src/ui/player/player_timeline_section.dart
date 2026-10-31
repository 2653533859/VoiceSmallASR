/// 播放器下方的时间线区块：缩略图帧轨道 + 走带控制。
///
/// 把抽帧、入出点标记和逐帧步进串起来：
/// 媒体就绪后按需抽帧（命中缓存就不重抽），轨道可点击拖动定位，
/// 控制条负责前后一帧与"标记入点/出点 → 存为片段"。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/ui/player/clip_mark_bar.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 播放器时间线区块。
class PlayerTimelineSection extends StatefulWidget {
  const PlayerTimelineSection({
    super.key,
    required this.controller,
    this.itemDirectory,
    this.clips = const <LibraryClip>[],
    this.frameExtractor,
    this.frameLoader,
    this.onSaveClip,
    this.onExportClip,
    this.result,
    this.suggester,
  });

  final VideoPlaybackController controller;

  /// 资料库条目目录。为空表示当前媒体不属于资料库，不抽帧（轨道显示占位）。
  final String? itemDirectory;

  /// 已保存的片段，画在轨道顶部。
  final List<LibraryClip> clips;

  /// 抽帧器。为空时不抽帧，仅显示占位。
  final FrameExtractor? frameExtractor;

  /// 取帧策略。默认按 [frameExtractor] 走"缓存优先 + 抽帧"，
  /// 测试可注入不碰磁盘的替身。
  final FrameLoader? frameLoader;

  /// "存为片段"的回调。为空时按钮不可点。
  final ValueChanged<LibraryClip>? onSaveClip;

  /// 导出已有片段。返回落地路径表示成功，null 表示用户取消或失败。
  final Future<String?> Function(LibraryClip clip)? onExportClip;

  /// 当前媒体的字幕（挑高光要用）。没有字幕时只能手动标记。
  final TranscriptionResult? result;

  /// 挑高光的入口。为空时不显示「AI 高光」按钮。
  final HighlightSuggester? suggester;

  @override
  State<PlayerTimelineSection> createState() => _PlayerTimelineSectionState();
}

class _PlayerTimelineSectionState extends State<PlayerTimelineSection> {
  final ClipMarker _marker = ClipMarker();
  FrameSetMeta? _frames;
  bool _extracting = false;
  String? _error;
  String? _requestKey;

  /// 正在导出的片段的起点，用来禁用重复点击。
  final Set<Duration> _exporting = <Duration>{};

  /// 高光建议的结果与状态。
  HighlightSuggestions? _suggestions;
  bool _suggesting = false;
  String? _suggestionError;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _maybeExtractFrames();
  }

  @override
  void didUpdateWidget(covariant PlayerTimelineSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.itemDirectory != widget.itemDirectory) {
      _frames = null;
      _requestKey = null;
      _marker.clear();
      _maybeExtractFrames();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _marker.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _maybeExtractFrames();
    setState(() {});
  }

  /// 媒体就绪后按需抽帧。命中缓存就直接复用，同一组参数只尝试一次。
  Future<void> _maybeExtractFrames() async {
    if (_extracting) return;
    final String? directory = widget.itemDirectory;
    final FrameLoader loader = widget.frameLoader ??
        TimelineFrameLoader(extractor: widget.frameExtractor);
    if (directory == null) return;
    final String? media = widget.controller.filePath;
    final Duration duration = widget.controller.duration;
    if (media == null || duration <= Duration.zero) return;

    final String key = '$directory|$media|${duration.inSeconds}';
    if (key == _requestKey) return;
    _requestKey = key;
    _extracting = true;
    try {
      final FrameSetMeta? meta = await loader.load(
        itemDirectory: directory,
        videoPath: media,
        duration: duration,
      );
      if (!mounted) return;
      setState(() {
        _frames = meta;
        _error = meta == null ? '缩略图帧抽取失败，时间线仅有刻度' : null;
      });
    } on Object {
      if (!mounted) return;
      setState(() => _error = '缩略图帧抽取失败，时间线仅有刻度');
    } finally {
      _extracting = false;
    }
  }

  void _saveClip() {
    final LibraryClip? clip = _marker.toClip();
    if (clip == null) return;
    widget.onSaveClip?.call(clip);
    _marker.clear();
  }

  /// 自动挑高光。模型不可用时 [HighlightSuggester] 自己会回落到规则打分。
  Future<void> _suggestHighlights() async {
    final HighlightSuggester? suggester = widget.suggester;
    final TranscriptionResult? result = widget.result;
    final Duration duration = widget.controller.duration;
    if (suggester == null ||
        result == null ||
        result.segments.isEmpty ||
        duration <= Duration.zero) {
      return;
    }
    setState(() {
      _suggesting = true;
      _suggestionError = null;
    });
    try {
      final HighlightSuggestions suggestions = await suggester.suggest(
        HighlightRequest(result: result, duration: duration),
      );
      if (!mounted) return;
      setState(() {
        _suggestions = suggestions;
        _suggesting = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _suggesting = false;
        _suggestionError = '挑高光失败：$error';
      });
    }
  }

  void _saveSuggestion(HighlightSuggestion suggestion) {
    final ValueChanged<LibraryClip>? save = widget.onSaveClip;
    if (save == null) return;
    save(suggestion.toClip());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已存为片段：${formatClipTimestamp(suggestion.start)}'
          '–${formatClipTimestamp(suggestion.end)}',
        ),
      ),
    );
  }

  Widget _buildHighlightRow(ThemeData theme) {
    final List<HighlightSuggestion> items =
        _suggestions?.items ?? const <HighlightSuggestion>[];
    final String? note = _suggestions?.note;
    final bool canSuggest =
        widget.suggester != null &&
        widget.result != null &&
        widget.result!.segments.isNotEmpty;
    if (!canSuggest) return const SizedBox.shrink();
    final TextStyle? small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          OutlinedButton.icon(
            key: const Key('highlightSuggestButton'),
            onPressed: _suggesting ? null : _suggestHighlights,
            icon: _suggesting
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome, size: 16),
            label: Text(_suggesting ? '挑选中…' : 'AI 高光'),
          ),
          if (_suggestionError != null)
            Text(_suggestionError!, style: small)
          else if (note != null)
            Text(note, style: small),
          for (final HighlightSuggestion item in items)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ActionChip(
                  key: Key('highlight-${item.start.inMilliseconds}'),
                  avatar: const Icon(Icons.auto_awesome, size: 14),
                  label: Text(
                    '${item.title?.trim().isNotEmpty == true ? '${item.title!.trim()} ' : ''}'
                    '${formatClipTimestamp(item.start)}–${formatClipTimestamp(item.end)}',
                  ),
                  tooltip: item.reason,
                  onPressed: () => widget.controller.seek(item.start),
                ),
                if (widget.onSaveClip != null)
                  IconButton(
                    key: Key('highlightSave-${item.start.inMilliseconds}'),
                    icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                    tooltip: '存为片段',
                    onPressed: () => _saveSuggestion(item),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _exportClip(LibraryClip clip) async {
    final Future<String?> Function(LibraryClip)? export = widget.onExportClip;
    if (export == null || _exporting.contains(clip.start)) return;
    setState(() => _exporting.add(clip.start));
    try {
      final String? path = await export(clip);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            path == null ? '片段导出失败' : '已导出片段：$path',
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('片段导出失败：$error')),
      );
    } finally {
      if (mounted) setState(() => _exporting.remove(clip.start));
    }
  }

  /// 已保存片段：点右侧图标把它导成独立视频。
  Widget _buildClipRow(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: <Widget>[
          Text(
            '片段',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          for (final LibraryClip clip in widget.clips)
            InputChip(
              key: Key('exportClip-${clip.start.inMilliseconds}'),
              avatar: _exporting.contains(clip.start)
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.content_cut, size: 16),
              label: Text(
                '${clip.label?.trim().isNotEmpty == true ? clip.label!.trim() : '未命名'} '
                '${formatClipTimestamp(clip.start)}–${formatClipTimestamp(clip.end)}',
              ),
              onPressed: widget.onExportClip == null
                  ? null
                  : () => unawaited(_exportClip(clip)),
              tooltip: widget.onExportClip == null ? null : '导出这个片段',
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VideoPlaybackController controller = widget.controller;
    final String? directory = widget.itemDirectory;
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: FrameTimeline(
            duration: controller.duration,
            position: controller.position,
            frames: _frames,
            framesDirectory: directory == null
                ? null
                : p.join(directory, kFramesDirectoryName),
            clips: widget.clips,
            markIn: _marker.markIn,
            markOut: _marker.markOut,
            onSeek: (Duration target) {
              controller.seek(target);
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: ClipMarkBar(
            position: controller.position,
            marker: _marker,
            onStepBack: controller.filePath == null
                ? null
                : () {
                    controller.stepFrames(-1);
                  },
            onStepForward: controller.filePath == null
                ? null
                : () {
                    controller.stepFrames(1);
                  },
            onSaveClip: widget.onSaveClip == null ? null : _saveClip,
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        if (widget.clips.isNotEmpty) _buildClipRow(theme),
        _buildHighlightRow(theme),
      ],
    );
  }
}
