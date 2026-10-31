import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/player/clip_marker.dart';
import 'package:vsasr_app/src/ui/player/clip_mark_bar.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('入出点按钮写入当前位置', (tester) async {
    final ClipMarker marker = ClipMarker();
    addTearDown(marker.dispose);
    await tester.pumpWidget(
      _host(
        ClipMarkBar(position: const Duration(seconds: 12), marker: marker),
      ),
    );

    expect(find.text('入点 —'), findsOneWidget);
    expect(find.text('出点 —'), findsOneWidget);

    await tester.tap(find.text('入点 —'));
    await tester.pump();
    expect(marker.markIn, const Duration(seconds: 12));
    expect(find.text('入点 00:12.0'), findsOneWidget);
  });

  testWidgets('区间完整前"存为片段"不可点', (tester) async {
    final ClipMarker marker = ClipMarker();
    addTearDown(marker.dispose);
    int saves = 0;
    await tester.pumpWidget(
      _host(
        ClipMarkBar(
          position: const Duration(seconds: 5),
          marker: marker,
          onSaveClip: () => saves++,
        ),
      ),
    );

    FilledButton saveButton() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '存为片段'),
    );

    expect(saveButton().onPressed, isNull);

    marker.setRange(const Duration(seconds: 2), const Duration(seconds: 6));
    await tester.pump();
    expect(saveButton().onPressed, isNotNull);
    expect(find.text('区间 00:04.0'), findsOneWidget);

    await tester.tap(find.text('存为片段'));
    await tester.pump();
    expect(saves, 1);
  });

  testWidgets('没有回调时"存为片段"保持禁用', (tester) async {
    final ClipMarker marker = ClipMarker()
      ..setRange(const Duration(seconds: 1), const Duration(seconds: 3));
    addTearDown(marker.dispose);
    await tester.pumpWidget(
      _host(ClipMarkBar(position: Duration.zero, marker: marker)),
    );

    final FilledButton button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '存为片段'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('逐帧按钮接到回调', (tester) async {
    final ClipMarker marker = ClipMarker();
    addTearDown(marker.dispose);
    int back = 0;
    int forward = 0;
    await tester.pumpWidget(
      _host(
        ClipMarkBar(
          position: Duration.zero,
          marker: marker,
          onStepBack: () => back++,
          onStepForward: () => forward++,
        ),
      ),
    );

    await tester.tap(find.byTooltip('上一帧'));
    await tester.tap(find.byTooltip('下一帧'));
    await tester.pump();
    expect(back, 1);
    expect(forward, 1);
  });

  testWidgets('清除按钮只在有标记时可用', (tester) async {
    final ClipMarker marker = ClipMarker();
    addTearDown(marker.dispose);
    await tester.pumpWidget(
      _host(ClipMarkBar(position: Duration.zero, marker: marker)),
    );

    TextButton clearButton() => tester.widget<TextButton>(
      find.widgetWithText(TextButton, '清除'),
    );
    expect(clearButton().onPressed, isNull);

    marker.setIn(const Duration(seconds: 2));
    await tester.pump();
    expect(clearButton().onPressed, isNotNull);

    await tester.tap(find.text('清除'));
    await tester.pump();
    expect(marker.markIn, isNull);
    expect(clearButton().onPressed, isNull);
  });

  testWidgets('标记会以徽标形式显示在时间线上方的按钮里', (tester) async {
    final ClipMarker marker = ClipMarker();
    addTearDown(marker.dispose);
    await tester.pumpWidget(
      _host(
        ClipMarkBar(
          position: const Duration(seconds: 30),
          marker: marker,
          onSaveClip: () {},
        ),
      ),
    );

    await tester.tap(find.text('出点 —'));
    await tester.pump();
    // 只有出点、没有入点，仍不构成区间
    expect(marker.markOut, const Duration(seconds: 30));
    expect(marker.hasFullRange, isFalse);
    expect(find.textContaining('区间'), findsNothing);
  });
}
