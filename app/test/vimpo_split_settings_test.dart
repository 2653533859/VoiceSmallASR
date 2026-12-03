import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_speech_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_ai_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_translate_settings_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_settings_hub_view.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'support/fake_asr.dart';

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('vsasr_test'));
  tearDown(() => workspace.deleteSync(recursive: true));

  AppSettingsRepository createRepo() => AppSettingsRepository(
        preferences: _FakePreferenceStore(),
        secrets: TranslationSecrets(store: _FakeSecretStore()),
      );

  testWidgets('VimpoSpeechSettingsView 渲染模型管理与识别分句参数', (WidgetTester tester) async {
    writeFakeModel(workspace.path);
    final controller = TranscribeController(
      decoder: FakeDecoder(),
      models: ModelManager(root: workspace.path),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async => FakeTranscriber(),
    );
    await controller.refreshModel();
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoSpeechSettingsView(
            controller: controller,
            repository: createRepo(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('语音识别'), findsOneWidget);
    expect(find.text('模型管理'), findsOneWidget);
    expect(find.text('SenseVoice-Small (int8 ONNX)'), findsOneWidget);
    expect(find.textContaining('状态：已就绪'), findsOneWidget);
    expect(find.text('下载镜像源'), findsOneWidget);
    expect(find.text('默认语音语言'), findsOneWidget);
    expect(find.text('微弱声音优化预设 (+6 dB)'), findsOneWidget);
  });

  testWidgets('VimpoAiSettingsView 渲染 OpenAI-Compatible 接口配置与快捷预设', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoAiSettingsView(
            repository: createRepo(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AI 服务'), findsOneWidget);
    expect(find.text('服务商快捷预设'), findsOneWidget);
    expect(find.text('DeepSeek (推荐高性价比)'), findsOneWidget);
    expect(find.text('Base URL / Endpoint'), findsOneWidget);
    expect(find.text('API Key'), findsOneWidget);
    expect(find.text('Model Name'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存配置'), findsNothing);

    await tester.tap(find.text('DeepSeek (推荐高性价比)'));
    await tester.pumpAndSettle();
    expect(find.text('已自动保存'), findsOneWidget);
  });

  testWidgets('VimpoAiSettingsView 输入后防抖自动保存，切页销毁前立即落盘不丢失',
      (WidgetTester tester) async {
    final AppSettingsRepository repository = createRepo();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoAiSettingsView(repository: repository),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder modelField = find.widgetWithText(TextField, 'deepseek-chat');
    await tester.enterText(modelField, 'gpt-4.1-mini');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final TranslationApiSettings saved =
        await repository.loadTranslationApiSettings();
    expect(saved.model, 'gpt-4.1-mini');

    // 在 350ms 防抖未触发前卸载组件，dispose 应同步刷新落盘。
    await tester.enterText(modelField, 'claude-3-7-sonnet');
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pumpAndSettle();

    final TranslationApiSettings flushed =
        await repository.loadTranslationApiSettings();
    expect(flushed.model, 'claude-3-7-sonnet');
  });

  testWidgets('VimpoTranslateSettingsView 渲染目标语言、Prompt 与术语表', (WidgetTester tester) async {
    // 新增「高级请求选项」分组后内容变长，视口调高保证所有控件都在构建范围内。
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoTranslateSettingsView(
            repository: createRepo(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('翻译'), findsOneWidget);
    expect(find.text('翻译目标语言'), findsOneWidget);
    expect(find.text('联系上下全文翻译 (Full-Context)'), findsOneWidget);
    expect(find.text('思考强度'), findsOneWidget);
    expect(find.text('最高并发数'), findsOneWidget);
    expect(find.text('智能翻译提示词 (Prompt Template)'), findsOneWidget);
    expect(find.text('提示词模板（%@ 代表目标语言）'), findsOneWidget);
    expect(find.text('固定专有名词术语表 (Glossary)'), findsOneWidget);
    expect(find.text('高级请求选项'), findsOneWidget);
    expect(find.text('自定义请求头（可选）'), findsOneWidget);
    expect(find.text('保存翻译设置'), findsNothing);
  });

  testWidgets('VimpoTranslateSettingsView 未改动的默认提示词不落成自定义 Prompt',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final AppSettingsRepository repository = createRepo();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoTranslateSettingsView(repository: repository),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('恢复默认 Prompt'));
    await tester.pumpAndSettle();

    // 未改动默认文案时不应把它落成自定义提示词，否则会盖住内置模板兜底。
    final TranslationApiSettings saved =
        await repository.loadTranslationApiSettings();
    expect(saved.customPrompt, isEmpty);
  });

  testWidgets('VimpoSettingsHubView 支持分段页签切换 4 个设置分区',
      (WidgetTester tester) async {
    writeFakeModel(workspace.path);
    final controller = TranscribeController(
      decoder: FakeDecoder(),
      models: ModelManager(root: workspace.path),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async => FakeTranscriber(),
    );
    await controller.refreshModel();
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoSettingsHubView(
            controller: controller,
            repository: createRepo(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('settingsTab_speech')));
    await tester.pumpAndSettle();
    expect(find.text('模型管理'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settingsTab_ai')));
    await tester.pumpAndSettle();
    expect(find.text('服务商快捷预设'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settingsTab_translate')));
    await tester.pumpAndSettle();
    expect(find.text('翻译目标语言'), findsOneWidget);
  });
}

class _FakePreferenceStore implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};
  final Map<String, int> ints = <String, int>{};
  final Map<String, double> doubles = <String, double>{};

  @override
  Future<String?> readString(String key) async => strings[key];
  @override
  Future<bool?> readBool(String key) async => bools[key];
  @override
  Future<int?> readInt(String key) async => ints[key];
  @override
  Future<double?> readDouble(String key) async => doubles[key];
  @override
  Future<void> writeString(String key, String value) async => strings[key] = value;
  @override
  Future<void> writeBool(String key, bool value) async => bools[key] = value;
  @override
  Future<void> writeInt(String key, int value) async => ints[key] = value;
  @override
  Future<void> writeDouble(String key, double value) async => doubles[key] = value;
}

class _FakeSecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}
