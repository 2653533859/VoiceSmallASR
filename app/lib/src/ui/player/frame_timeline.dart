/// 缩略图帧时间线。
///
/// 对标 Vimpo 的 `TimelineCanvasView` + `TimelineFrames`：一条铺满缩略图帧的轨道，
/// 可点击/拖动定位，并把入出点标记与已存片段画在上面。
/// 缩放（Vimpo 的 `onZoom`）不在本轮，先做固定张数的拖动态。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';

/// 铺缩略图帧的轨道，点击或拖动改变播放位置。
class FrameTimeline extends StatelessWidget {
  const FrameTimeline({
    super.key,
    required this.duration,
    required this.position,
    this.frames,
    this.framesDirectory,
    this.clips = const <LibraryClip>[],
    this.markIn,
    this.markOut,
    this.frameHeight = 64,
    this.onSeek,
  });

  /// 媒体总时长。为零时轨道不可定位。
  final Duration duration;

  /// 当前播放位置。
  final Duration position;

  /// 已落盘的帧描述。为 null 表示还没抽帧。
  final FrameSetMeta? frames;

  /// 帧图片所在目录（条目目录下的 `frames/`）。
  final String? framesDirectory;

  /// 已保存的片段，画在轨道顶部。
  final List<LibraryClip> clips;

  final Duration? markIn;
  final Duration? markOut;

  /// 单帧渲染高度。
  final double frameHeight;

  /// 用户点击或拖动到某个时间点。
  final ValueChanged<Duration>? onSeek;

  /// 时长归零保护：把时间点折算成 0..1 的比例。
  double fractionOf(Duration value) {
    if (duration <= Duration.zero) return 0;
    final double ratio = value.inMicroseconds / duration.inMicroseconds;
    return ratio.clamp(0.0, 1.0);
  }

  void seekAt(double dx, double width) {
    final ValueChanged<Duration>? callback = onSeek;
    if (callback == null || duration <= Duration.zero || width <= 0) return;
    final double ratio = (dx / width).clamp(0.0, 1.0);
    callback(
      Duration(microseconds: (ratio * duration.inMicroseconds).round()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        // 用 Listener 而不是 GestureDetector：拖拽条要的是"按下即定位、移动即跟随"，
        // 走手势竞技场会让 onTapDown 与 onPanDown 互相竞争并重复触发一次 seek。
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (PointerDownEvent event) =>
              seekAt(event.localPosition.dx, width),
          onPointerMove: (PointerMoveEvent event) =>
              seekAt(event.localPosition.dx, width),
          child: SizedBox(
            width: width,
            height: frameHeight + 14,
            child: Stack(
              children: <Widget>[
                Positioned.fill(child: _buildFrames(theme)),
                ..._buildClipBands(scheme, width),
                if (markIn != null && markOut != null)
                  _buildMarkBand(scheme, width),
                _buildPlayhead(scheme, width),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFrames(ThemeData theme) {
    final FrameSetMeta? meta = frames;
    final String? directory = framesDirectory;
    if (meta == null || meta.frameCount == 0 || directory == null) {
      return Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '还没有缩略图帧',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: <Widget>[
          for (final String name in meta.fileNames)
            Expanded(
              child: SizedBox(
                height: frameHeight,
                child: Image.file(
                  File(p.join(directory, name)),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 已存片段画成顶部细条，宽度不足 1 像素的跳过。
  List<Widget> _buildClipBands(ColorScheme scheme, double width) {
    final List<Widget> bands = <Widget>[];
    for (final LibraryClip clip in clips) {
      final double start = fractionOf(clip.start) * width;
      final double span = (fractionOf(clip.end) - fractionOf(clip.start)) * width;
      if (span <= 0) continue;
      bands.add(
        Positioned(
          left: start,
          width: span,
          top: 0,
          height: 4,
          child: Container(color: scheme.tertiary),
        ),
      );
    }
    return bands;
  }

  Widget _buildMarkBand(ColorScheme scheme, double width) {
    final double start = fractionOf(markIn!) * width;
    final double span = (fractionOf(markOut!) - fractionOf(markIn!)) * width;
    if (span <= 0) return const SizedBox.shrink();
    return Positioned(
      left: start,
      width: span,
      top: 0,
      bottom: 0,
      child: Container(
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.22),
          border: Border(
            left: BorderSide(color: scheme.primary, width: 2),
            right: BorderSide(color: scheme.primary, width: 2),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayhead(ColorScheme scheme, double width) {
    final double x = fractionOf(position) * width;
    return Positioned(
      left: x - 1,
      width: 2,
      top: 0,
      bottom: 0,
      child: Container(color: scheme.error),
    );
  }
}
