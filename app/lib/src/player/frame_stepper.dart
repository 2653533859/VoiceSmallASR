/// 逐帧步进的纯计算。
///
/// Vimpo 用的是 AVFoundation 的 `stepByCount:`（见 `P0_TIMELINE_DESIGN.md`），
/// media_kit 没有等价接口，只能按帧长做 seek。为了让连续点击稳定地落在帧网格上，
/// 先把当前位置吸附到最近的一帧，再整体平移整数帧。
library;

/// 拿不到真实帧率时的兜底值。
const double kDefaultFrameRate = 30;

/// 逐帧步进计算器。
class FrameStepper {
  const FrameStepper({this.frameRate = kDefaultFrameRate});

  /// 视频帧率。非法值（<= 0）回落到 [kDefaultFrameRate]。
  final double frameRate;

  /// 生效的帧率。
  double get effectiveFrameRate =>
      frameRate > 0 ? frameRate : kDefaultFrameRate;

  /// 一帧的时长。
  Duration get frameDuration => Duration(
        microseconds:
            (Duration.microsecondsPerSecond / effectiveFrameRate).round(),
      );

  /// 从 [current] 前进（负数表示后退）[frames] 帧。
  ///
  /// 结果永远落在帧网格上，并裁剪到 `[0, total]`；[total] 为零表示时长未知，不做上限裁剪。
  Duration step({
    required Duration current,
    required int frames,
    Duration total = Duration.zero,
  }) {
    final Duration unit = frameDuration;
    if (unit <= Duration.zero) return current;
    final int unitMicros = unit.inMicroseconds;
    final int currentSteps =
        (current.inMicroseconds / unitMicros).round();
    int target = currentSteps + frames;
    if (target < 0) target = 0;
    int micros = target * unitMicros;
    if (total > Duration.zero) {
      final int maxMicros = total.inMicroseconds;
      if (micros > maxMicros) {
        // 吸附到时长内最后一个完整的帧边界，避免越过片尾。
        final int maxSteps = maxMicros ~/ unitMicros;
        micros = maxSteps * unitMicros;
      }
    }
    return Duration(microseconds: micros);
  }
}
