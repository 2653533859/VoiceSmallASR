import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/player/clip_marker.dart' show formatEditTimecode;
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

/// 成片用独立的播放控制器，关闭后原片选区、进度和缩放都不变。
class ExportPreview extends StatefulWidget {
  const ExportPreview({
    super.key,
    required this.path,
    this.videoDuration,
    this.frameRate,
  });

  final String path;
  final Duration? videoDuration;
  final double? frameRate;

  @override
  State<ExportPreview> createState() => _ExportPreviewState();
}

class _ExportPreviewState extends State<ExportPreview> {
  final _video = VideoPlaybackController();

  @override
  void initState() {
    super.initState();
    _open();
  }

  Duration get _duration => widget.videoDuration ?? _video.duration;
  // 单帧文件打开时后端可能还未发布 container-fps，先沿用导出帧率。
  FrameStepper? get _grid {
    final rate = _video.frameRate ?? widget.frameRate;
    return rate == null ? null : FrameStepper(frameRate: rate);
  }

  Future<void> _open() async {
    await _video.open(widget.path);
    if (!mounted || _video.errorText != null) return;
    _video.setFrameReview(true);
    await _video.ensureFrameRate();
    if (!mounted) return;
    if (_grid?.frameCount(_duration) == 1) {
      await _video.seek(Duration.zero);
    } else {
      await _video.playOrPause();
    }
  }

  void _step(int delta) {
    final grid = _grid;
    if (grid == null || _video.busy || _video.errorText != null) return;
    final target = grid.step(
      current: _video.position,
      frames: delta,
      total: _duration,
    );
    _video.pause();
    _video.seek(target);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isControlPressed ||
        keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.bracketLeft) {
      _step(-1);
    } else if (event.logicalKey == LogicalKeyboardKey.bracketRight) {
      _step(1);
    } else if (event.logicalKey == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent && !_video.busy && _video.errorText == null) {
        _video.playOrPause();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dialog = Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      key: const Key('editorPreview'),
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 590),
        child: ListenableBuilder(
          listenable: _video,
          builder: (context, _) {
            final playback = _video.playing
                ? context.ui('暂停')
                : context.ui('播放');
            final duration = _duration;
            final total = duration.inMicroseconds;
            final grid = _grid;
            final count = grid?.frameCount(duration) ?? 0;
            final reported =
                grid?.alignReportedTime(_video.position, duration) ??
                _video.position;
            final position = reported > duration ? duration : reported;
            final frame = count == 0
                ? 0
                : grid!.frameIndex(position).clamp(0, count - 1);
            final time = position.inMicroseconds;
            return Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        p.basename(widget.path),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (count > 0 &&
                        !_video.busy &&
                        _video.errorText == null) ...[
                      IconButton(
                        key: const Key('editorPreviewPrevious'),
                        tooltip: "${context.ui('上一帧')} ([)",
                        icon: const Icon(Icons.skip_previous_rounded, size: 18),
                        onPressed: frame == 0 && !_video.playing
                            ? null
                            : () => _step(-1),
                      ),
                      if (_video.locatingFrame)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: SizedBox.square(
                            dimension: 12,
                            child: CircularProgressIndicator(
                              semanticsLabel: context.ui('正在定位画面…'),
                              strokeWidth: 1.5,
                            ),
                          ),
                        ),
                      Text(
                        context.ui('成片帧 %1', [frame]),
                        key: const Key('editorPreviewFrame'),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      IconButton(
                        key: const Key('editorPreviewNext'),
                        tooltip: "${context.ui('下一帧')} (])",
                        icon: const Icon(Icons.skip_next_rounded, size: 18),
                        onPressed: frame + 1 >= count ? null : () => _step(1),
                      ),
                    ],
                    IconButton(
                      key: const Key('editorClosePreview'),
                      tooltip: context.ui('关闭'),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        semanticLabel: context.ui('关闭'),
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: _video.errorText != null
                          ? Text(
                              _video.errorText!,
                              style: const TextStyle(color: Colors.white),
                            )
                          : _video.busy
                          ? const CircularProgressIndicator()
                          : _video.buildVideo(),
                    ),
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      key: const Key('editorPreviewToggle'),
                      tooltip: playback,
                      onPressed: _video.busy || _video.errorText != null
                          ? null
                          : _video.playOrPause,
                      icon: Icon(
                        _video.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        semanticLabel: playback,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        key: const Key('editorPreviewProgress'),
                        value: total > 0 ? (time / total).clamp(0.0, 1.0) : 0,
                        onChanged:
                            total > 0 &&
                                !_video.busy &&
                                _video.errorText == null
                            ? (value) => _video.seek(
                                Duration(microseconds: (total * value).round()),
                              )
                            : null,
                      ),
                    ),
                    Text(
                      '${formatEditTimecode(position)} / ${formatEditTimecode(duration)}',
                      key: const Key('editorPreviewTime'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    return Focus(autofocus: true, onKeyEvent: _key, child: dialog);
  }
}
