/// 逐帧步进的纯计算。
///
/// Vimpo 用的是 AVFoundation 的 `stepByCount:`（见 `P0_TIMELINE_DESIGN.md`），
/// media_kit 没有等价接口，只能按帧长做 seek。为了让连续点击稳定地落在帧网格上，
/// 先把当前位置吸附到最近的一帧，再整体平移整数帧。
library;

/// 拿不到真实帧率时的兜底值。
const double kDefaultFrameRate = 30;

/// 识别后端舍入过的 NTSC 帧率，与工程导出使用相同的时间基。
int? ntscNominalRate(num rate) {
  if (!rate.isFinite || rate <= 0) return null;
  final nominal = rate.round();
  return nominal > 0 && (rate - nominal * 1000 / 1001).abs() < .001
      ? nominal
      : null;
}

/// 逐帧步进计算器。
class FrameStepper {
  const FrameStepper({this.frameRate = kDefaultFrameRate});

  /// 视频帧率。非法值（<= 0）回落到 [kDefaultFrameRate]。
  final double frameRate;

  /// 生效的帧率。
  double get effectiveFrameRate {
    if (!frameRate.isFinite || frameRate <= 0) return kDefaultFrameRate;
    final nominal = ntscNominalRate(frameRate);
    return nominal == null ? frameRate : nominal * 1000 / 1001;
  }

  int frameIndex(Duration time) =>
      (time.inMicroseconds *
              effectiveFrameRate /
              Duration.microsecondsPerSecond)
          .round();

  /// 帧精确导出至少保留一帧，短于半帧的自由选区也采用相同计数。
  int frameCount(Duration duration) =>
      duration <= Duration.zero ? 0 : frameIndex(duration).clamp(1, 0x7fffffff);

  Duration timeAtFrame(int frame) => Duration(
    microseconds: (frame * Duration.microsecondsPerSecond / effectiveFrameRate)
        .round(),
  );

  /// 仅补偿播放器以整毫秒报告帧位置时的误差，保留自由标记和片尾。
  Duration alignReportedTime(Duration time, Duration total) {
    final snapped = timeAtFrame(frameIndex(time));
    if ((snapped - time).abs() > const Duration(milliseconds: 1) ||
        (total > Duration.zero && (time >= total || snapped > total))) {
      return time;
    }
    return snapped;
  }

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
    // 仅在最终换算时取整，否则 24 fps 每帧约 1/3 微秒的误差会在长片中累积。
    int target = frameIndex(current) + frames;
    if (total > Duration.zero) {
      // 片尾是开区间。避免把 41667 µs 当作 24 fps 下第二帧的开始。
      final boundary = frameIndex(total);
      final last = timeAtFrame(boundary) < total ? boundary : boundary - 1;
      if (target > last) target = last;
    }
    if (target <= 0) return Duration.zero;
    return timeAtFrame(target);
  }
}
