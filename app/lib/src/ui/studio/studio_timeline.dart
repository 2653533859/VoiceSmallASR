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
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class StudioTimeline extends StatefulWidget {
  const StudioTimeline({
    super.key,
    required this.controller,
    required this.segments,
    required this.duration,
    required this.onSeek,
    this.onSegmentSelected,
    this.onClose,
  });

  final VideoPlaybackController controller;
  final List<Segment> segments;
  final double duration;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Segment>? onSegmentSelected;
  final VoidCallback? onClose;

  @override
  State<StudioTimeline> createState() => _StudioTimelineState();
}

class _StudioTimelineState extends State<StudioTimeline> {
  // 视口显示的秒数跨度（缩放级别）
  double _spanSeconds = 30.0;
  final ScrollController _scrollController = ScrollController();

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

  @override
  Widget build(BuildContext context) {
    final double currentSec =
        widget.controller.position.inMicroseconds / 1000000.0;
    final double totalSec = math.max(widget.duration, currentSec);

    return Container(
      height: 140,
      decoration: const BoxDecoration(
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
            decoration: const BoxDecoration(
              color: StudioColors.surfaceElevated,
              border: Border(
                bottom: BorderSide(color: StudioColors.border, width: 0.8),
              ),
            ),
            child: Row(
              children: <Widget>[
                // 播放 / 暂停
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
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
                // 时间码
                Text(
                  '${_formatTimecode(currentSec)} / ${_formatTimecode(totalSec)}',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: StudioColors.textPrimary,
                  ),
                ),
                const Spacer(),
                // 缩放按钮
                IconButton(
                  tooltip: '缩小时间轴 (-)',
                  constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                  icon: const Icon(Icons.remove_rounded, size: 16),
                  onPressed: () => _zoom(1.4),
                ),
                IconButton(
                  tooltip: '放大时间轴 (+)',
                  constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  onPressed: () => _zoom(0.7),
                ),
                const SizedBox(width: 8),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: '收起时间轴',
                    constraints: const BoxConstraints(maxWidth: 28, maxHeight: 28),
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
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (TapDownDetails details) {
                      final double targetSec = (details.localPosition.dx / pixelsPerSecond).clamp(0.0, totalSec);
                      widget.onSeek(Duration(microseconds: (targetSec * 1000000).round()));
                    },
                    onHorizontalDragUpdate: (DragUpdateDetails details) {
                      final double targetSec = (details.localPosition.dx / pixelsPerSecond).clamp(0.0, totalSec);
                      widget.onSeek(Duration(microseconds: (targetSec * 1000000).round()));
                    },
                    child: SizedBox(
                      width: contentWidth,
                      height: double.infinity,
                      child: CustomPaint(
                        painter: _StudioTimelinePainter(
                          currentSeconds: currentSec,
                          totalSeconds: totalSec,
                          pixelsPerSecond: pixelsPerSecond,
                          segments: widget.segments,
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
  });

  final double currentSeconds;
  final double totalSeconds;
  final double pixelsPerSecond;
  final List<Segment> segments;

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
          style: const TextStyle(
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
    final double trackTop = 28.0;
    final double trackHeight = 44.0;
    final Paint trackBg = Paint()..color = StudioColors.surface;
    canvas.drawRect(Rect.fromLTWH(0, trackTop, size.width, trackHeight), trackBg);

    for (final Segment s in segments) {
      final double startX = s.start * pixelsPerSecond;
      final double endX = s.end * pixelsPerSecond;
      final double blockWidth = math.max(4.0, endX - startX);

      final bool isActive = currentSeconds >= s.start && currentSeconds <= s.end;

      final RRect blockRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(startX, trackTop + 4, blockWidth, trackHeight - 8),
        const Radius.circular(4),
      );

      final Paint blockPaint = Paint()
        ..color = isActive ? StudioColors.primary : StudioColors.surfaceElevated;
      canvas.drawRRect(blockRect, blockPaint);

      final Paint borderPaint = Paint()
        ..color = isActive ? StudioColors.primaryHover : StudioColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRRect(blockRect, borderPaint);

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
        oldDelegate.segments != segments;
  }
}
