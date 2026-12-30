import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

/// 播放器的一次识别。预览不写入项目，用户导入或编辑后以新文稿为准。
class PlayerRecognition {
  PlayerRecognition({
    required this.path,
    required this.original,
    required this.duration,
    this.audioTrackIndex = 0,
    this.cancelForeground,
  });

  final String path;
  final int audioTrackIndex;
  final TranscriptionResult? original;
  final Future<void> Function()? cancelForeground;
  Duration duration;
  TranscriptionResult? preview;
  bool cancelled = false;
  bool saving = false;
  Duration processed = Duration.zero;
  Duration? remaining;
  final _clock = Stopwatch()..start();
  Duration? _firstElapsed;
  Duration? _firstProcessed;

  bool get hasOriginal => original?.segments.isNotEmpty == true;
  bool canPresent(TranscriptionResult? current) =>
      identical(current, original) ||
      (!hasOriginal && current?.segments.isNotEmpty != true);

  double? get progress => duration > Duration.zero && processed > Duration.zero
      ? (processed.inMicroseconds / duration.inMicroseconds).clamp(0.0, .99)
      : null;

  int get completedLines {
    final lines = preview?.segments;
    if (lines == null || lines.isEmpty) return 0;
    return lines.length - (lines.last.isFinal ? 0 : 1);
  }

  void update(
    TranscriptionResult result,
    Duration accepted, {
    Duration? elapsed,
  }) {
    if (cancelled || saving) return;
    final lines = result.segments;
    final previous = preview?.segments;
    // 纯进度通知不重建文稿，保留滚动位置、当前句和循环状态。
    if (previous == null ||
        previous.length != lines.length ||
        (lines.isNotEmpty && !identical(previous.last, lines.last))) {
      preview = result;
    }
    if (accepted <= processed) return;
    processed = accepted;
    final now = elapsed ?? _clock.elapsed;
    // 跳过排队及首块模型加载时间，至少有两次音频进度再预估。
    _firstElapsed ??= now;
    _firstProcessed ??= accepted;
    final audio = accepted - _firstProcessed!;
    final wall = now - _firstElapsed!;
    if (duration <= accepted ||
        audio <= Duration.zero ||
        wall.inMilliseconds < 250) {
      remaining = null;
      return;
    }
    remaining = Duration(
      seconds:
          ((duration - accepted).inMicroseconds *
                  wall.inMilliseconds /
                  audio.inMicroseconds /
                  1000)
              .ceil(),
    );
  }

  String get status {
    if (cancelled) return '正在取消识别…';
    if (saving) return '正在保存字幕…';
    if (processed == Duration.zero) return '后台识别中 · 正在准备音频';
    final total = duration > Duration.zero
        ? ' / ${formatVideoDuration(duration)}'
        : '';
    final eta = remaining;
    return '已识别 ${formatVideoDuration(processed)}$total'
        '${eta == null ? '' : ' · 预计还需 ${formatVideoDuration(eta)}'}';
  }
}
