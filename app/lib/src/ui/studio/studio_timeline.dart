/// 工作室精剪时间轴。缩略图、波形、字幕、选区与已保存片段共用同一视口。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';
import 'package:vsasr_app/src/ui/studio/studio_media_window.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/waveform.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

double _subtitleHeight(double height) => (height - 50).clamp(0.0, 34.0);

// 手柄可以左右错开，入出点实际位置和命中坐标始终共用这套换算。
(double?, double?) _markerCenters(
  double? start,
  double? end,
  double origin,
  double scale,
  double width,
) {
  double? center(double? time) {
    if (time == null) return null;
    final x = (time - origin) * scale;
    if (x < 0 || x > width) return null;
    return width < 20 ? width / 2 : x.clamp(10.0, width - 10);
  }

  final left = center(start), right = center(end);
  if (left == null || right == null || right - left >= 24 || width < 44) {
    return (left, right);
  }
  final middle = ((left + right) / 2).clamp(22.0, width - 22);
  return (middle - 12, middle + 12);
}

class StudioTimeline extends StatefulWidget {
  const StudioTimeline({
    super.key,
    required this.controller,
    required this.segments,
    required this.duration,
    required this.onSeek,
    this.waveform,
    this.onTimingChanged,
    this.inPoint,
    this.outPoint,
    this.onInPointChanged,
    this.onOutPointChanged,
    this.onSegmentSelected,
    this.onClose,
    this.controlled = false,
    this.subtitleOffset = Duration.zero,
    this.onSaveClip,
    this.onAddToEditor,
    this.onLoopSelection,
    this.onPreviewSelection,
    this.onUndo,
    this.onRedo,
    this.loopSelection = false,
    this.playingSelection = false,
    this.savingClip = false,
    this.onPlayClip,
    this.onRangeChanged,
    this.onStepFrame,
    this.onJumpToTime,
    this.feedback,
    this.onToggleSubtitles,
    this.subtitlesHidden = false,
    this.clips = const [],
    this.height = 174,
    this.mediaPath,
    this.frames,
    this.framesDirectory,
  });

  final double? inPoint;
  final double? outPoint;
  final ValueChanged<double?>? onInPointChanged;
  final ValueChanged<double?>? onOutPointChanged;

  final VideoPlaybackController controller;
  final List<Segment> segments;
  final double duration;
  final ValueChanged<Duration> onSeek;
  final WaveformData? waveform;
  final void Function(int index, double start, double end)? onTimingChanged;
  final ValueChanged<Segment>? onSegmentSelected;
  final VoidCallback? onClose;
  final bool controlled;
  final Duration subtitleOffset;
  final VoidCallback? onSaveClip;
  final VoidCallback? onAddToEditor;
  final VoidCallback? onLoopSelection;
  final VoidCallback? onPreviewSelection;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final bool loopSelection;
  final bool playingSelection;
  final bool savingClip;
  final ValueChanged<LibraryClip>? onPlayClip;
  final void Function(Duration, Duration)? onRangeChanged;
  final ValueChanged<int>? onStepFrame;
  final VoidCallback? onJumpToTime;
  final String? feedback;
  final VoidCallback? onToggleSubtitles;
  final bool subtitlesHidden;
  final List<LibraryClip> clips;
  final double height;
  final String? mediaPath;
  final FrameSetMeta? frames;
  final String? framesDirectory;

  @override
  StudioTimelineState createState() => StudioTimelineState();
}

class StudioTimelineState extends State<StudioTimeline> {
  late final _media = StudioMediaWindow()..addListener(_refreshMedia);
  bool _snap = true;
  double? _rangeAnchor;
  double? _rangeEdge;
  double? _hoverX;
  double? _gestureSpan;
  double _gestureTime = 0;
  double _gestureX = 0;
  void _refreshMedia() => setState(() {});

  @override
  void initState() {
    super.initState();
    if (widget.controlled) widget.controller.ensureFrameRate();
  }

  @override
  void dispose() {
    _media.dispose();
    super.dispose();
  }

  double _spanSeconds = 30;
  double _origin = 0;
  double? _lastPosition;
  int? _pointer;
  int? _editingIndex;
  double? _draftStart;
  double? _draftEnd;
  bool _isDraggingStart = false;
  bool? _dragIn;
  double _dragOffset = 0;
  double? _originalMarker;
  bool get _audio =>
      widget.controller.isLocalAudioOnly &&
      !widget.controller.usingPictureOverride;
  FrameStepper? get _frames {
    final rate = widget.controller.frameRate;
    if (_audio || rate == null || !rate.isFinite || rate <= 0) return null;
    return FrameStepper(frameRate: rate);
  }

  double? _internalInPoint;
  double? _internalOutPoint;

  double? get _effectiveInPoint =>
      widget.controlled ? widget.inPoint : widget.inPoint ?? _internalInPoint;
  double? get _effectiveOutPoint => widget.controlled
      ? widget.outPoint
      : widget.outPoint ?? _internalOutPoint;
  double get _offset => widget.subtitleOffset.inMicroseconds / 1e6;
  double get _current {
    final time = widget.controller.position;
    return (_frames?.alignReportedTime(time, widget.controller.duration) ??
                time)
            .inMicroseconds /
        1e6;
  }

  double get _total => math.max(widget.duration, _current);
  // 至少留出约 12 帧，使高帧率素材的相邻手柄也可分辨。
  double get _minimumSpan {
    final fps = widget.controller.frameRate;
    if (widget.controller.isLocalAudioOnly) return .25;
    return fps != null && fps > 0 ? (12 / fps).clamp(.25, 1.0) : 1.0;
  }

  double get _span => _total > 0 ? math.min(_total, _spanSeconds) : 30;
  double _limit(double value) =>
      value.clamp(0.0, math.max(0.0, _total - _span));

  void zoom(bool closer) => _zoom(closer ? _span / 2 : _span * 2);

  void toggleSnap() => setState(() => _snap = !_snap);

  void fitSelection() {
    final start = _effectiveInPoint, end = _effectiveOutPoint;
    if (start == null || end == null || start >= end) return;
    _fitRange(start, end);
  }

  bool get _canSelectFrame =>
      _frames != null &&
      widget.duration > 0 &&
      widget.onRangeChanged != null &&
      !widget.controller.busy;

