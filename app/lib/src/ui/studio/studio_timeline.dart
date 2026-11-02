/// 工作室多轨时间轴视图（对齐 Vimpo StudioTimeline 规范）。
///
/// 底部内嵌常驻：
/// - 顶部时间码、播放控制与缩放（- / +）
/// - 毫秒刻度尺 (Ruler Track)
/// - 字幕分段块状排布轨 (Subtitle Track)
/// - 红色穿梭指针 (Playhead Needle)
library;

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/waveform.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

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


  @override
  State<StudioTimeline> createState() => _StudioTimelineState();
}

class _StudioTimelineState extends State<StudioTimeline> {
  // 视口显示的秒数跨度（缩放级别）
  double _spanSeconds = 30.0;
  final ScrollController _scrollController = ScrollController();

  int? _editingIndex;
  double? _draftStart;
  double? _draftEnd;
  bool _isDraggingStart = false;
  bool _isDraggingEnd = false;
  double? _internalInPoint;
  double? _internalOutPoint;

  double? get _effectiveInPoint => widget.inPoint ?? _internalInPoint;
  double? get _effectiveOutPoint => widget.outPoint ?? _internalOutPoint;
  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _zoom(double factor) {
    setState(() {
      _spanSeconds = (_spanSeconds * factor).clamp(5.0, 300.0);
    });
  }

