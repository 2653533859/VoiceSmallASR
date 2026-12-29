import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/player/android_playback_gestures.dart';
import 'package:vsasr_app/src/ui/player/cinema_controls.dart';

void main() {
  final actions = <Object>[];

  Future<void> stage(
    WidgetTester tester, {
    String? source = 'movie.mp4',
    Size size = const Size(320, 640),
    Duration duration = const Duration(minutes: 10),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AndroidPlaybackGestures(
            size: size,
            source: source,
            position: const Duration(seconds: 30),
            duration: duration,
            volume: 75,
            onTap: () => actions.add('controls'),
            onPlayPause: () => actions.add('play'),
            onSeekBy: actions.add,
            onSeek: actions.add,
            onVolume: actions.add,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
  }

  Future<void> doubleTap(WidgetTester tester, double x) async {
    await tester.tapAt(Offset(x, 300));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(Offset(x, 300));
    await tester.pumpAndSettle();
  }

  setUp(actions.clear);

  testWidgets('单击只切换控制栏，左中右双击分别后退、播放、前进', (tester) async {
    addTearDown(tester.view.reset);
    await stage(tester);
    await tester.tapAt(const Offset(160, 300));
    await tester.pump(const Duration(milliseconds: 450));
    await doubleTap(tester, 40);
    await doubleTap(tester, 150);
    await doubleTap(tester, 280);
    expect(actions, ['controls', -10, 'play', 10]);
  });

  testWidgets('水平拖动只预览，松手才提交一次，定位不越界', (tester) async {
    addTearDown(tester.view.reset);
    await stage(tester);
    final drag = await tester.startGesture(const Offset(80, 250));
    await drag.moveBy(const Offset(80, 0));
    await drag.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(find.byKey(const Key('mobileSeekPreview')), findsOneWidget);
    expect(actions, isEmpty);
    await drag.up();
    await tester.pump();
    expect(actions, [const Duration(seconds: 90)]);
    expect(find.byKey(const Key('mobileSeekPreview')), findsNothing);
    await tester.dragFrom(const Offset(290, 220), const Offset(-245, 10));
    expect(actions.last, Duration.zero);
    await stage(tester, duration: const Duration(seconds: 40));
    await tester.dragFrom(const Offset(60, 180), const Offset(250, 0));
    await tester.pumpAndSettle();
    expect(actions.last, const Duration(seconds: 40));
  });

  testWidgets('系统取消、旋转和切片时丢弃未提交的预览', (tester) async {
    addTearDown(tester.view.reset);
    for (final reason in ['cancel', 'rotation', 'file', 'panel']) {
      await stage(tester);
      final drag = await tester.startGesture(const Offset(60, 240));
      await drag.moveBy(const Offset(155, 0));
      await tester.pump();
      expect(find.byKey(const Key('mobileSeekPreview')), findsOneWidget);
      if (reason == 'cancel') {
        await drag.cancel();
      } else {
        if (reason == 'rotation') {
          await stage(tester, size: const Size(640, 320));
        } else {
          await stage(tester, source: reason == 'panel' ? null : 'second.mp4');
        }
        await drag.up();
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mobileSeekPreview')), findsNothing);
      expect(actions, isEmpty, reason: reason);
    }
  });

  testWidgets('纵滑锁定音量方向，直播流忽略水平定位', (tester) async {
    addTearDown(tester.view.reset);
    await stage(tester);
    final drag = await tester.startGesture(const Offset(40, 140));
    await drag.moveBy(const Offset(1, 110));
    await drag.moveBy(const Offset(240, 50));
    await drag.up();
    expect(actions.last, 44);
    expect(actions.every((value) => value is double), isTrue);
    actions.clear();
    await stage(tester, duration: Duration.zero);
    await doubleTap(tester, 290);
    await tester.dragFrom(const Offset(60, 170), const Offset(225, 1));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
  });

  testWidgets('手机底栏与横屏导航均能打开设置和继续观看', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final axis in Axis.values) {
      tester.view.physicalSize = axis == Axis.horizontal
          ? const Size(320, 640)
          : const Size(640, 268);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VimpoSidebar(
              mobileAxis: axis,
              currentSection: VimpoNavSection.allVideos,
              onSectionChanged: actions.add,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('mobileNav_settings')));
      await tester.tap(find.byKey(const Key('mobileNav_more')));
      await tester.pumpAndSettle();
      final item = find.text('继续观看');
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(actions, [VimpoNavSection.settings, VimpoNavSection.resume]);
      actions.clear();
    }
  });

  testWidgets('系统字体放到两倍时，底栏和横屏侧栏的标签均在点击区域内', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final size in [const Size(320, 620), const Size(640, 284)]) {
      tester.view.physicalSize = size;
      final rail = size.width > size.height;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(2),
            ),
            child: Scaffold(
              body: Flex(
                direction: rail ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VimpoSidebar(
                    mobileAxis: rail ? Axis.vertical : Axis.horizontal,
                    currentSection: VimpoNavSection.allVideos,
                    onSectionChanged: actions.add,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final tab = find.byKey(const Key('mobileNav_settings'));
      final label = find.descendant(of: tab, matching: find.text('设置'));
      expect(
        tester.getBottomLeft(label).dy,
        lessThanOrEqualTo(tester.getBottomLeft(tab).dy + .01),
      );
      await tester.tap(label);
      expect(actions.removeLast(), VimpoNavSection.settings);
    }
  });

  test('手机控制栏在横竖屏、窄面板内居中，桌面布局不受影响', () {
    for (final size in [
      const Size(320, 640),
      const Size(700, 280),
      const Size(308, 202),
      const Size(1280, 800),
    ]) {
      final rect = CinemaControls.bounds(size, null, mobile: true);
      expect(rect.center.dx, size.width / 2);
      expect(rect.left, greaterThanOrEqualTo(8));
      expect(rect.top, greaterThan(48));
      expect(rect.bottom, lessThan(size.height));
    }
    expect(CinemaControls.bounds(const Size(900, 600), null).width, 540);
  });
}