  /// 根据同一帧网格分别计算起止点。片尾是开区间，不能多选下一帧。
  void selectFrame() {
    if (!_canSelectFrame || _pointer != null) return;
    final grid = _frames!;
    final total = _time(widget.duration);
    final start = grid.step(current: _time(_current), frames: 0, total: total);
    final next = grid.timeAtFrame(grid.frameIndex(start) + 1);
    final end = next > total ? total : next;
    if (end <= start) return;
    _seek(start.inMicroseconds / 1e6);
    widget.onRangeChanged!(start, end);
    _fitRange(start.inMicroseconds / 1e6, end.inMicroseconds / 1e6);
  }

  void _fitRange(double start, double end) {
    setState(() {
      _spanSeconds = ((end - start) * 1.25).clamp(
        _minimumSpan,
        math.max(_minimumSpan, _total),
      );
      _origin = _limit((start + end - _span) / 2);
    });
  }

  // 触控板的 scale 为手势开始以来的倍率。保持指尖下的时间点不变。
  void _beginGesture(double x, double width) {
    _gestureSpan = _span;
    _gestureX = x;
    _gestureTime = _origin + x / width * _span;
  }

  void _updateGesture(PointerPanZoomUpdateEvent event, double width) {
    if (_gestureSpan == null) _beginGesture(event.localPosition.dx, width);
    if (event.scale <= 0 || _pointer != null) return;
    setState(() {
      _spanSeconds = (_gestureSpan! / event.scale).clamp(
        _minimumSpan,
        math.max(_minimumSpan, _total),
      );
      _origin = _limit(
        _gestureTime - (_gestureX + event.pan.dx) / width * _span,
      );
    });
  }

  void _zoom(double span) {
    final anchor = ((_current - _origin) / _span).clamp(0.0, 1.0);
    setState(() {
      _spanSeconds = span.clamp(_minimumSpan, math.max(30.0, _total));
      _origin = _limit(
        _current - _span * (anchor == 0 || anchor == 1 ? .5 : anchor),
      );
    });
  }

  String _formatTimecode(double seconds) {
    if (widget.controlled) {
      return formatEditTimecode(_time(seconds));
    }
    final ticks = (seconds * 100).round();
    String two(int n) => n.toString().padLeft(2, '0');
    final hours = ticks ~/ 360000;
    return "${hours > 0 ? '${two(hours)}:' : ''}${two(ticks ~/ 6000 % 60)}:${two(ticks ~/ 100 % 60)}.${two(ticks % 100)}";
  }

  double _snapTime(double value, double pixelsPerSecond) {
    if (!_snap || HardwareKeyboard.instance.isAltPressed) return value;
    final points = <double>[
      0,
      _total,
      for (final clip in widget.clips) ...[
        clip.start.inMicroseconds / 1e6,
        clip.end.inMicroseconds / 1e6,
      ],
    ];
    final inPoint = _effectiveInPoint;
    final outPoint = _effectiveOutPoint;
    // 拖动时排除手柄自身，否则小幅微调会被吸回原位置。
    if (_dragIn == null) {
      if (inPoint != null) points.add(inPoint);
      if (outPoint != null) points.add(outPoint);
    }
    for (final (index, segment) in widget.segments.indexed) {
      if (index != _editingIndex || !_isDraggingStart) {
        points.add(_offset + segment.start);
      }
      if (index != _editingIndex || _isDraggingStart) {
        points.add(_offset + segment.end);
      }
    }
    var best = value;
    var distance = double.infinity;
    for (final point in points) {
      final candidate = point.clamp(0.0, _total);
      if (_dragIn == true && outPoint != null && candidate >= outPoint) {
        continue;
      }
      if (_dragIn == false && inPoint != null && candidate <= inPoint) {
        continue;
      }
      final delta = (candidate - value).abs() * pixelsPerSecond;
      if (delta < distance) {
        distance = delta;
        best = candidate;
      }
    }
    // 全片模式下一个像素可能对应数十秒，不能仅靠像素距离判断吸附。
    final tolerance = _editingIndex != null || _dragIn != null ? .2 : .5;
    if (distance <= 8 && (best - value).abs() <= tolerance) return best;
    final stepper = _frames;
    if (widget.controlled && stepper != null) {
      return stepper
              .step(current: _time(value), frames: 0, total: _time(_total))
              .inMicroseconds /
          1e6;
    }
    return value;
  }

  Duration _time(double seconds) =>
      Duration(microseconds: (seconds * 1e6).round());

  void _seek(double seconds) {
    if (widget.controller.playing) widget.controller.pause();
    widget.onSeek(_time(seconds));
  }

  void _mark(bool start, double? value) {
    if (!widget.controlled) {
      setState(() {
        if (start) {
          _internalInPoint = value;
        } else {
          _internalOutPoint = value;
        }
      });
    }
    (start ? widget.onInPointChanged : widget.onOutPointChanged)?.call(value);
  }

  bool _crossesOtherMarker(bool start, Duration target) {
    final other = start ? _effectiveOutPoint : _effectiveInPoint;
    if (other == null) return false;
    return start ? target >= _time(other) : target <= _time(other);
  }

  void _down(PointerDownEvent event, double scale, double height) {
    if (_pointer != null || event.buttons != 1) return;
    _pointer = event.pointer;
    final pos = event.localPosition;
    final raw = (_origin + pos.dx / scale).clamp(0.0, _total);
    final time = _snapTime(raw, scale);
    if (HardwareKeyboard.instance.isShiftPressed &&
        widget.onRangeChanged != null) {
      setState(() => _rangeAnchor = _rangeEdge = time);
      _seek(time);
      return;
    }
    if (height >= 50 && pos.dy >= height - 24) {
      final (inX, outX) = _markerCenters(
        _effectiveInPoint,
        _effectiveOutPoint,
        _origin,
        scale,
        scale * _span,
      );
      final left = (pos.dx - (inX ?? double.infinity)).abs();
      final right = (pos.dx - (outX ?? double.infinity)).abs();
      if (math.min(left, right) <= 12) {
        _dragIn = left <= right;
        final point = _dragIn! ? _effectiveInPoint! : _effectiveOutPoint!;
        _originalMarker = point;
        _dragOffset = (point - _origin) * scale - pos.dx;
        _seek(point);
        return;
      }
      if (widget.onPlayClip != null) {
        for (final clip in widget.clips.reversed) {
          if (_time(raw) >= clip.start && _time(raw) < clip.end) {
            _pointer = null;
            widget.onPlayClip!(clip);
            return;
          }
        }
      }
    } else if (_subtitleHeight(height) > 8 &&
        pos.dy >= 26 &&
        pos.dy <= 26 + _subtitleHeight(height) &&
        widget.onTimingChanged != null) {
      double nearest = 10;
      for (int i = 0; i < widget.segments.length; i++) {
        final s = widget.segments[i];
        final left = (time - _offset - s.start).abs() * scale;
        final right = (time - _offset - s.end).abs() * scale;
        if (math.min(left, right) > nearest) continue;
        nearest = math.min(left, right);
        _editingIndex = i;
        _isDraggingStart = left <= right;
        _draftStart = s.start;
        _draftEnd = s.end;
      }
      if (_editingIndex != null) {
        setState(() {});
        return;
      }
    }
    _seek(time.clamp(0.0, _total));
  }

