import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/ui/player/player_recognition_dialog.dart';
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

  Future<void> expand(WidgetTester tester, String title) async {
    final button = find.text(title);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('窄屏准备窗口可直接导入，也可改用已装模型离线识别', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 275));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    writeFakeModel(workspace.path);
    final repo = createRepo();
    final downloads = <bool>[];
    final controller = TranscribeController(
      config: AsrConfig(modelId: 'whisper-turbo'),
      decoder: FakeDecoder(),
      models: ModelManager(root: workspace.path),
      launch:
          ({
            required AsrConfig config,
            required bool allowDownload,
            required ModelProgress onModelProgress,
          }) async {
            downloads.add(allowDownload);
            return FakeTranscriber();
          },
    );
    addTearDown(controller.shutdown);
    await controller.refreshModel();
    expect(controller.modelReady, isFalse);
    PlayerModelAction? action;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                action = await showDialog<PlayerModelAction>(
                  context: context,
                  builder: (_) => PlayerModelSetup(
                    controller: controller,
                    repository: repo,
                    title: '一段尚未配置翻译服务的很长很长很长的片名.mp4',
                    destination: '完成后缓存到本机，可另行导出字幕文件。',
                  ),
                );
              },
              child: const Text('识别字幕'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await tap(find.text('识别字幕'));
    await tap(find.byKey(const Key('setupImportSubtitle')));
    expect(action, PlayerModelAction.importFile);
    expect(controller.modelReady, isFalse);
    expect(downloads, isEmpty);

    await tap(find.text('识别字幕'));
    await tap(find.byKey(const Key('playerModelChoice')));
    await tap(find.text('SenseVoice Small').last);
    expect(find.text('已安装'), findsOneWidget);
    await tap(find.text('自动检测').first);
    await tester.scrollUntilVisible(
      find.text('粤语'),
      80,
      scrollable: find.byType(Scrollable).last,
    );
    await tap(find.text('粤语').last);
    expect(downloads, isEmpty);
    expect(controller.language, 'auto');
    await tap(find.byKey(const Key('setupRecognize')));
    expect(action, PlayerModelAction.recognize);
    expect(downloads, [false]);
    expect(controller.modelReady, isTrue);
    final saved = await repo.loadConfig();
    expect(saved.language, 'yue');
    expect(saved.modelId, 'sense-voice-small');
  });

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
    final repo = createRepo();
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoSpeechSettingsView(
            controller: controller,
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('本机识别'), findsOneWidget);
    expect(find.text('模型管理'), findsOneWidget);
    expect(find.text('SenseVoice Small'), findsOneWidget);
    expect(find.textContaining('已就绪'), findsWidgets);
    expect(find.text('下载镜像源'), findsNothing);
    expect(find.text('推理线程数'), findsNothing);
    await expand(tester, '高级识别选项');
    expect(find.text('下载镜像源'), findsOneWidget);
    expect(find.text('仅使用本机模型'), findsOneWidget);
    expect(find.text('默认语音语言'), findsOneWidget);
    expect(find.text('增强轻声对白'), findsOneWidget);
    if (Abi.current() == Abi.macosArm64) {
      await expand(tester, '提速 · 4 线程');
      expect(controller.config.numThreads, 4);
      expect((await repo.loadConfig()).numThreads, 4);
      await expand(tester, '均衡 · 2 线程');
      expect(controller.config.numThreads, 2);
      expect((await repo.loadConfig()).numThreads, 2);
    }
    await expand(tester, '仅使用本机模型');
    expect(controller.offlineMode, isTrue);
    expect(await repo.loadOfflineMode(), isTrue);
    await expand(tester, '高级识别选项');
    expect(find.text('仅使用本机模型'), findsNothing);
    expect(controller.offlineMode, isTrue);
  });

  testWidgets('稍后不改变保存的选择和本机状态，旧配置可切回本地模型', (tester) async {
    writeFakeModel(workspace.path);
    final repo = createRepo();
    final controller = TranscribeController(
      config: AsrConfig(inputGainDb: 3),
      models: ModelManager(root: workspace.path),
      offlineMode: true,
    );
    addTearDown(controller.shutdown);
    await controller.refreshModel();
    await repo.saveConfig(controller.config);
    final bytes = controller.modelBytes;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoSpeechSettingsView(
            controller: controller,
            repository: repo,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.modelReady, isTrue);
    expect(find.bySemanticsLabel('切换识别模型'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chooseAsrModel')));
    await tester.pumpAndSettle();
    Future<void> select(String id) async {
      final tile = find.byKey(Key('asrModelTile-$id'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    await select('whisper-tiny');
    expect(controller.modelReady, isTrue);
    expect(controller.modelBytes, bytes);
    expect(find.text('下载识别模型？'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect((await repo.loadConfig()).modelId, 'sense-voice-small');
    expect((await repo.loadConfig()).inputGainDb, 3);
    expect(controller.modelReady, isTrue);
    expect(controller.modelBytes, bytes);

    final legacy = controller.config.copyWith(modelId: 'whisper-tiny');
    await repo.saveConfig(legacy);
    await controller.applyConfig(legacy);
    await tester.pumpAndSettle();
    expect(controller.modelReady, isFalse);
    await select('sense-voice-small');
    expect(controller.modelReady, isTrue);
    expect((await repo.loadConfig()).modelId, 'sense-voice-small');
    expect(find.text('下载识别模型？'), findsNothing);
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

    expect(find.text('翻译服务'), findsOneWidget);
    expect(find.text('服务商快捷预设'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('服务地址'), findsOneWidget);
    expect(find.text('服务密钥（API Key）'), findsOneWidget);
    expect(find.text('模型名称'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存配置'), findsNothing);

    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    expect(find.text('已自动保存'), findsOneWidget);
  });

  testWidgets('无效服务地址不发请求、不泄露输入，也不会清除已保存的密钥', (tester) async {
    final repo = createRepo();
    await repo.translationSecrets.saveApiKey('example-only');
    final original = await repo.loadTranslationApiSettings();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: VimpoAiSettingsView(repository: repo)),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'not-a-host?hidden=true');
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text('请检查服务地址'), findsOneWidget);
    await tester.ensureVisible(find.text('测试连接'));
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('地址或请求头无效'), findsOneWidget);
    expect(find.text('正在测试…'), findsNothing);
    expect((await repo.loadTranslationApiSettings()).endpoint, original.endpoint);
    expect(await repo.translationSecrets.readApiKey(), 'example-only');
    expect(tester.takeException(), isNull);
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

    expect(find.text('翻译偏好'), findsOneWidget);
    expect(find.text('翻译目标语言'), findsOneWidget);
    expect(find.text('参考上下文'), findsOneWidget);
    expect(find.textContaining('Vimpo'), findsNothing);
    expect(find.text('系统提示词'), findsNothing);
    expect(find.text('最高并发数'), findsNothing);
    await expand(tester, '高级翻译选项');
    expect(find.text('思考强度'), findsOneWidget);
    expect(find.text('最高并发数'), findsOneWidget);
    expect(find.text('自定义翻译提示词'), findsOneWidget);
    expect(find.text('提示词模板（%@ 代表目标语言）'), findsOneWidget);
    expect(find.text('术语表'), findsOneWidget);
    expect(find.text('高级请求选项'), findsOneWidget);
    expect(find.text('自定义请求头（可选）'), findsOneWidget);
    expect(find.text('保存翻译设置'), findsNothing);
  });

  testWidgets('切换翻译目标后播放器收到与实际保存一致的语言', (tester) async {
    final repository = createRepo();
    final savedLanguages = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VimpoTranslateSettingsView(
          repository: repository,
          onTargetLanguageSaved: savedLanguages.add,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語').last);
    await tester.pumpAndSettle();
    expect(savedLanguages, ['ja']);
    expect((await repository.loadTranslationApiSettings()).targetLanguage, 'ja');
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

    await expand(tester, '高级翻译选项');
    await tester.tap(find.text('恢复默认'));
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
    await expand(tester, '高级识别选项');
    expect(find.bySemanticsLabel('推理线程数'), findsOneWidget);

    // macOS 在弹窗外收到滑块的浮层节点时，可能拒绝整页的读屏更新。
    final localOverlay = find.descendant(
      of: find.byType(VimpoSettingsHubView),
      matching: find.byType(Overlay),
    );
    final sliders = find.descendant(
      of: localOverlay,
      matching: find.byType(Slider),
    );
    expect(sliders, findsOneWidget);
    await tester.ensureVisible(sliders);
    await tester.pumpAndSettle();
    final track = tester.getRect(sliders);
    await tester.tapAt(Offset(track.left + track.width * 3 / 7, track.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('4 线程'), findsOneWidget);
    final control = find.descendant(
      of: sliders,
      matching: find.byType(OverlayPortal),
    );
    Focus.of(tester.element(control)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('3 线程'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settingsTab_ai')));
    await tester.pumpAndSettle();
    expect(find.text('服务商快捷预设'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settingsTab_translate')));
    await tester.pumpAndSettle();
    expect(find.text('翻译目标语言'), findsOneWidget);
    await expand(tester, '高级翻译选项');
    expect(find.bySemanticsLabel('最高并发数'), findsOneWidget);
    expect(sliders, findsNWidgets(2));
    await tester.tap(find.byKey(const Key('settingsTab_speech')));
    await tester.pumpAndSettle();
    await expand(tester, '高级识别选项');
    expect(find.text('3 线程'), findsOneWidget);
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
