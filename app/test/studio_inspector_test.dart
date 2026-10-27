import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/studio/studio_inspector.dart';

void main() {
  testWidgets('StudioInspector 支持切换排版顺序与调节字号', (WidgetTester tester) async {
    StudioStyleConfig currentStyle = const StudioStyleConfig();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioInspector(
            style: currentStyle,
            onStyleChanged: (StudioStyleConfig next) => currentStyle = next,
          ),
        ),
      ),
    );

    expect(find.text('字幕样式'), findsOneWidget);
    expect(find.text('AI 建议'), findsOneWidget);
    expect(find.text('原文在上'), findsOneWidget);
    expect(find.text('译文在上'), findsOneWidget);

    // 切换为「译文在上」
    await tester.tap(find.text('译文在上'));
    await tester.pumpAndSettle();
    expect(currentStyle.order, SubtitleStackOrder.translationOnTop);

    // 切换为「只要译文」
    await tester.tap(find.text('只要译文'));
    await tester.pumpAndSettle();
    expect(currentStyle.order, SubtitleStackOrder.translationOnly);
  });

  testWidgets('StudioInspector AI建议列表展示与点击回调', (WidgetTester tester) async {
    ClipSuggestion? selected;

    final List<ClipSuggestion> testSuggestions = <ClipSuggestion>[
      const ClipSuggestion(
        id: 'clip-1',
        title: '核心结论段落',
        start: 10.0,
        end: 35.0,
        summary: '详细阐述了模型优化的具体数据与收益。',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StudioInspector(
            style: const StudioStyleConfig(),
            onStyleChanged: (_) {},
            suggestions: testSuggestions,
            onSelectSuggestion: (ClipSuggestion c) => selected = c,
          ),
        ),
      ),
    );

    // 切换到 AI 建议 Tab
    await tester.tap(find.text('AI 建议'));
    await tester.pumpAndSettle();

    expect(find.text('核心结论段落'), findsOneWidget);
    expect(find.text('10.0s → 35.0s'), findsOneWidget);

    await tester.tap(find.text('核心结论段落'));
    expect(selected?.id, 'clip-1');
  });
}