  String _formatTimecode(double seconds) {
    final int totalSec = seconds.floor();
    final int millis = ((seconds - totalSec) * 100).round();
    final int h = totalSec ~/ 3600;
    final int m = (totalSec % 3600) ~/ 60;
    final int s = totalSec % 60;
    final String msStr = millis.toString().padLeft(2, '0');
    final String sStr = s.toString().padLeft(2, '0');
    final String mStr = m.toString().padLeft(2, '0');
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:$mStr:$sStr.$msStr';
    }
    return '$mStr:$sStr.$msStr';
  }

  void _handlePointerDown(Offset localPos, double pixelsPerSecond, double totalSec) {
    final double dx = localPos.dx;
    _editingIndex = null;
    _isDraggingStart = false;
    _isDraggingEnd = false;

    for (int i = 0; i < widget.segments.length; i++) {
      final Segment s = widget.segments[i];
      final double sX = s.start * pixelsPerSecond;
      final double eX = s.end * pixelsPerSecond;
      if ((dx - sX).abs() <= 12.0) {
        _editingIndex = i;
        _isDraggingStart = true;
        _draftStart = s.start;
        _draftEnd = s.end;
        setState(() {});
        return;
      }
      if ((dx - eX).abs() <= 12.0) {
        _editingIndex = i;
        _isDraggingEnd = true;
        _draftStart = s.start;
        _draftEnd = s.end;
        setState(() {});
        return;
      }
    }
    final double targetSec = (dx / pixelsPerSecond).clamp(0.0, totalSec);
    widget.onSeek(Duration(microseconds: (targetSec * 1000000).round()));
  }

  void _handlePointerMove(Offset localPos, double pixelsPerSecond, double totalSec) {
    final double dx = localPos.dx;
    final double targetSec = (dx / pixelsPerSecond).clamp(0.0, totalSec);

    if (_editingIndex != null) {
      final Segment s = widget.segments[_editingIndex!];
      if (_isDraggingStart) {
        final double prevEnd = _editingIndex! > 0 ? widget.segments[_editingIndex! - 1].end : 0.0;
        setState(() {
          _draftStart = targetSec.clamp(prevEnd, s.end - 0.2);
        });
        return;
      } else if (_isDraggingEnd) {
        final double nextStart = _editingIndex! + 1 < widget.segments.length
            ? widget.segments[_editingIndex! + 1].start
            : totalSec;
        setState(() {
          _draftEnd = targetSec.clamp(s.start + 0.2, nextStart);
        });
        return;
      }
    }
    widget.onSeek(Duration(microseconds: (targetSec * 1000000).round()));
  }

  void _handlePointerUp() {
    if (_editingIndex != null && (_draftStart != null || _draftEnd != null)) {
      final Segment s = widget.segments[_editingIndex!];
      widget.onTimingChanged?.call(
        _editingIndex!,
        _draftStart ?? s.start,
        _draftEnd ?? s.end,
      );
    }
    _editingIndex = null;
    _isDraggingStart = false;
    _isDraggingEnd = false;
    _draftStart = null;
    _draftEnd = null;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final double currentSec =
        widget.controller.position.inMicroseconds / 1000000.0;
    final double totalSec = math.max(widget.duration, currentSec);

    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: StudioColors.surface,
        border: Border(
          top: BorderSide(color: StudioColors.border, width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 顶部控制栏
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: StudioColors.surfaceElevated,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 0.8),
              ),
            ),
            child: Row(
              children: <Widget>[
                // 左半：播放、时间码、入出点。抽屉 340 常开时窄窗主区只有 360～460 宽，
                // 固定子项约 300px，之前整行右溢；现在左半 Expanded、时间码可省略，
                // 右侧缩放按钮始终可见。
                Expanded(
                  child: Row(
                    children: <Widget>[
                      // 播放 / 暂停
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: Icon(
                          widget.controller.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                          color: StudioColors.textPrimary,
                        ),
                        onPressed: () => widget.controller.playOrPause(),
                      ),
                      const SizedBox(width: 8),
                      // 时间码：窄窗放不下时先省略它，而不是整行右溢
                      Flexible(
                        child: Text(
                          '${_formatTimecode(currentSec)} / ${_formatTimecode(totalSec)}',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // 入点与出点
                      TextButton(
                        key: const Key('timelineMarkIn'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: () {
                          final double newIn = currentSec;
                          widget.onInPointChanged?.call(newIn);
                          setState(() => _internalInPoint = newIn);
                        },
                        child: Text(
                          _effectiveInPoint == null
                              ? '[ I 入点'
                              : '[ I ${_effectiveInPoint!.toStringAsFixed(1)}s',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _effectiveInPoint != null
                                ? StudioColors.primary
                                : StudioColors.textSecondary,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('timelineMarkOut'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: () {
                          final double newOut = currentSec;
                          widget.onOutPointChanged?.call(newOut);
                          setState(() => _internalOutPoint = newOut);
                        },
                        child: Text(
                          _effectiveOutPoint == null
                              ? 'O 出点 ]'
                              : '${_effectiveOutPoint!.toStringAsFixed(1)}s ]',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _effectiveOutPoint != null
                                ? StudioColors.primary
                                : StudioColors.textSecondary,
                          ),
                        ),
                      ),
                      if (_effectiveInPoint != null || _effectiveOutPoint != null)
                        IconButton(
                          tooltip: '清除选区',
                          constraints: const BoxConstraints(maxWidth: 24, maxHeight: 24),
                          // M3 的 48px 点击区会把布局撑到 48 宽；按 24 的本意收紧，
                          // 抽屉常开的 700 宽窗口设了入出点后才放得下。
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.clear_rounded, size: 14),
                          onPressed: () {
                            widget.onInPointChanged?.call(null);
                            widget.onOutPointChanged?.call(null);
                            setState(() {
                              _internalInPoint = null;
                              _internalOutPoint = null;
                            });
                          },
                        ),
                    ],
                  ),
                ),
                // 缩放按钮
                IconButton(
                  tooltip: '缩小时间轴 (-)',
                  constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.remove_rounded, size: 16),
                  onPressed: () => _zoom(1.4),
                ),
                IconButton(
                  tooltip: '放大时间轴 (+)',
                  constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  onPressed: () => _zoom(0.7),
                ),
                const SizedBox(width: 8),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: '收起时间轴',
                    constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
          // 多轨画布
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double viewportWidth = constraints.maxWidth;
                final double pixelsPerSecond = viewportWidth / _spanSeconds;
                final double contentWidth = math.max(viewportWidth, totalSec * pixelsPerSecond);

                return SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (PointerDownEvent event) =>
                        _handlePointerDown(event.localPosition, pixelsPerSecond, totalSec),
                    onPointerMove: (PointerMoveEvent event) =>
                        _handlePointerMove(event.localPosition, pixelsPerSecond, totalSec),
                    onPointerUp: (PointerUpEvent event) => _handlePointerUp(),
                    child: SizedBox(
                      width: contentWidth,
                      height: double.infinity,
                      child: CustomPaint(
                        painter: _StudioTimelinePainter(
                          currentSeconds: currentSec,
                          totalSeconds: totalSec,
                          pixelsPerSecond: pixelsPerSecond,
                          segments: widget.segments,
                          waveform: widget.waveform,
                          editingIndex: _editingIndex,
                          draftStart: _draftStart,
                          draftEnd: _draftEnd,
                          inPoint: _effectiveInPoint,
                          outPoint: _effectiveOutPoint,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _StudioTimelinePainter extends CustomPainter {
  const _StudioTimelinePainter({
    required this.currentSeconds,
    required this.totalSeconds,
    required this.pixelsPerSecond,
    required this.segments,
    this.waveform,
    this.editingIndex,
    this.draftStart,
    this.draftEnd,
    this.inPoint,
    this.outPoint,
  });

  final double? inPoint;
  final double? outPoint;

  final double currentSeconds;
  final double totalSeconds;
  final double pixelsPerSecond;
  final List<Segment> segments;
  final WaveformData? waveform;
  final int? editingIndex;
  final double? draftStart;
  final double? draftEnd;
  @override
  void paint(Canvas canvas, Size size) {
    // 1. 背景网格与刻度尺
    final Paint rulerBg = Paint()..color = StudioColors.surfaceElevated;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, 22), rulerBg);

    final Paint tickPaint = Paint()
      ..color = StudioColors.border
      ..strokeWidth = 1.0;

    final double step = pixelsPerSecond >= 40.0 ? 1.0 : (pixelsPerSecond >= 10.0 ? 5.0 : 10.0);
    for (double sec = 0.0; sec <= totalSeconds; sec += step) {
      final double x = sec * pixelsPerSecond;
      canvas.drawLine(Offset(x, 14), Offset(x, 22), tickPaint);

      // 绘制时间文字
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: _formatTick(sec),
          style: TextStyle(
            fontSize: 9,
            color: StudioColors.textMuted,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 2, 2));
    }

    // 2. 字幕轨背景与分块
    final double trackTop = 26.0;
    final double trackHeight = 46.0;
    final Paint trackBg = Paint()..color = StudioColors.surface;
    canvas.drawRect(Rect.fromLTWH(0, trackTop, size.width, trackHeight), trackBg);

    // 绘制音频波形峰值采样条 (Waveform Peaks)
    if (waveform != null && waveform!.peaks.isNotEmpty) {
      final double waveMidY = trackTop + trackHeight / 2;
      final double waveHalfH = (trackHeight - 6) / 2;
      final Paint wavePaint = Paint()
        ..color = StudioColors.primary.withValues(alpha: 0.22)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;

      final double binWidth = (totalSeconds * pixelsPerSecond) / waveform!.peaks.length;
      for (int i = 0; i < waveform!.peaks.length; i++) {
        final double peak = waveform!.peaks[i];
        if (peak <= 0.01) continue;
        final double x = i * binWidth;
        final double h = peak * waveHalfH;
        canvas.drawLine(Offset(x, waveMidY - h), Offset(x, waveMidY + h), wavePaint);
      }
    }

    // 3. 字幕分段块状排布
    for (int i = 0; i < segments.length; i++) {
      final Segment s = segments[i];
      final double segStart = (editingIndex == i && draftStart != null) ? draftStart! : s.start;
      final double segEnd = (editingIndex == i && draftEnd != null) ? draftEnd! : s.end;
      final double startX = segStart * pixelsPerSecond;
      final double endX = segEnd * pixelsPerSecond;
      final double blockWidth = math.max(4.0, endX - startX);

      final bool isActive = currentSeconds >= segStart && currentSeconds <= segEnd;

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
        canvas.drawLine(Offset(startX, trackTop + 4), Offset(startX, trackTop + trackHeight - 4), handlePaint);
        canvas.drawLine(Offset(endX, trackTop + 4), Offset(endX, trackTop + trackHeight - 4), handlePaint);
      }

      if (blockWidth > 20) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: s.text,
            style: TextStyle(
              fontSize: 10,
              color: isActive ? Colors.white : StudioColors.textPrimary,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: blockWidth - 8);
        tp.paint(canvas, Offset(startX + 4, trackTop + 10));
      }
    }

    // 3. 红色穿梭指针 (Playhead Needle)
    final double needleX = currentSeconds * pixelsPerSecond;
    final Paint needlePaint = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 2.0;

    canvas.drawLine(Offset(needleX, 0), Offset(needleX, size.height), needlePaint);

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
        canvas.drawLine(Offset(selStart, 0), Offset(selStart, size.height), bracketPaint);
        canvas.drawLine(Offset(selStart, 0), Offset(selStart + 6, 0), bracketPaint);
        canvas.drawLine(Offset(selStart, size.height), Offset(selStart + 6, size.height), bracketPaint);
      }
      if (outPoint != null) {
        canvas.drawLine(Offset(selEnd, 0), Offset(selEnd, size.height), bracketPaint);
        canvas.drawLine(Offset(selEnd, 0), Offset(selEnd - 6, 0), bracketPaint);
        canvas.drawLine(Offset(selEnd, size.height), Offset(selEnd - 6, size.height), bracketPaint);
      }
    }
  }

  String _formatTick(double sec) {
    final int s = sec.round();
    final int m = s ~/ 60;
    return '${m.toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  bool shouldRepaint(covariant _StudioTimelinePainter oldDelegate) {
    return oldDelegate.currentSeconds != currentSeconds ||
        oldDelegate.totalSeconds != totalSeconds ||
        oldDelegate.pixelsPerSecond != pixelsPerSecond ||
        oldDelegate.segments != segments ||
        oldDelegate.waveform != waveform ||
        oldDelegate.editingIndex != editingIndex ||
        oldDelegate.draftStart != draftStart ||
        oldDelegate.draftEnd != draftEnd ||
        oldDelegate.inPoint != inPoint ||
        oldDelegate.outPoint != outPoint;
  }
}