  void _move(PointerMoveEvent event, double scale) {
    if (_pointer != event.pointer) return;
    final time = _snapTime(
      (_origin + (event.localPosition.dx + _dragOffset) / scale).clamp(
        0.0,
        _total,
      ),
      scale,
    );
    final index = _editingIndex;
    if (_rangeAnchor != null) {
      setState(() => _rangeEdge = time);
    } else if (_dragIn != null) {
      // 与播放器按同一精度比较，避免毫秒舍入后两端重合并清掉另一端。
      final raw = _time(time);
      final target = _frames?.alignReportedTime(raw, _time(_total)) ?? raw;
      if (_crossesOtherMarker(_dragIn!, target)) return;
      _mark(_dragIn!, target.inMicroseconds / 1e6);
      _seek(target.inMicroseconds / 1e6);
      return;
    } else if (index != null) {
      if (index >= widget.segments.length) return;
      final s = widget.segments[index];
      final minLength = math.min(.2, s.end - s.start);
      final low = _isDraggingStart
          ? (index == 0 ? 0.0 : widget.segments[index - 1].end)
          : s.start + minLength;
      final high = _isDraggingStart
          ? s.end - minLength
          : (index + 1 < widget.segments.length
                ? widget.segments[index + 1].start
                : _total);
      if (low > high) return;
      final edge = (time - _offset).clamp(low, high);
      setState(() {
        if (_isDraggingStart) {
          _draftStart = edge;
        } else {
          _draftEnd = edge;
        }
      });
      _seek(edge + _offset);
      return;
    }
    _seek(time);
  }

  bool cancelEdit() {
    if (_pointer == null ||
        (_dragIn == null && _editingIndex == null && _rangeAnchor == null)) {
      return false;
    }
    _finish(_pointer!, commit: false);
    return true;
  }

  void _finish(int pointer, {required bool commit}) {
    if (pointer != _pointer) return;
    final index = _editingIndex;
    if (!commit && _dragIn != null && _originalMarker != null) {
      _mark(_dragIn!, _originalMarker);
      _seek(_originalMarker!);
    }
    if (commit && _rangeAnchor != null && _rangeEdge != _rangeAnchor) {
      widget.onRangeChanged?.call(_time(_rangeAnchor!), _time(_rangeEdge!));
    }
    if (commit && index != null && index < widget.segments.length) {
      final s = widget.segments[index];
      if (_draftStart != s.start || _draftEnd != s.end) {
        widget.onTimingChanged?.call(index, _draftStart!, _draftEnd!);
      }
    }
    setState(() {
      _pointer = null;
      _rangeAnchor = _rangeEdge = null;
      _dragIn = null;
      _originalMarker = null;
      _dragOffset = 0;
      _editingIndex = null;
      _draftStart = _draftEnd = null;
    });
  }

  Widget _icon(
    String tip,
    IconData icon,
    VoidCallback? action, {
    bool active = false,
    Key? key,
  }) => SizedBox.square(
    key: key,
    dimension: 30,
    child: IconButton(
      tooltip: tip,
      iconSize: 18,
      padding: EdgeInsets.zero,
      onPressed: action,
      icon: Icon(
        icon,
        semanticLabel: tip,
        color: active ? StudioColors.primaryBright : null,
      ),
    ),
  );

