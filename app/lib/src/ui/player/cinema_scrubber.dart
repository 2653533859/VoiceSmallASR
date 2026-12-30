import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/ui/player/highlight_scrubber.dart';

/// 预览只改变本地游标，松手后再定位，不切换播放状态。
class CinemaScrubber extends StatefulWidget {
  const CinemaScrubber({
    super.key,
    required this.duration,
    required this.position,
    required this.clips,
    required this.onSeek,
    required this.onPreview,
    this.previewBelow = false,
    this.previewRoom = double.infinity,
    this.previewOffset,
    this.localVideo,
    this.frames,
    this.directory,
  });

  final Duration duration;
  final Duration position;
  final List<LibraryClip> clips;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<bool> onPreview;
  final bool previewBelow;
  final double previewRoom;
  final double? previewOffset;
  final String? localVideo;
  final FrameSetMeta? frames;
  final String? directory;

  /// 先固定字幕，再在控制栏两侧找空位。能放完整缩略图时优先贴近进度条。
  static ({bool below, double room, double offset}) placePreview({
    required Rect controls,
    required double top,
    required double bottom,
    required Rect? caption,
  }) {
    var below = false;
    var room = 0.0;
    var gap = 0.0;
    void consider(double start, double end, bool after) {
      final available = end - start - 16;
      final distance = after ? start - controls.bottom : controls.top - end;
      // 74 点高的缩略图，另外留出时码、内边距和边框。
      if (room >= 130
          ? available < 130 || distance >= gap
          : available <= room) {
        return;
      }
      room = available;
      gap = distance;
      below = after;
    }

    void check(double start, double end, bool after) {
      if (end <= start) return;
      if (caption == null || caption.bottom <= start || caption.top >= end) {
        consider(start, end, after);
      } else {
        consider(start, caption.top, after);
        consider(caption.bottom, end, after);
      }
    }

    check(top, controls.top, false);
    check(controls.bottom, bottom, true);
    return (
      below: below,
      room: room,
      offset: gap + (below ? 42 : controls.height + 6),
    );
  }

  @override
  State<CinemaScrubber> createState() => _CinemaScrubberState();
}

class _CinemaScrubberState extends State<CinemaScrubber> {
  static const padding = EdgeInsets.symmetric(horizontal: 4);
  int? pointer;
  double? fraction;
  double lastX = 0;
  Timer? debounce;
  Process? process;
  int? second;
  Uint8List? thumbnail;
  bool _loadingPreview = false;

  @override
  void dispose() {
    debounce?.cancel();
    process?.kill();
    super.dispose();
  }

  void preview(
    double x,
    double width, {
    bool fine = false,
    bool dragging = false,
  }) {
    if (widget.duration <= Duration.zero || width <= padding.horizontal) return;
    if (fraction == null) widget.onPreview(true);
    final track = width - padding.horizontal;
    final ratio = pointer != null && fraction != null && dragging
        ? fraction! + (x - lastX) / (track * (fine ? 5 : 1))
        : (x - padding.left) / track;
    lastX = x;
    setState(() => fraction = ratio.clamp(0.0, 1.0));
    final target = (widget.duration * fraction!).inSeconds;
    if (target == second ||
        widget.localVideo == null ||
        widget.previewRoom < 84) {
      return;
    }
    second = target;
    debounce?.cancel();
    if (widget.frames != null && widget.directory != null) {
      unawaited(load(target));
    } else {
      thumbnail = null;
      debounce = Timer(const Duration(milliseconds: 90), () => load(target));
    }
  }

