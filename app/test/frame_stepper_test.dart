import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/player/frame_stepper.dart';

void main() {
  group('FrameStepper', () {
    test('按帧率得到帧长', () {
      expect(
        const FrameStepper(frameRate: 25).frameDuration,
        const Duration(milliseconds: 40),
      );
      expect(
        const FrameStepper(frameRate: 30).frameDuration.inMicroseconds,
        33333,
      );
    });

    test('非法帧率回落到默认值', () {
      const FrameStepper stepper = FrameStepper(frameRate: 0);
      expect(stepper.effectiveFrameRate, kDefaultFrameRate);
      expect(
        stepper.frameDuration,
        const FrameStepper().frameDuration,
      );
    });

    test('前进一帧落在帧网格上', () {
      const FrameStepper stepper = FrameStepper(frameRate: 25);
      expect(
        stepper.step(current: Duration.zero, frames: 1),
        const Duration(milliseconds: 40),
      );
    });

    test('从非网格位置起步会先吸附到最近帧', () {
      const FrameStepper stepper = FrameStepper(frameRate: 25);
      // 41ms 吸附到 40ms（第 1 帧），再前进一帧 → 80ms
      expect(
        stepper.step(current: const Duration(milliseconds: 41), frames: 1),
        const Duration(milliseconds: 80),
      );
      // 39ms 吸附到 40ms（第 1 帧），后退一帧 → 0
      expect(
        stepper.step(current: const Duration(milliseconds: 39), frames: -1),
        Duration.zero,
      );
    });

    test('后退不会越过起点', () {
      const FrameStepper stepper = FrameStepper(frameRate: 25);
      expect(
        stepper.step(current: Duration.zero, frames: -3),
        Duration.zero,
      );
    });

    test('前进不会越过片尾，且停在最后一个完整帧边界', () {
      const FrameStepper stepper = FrameStepper(frameRate: 30);
      final Duration result = stepper.step(
        current: const Duration(milliseconds: 990),
        frames: 1,
        total: const Duration(seconds: 1),
      );
      expect(result.inMicroseconds, 30 * 33333);
      expect(result <= const Duration(seconds: 1), isTrue);
    });

    test('时长未知时不做上限裁剪', () {
      const FrameStepper stepper = FrameStepper(frameRate: 25);
      expect(
        stepper.step(
          current: const Duration(seconds: 10),
          frames: 2,
        ),
        const Duration(milliseconds: 10080),
      );
    });
  });
}