  Widget _compactTools(bool ready) {
    return SizedBox.square(
      dimension: 30,
      child: PopupMenuButton<VoidCallback>(
        key: const Key('studioPrecisionMenu'),
        tooltip: '精剪工具',
        padding: EdgeInsets.zero,
        iconSize: 18,
        icon: const Icon(Icons.tune_rounded),
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (_canSelectFrame)
            PopupMenuItem(
              value: selectFrame,
              child: const Text('选中当前帧并放大 (⇧I)'),
            ),
          PopupMenuItem(
            value: fitSelection,
            enabled: ready,
            child: const Text('放大到选区 (Z)'),
          ),
          PopupMenuItem(
            value: toggleSnap,
            child: Text(_snap ? '关闭吸附 (N)' : '开启吸附 (N)'),
          ),
          if (widget.onToggleSubtitles != null)
            PopupMenuItem(
              value: widget.onToggleSubtitles,
              child: Text(widget.subtitlesHidden ? '在监看画面显示字幕' : '仅在监看画面隐藏字幕'),
            ),
          if (widget.onUndo != null || widget.onRedo != null) ...[
            PopupMenuItem(
              value: widget.onUndo,
              enabled: widget.onUndo != null,
              child: const Text('撤销时间修改'),
            ),
            PopupMenuItem(
              value: widget.onRedo,
              enabled: widget.onRedo != null,
              child: const Text('重做时间修改'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _action(
    String id,
    String label,
    String tip,
    IconData icon,
    VoidCallback? callback,
    bool compact, {
    bool primary = false,
  }) {
    final style = TextButton.styleFrom(
      minimumSize: const Size(32, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      foregroundColor: primary
          ? StudioColors.onPrimary
          : StudioColors.textPrimary,
      backgroundColor: primary ? StudioColors.primary : StudioColors.chromeFill,
      disabledBackgroundColor: StudioColors.chromeFill,
    );
    return Padding(
      padding: EdgeInsets.only(left: compact ? 3 : 6),
      child: Tooltip(
        message: tip,
        child: TextButton(
          key: Key(id),
          style: style,
          onPressed: callback,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                semanticLabel: compact ? label : null,
                color: callback == null
                    ? StudioColors.textMuted
                    : primary
                    ? StudioColors.onPrimary
                    : StudioColors.textPrimary,
              ),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // 入点不得越过出点。出点是开区间端点，允许刚好落在片尾。
  VoidCallback? _adjustMarker(bool start, int direction) {
    final value = start ? _effectiveInPoint : _effectiveOutPoint;
    if (value == null) return null;
    final stepper = _audio ? const FrameStepper(frameRate: 100) : _frames;
    if (stepper == null) return null;
    final current = _time(value);
    final total = _time(_total);
    final frame = stepper.frameIndex(current) + direction;
    var target = stepper.timeAtFrame(frame);
    // 解码器按毫秒报告的片尾可能略早于完整的帧边界。
    if (!start && direction > 0 && current < total && target > total) {
      target = total;
    }
    if (target.isNegative ||
        target > total ||
        _crossesOtherMarker(start, target)) {
      return null;
    }
    return () {
      _mark(start, target.inMicroseconds / 1e6);
      _seek(target.inMicroseconds / 1e6);
    };
  }

  Widget _marker(bool start, bool compact) {
    final value = start ? _effectiveInPoint : _effectiveOutPoint;
    final name = start ? '入点' : '出点';
    final key = start ? 'I' : 'O';
    final unit = _audio ? '10 毫秒' : '一帧';
    final adjust = widget.controlled && (_audio || _frames != null);
    final earlier = _adjustMarker(start, -1);
    final later = _adjustMarker(start, 1);
    final id = start ? 'timelineIn' : 'timelineOut';
    Widget arrow(bool back) => SizedBox.square(
      dimension: 25,
      child: IconButton(
        key: Key('$id${back ? 'Earlier' : 'Later'}'),
        tooltip: '$name${back ? '提前' : '延后'}$unit',
        padding: EdgeInsets.zero,
        iconSize: 17,
        icon: Icon(back ? Icons.chevron_left : Icons.chevron_right),
        onPressed: back ? earlier : later,
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '设置$name ($key)',
          child: TextButton(
            key: Key(start ? 'timelineMarkIn' : 'timelineMarkOut'),
            style: TextButton.styleFrom(
              minimumSize: const Size(32, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              backgroundColor: value == null
                  ? StudioColors.chromeFill
                  : StudioColors.primarySubtle,
              foregroundColor: value == null
                  ? StudioColors.textSecondary
                  : StudioColors.primary,
            ),
            onPressed: () => _mark(start, _current),
            child: Text(
              compact ? key : '$key  $name',
              semanticsLabel: '设置$name ($key)',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (compact && adjust && value != null)
          SizedBox.square(
            dimension: 30,
            child: PopupMenuButton<int>(
              key: Key('${id}Menu'),
              tooltip: '跳到或微调$name',
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: Icon(
                Icons.arrow_drop_down_rounded,
                semanticLabel: '跳到或微调$name',
              ),
              onSelected: (choice) {
                if (choice == 0) _seek(value);
                if (choice == -1) earlier?.call();
                if (choice == 1) later?.call();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 0,
                  child: Text('跳到$name  ${_formatTimecode(value)}'),
                ),
                PopupMenuItem(
                  value: -1,
                  enabled: earlier != null,
                  child: Text('$name提前$unit'),
                ),
                PopupMenuItem(
                  value: 1,
                  enabled: later != null,
                  child: Text('$name延后$unit'),
                ),
              ],
            ),
          )
        else if (compact)
          _icon(
            '跳到$name',
            start ? Icons.first_page : Icons.last_page,
            value == null ? null : () => _seek(value),
          )
        else ...[
          if (adjust) arrow(true),
          Tooltip(
            message: '跳到$name',
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(78, 28),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                foregroundColor: StudioColors.textPrimary,
              ),
              onPressed: value == null ? null : () => _seek(value),
              child: Text(
                value == null ? '--:--.--' : _formatTimecode(value),
                semanticsLabel: value == null
                    ? '尚未设置$name'
                    : '跳到$name ${_formatTimecode(value)}',
                style: const TextStyle(
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          if (adjust) arrow(false),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final start = _rangeAnchor == null
        ? _effectiveInPoint
        : math.min(_rangeAnchor!, _rangeEdge!);
    final end = _rangeAnchor == null
        ? _effectiveOutPoint
        : math.max(_rangeAnchor!, _rangeEdge!);
    final ready = start != null && end != null && end > start;
    _origin = _limit(_origin);
    if (_pointer == null &&
        _lastPosition != _current &&
        (_current < _origin || _current >= _origin + _span)) {
      _origin = _limit(_current - _span * .25);
    }
    _lastPosition = _current;
    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: StudioColors.chromePanel,
        border: Border(top: BorderSide(color: StudioColors.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final canInsert =
              widget.onAddToEditor != null &&
              (ready || widget.clips.isNotEmpty);
          // 超过一小时，两侧时间码会各多出三位。
          final timeWidth = (end ?? start ?? 0) >= 3600 ? 72 : 0;
          final microWidth = widget.controlled && (_audio || _frames != null)
              ? 100
              : 0;
          final compact =
              width < (canInsert ? 760 : 620) + timeWidth + microWidth;
          final compactPreview =
              width <
              (canInsert ? 840 : 780) + timeWidth + (compact ? 0 : microWidth);
          final scale = width / _span;
          final audio = _audio;
          final frames = _frames;
          final fps = frames?.effectiveFrameRate;
          final frameCount = ready
              ? frames?.frameCount(_time(end - start))
              : null;
          final feedback = widget.feedback;
          final inlineFeedback = feedback != null && width < 905;
          final frameLabel = frames == null
              ? null
              : '帧  ${frames.frameIndex(_time(_current))}';
          final clock = _formatTimecode(_current);
          final timeLabel = !compact
              ? '$clock / ${_formatTimecode(_total)}'
              : frameLabel != null && width >= 400 && width < 620
              ? '$clock  ·  $frameLabel'
              : clock;
          final height = constraints.maxHeight;
          final barHeight = height < 128
              ? 30.0
              : height < 192
              ? 34.0
              : 40.0;
          final rows = height - 2 * barHeight;
          // 低矮窗口保留时间尺、字幕和片段手柄。还能放下完整一行时再显示缩略图。
          final stripHeight = widget.mediaPath == null || audio || rows < 100
              ? 0.0
              : height < 192
              ? (rows - 76).clamp(24.0, 28.0)
              : (height - 184).clamp(28.0, 54.0);
          final trackHeight = rows - stripHeight;
          _media.show(
            _total > 0 ? widget.mediaPath : null,
            _origin,
            _span,
            video: stripHeight > 0,
            audioTrack: widget.controller.audioStream,
          );
          void step(int frames) {
            final action = widget.onStepFrame;
            if (action != null) {
              action(frames);
            } else {
              widget.controller.stepFrames(frames);
            }
          }

          return Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent || _pointer != null) return;
              final delta = event.scrollDelta;
              final dx = delta.dx != 0 ? delta.dx : delta.dy;
              setState(() => _origin = _limit(_origin + dx / scale));
            },
            onPointerPanZoomStart: (e) =>
                _beginGesture(e.localPosition.dx, width),
            onPointerPanZoomUpdate: (e) => _updateGesture(e, width),
            onPointerPanZoomEnd: (_) => _gestureSpan = null,
            child: Column(
              children: [
                SizedBox(
                  height: barHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        _icon(
                          audio ? '后退 10 毫秒 ([)' : '上一帧 ([)',
                          Icons.skip_previous_rounded,
                          () => step(-1),
                        ),
                        _icon(
                          widget.controller.playing ? '暂停 (空格)' : '播放 (空格)',
                          widget.controller.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          widget.controller.playOrPause,
                        ),
                        _icon(
                          audio ? '前进 10 毫秒 (])' : '下一帧 (])',
                          Icons.skip_next_rounded,
                          () => step(1),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Tooltip(
                              message: widget.onJumpToTime == null
                                  ? ''
                                  : '跳转到时间码 (⌘J)',
                              child: Semantics(
                                button: widget.onJumpToTime != null,
                                label: widget.onJumpToTime == null
                                    ? null
                                    : '跳转到时间码 (⌘J)',
                                child: InkWell(
                                  key: const Key('studioTimecode'),
                                  onTap: widget.onJumpToTime,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 5,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        inlineFeedback ? feedback : timeLabel,
                                        maxLines: 1,
                                        style: TextStyle(
                                          color: StudioColors.textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (feedback != null && !inlineFeedback)
                          SizedBox(
                            width: (width * .28).clamp(90.0, 235.0),
                            child: Align(
                              alignment: Alignment.center,
                              child: Tooltip(
                                message: feedback,
                                child: Text(
                                  feedback,
                                  key: const Key('studioMarkerFeedback'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: StudioColors.primaryBright,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (width < 510)
                          _compactTools(ready)
                        else if (_canSelectFrame)
                          _action(
                            'studioSelectFrame',
                            '单帧',
                            '选中当前帧并放大 (⇧I)',
                            Icons.filter_1_outlined,
                            selectFrame,
                            width < 600,
                          ),
                        if (width >= 510 && widget.onToggleSubtitles != null)
                          _icon(
                            widget.subtitlesHidden ? '在监看画面显示字幕' : '仅在监看画面隐藏字幕',
                            widget.subtitlesHidden
                                ? Icons.subtitles_off_outlined
                                : Icons.subtitles_outlined,
                            widget.onToggleSubtitles,
                            active: widget.subtitlesHidden,
                            key: const Key('studioToggleSubtitles'),
                          ),
                        if (frameLabel != null && width >= 620)
                          Padding(
                            padding: const EdgeInsets.only(left: 6, right: 14),
                            child: Text(
                              frameLabel,
                              key: const Key('studioFrameNumber'),
                              style: TextStyle(
                                color: StudioColors.textSecondary,
                                fontSize: 11,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        if (width >= 510 &&
                            (widget.onUndo != null ||
                                widget.onRedo != null)) ...[
                          _icon('撤销时间修改', Icons.undo_rounded, widget.onUndo),
                          _icon('重做时间修改', Icons.redo_rounded, widget.onRedo),
                          const SizedBox(width: 6),
                        ],
                        if (width >= 760 && fps != null)
                          Text(
                            '${fps.toStringAsFixed(2)} fps',
                            style: TextStyle(
                              fontSize: 11,
                              color: StudioColors.textMuted,
                            ),
                          ),
                        if (width >= 510)
                          _icon(
                            _snap ? '关闭吸附 (N) · 按住 ⌥ 临时关闭' : '开启吸附 (N)',
                            Icons.align_horizontal_center_rounded,
                            toggleSnap,
                            active: _snap,
                          ),
                        if (width >= 510)
                          _icon(
                            '放大到选区 (Z)',
                            Icons.fit_screen_rounded,
                            ready ? fitSelection : null,
                          ),
                        _icon(
                          '缩小时间轴 (-)',
                          Icons.remove_rounded,
                          _span >= _total ? null : () => _zoom(_span * 2),
                        ),
                        Tooltip(
                          message: '显示全片',
                          child: TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 28),
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: () => _zoom(_total),
                            child: Text(
                              _span >= _total
                                  ? '全片'
                                  : _span < 1
                                  ? '${(_span * 1000).round()} ms'
                                  : '${_span.toStringAsFixed(_span % 1 == 0 ? 0 : 1)} s',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                        _icon(
                          '放大时间轴 (+)',
                          Icons.add_rounded,
                          _span <= _minimumSpan ? null : () => _zoom(_span / 2),
                        ),
                        if (widget.onClose != null)
                          _icon('收起时间轴', Icons.close_rounded, widget.onClose),
                      ],
                    ),
                  ),
                ),
                if (stripHeight > 0)
                  SizedBox(
                    height: stripHeight,
                    child: FrameTimeline(
                      duration: _time(_total),
                      visibleStart: _time(_origin),
                      visibleDuration: _time(_span),
                      position: widget.controller.position,
                      frames: widget.frames,
                      framesDirectory: widget.framesDirectory,
                      framesLoading: _media.loading,
                      localVideo: widget.mediaPath,
                      frameRate: widget.controller.frameRate,
                      strip: _media.strip,
                      stripCount: StudioMediaWindow.tileCount,
                      snap: false,
                      frameHeight: stripHeight,
                      markIn: start == null ? null : _time(start),
                      markOut: end == null ? null : _time(end),
                      onSeek: (target) =>
                          _seek(_snapTime(target.inMicroseconds / 1e6, scale)),
                    ),
                  ),
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.precise,
                    onHover: (e) =>
                        setState(() => _hoverX = e.localPosition.dx),
                    onExit: (_) => setState(() => _hoverX = null),
                    child: Listener(
                      key: const Key('studioRuler'),
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) => _down(e, scale, trackHeight),
                      onPointerMove: (e) => _move(e, scale),
                      onPointerUp: (e) => _finish(e.pointer, commit: true),
                      onPointerCancel: (e) => _finish(e.pointer, commit: false),
                      child: ClipRect(
                        child: CustomPaint(
                          key: _media.waveform != null
                              ? const Key('studioWindowWaveform')
                              : null,
                          size: Size.infinite,
                          painter: _StudioTimelinePainter(
                            origin: _origin,
                            subtitleOffset: _offset,
                            currentSeconds: _current,
                            frameRate: fps,
                            totalSeconds: _total,
                            pixelsPerSecond: scale,
                            segments: widget.segments,
                            waveform: _media.waveform ?? widget.waveform,
                            windowWaveform: _media.waveform != null,
                            clips: widget.clips,
                            editingIndex: _editingIndex,
                            draftStart: _draftStart,
                            draftEnd: _draftEnd,
                            inPoint: start,
                            outPoint: end,
                            hover: _hoverX == null || _pointer != null
                                ? null
                                : _snapTime(_origin + _hoverX! / scale, scale),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: barHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        _marker(true, compact),
                        const SizedBox(width: 6),
                        _marker(false, compact),
                        _icon(
                          '清除选区',
                          Icons.close_rounded,
                          start == null && end == null
                              ? null
                              : () {
                                  _mark(true, null);
                                  _mark(false, null);
                                },
                        ),
                        Expanded(
                          child: ready
                              ? LayoutBuilder(
                                  builder: (context, space) {
                                    if (space.maxWidth < 36) {
                                      return const SizedBox.shrink();
                                    }
                                    final duration = _formatTimecode(
                                      end - start,
                                    );
                                    final summary =
                                        frameCount != null &&
                                            space.maxWidth < 108
                                        ? '$frameCount 帧'
                                        : '${space.maxWidth >= 150 ? "时长  " : ""}$duration'
                                              '${frameCount != null ? "  ·  $frameCount 帧" : ""}';
                                    return Align(
                                      alignment: Alignment.centerRight,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          summary,
                                          key: const Key(
                                            'studioSelectionLength',
                                          ),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: StudioColors.primary,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : const SizedBox.shrink(),
                        ),
                        if (widget.onPreviewSelection != null)
                          _action(
                            'studioPreviewSelection',
                            widget.playingSelection ? '停止预览' : '预览选区',
                            widget.playingSelection
                                ? '停止预览 (Esc)'
                                : '从入点播放至出点 (↩)',
                            widget.playingSelection
                                ? Icons.stop_circle_outlined
                                : Icons.play_circle_outline,
                            widget.onPreviewSelection,
                            compactPreview,
                          )
                        else if (!ready &&
                            widget.clips.isNotEmpty &&
                            widget.onPlayClip != null)
                          _action(
                            'studioReplayLast',
                            '回放上个片段',
                            '回放上次保存的片段',
                            Icons.replay_rounded,
                            () => widget.onPlayClip!(widget.clips.last),
                            width < 710,
                          ),
                        if (widget.onLoopSelection != null)
                          _action(
                            'studioLoopSelection',
                            widget.loopSelection ? '停止循环' : '循环预览',
                            widget.loopSelection ? '停止循环' : '循环播放选区',
                            widget.loopSelection
                                ? Icons.stop_rounded
                                : Icons.repeat_rounded,
                            widget.onLoopSelection,
                            compactPreview,
                          ),
                        if (widget.onSaveClip != null)
                          _action(
                            'studioSaveClip',
                            widget.savingClip ? '保存中…' : '保存片段',
                            '保存片段标记并回放，不生成视频 (⌘B)',
                            Icons.bookmark_add_outlined,
                            ready && !widget.savingClip
                                ? widget.onSaveClip
                                : null,
                            width < (canInsert ? 510 : 470),
                            primary: !canInsert,
                          ),
                        if (canInsert)
                          _action(
                            'studioAddToEditor',
                            '加入剪辑',
                            ready ? '将当前选区加入多轨剪辑' : '将最近保存的片段加入多轨剪辑',
                            Icons.playlist_add_rounded,
                            widget.savingClip ? null : widget.onAddToEditor,
                            width < 510,
                            primary: true,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StudioTimelinePainter extends CustomPainter {
  const _StudioTimelinePainter({
    required this.origin,
    required this.subtitleOffset,
    required this.currentSeconds,
    required this.frameRate,
    required this.totalSeconds,
    required this.pixelsPerSecond,
    required this.segments,
    required this.clips,
    required this.windowWaveform,
    required this.hover,
    this.waveform,
    this.editingIndex,
    this.draftStart,
    this.draftEnd,
    this.inPoint,
    this.outPoint,
  });

  final double? inPoint;
  final double? outPoint;

  final double origin;
  final double subtitleOffset;
  final double currentSeconds;
  final double? frameRate;
  final double totalSeconds;
  final double pixelsPerSecond;
  final List<LibraryClip> clips;
  final bool windowWaveform;
  final double? hover;
  final List<Segment> segments;
  final WaveformData? waveform;
  final int? editingIndex;
  final double? draftStart;
  final double? draftEnd;
  @override
  void paint(Canvas canvas, Size size) {
    final offset = origin * pixelsPerSecond;
    canvas.translate(-offset, 0);
    canvas.drawRect(
      Rect.fromLTWH(offset, 0, size.width, size.height),
      Paint()..color = StudioColors.background,
    );
    // 小于完整时间尺与手柄高度时，仅绘制可拖动的定位条和选区。
    if (size.height < 50) {
      final start = inPoint;
      final end = outPoint;
      if (start != null && end != null) {
        canvas.drawRect(
          Rect.fromLTRB(
            start * pixelsPerSecond,
            0,
            end * pixelsPerSecond,
            size.height,
          ),
          Paint()..color = StudioColors.primary.withValues(alpha: .45),
        );
      }
      final x = currentSeconds * pixelsPerSecond;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = StudioColors.primaryBright
          ..strokeWidth = 2,
      );
      return;
    }
    // 仅绘制视口内的刻度和字幕。

    final Paint rulerBg = Paint()..color = StudioColors.surfaceElevated;
    canvas.drawRect(Rect.fromLTWH(offset, 0, size.width, 22), rulerBg);

    final Paint tickPaint = Paint()
      ..color = StudioColors.border
      ..strokeWidth = 1.0;

    final step =
        const [
          .02,
          .05,
          .1,
          .2,
          .5,
          1.0,
          2.0,
          5.0,
          10.0,
          15.0,
          30.0,
          60.0,
          120.0,
          300.0,
          600.0,
          1800.0,
          3600.0,
        ].firstWhere(
          (v) => v * pixelsPerSecond >= (totalSeconds >= 3600 ? 90 : 64),
          orElse: () => 3600.0,
        );
    final stop = math.min(totalSeconds, origin + size.width / pixelsPerSecond);
    for (int i = (origin * 5 / step).floor(); i * step / 5 <= stop; i++) {
      final sec = i * step / 5;
      final double x = sec * pixelsPerSecond;
      canvas.drawLine(
        Offset(x, i % 5 == 0 ? 14 : 18),
        Offset(x, 22),
        tickPaint,
      );
      if (i % 5 != 0) continue;
      // 与监看时间码使用同一套时分秒，跨小时后不显示成 60:00。
      final code = formatEditTimecode(
        Duration(milliseconds: (sec * 1000).round()),
      );
      final digits = step < .1
          ? 0
          : step < 1
          ? 2
          : 4;
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: code.substring(0, code.length - digits),
          style: TextStyle(
            fontSize: 11,
            color: StudioColors.textSecondary,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 2, 2));
    }

    final fps = frameRate;
    if (fps != null && fps.isFinite && fps > 0 && pixelsPerSecond / fps >= 6) {
      final framePaint = Paint()..color = StudioColors.textMuted;
      for (int i = (origin * fps).ceil(); i / fps <= stop; i++) {
        final x = i / fps * pixelsPerSecond;
        canvas.drawLine(Offset(x, 22), Offset(x, 25), framePaint);
      }
    }

    // 2. 字幕和波形分轨，同一个 x 对应同一个媒体时间。
    final double trackTop = 26.0;
    final double trackHeight = _subtitleHeight(size.height);
    final Paint trackBg = Paint()..color = StudioColors.surface;
    canvas.drawRect(
      Rect.fromLTWH(offset, trackTop, size.width, trackHeight),
      trackBg,
    );

    if (segments.isEmpty && trackHeight >= 18) {
      _label(
        canvas,
        'I / O 标记入出点    ·    ⇧ 拖动划定选区',
        offset + 10,
        trackTop + trackHeight / 2 - 7,
        size.width - 20,
        StudioColors.textMuted,
      );
    }
    final waveTop = trackTop + trackHeight + 2;
    final waveHeight = size.height - 26 - waveTop;
    final peaks = waveform?.peaks;
    if (peaks != null && peaks.isNotEmpty && waveHeight > 4) {
      final mid = waveTop + waveHeight / 2;
      final paint = Paint()
        ..color = StudioColors.primaryBright.withValues(alpha: .82)
        ..strokeWidth = 1.3;
      final window = windowWaveform
          ? size.width
          : totalSeconds * pixelsPerSecond;
      final base = windowWaveform ? offset : 0.0;
      final bin = window / peaks.length;
      final highest = peaks.fold<double>(0, math.max);
      final gain = highest > .0001 ? (waveHeight - 3) / (2 * highest) : 0;
      if (bin > 0) {
        final first = ((offset - base) / bin).floor().clamp(0, peaks.length);
        final last = ((offset + size.width - base) / bin).ceil().clamp(
          first,
          peaks.length,
        );
        for (int i = first; i < last; i++) {
          final x = base + (i + .5) * bin;
          final h = math.max(.6, peaks[i] * gain);
          canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
        }
      }
    }

    // 3. 与画面和文稿一致，只高亮第一条覆盖播放头的字幕，结束时间不含在内。
    final currentMicros = (currentSeconds * 1e6).round();
    var found = false;
    for (int i = 0; i < segments.length; i++) {
      final Segment s = segments[i];
      final double segStart =
          subtitleOffset +
          ((editingIndex == i && draftStart != null) ? draftStart! : s.start);
      final double segEnd =
          subtitleOffset +
          ((editingIndex == i && draftEnd != null) ? draftEnd! : s.end);
      if (segEnd < origin || segStart > stop || trackHeight <= 8) continue;
      final double startX = segStart * pixelsPerSecond;
      final double endX = segEnd * pixelsPerSecond;
      final double blockWidth = math.max(4.0, endX - startX);

      final isActive =
          !found &&
          currentMicros >= (segStart * 1e6).round() &&
          currentMicros < (segEnd * 1e6).round();
      if (isActive) found = true;

      final RRect blockRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(startX, trackTop + 4, blockWidth, trackHeight - 8),
        const Radius.circular(4),
      );

      final Paint blockPaint = Paint()
        ..color = isActive
            ? StudioColors.primary
            : (editingIndex == i
                  ? StudioColors.primarySubtle
                  : StudioColors.surfaceElevated);
      canvas.drawRRect(blockRect, blockPaint);

      final Paint borderPaint = Paint()
        ..color = isActive ? StudioColors.primaryHover : StudioColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRRect(blockRect, borderPaint);

      // 左右边界拉伸把手提示
      if (editingIndex == i) {
        final Paint handlePaint = Paint()
          ..color = StudioColors.primary
          ..strokeWidth = 2.5;
        canvas.drawLine(
          Offset(startX, trackTop + 4),
          Offset(startX, trackTop + trackHeight - 4),
          handlePaint,
        );
        canvas.drawLine(
          Offset(endX, trackTop + 4),
          Offset(endX, trackTop + trackHeight - 4),
          handlePaint,
        );
      }

      if (blockWidth > 20 && trackHeight >= 20) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: s.text,
            style: TextStyle(
              fontSize: 10,
              color: isActive
                  ? StudioColors.onPrimary
                  : StudioColors.textPrimary,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: blockWidth - 8);
        tp.paint(
          canvas,
          Offset(startX + 4, trackTop + (trackHeight - tp.height) / 2),
        );
      }
    }

    final lane = size.height - 23;
    canvas.drawRect(
      Rect.fromLTWH(offset, lane, size.width, 21),
      Paint()..color = StudioColors.chromeFill,
    );
    if (clips.isEmpty &&
        inPoint == null &&
        outPoint == null &&
        size.height >= 86) {
      _label(canvas, '片段', offset + 10, lane + 3, 64, StudioColors.textMuted);
    }
    for (final (i, clip) in clips.indexed) {
      final left = clip.start.inMicroseconds / 1e6 * pixelsPerSecond;
      final right = clip.end.inMicroseconds / 1e6 * pixelsPerSecond;
      if (right <= offset || left >= offset + size.width || right <= left) {
        continue;
      }
      final x = math.max(left, offset);
      final width = math.max(2.0, math.min(right, offset + size.width) - x);
      final active =
          currentSeconds >= clip.start.inMicroseconds / 1e6 &&
          currentSeconds < clip.end.inMicroseconds / 1e6;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, lane, width, 21),
          const Radius.circular(4),
        ),
        Paint()
          ..color = StudioColors.primary.withValues(alpha: active ? .86 : .32),
      );
      if (width > 38) {
        _label(
          canvas,
          clip.label ?? '片段 ${i + 1}',
          x + 6,
          lane + 3,
          width - 12,
          active ? StudioColors.onPrimary : StudioColors.textPrimary,
        );
      }
    }
    final (inX, outX) = _markerCenters(
      inPoint,
      outPoint,
      origin,
      pixelsPerSecond,
      size.width,
    );
    for (final (left, center) in [(true, inX), (false, outX)]) {
      if (center == null) continue;
      final x = (left ? inPoint! : outPoint!) * pixelsPerSecond;
      final boxX = offset + center - 9;
      canvas.drawLine(
        Offset(x, lane - 3),
        Offset(offset + center, lane + 4),
        Paint()
          ..color = StudioColors.primary
          ..strokeWidth = 1.5,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(boxX, lane, 18, 21),
          const Radius.circular(4),
        ),
        Paint()..color = StudioColors.primary,
      );
      final label = TextPainter(
        text: TextSpan(
          text: left ? 'I' : 'O',
          style: TextStyle(
            color: StudioColors.onPrimary,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(canvas, Offset(boxX + 9 - label.width / 2, lane + 3));
    }
    // 3. 红色穿梭指针 (Playhead Needle)
    final double needleX = currentSeconds * pixelsPerSecond;
    final Paint needlePaint = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 2.0;

    canvas.drawLine(Offset(needleX, 0), Offset(needleX, lane), needlePaint);

    // 指针头部菱形
    final Path diamond = Path()
      ..moveTo(needleX - 4, 0)
      ..lineTo(needleX + 4, 0)
      ..lineTo(needleX, 8)
      ..close();
    canvas.drawPath(diamond, Paint()..color = Colors.redAccent);

    // 4. 入点与出点选区高亮 (In/Out Selection Range)
    if (inPoint != null || outPoint != null) {
      final double selStart = (inPoint ?? 0.0) * pixelsPerSecond;
      final double selEnd = (outPoint ?? totalSeconds) * pixelsPerSecond;
      final double selWidth = math.max(2.0, selEnd - selStart);

      final Paint selBg = Paint()..color = StudioColors.selectionWash;
      canvas.drawRect(Rect.fromLTWH(selStart, 0, selWidth, size.height), selBg);

      final Paint bracketPaint = Paint()
        ..color = StudioColors.primary
        ..strokeWidth = 2.0;
      if (inPoint != null) {
        canvas.drawLine(
          Offset(selStart, 0),
          Offset(selStart, lane),
          bracketPaint,
        );
        canvas.drawLine(
          Offset(selStart, 0),
          Offset(selStart + 6, 0),
          bracketPaint,
        );
        canvas.drawLine(
          Offset(selStart, lane),
          Offset(selStart + 6, lane),
          bracketPaint,
        );
      }
      if (outPoint != null) {
        canvas.drawLine(Offset(selEnd, 0), Offset(selEnd, lane), bracketPaint);
        canvas.drawLine(Offset(selEnd, 0), Offset(selEnd - 6, 0), bracketPaint);
        canvas.drawLine(
          Offset(selEnd, lane),
          Offset(selEnd - 6, lane),
          bracketPaint,
        );
      }
    }
    if (hover != null && size.width >= 112) {
      final x = hover! * pixelsPerSecond;
      final time = Duration(microseconds: (hover! * 1e6).round());
      final showFrame = fps != null && size.width >= 220;
      final labelWidth = showFrame ? 174.0 : 96.0;
      final left = (x + 6).clamp(offset, offset + size.width - labelWidth);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()..color = StudioColors.textSecondary,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, 0, labelWidth, 21),
          const Radius.circular(4),
        ),
        Paint()..color = StudioColors.textPrimary,
      );
      _label(
        canvas,
        showFrame
            ? '${formatEditTimecode(time)}  ·  帧 ${FrameStepper(frameRate: fps).frameIndex(time)}'
            : formatEditTimecode(time),
        left + 6,
        3,
        labelWidth - 10,
        StudioColors.background,
      );
    }
  }

  void _label(
    Canvas canvas,
    String text,
    double x,
    double y,
    double width,
    Color color,
  ) {
    if (width <= 0) return;
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: width);
    label.paint(canvas, Offset(x, y));
  }

  @override
  bool shouldRepaint(covariant _StudioTimelinePainter oldDelegate) {
    return oldDelegate.subtitleOffset != subtitleOffset ||
        oldDelegate.origin != origin ||
        oldDelegate.currentSeconds != currentSeconds ||
        oldDelegate.totalSeconds != totalSeconds ||
        oldDelegate.pixelsPerSecond != pixelsPerSecond ||
        oldDelegate.segments != segments ||
        oldDelegate.waveform != waveform ||
        oldDelegate.windowWaveform != windowWaveform ||
        oldDelegate.frameRate != frameRate ||
        oldDelegate.hover != hover ||
        oldDelegate.clips != clips ||
        oldDelegate.editingIndex != editingIndex ||
        oldDelegate.draftStart != draftStart ||
        oldDelegate.draftEnd != draftEnd ||
        oldDelegate.inPoint != inPoint ||
        oldDelegate.outPoint != outPoint;
  }
}
