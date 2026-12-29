import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

/// 手势只覆盖画面层。进度条、字幕、面板和按钮各自处理触摸。
class AndroidPlaybackGestures extends StatefulWidget {
  const AndroidPlaybackGestures({
    super.key,
    required this.child,
    required this.size,
    required this.source,
    required this.position,
    required this.duration,
    required this.volume,
    required this.onTap,
    required this.onPlayPause,
    required this.onSeekBy,
    required this.onSeek,
    required this.onVolume,
  });

  final Widget child;
  final Size size;
  final String? source;
  final Duration position;
  final Duration duration;
  final double volume;
  final VoidCallback? onTap;
  final VoidCallback onPlayPause;
  final ValueChanged<int> onSeekBy;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onVolume;

  @override
  State<AndroidPlaybackGestures> createState() =>
      _AndroidPlaybackGesturesState();
}

class _AndroidPlaybackGesturesState extends State<AndroidPlaybackGestures> {
  double? _doubleTapX;
  Offset? _origin;
  Axis? _axis;
  Duration _start = Duration.zero;
  double _volume = 0;
  Duration? _target;

  @override
  void didUpdateWidget(AndroidPlaybackGestures oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source || oldWidget.size != widget.size) {
      _origin = null;
      _target = null;
      _doubleTapX = null;
    }
  }

  void _doubleTap() {
    final x = _doubleTapX;
    _doubleTapX = null;
    if (x == null || widget.source == null) return;
    final third = widget.size.width / 3;
    if (x >= third && x <= third * 2) {
      widget.onPlayPause();
    } else if (widget.duration > Duration.zero) {
      widget.onSeekBy(x < third ? -10 : 10);
    }
  }

  void _move(DragUpdateDetails details) {
    final origin = _origin;
    if (origin == null || widget.size.isEmpty) return;
    final delta = details.localPosition - origin;
    if (_axis == null && delta.distance < 8) return;
    _axis ??= delta.dx.abs() >= delta.dy.abs()
        ? Axis.horizontal
        : Axis.vertical;
    if (_axis == Axis.vertical) {
      final value = _volume - 125 * delta.dy / widget.size.height;
      widget.onVolume(value.roundToDouble().clamp(0.0, 100.0));
      return;
    }
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return;
    // 短片可滑完整段，长片一屏最多两分钟。以按下时的进度为准。
    final distance = delta.dx / widget.size.width * total.clamp(0, 120000);
    final ms = (_start.inMilliseconds + distance.round()).clamp(0, total);
    setState(() => _target = Duration(milliseconds: ms));
  }

  void _finish({required bool commit}) {
    _origin = null;
    final target = _target;
    if (target == null) return;
    setState(() => _target = null);
    if (commit && widget.source != null && widget.duration > Duration.zero) {
      widget.onSeek(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.source != null;
    final target = _target;
    final delta = target == null ? 0 : (target - _start).inSeconds;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onTap: widget.onTap,
      onDoubleTapDown: enabled
          ? (tap) => _doubleTapX = tap.localPosition.dx
          : null,
      onDoubleTap: enabled ? _doubleTap : null,
      onPanStart: !enabled
          ? null
          : (details) {
              _axis = null;
              _origin = details.localPosition;
              _start = widget.position;
              _volume = widget.volume;
            },
      onPanUpdate: enabled ? _move : null,
      onPanEnd: enabled ? (_) => _finish(commit: true) : null,
      onPanCancel: enabled ? () => _finish(commit: false) : null,
      // 系统取消已经胜出的拖动时，识别器仍可能收到结束通知。
      // 先在原始指针事件上清掉目标，避免把取消提交成跳转。
      child: Listener(
        onPointerCancel: (_) => _finish(commit: false),
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (target != null)
              IgnorePointer(
                child: Center(
                  child: Container(
                    key: const Key('mobileSeekPreview'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .78),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '${formatVideoDuration(target)} / ${formatVideoDuration(widget.duration)}\n'
                      '${delta >= 0 ? '+' : ''}${delta}s',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
