import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/settings/asr_model_picker.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

/// 只桩掉真正会碰磁盘/网络的三件事，配置切换仍走控制器真实实现。
class FakeController extends TranscribeController {
  FakeController({super.config, super.models});

  bool failDownload = false;
  int changes = 0;
  final Set<String> ready = <String>{};
  final List<String> calls = <String>[];

  @override
  Future<bool> isModelReady(AsrModelOption option) async =>
      ready.contains(option.id);

  @override
  Future<void> downloadModel({AsrModelOption? option}) async {
    final AsrModelOption target = option ?? currentModel;
    calls.add('download:${target.id}');
    if (!failDownload) ready.add(target.id);
  }

  @override
  Future<void> deleteModel({AsrModelOption? option}) async {
    final AsrModelOption target = option ?? currentModel;
    calls.add('delete:${target.id}');
    ready.remove(target.id);
  }
}

void main() {
  Future<FakeController> mountPicker(
    WidgetTester tester, {
    AsrConfig? config,
    Set<String> ready = const <String>{},
  }) async {
    // 必须同步建目录：testWidgets 跑在 FakeAsync 里，异步 dart:io 永远不完成。
    final Directory root = Directory.systemTemp.createTempSync(
      'vsasr_model_picker_test',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    final FakeController controller = FakeController(
      config: config,
      models: ModelManager(root: root.path),
    );
    addTearDown(controller.shutdown);
    controller.ready.addAll(ready);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AsrModelPicker(
              controller: controller,
              onChanged: () => controller.changes++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tapTile(WidgetTester tester, String id) async {
    final Finder tile = find.byKey(Key('asrModelTile-$id'));
    await tester.ensureVisible(tile);
    await tester.pump();
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  /// 读某个模型行展示的状态文案（"已就绪 · 已选中" / "已就绪" / "未安装"）。
  String stateOf(WidgetTester tester, String id) {
    final Text text = tester.widget<Text>(
      find.byKey(Key('asrModelState-$id')),
    );
    final String raw = text.data ?? '';
    // 文案形如「约 155 MB · 已就绪 · 已选中」，去掉体积前缀。
    final int separator = raw.indexOf(' · ');
    return separator >= 0 && (raw.startsWith('占用') || raw.startsWith('需下载'))
        ? raw.substring(separator + 3)
        : raw;
  }

  testWidgets('列出全部可选模型并标出当前选中与下载状态', (tester) async {
    await mountPicker(tester, ready: <String>{kSenseVoiceModelId});

    for (final AsrModelOption option in kAsrModelOptions) {
      final tile = find.byKey(Key('asrModelTile-${option.id}'));
      expect(
        tester.widget<ListTile>(tile).selected,
        option.id == kSenseVoiceModelId,
      );
      final radio = find.byKey(Key('asrModelRadio-${option.id}'));
      expect(
        tester.getSemantics(radio),
        isSemantics(
          label: option.label,
          isChecked: option.id == kSenseVoiceModelId,
        ),
      );
    }
    expect(stateOf(tester, kSenseVoiceModelId), '已就绪 · 已选中');
    expect(stateOf(tester, 'whisper-tiny'), '未安装');
    expect(stateOf(tester, 'whisper-small'), '未安装');
  });

  testWidgets('点击稍后或关闭确认框保留当前模型，不触发保存', (tester) async {
    final controller = await mountPicker(tester, ready: {kSenseVoiceModelId});
    final config = controller.config;
    await tapTile(tester, 'whisper-tiny');
    expect(find.text('下载识别模型？'), findsOneWidget);
    expect(controller.config, same(config));
    await tester.tap(find.widgetWithText(TextButton, '稍后'));
    await tester.pumpAndSettle();
    await tapTile(tester, 'whisper-tiny');
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    await tapTile(tester, 'whisper-tiny');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('下载识别模型？'), findsNothing);

    expect(controller.config, same(config));
    expect(controller.calls, isEmpty);
    expect(controller.changes, 0);
    expect(stateOf(tester, kSenseVoiceModelId), '已就绪 · 已选中');
    expect(stateOf(tester, 'whisper-tiny'), '未安装');
  });

  testWidgets('文件已移走或下载未完成时不切换，单独下载后仍需点选', (tester) async {
    final controller = await mountPicker(
      tester,
      ready: {kSenseVoiceModelId, 'whisper-tiny'},
    );
    controller.ready.remove('whisper-tiny');
    controller.failDownload = true;
    await tapTile(tester, 'whisper-tiny');
    await tester.tap(find.widgetWithText(FilledButton, '下载'));
    await tester.pumpAndSettle();
    expect(controller.config.modelId, kSenseVoiceModelId);
    expect(controller.changes, 0);
    expect(stateOf(tester, 'whisper-tiny'), '未安装');

    controller.failDownload = false;
    await tester.tap(find.byKey(const Key('asrModelDownload-whisper-tiny')));
    await tester.pumpAndSettle();
    expect(stateOf(tester, 'whisper-tiny'), '已就绪');
    expect(controller.config.modelId, kSenseVoiceModelId);
    await tapTile(tester, 'whisper-tiny');
    expect(controller.config.modelId, 'whisper-tiny');
    expect(find.text('下载识别模型？'), findsNothing);
    expect(controller.calls, [
      'download:whisper-tiny',
      'download:whisper-tiny',
    ]);
  });

  testWidgets('确认下载后调用下载并刷新状态', (tester) async {
    final FakeController controller = await mountPicker(tester);

    await tapTile(tester, 'whisper-tiny');
    // 列表里每行的下载按钮也叫「下载」，这里只点对话框里的那个。
    await tester.tap(find.widgetWithText(FilledButton, '下载'));
    await tester.pumpAndSettle();

    expect(controller.calls, <String>['download:whisper-tiny']);
    expect(controller.config.modelId, 'whisper-tiny');
    expect(controller.changes, 1);
    expect(stateOf(tester, 'whisper-tiny'), '已就绪 · 已选中');
  });

  testWidgets('已下载的模型可以单独删除', (tester) async {
    final FakeController controller = await mountPicker(
      tester,
      ready: <String>{kSenseVoiceModelId, 'whisper-base'},
    );
    expect(stateOf(tester, 'whisper-base'), '已就绪');

    final Finder delete = find.byKey(const Key('asrModelDelete-whisper-base'));
    await tester.ensureVisible(delete);
    await tester.pump();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('删除这个模型？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(controller.calls, <String>['delete:whisper-base']);
    // 只删了 base，SenseVoice 仍在且仍被选中。
    expect(stateOf(tester, 'whisper-base'), '未安装');
    expect(stateOf(tester, kSenseVoiceModelId), '已就绪 · 已选中');
  });

  testWidgets('粤语配 Whisper 时给出提示，配 SenseVoice 时不提示', (tester) async {
    await mountPicker(
      tester,
      config: AsrConfig(language: 'yue', modelId: 'whisper-tiny'),
    );
    expect(find.byKey(const Key('asrModelLanguageWarning')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    await mountPicker(tester, config: AsrConfig(language: 'yue'));
    expect(find.byKey(const Key('asrModelLanguageWarning')), findsNothing);
  });
}
