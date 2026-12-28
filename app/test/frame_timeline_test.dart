import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';

FrameSetMeta _meta({int count = 4}) => FrameSetMeta(
  frameCount: count,
  intervalSeconds: 5,
  width: 160,
  sourceFingerprint: 'fp',
  generatedAt: DateTime.utc(2026, 10, 29),
);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 400, child: child)),
  ),
);

void main() {
  testWidgets('局部缩略图点击与标记共用可见时间窗，窗口外播放头不贴边', (tester) async {
    Duration? sought;
    const start = Duration(seconds: 72);
    final strip = FrameTimeline(
      duration: const Duration(hours: 2),
      position: Duration.zero,
      visibleStart: start,
      visibleDuration: const Duration(seconds: 4),
      onSeek: (time) => sought = time,
    );
    expect(strip.fractionOf(const Duration(seconds: 73)), .25);
    await tester.pumpWidget(_host(strip));
    await tester.tap(find.byType(FrameTimeline));
    expect(sought, const Duration(seconds: 74));
    final whole = FrameTimeline(
      duration: const Duration(hours: 2),
      position: Duration.zero,
      markIn: const Duration(seconds: 110),
      onSeek: (time) => sought = time,
    );
    whole.seekAt(1, 720);
    expect(sought, const Duration(seconds: 10));
  });

  testWidgets('没有帧时显示占位而不是空白', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: Duration.zero,
        ),
      ),
    );

    expect(find.text('还没有缩略图帧'), findsOneWidget);
  });

  testWidgets('缩略图字节已到但首帧未绘制时仍保持加载提示', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: Duration.zero,
          strip: base64Decode(
            'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==',
          ),
        ),
      ),
    );
    expect(find.text('还没有缩略图帧'), findsNothing);
    expect(find.text('缩略图准备中…'), findsOneWidget);
  });

  testWidgets('点击按比例定位', (tester) async {
    final List<Duration> seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: Duration.zero,
          onSeek: seeks.add,
        ),
      ),
    );

    // 宽度 400，点在正中间 → 20s
    final Offset center = tester.getCenter(find.byType(FrameTimeline));
    await tester.tapAt(center);
    // Listener 按下即定位，一次点击只发一次
    expect(seeks.length, 1);
    expect(seeks.single.inMilliseconds, closeTo(20000, 1));

    // 点在最左端 → 0s
    final Rect rect = tester.getRect(find.byType(FrameTimeline));
    await tester.tapAt(Offset(rect.left + 1, rect.center.dy));
    expect(seeks.last.inMilliseconds, closeTo(100, 60));
  });

  testWidgets('拖动持续更新位置', (tester) async {
    final List<Duration> seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: Duration.zero,
          onSeek: seeks.add,
        ),
      ),
    );

    final Rect rect = tester.getRect(find.byType(FrameTimeline));
    final TestGesture gesture = await tester.startGesture(
      Offset(rect.left + 10, rect.center.dy),
    );
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await gesture.up();
    await tester.pump();

    expect(seeks.length, greaterThan(1));
    expect(seeks.last.inSeconds, greaterThan(seeks.first.inSeconds));
  });

  testWidgets('时长未知时不触发定位', (tester) async {
    final List<Duration> seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: Duration.zero,
          position: Duration.zero,
          onSeek: seeks.add,
        ),
      ),
    );

    await tester.tapAt(tester.getCenter(find.byType(FrameTimeline)));
    expect(seeks, isEmpty);
  });

  testWidgets('画布上出现播放头与片段/标记色块', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: const Duration(seconds: 10),
          frames: _meta(),
          framesDirectory: '/tmp/does-not-exist',
          clips: <LibraryClip>[
            const LibraryClip(
              start: Duration(seconds: 4),
              end: Duration(seconds: 8),
              label: '开场',
            ),
          ],
          markIn: const Duration(seconds: 16),
          markOut: const Duration(seconds: 24),
        ),
      ),
    );

    // 占位文案消失说明走的是帧渲染分支
    expect(find.text('还没有缩略图帧'), findsNothing);
    // 4 帧 + 播放头 + 片段条 + 标记带
    expect(find.byType(Image), findsNWidgets(4));
    expect(find.byType(Positioned), findsAtLeast(3));
  });

  testWidgets('全片帧数多时按宽度取样，保持画面比例', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(minutes: 60),
          position: Duration.zero,
          frames: _meta(count: 80),
          framesDirectory: '/tmp/does-not-exist',
        ),
      ),
    );
    expect(find.byType(Image), findsNWidgets(4));
    final last =
        tester.widget<Image>(find.byType(Image).last).image as FileImage;
    expect(last.file.path, endsWith(frameFileName(70)));
  });

  testWidgets('帧数为 0 的元数据仍显示占位', (tester) async {
    await tester.pumpWidget(
      _host(
        FrameTimeline(
          duration: const Duration(seconds: 40),
          position: Duration.zero,
          frames: _meta(count: 0),
          framesDirectory: '/tmp/does-not-exist',
        ),
      ),
    );

    expect(find.text('还没有缩略图帧'), findsOneWidget);
  });
}
