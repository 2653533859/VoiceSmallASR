/// 「只有声音」媒体的波形视图：本地音轨没有画面，用波形代替黑屏。
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/audio_peaks.dart';

/// 波形图。点击或拖动任意位置跳到对应时间。
class AudioWaveform extends StatelessWidget {
  const AudioWaveform({
    super.key,
    required this.peaks,
    required this.position,
    required this.duration,
    this.loading = false,
    this.compact = false,
    this.onSeek,
    this.hint,
  });

  final AudioPeaks peaks;
  final Duration position;
  final Duration duration;

  /// 峰值还在解码时画占位线，避免先是一条断续的短波形再突然变长。
  final bool loading;
  final bool compact;
  final ValueChanged<Duration>? onSeek;

  /// 波形下方的补充说明，例如「只有声音 · 可联网补画面」。
  final String? hint;

  double get _progress {
    final int total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  /// 已经解出波形的部分占总时长的比例。长音频会截断，后面要留白。
  double get _coveredFraction {
    if (peaks.isEmpty) return 0;
    final int total = duration.inMilliseconds;
    if (total <= 0) return 1;
    return (peaks.covered.inMilliseconds / total).clamp(0.0, 1.0);
  }

  void _seekTo(double fraction) {
    final ValueChanged<Duration>? seek = onSeek;
    if (seek == null || duration <= Duration.zero) return;
    seek(
      Duration(
        milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
            .round(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Widget body = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 600;
        final double height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 120;
        final double coveredFraction = _coveredFraction;
        final int columns = math.max(
          8,
          (width * (coveredFraction > 0 ? coveredFraction : 1) / 3).floor(),
        );
        final values = peaks.isEmpty
            ? const <double>[]
            : peaks.resample(columns);
        if (compact && values.isNotEmpty) {
          // 迷你窗口只有 30 点高。按本段峰值显示轻声对白，保留静音和原始音量。
          final peak = values.fold<double>(0.005, math.max);
          for (var i = 0; i < values.length; i++) {
            values[i] /= peak;
          }
        }
        return GestureDetector(
          key: const Key('audioWaveformSeek'),
          dragStartBehavior: DragStartBehavior.down,
          behavior: HitTestBehavior.opaque,
          onTapDown: (TapDownDetails details) =>
              _seekTo(width <= 0 ? 0 : details.localPosition.dx / width),
          onHorizontalDragUpdate: (DragUpdateDetails details) =>
              _seekTo(width <= 0 ? 0 : details.localPosition.dx / width),
          child: CustomPaint(
            size: Size(width, height),
            painter: _WaveformPainter(
              values: values,
              coveredFraction: coveredFraction,
              progress: _progress,
              playedColor: theme.colorScheme.primary,
              pendingColor: Colors.white.withValues(alpha: 0.30),
              loading: loading,
            ),
          ),
        );
      },
    );

    final String? caption = hint;
    if (caption == null) return body;
    return Stack(
      children: <Widget>[
        Positioned.fill(child: body),
        Positioned(
          left: 16,
          right: 16,
          bottom: 8,
          child: IgnorePointer(
            child: Text(
              caption,
              key: const Key('audioWaveformHint'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 12,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.values,
    required this.coveredFraction,
    required this.progress,
    required this.playedColor,
    required this.pendingColor,
    required this.loading,
  });

  final List<double> values;
  final double coveredFraction;
  final double progress;
  final Color playedColor;
  final Color pendingColor;
  final bool loading;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final double centerY = size.height / 2;
    final Paint paint = Paint()..style = PaintingStyle.fill;

    // 还没解出峰值：画一条淡的中线，位置与真实波形一致，不会跳变。
    if (values.isEmpty || loading) {
      paint.color = pendingColor;
      canvas.drawRect(Rect.fromLTWH(0, centerY - 1, size.width, 2), paint);
      return;
    }

    final double coveredWidth = size.width * coveredFraction;
    // 预算用完没解完的部分留白：画一条更淡的线，说明"这里有，只是没画"。
    if (coveredWidth < size.width - 1) {
      paint.color = pendingColor.withValues(alpha: 0.18);
      canvas.drawRect(
        Rect.fromLTWH(coveredWidth, centerY - 1, size.width - coveredWidth, 2),
        paint,
      );
    }

    final int count = values.length;
    final double slot = coveredWidth / count;
    final double barWidth = math.max(1.5, slot * 0.62);
    final double maxHalf = size.height * 0.44;

    for (int i = 0; i < count; i++) {
      final double amplitude = values[i].clamp(0.0, 1.0);
      // 极安静处留一点高度，否则整段静音看起来像渲染失败。
      final double half = math.max(1.0, amplitude * maxHalf);
      final double x = i * slot + (slot - barWidth) / 2;
      final bool isPlayed = count == 0
          ? false
          : (i + 0.5) / count <=
                (coveredFraction <= 0 ? 0 : progress / coveredFraction);
      paint.color = isPlayed ? playedColor : pendingColor;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, centerY - half, barWidth, half * 2),
          Radius.circular(barWidth / 2),
        ),
        paint,
      );
    }

    // 播放头：一根细竖线比高亮柱子更容易判断当前位置。
    final double headX = (size.width * progress).clamp(0.0, size.width - 1);
    canvas.drawRect(
      Rect.fromLTWH(headX, 0, 1.5, size.height),
      Paint()..color = playedColor.withValues(alpha: 0.9),
    );
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.loading != loading ||
      oldDelegate.coveredFraction != coveredFraction ||
      !identical(oldDelegate.values, values);
}

/// 播放器没有画面时的空状态，与波形区共用同一块底色。
class AudioWaveformPlaceholder extends StatelessWidget {
  const AudioWaveformPlaceholder({super.key, this.message});

  /// 自定义文案；为空时按当前界面语言取「只有声音，没有画面」。
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.graphic_eq,
            color: Colors.white.withValues(alpha: 0.6),
            size: 18,
          ),
          const SizedBox(width: 8),
          Text(
            message ?? context.ui('只有声音，没有画面'),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }
}
