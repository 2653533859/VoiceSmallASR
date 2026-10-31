import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/clip_marker.dart';

void main() {
  group('formatClipTimestamp', () {
    test('格式化到十分之一秒', () {
      expect(formatClipTimestamp(Duration.zero), '00:00.0');
      expect(
        formatClipTimestamp(const Duration(milliseconds: 65400)),
        '01:05.4',
      );
      expect(
        formatClipTimestamp(const Duration(minutes: 12, seconds: 3)),
        '12:03.0',
      );
    });

    test('负数按零处理', () {
      expect(formatClipTimestamp(const Duration(seconds: -3)), '00:00.0');
    });
  });

  group('ClipMarker', () {
    test('初始为空，不构成完整区间', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      expect(marker.markIn, isNull);
      expect(marker.markOut, isNull);
      expect(marker.hasFullRange, isFalse);
      expect(marker.length, isNull);
      expect(marker.toClip(), isNull);
    });

    test('先入点后出点构成区间', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      expect(marker.setIn(const Duration(seconds: 3)), isTrue);
      expect(marker.setOut(const Duration(seconds: 9)), isTrue);
      expect(marker.hasFullRange, isTrue);
      expect(marker.length, const Duration(seconds: 6));

      final LibraryClip? clip = marker.toClip(label: '开场');
      expect(clip, isNotNull);
      expect(clip!.start, const Duration(seconds: 3));
      expect(clip.end, const Duration(seconds: 9));
      expect(clip.label, '开场');
    });

    test('出点必须晚于入点', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      marker.setIn(const Duration(seconds: 5));
      expect(marker.setOut(const Duration(seconds: 5)), isFalse);
      expect(marker.setOut(const Duration(seconds: 4)), isFalse);
      expect(marker.markOut, isNull);
      expect(marker.hasFullRange, isFalse);
    });

    test('入点必须早于已设的出点', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      marker.setOut(const Duration(seconds: 5));
      expect(marker.setIn(const Duration(seconds: 6)), isFalse);
      expect(marker.markIn, isNull);
      expect(marker.setIn(const Duration(seconds: 2)), isTrue);
      expect(marker.hasFullRange, isTrue);
    });

    test('setRange 顺序颠倒时自动交换', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      marker.setRange(const Duration(seconds: 9), const Duration(seconds: 4));
      expect(marker.markIn, const Duration(seconds: 4));
      expect(marker.markOut, const Duration(seconds: 9));
    });

    test('clear 清空两端', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      marker.setRange(const Duration(seconds: 1), const Duration(seconds: 2));
      marker.clear();
      expect(marker.markIn, isNull);
      expect(marker.markOut, isNull);
      expect(marker.toClip(), isNull);
    });

    test('状态变化会通知监听者', () {
      final ClipMarker marker = ClipMarker();
      addTearDown(marker.dispose);
      int notifications = 0;
      marker.addListener(() => notifications++);

      marker.setIn(const Duration(seconds: 1));
      marker.setOut(const Duration(seconds: 2));
      marker.clear();
      expect(notifications, 3);

      marker.setIn(const Duration(seconds: 5));
      final int before = notifications;
      // 被拒绝的写入不应触发通知：出点早于入点
      marker.setOut(const Duration(seconds: 1));
      expect(notifications, before);
    });
  });
}
