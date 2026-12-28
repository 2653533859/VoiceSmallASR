/// 缩略图帧时间线。
///
/// 对标 Vimpo 的 `TimelineCanvasView` + `TimelineFrames`：一条铺满缩略图帧的轨道，
/// 可点击/拖动定位，并把入出点标记与已存片段画在上面。
/// 默认显示全片，工作室按当前可见区间抽样。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/ui/studio/studio_media_window.dart';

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
    this.framesLoading = false,
    this.visibleStart = Duration.zero,
    this.visibleDuration,
    this.strip,
    this.stripCount = 1,
    this.snap = true,
    this.localVideo,
    this.frameRate,
  });

  /// 媒体总时长。为零时轨道不可定位。
  final Duration duration;
  final Duration visibleStart;
  final Duration? visibleDuration;
  final Uint8List? strip;
  final int stripCount;
  final bool snap;
  final String? localVideo;
  final double? frameRate;
  Duration get _span => visibleDuration ?? duration;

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
  final bool framesLoading;

  /// 时长归零保护：把时间点折算成 0..1 的比例。
  double fractionOf(Duration value) {
    if (_span <= Duration.zero) return 0;
    final double ratio =
        (value - visibleStart).inMicroseconds / _span.inMicroseconds;
    return ratio.clamp(0.0, 1.0);
  }

  void seekAt(double dx, double width) {
    final ValueChanged<Duration>? callback = onSeek;
    if (callback == null || duration <= Duration.zero || width <= 0) return;
    final double ratio = (dx / width).clamp(0.0, 1.0);
    final raw = visibleStart.inMicroseconds + ratio * _span.inMicroseconds;
    var target = raw;
    final snapPoints = <int>[
      if (markIn != null) markIn!.inMicroseconds,
      if (markOut != null) markOut!.inMicroseconds,
      for (final clip in clips) ...[
        clip.start.inMicroseconds,
        clip.end.inMicroseconds,
      ],
    ];
    var nearest = 500000.0;
    for (final point in snap ? snapPoints : const <int>[]) {
      final delta = (point - raw).abs();
      if (delta <= nearest && delta / _span.inMicroseconds * width <= 8) {
        nearest = delta;
        target = point.toDouble();
      }
    }
    callback(
      Duration(microseconds: target.round().clamp(0, duration.inMicroseconds)),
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
          onPointerDown: (event) {
            if (event.buttons == 1) seekAt(event.localPosition.dx, width);
          },
          onPointerMove: (event) {
            if (event.buttons == 1) seekAt(event.localPosition.dx, width);
          },
          child: SizedBox(
            width: width,
            height: frameHeight + 14,
            // 选区、片段和播放头也在悬停区域内，不能挡住预览。
            child: _FrameHoverPreview(
              duration: duration,
              start: visibleStart,
              span: _span,
              strip: strip,
              stripCount: stripCount,
              localVideo: localVideo,
              frameRate: frameRate,
              frames: frames,
              framesDirectory: framesDirectory,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(child: _buildFrames(theme, width)),
                  ..._buildClipBands(scheme, width),
                  if (markIn != null && markOut != null)
                    _buildMarkBand(scheme, width),
                  if (position >= visibleStart &&
                      position <= visibleStart + _span)
                    _buildPlayhead(scheme, width),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildFrames(ThemeData theme, double width) {
    if (strip != null) {
      return Image.memory(
        strip!,
        key: const Key('studioWindowFrames'),
        fit: BoxFit.fill,
        // 拿到 JPEG 字节后还需等待首帧解码，期间不要闪现空状态。
        frameBuilder: (_, image, frame, _) =>
            frame != null ? image : _cachedFrames(theme, width, decoding: true),
        errorBuilder: (_, _, _) => _cachedFrames(theme, width),
      );
    }
    return _cachedFrames(theme, width);
  }

  Widget _cachedFrames(ThemeData theme, double width, {bool decoding = false}) {
    final FrameSetMeta? meta = frames;
    final String? directory = framesDirectory;
    if (meta == null || meta.frameCount == 0 || directory == null) {
      final loading = framesLoading || decoding;
      return Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              loading
                  ? Icons.hourglass_empty_rounded
                  : Icons.photo_library_outlined,
              size: 15,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              loading
                  ? '缩略图准备中…'
                  : _span > const Duration(minutes: 2)
                  ? '放大时间轴以查看缩略图'
                  : '还没有缩略图帧',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    final count = (width / (frameHeight * 1.7)).round().clamp(
      1,
      meta.frameCount,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < count; i++)
            Expanded(
              child: SizedBox(
                height: frameHeight,
                child: Image.file(
                  File(
                    p.join(
                      directory,
                      frameFileName(
                        duration <= Duration.zero
                            ? 0
                            : ((visibleStart + _span * ((i + .5) / count))
                                          .inMicroseconds /
                                      duration.inMicroseconds *
                                      meta.frameCount)
                                  .floor()
                                  .clamp(0, meta.frameCount - 1),
                      ),
                    ),
                  ),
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
      final double span =
          (fractionOf(clip.end) - fractionOf(clip.start)) * width;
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

class _FrameHoverPreview extends StatefulWidget {
  const _FrameHoverPreview({
    required this.duration,
    required this.start,
    required this.span,
    required this.strip,
    required this.stripCount,
    required this.frames,
    required this.framesDirectory,
    required this.child,
    required this.localVideo,
    required this.frameRate,
  });
  final String? localVideo;
  final double? frameRate;
  final Duration duration;
  final Duration start;
  final Duration span;
  final Uint8List? strip;
  final int stripCount;
  final FrameSetMeta? frames;
  final String? framesDirectory;
  final Widget child;
  @override
  State<_FrameHoverPreview> createState() => _FrameHoverPreviewState();
}

class _FrameHoverPreviewState extends State<_FrameHoverPreview> {
  Offset? _point;
  @override
  Widget build(BuildContext context) {
    final meta = widget.frames;
    final directory = widget.framesDirectory;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final ratio = ((_point?.dx ?? 0) / width).clamp(0.0, 1.0);
        final raw = widget.start + widget.span * ratio;
        final time = widget.frameRate == null
            ? raw
            : FrameStepper(frameRate: widget.frameRate!)
                  .step(current: raw, frames: 0, total: widget.duration);
        final bytes = widget.strip;
        final available =
            bytes != null ||
            (meta != null && directory != null && meta.frameCount > 0);
        final index = bytes != null
            ? (ratio * widget.stripCount).floor().clamp(
                0,
                widget.stripCount - 1,
              )
            : available && widget.duration > Duration.zero
            ? (time.inMicroseconds /
                      widget.duration.inMicroseconds *
                      meta!.frameCount)
                  .floor()
                  .clamp(0, meta.frameCount - 1)
            : 0;
        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          onEnter: (event) => setState(() => _point = event.localPosition),
          onHover: (event) {
            if (width >= 136 && _point != event.localPosition) {
              setState(() => _point = event.localPosition);
            }
          },
          onExit: (_) => setState(() => _point = null),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: widget.child),
              if (_point != null &&
                  width >= 136 &&
                  (available || widget.localVideo != null))
                Positioned(
                  left: (_point!.dx - 64).clamp(
                    4.0,
                    constraints.maxWidth - 132,
                  ),
                  bottom: constraints.maxHeight + 8,
                  width: 128,
                  height: 82,
                  child: IgnorePointer(
                    child: Container(
                      key: const Key('studioHoverFrame'),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .88),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white54),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (bytes != null)
                            OverflowBox(
                              alignment: Alignment(
                                widget.stripCount > 1
                                    ? index * 2 / (widget.stripCount - 1) - 1
                                    : 0,
                                0,
                              ),
                              minWidth: 126.0 * widget.stripCount,
                              maxWidth: 126.0 * widget.stripCount,
                              child: Image.memory(bytes, fit: BoxFit.fill),
                            )
                          else if (available)
                            Image.file(
                              File(p.join(directory!, frameFileName(index))),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.broken_image_outlined,
                                color: Colors.white70,
                              ),
                            ),
                          if (widget.localVideo != null)
                            _PreciseFrame(
                              key: ValueKey((widget.localVideo, time)),
                              path: widget.localVideo!,
                              time: time,
                            ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: ColoredBox(
                              color: Colors.black87,
                              child: SizedBox(
                                width: double.infinity,
                                child: Text(
                                  formatEditTimecode(time),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.white,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 移动时先显示现成缩略图。指针停稳后才精确解码，不改动主播放头。
class _PreciseFrame extends StatefulWidget {
  const _PreciseFrame({super.key, required this.path, required this.time});
  final String path;
  final Duration time;

  @override
  State<_PreciseFrame> createState() => _PreciseFrameState();
}

class _PreciseFrameState extends State<_PreciseFrame> {
  final _decoder = StudioFrameDecoder();
  late final Timer _timer;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 120), () async {
      try {
        // 取整到微秒的帧边界可能刚刚越过原始 PTS。
        final target = (widget.time.inMicroseconds - 1).clamp(
          0,
          widget.time.inMicroseconds,
        );
        final image = await _decoder.extract(widget.path, target / 1e6);
        if (mounted && image != null) setState(() => _bytes = image);
      } on Object {
        // 路径失效或系统没有 FFmpeg 时保留采样图。
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _decoder.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _bytes == null
      ? const SizedBox.shrink()
      : Image.memory(
          _bytes!,
          key: const Key('studioPreciseFrame'),
          fit: BoxFit.contain,
          alignment: Alignment.topCenter,
        );
}
