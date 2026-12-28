/// 带片段高亮的进度条。
///
/// 对标 Vimpo 的 `HighlightScrubber`：在进度条上把已保存的片段区间标出来，
/// 让"哪些地方有片段"一眼可见，而不只是能拖。
library;

import 'package:flutter/material.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

/// 片段高亮进度条。
///
/// 用 [Listener] 而不是 [GestureDetector]：进度条要的是"按下即定位、移动即跟随"，
/// 走手势竞技场会让 tap 与 pan 互相竞争并重复触发一次 seek。
class HighlightScrubber extends StatelessWidget {
  const HighlightScrubber({
    super.key,
    required this.duration,
    required this.position,
    this.clips = const <LibraryClip>[],
    this.onSeek,
    this.enabled = true,
    this.cinema = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 24),
  });

  final Duration duration;
  final Duration position;

  /// 要画在轨道上的片段。
  final List<LibraryClip> clips;

  final ValueChanged<Duration>? onSeek;

  final bool enabled;
  final bool cinema;

  /// 轨道左右留白。Material 的 Slider 本身带 24 内边距，
  /// 这里保持一致，换掉 Slider 后视觉位置不会跳。
  final EdgeInsets padding;

  static const double height = 24;
  static const double trackHeight = 4;
  static const double thumbRadius = 6;

  double fractionOf(Duration value) {
    if (duration <= Duration.zero) return 0;
    final double ratio = value.inMicroseconds / duration.inMicroseconds;
    return ratio.clamp(0.0, 1.0);
  }

  void seekAt(double dx, double trackWidth) {
    final ValueChanged<Duration>? callback = onSeek;
    if (!enabled || callback == null) return;
    if (duration <= Duration.zero || trackWidth <= 0) return;
    final double ratio = (dx / trackWidth).clamp(0.0, 1.0);
    callback(
      Duration(microseconds: (ratio * duration.inMicroseconds).round()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 播放器 chrome 用固定品牌色，不跟随 ambient theme：
    // 换主题不该让"已播放/片段"这两个语义色漂移。
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double trackWidth =
            (constraints.maxWidth - padding.horizontal).clamp(0.0, double.infinity);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: enabled
              ? (PointerDownEvent event) => seekAt(
                  event.localPosition.dx - padding.left,
                  trackWidth,
                )
              : null,
          onPointerMove: enabled
              ? (PointerMoveEvent event) => seekAt(
                  event.localPosition.dx - padding.left,
                  trackWidth,
                )
              : null,
          child: SizedBox(
            height: height,
            child: CustomPaint(
              painter: HighlightScrubberPainter(
                progress: fractionOf(position),
                clips: <({double start, double end})>[
                  for (final LibraryClip clip in clips)
                    (
                      start: fractionOf(clip.start),
                      end: fractionOf(clip.end),
                    ),
                ],
                padding: padding,
                trackColor: cinema
                    ? Colors.white30
                    : StudioColors.timelineTrack,
                playedColor: cinema
                    ? Colors.white
                    : enabled
                    ? StudioColors.primary
                    : StudioColors.textMuted,
                clipColor: StudioColors.warning,
                thumbColor: cinema
                    ? Colors.white
                    : enabled
                    ? StudioColors.primary
                    : StudioColors.textMuted,
                surfaceColor: cinema ? Colors.black26 : StudioColors.surface,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

/// 进度条绘制。片段用归一化区间传入，绘制前不需要再算时长。
class HighlightScrubberPainter extends CustomPainter {
  const HighlightScrubberPainter({
    required this.progress,
    required this.clips,
    required this.padding,
    required this.trackColor,
    required this.playedColor,
    required this.clipColor,
    required this.thumbColor,
    required this.surfaceColor,
  });

  /// 已播放比例 0..1。
  final double progress;

  /// 片段区间（已归一化到 0..1）。
  final List<({double start, double end})> clips;

  final EdgeInsets padding;
  final Color trackColor;
  final Color playedColor;
  final Color clipColor;
  final Color thumbColor;
  final Color surfaceColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double trackWidth =
        (size.width - padding.horizontal).clamp(0.0, double.infinity);
    if (trackWidth <= 0) return;
    final double left = padding.left;
    final double centerY = size.height / 2;
    final double trackTop =
        centerY - HighlightScrubber.trackHeight / 2;
    final Radius radius = const Radius.circular(
      HighlightScrubber.trackHeight / 2,
    );

    // 底轨
    canvas.drawRRect(
      RRect.fromLTRBR(
        left,
        trackTop,
        left + trackWidth,
        trackTop + HighlightScrubber.trackHeight,
        radius,
      ),
      Paint()..color = trackColor,
    );

    // 片段底色先画：已播放段会盖在上面，避免琥珀压在蓝色上变成橄榄色。
    final Paint clipTint = Paint()
      ..color = clipColor.withValues(alpha: 0.45);
    for (final ({double start, double end}) band in clips) {
      final double startX = left + trackWidth * band.start.clamp(0.0, 1.0);
      final double endX = left + trackWidth * band.end.clamp(0.0, 1.0);
      if (endX <= startX) continue;
      canvas.drawRRect(
        RRect.fromLTRBR(
          startX,
          trackTop,
          endX,
          trackTop + HighlightScrubber.trackHeight,
          radius,
        ),
        clipTint,
      );
    }

    // 已播放段
    final double playedWidth = trackWidth * progress.clamp(0.0, 1.0);
    if (playedWidth > 0) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          left,
          trackTop,
          left + playedWidth,
          trackTop + HighlightScrubber.trackHeight,
          radius,
        ),
        Paint()..color = playedColor,
      );
    }

    // 片段实心细条压在轨道上方，已播放到的片段也能认出来。
    final Paint clipMark = Paint()..color = clipColor;
    for (final ({double start, double end}) band in clips) {
      final double startX = left + trackWidth * band.start.clamp(0.0, 1.0);
      final double endX = left + trackWidth * band.end.clamp(0.0, 1.0);
      if (endX <= startX) continue;
      canvas.drawRect(
        Rect.fromLTRB(startX, trackTop - 5, endX, trackTop - 2),
        clipMark,
      );
    }

    // 滑块
    final double thumbX = left + trackWidth * progress.clamp(0.0, 1.0);
    canvas.drawCircle(
      Offset(thumbX, centerY),
      HighlightScrubber.thumbRadius,
      Paint()..color = surfaceColor,
    );
    canvas.drawCircle(
      Offset(thumbX, centerY),
      HighlightScrubber.thumbRadius - 1,
      Paint()..color = thumbColor,
    );
  }

  @override
  bool shouldRepaint(covariant HighlightScrubberPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.playedColor != playedColor ||
        oldDelegate.clipColor != clipColor ||
        oldDelegate.thumbColor != thumbColor ||
        oldDelegate.surfaceColor != surfaceColor ||
        oldDelegate.padding != padding ||
        !_sameClips(oldDelegate.clips, clips);
  }

  bool _sameClips(
    List<({double start, double end})> a,
    List<({double start, double end})> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].start != b[i].start || a[i].end != b[i].end) return false;
    }
    return true;
  }
}