  Future<void> load(int target) async {
    final meta = widget.frames;
    final directory = widget.directory;
    try {
      if (meta != null &&
          directory != null &&
          meta.frameCount > 0 &&
          meta.intervalSeconds > 0) {
        final index = (target / meta.intervalSeconds).round().clamp(
          0,
          meta.frameCount - 1,
        );
        final file = File(p.join(directory, frameFileName(index)));
        if (await file.exists()) {
          final data = await file.readAsBytes();
          if (mounted && second == target) setState(() => thumbnail = data);
          return;
        }
      }
      if (!mounted || second != target) return;
      if (Platform.isAndroid) {
        // 高码率视频取帧可能慢于拖动速度，只追赶最近一个目标。
        if (_loadingPreview) return;
        _loadingPreview = true;
        try {
          final data = await const AndroidMediaMetadata().thumbnail(
            widget.localVideo!,
            Duration(seconds: target),
            preview: true,
          );
          if (mounted && second == target) setState(() => thumbnail = data);
        } finally {
          _loadingPreview = false;
          final latest = second;
          if (mounted &&
              latest != null &&
              latest != target &&
              debounce?.isActive != true) {
            unawaited(load(latest));
          }
        }
        return;
      }
      // 直接播放不建库、不写临时图片。只保留最近一个抽帧任务。
      process?.kill();
      final executable = resolveFfmpegExecutable(
        environment: Platform.environment['VSASR_FFMPEG_PATH'],
        exists: (path) => File(path).existsSync(),
      );
      final time = target.clamp(
        0,
        (widget.duration.inMilliseconds - 100).clamp(0, double.infinity) / 1000,
      );
      final job = await Process.start(executable, [
        '-nostdin',
        '-loglevel',
        'error',
        '-ss',
        '$time',
        '-i',
        widget.localVideo!,
        '-frames:v',
        '1',
        '-an',
        '-vf',
        'scale=256:-2',
        '-f',
        'image2pipe',
        '-vcodec',
        'mjpeg',
        'pipe:1',
      ]);
      unawaited(job.stderr.drain<void>());
      if (!mounted || second != target) {
        job.kill();
        return;
      }
      process = job;
      final timeout = Timer(const Duration(seconds: 4), () => job.kill());
      try {
        final bytes = BytesBuilder(copy: false);
        await job.stdout.forEach(bytes.add);
        if (await job.exitCode == 0 &&
            mounted &&
            second == target &&
            bytes.isNotEmpty) {
          setState(() => thumbnail = bytes.takeBytes());
        }
      } finally {
        timeout.cancel();
        if (process == job) process = null;
      }
    } on IOException {
      // 抽帧不可用时仍可按时间定位。
    }
  }

  void hide() {
    if (fraction == null) return;
    widget.onPreview(false);
    debounce?.cancel();
    process?.kill();
    setState(() {
      second = null;
      thumbnail = null;
      fraction = null;
    });
  }

  void finish(int id, {required bool commit}) {
    if (pointer != id) return;
    pointer = null;
    if (commit && fraction != null) widget.onSeek(widget.duration * fraction!);
    hide();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth;
      final target = widget.duration * (fraction ?? 0);
      final label = target.toString().split('.').first;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onHover: (event) {
          if (pointer == null) preview(event.localPosition.dx, width);
        },
        onExit: (_) {
          if (pointer == null) hide();
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (pointer != null ||
                event.buttons != 1 ||
                widget.duration <= Duration.zero) {
              return;
            }
            pointer = event.pointer;
            preview(event.localPosition.dx, width);
          },
          onPointerMove: (event) {
            if (pointer != event.pointer) return;
            preview(
              event.localPosition.dx,
              width,
              dragging: true,
              fine: event.localPosition.dy < -40,
            );
          },
          onPointerUp: (event) => finish(event.pointer, commit: true),
          onPointerCancel: (event) => finish(event.pointer, commit: false),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              SizedBox(
                height: 32,
                child: Center(
                  child: IgnorePointer(
                    child: HighlightScrubber(
                      cinema: true,
                      padding: padding,
                      duration: widget.duration,
                      position: pointer == null ? widget.position : target,
                      clips: widget.clips,
                    ),
                  ),
                ),
              ),
              // 超小窗口没有容纳浮层的空间，在左侧时间码的位置预览，不盖住双语字幕。
              if (fraction != null && widget.previewRoom < 52)
                Positioned(
                  right: width,
                  width: 46,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF303238),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 2,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            key: const Key('cinemaPreviewTime'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else if (fraction != null)
                Positioned(
                  bottom: widget.previewBelow
                      ? null
                      : widget.previewOffset ?? (Platform.isAndroid ? 102 : 87),
                  top: widget.previewBelow ? widget.previewOffset ?? 42 : null,
                  left: width < 144
                      ? (width - 144) / 2
                      : (width * fraction! - 72).clamp(0.0, width - 144),
                  width: 144,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xF51C1C1E),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (thumbnail != null && widget.previewRoom >= 84)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  thumbnail!,
                                  key: const Key('cinemaThumbnail'),
                                  width: 132,
                                  height: (widget.previewRoom - 56).clamp(
                                    28.0,
                                    74.0,
                                  ),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            Text(
                              label,
                              key: const Key('cinemaPreviewTime'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
