/// 主界面的 widget 测试：模型下载页 → 选文件 → 分段列表 → 导出。
///
/// 全部依赖都用替身，不起 isolate、不加载原生库、不弹真实文件对话框。
library;

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/ui/download/download_page.dart';
import 'package:vsasr_app/src/ui/library/media_import_dialog.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/diagnostics/performance_log_store.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/batch_translation_cache.dart';
import 'package:vsasr_app/src/ui/batch_queue_store.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/trash.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/ui/batch_transcription_controller.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

import 'support/fake_asr.dart';

void main() {
  late Directory workspace;

  setUp(() => workspace = Directory.systemTemp.createTempSync('vsasr_ui_test'));
  tearDown(() => workspace.deleteSync(recursive: true));

  /// 造一个控制器：默认模型已就绪、转写器是进程内替身。
  TranscribeController build({
    bool modelReady = true,
    AudioDecoder? decoder,
    AudioDecodeException? decodeFailure,
    String text = '呢几个字都表达唔到',
    List<Segment>? liveSegments,
  }) {
    if (modelReady) writeFakeModel(workspace.path);
    return TranscribeController(
      decoder: decoder ?? FakeDecoder(failure: decodeFailure),
      models: ModelManager(root: workspace.path),
      launch:
          ({
            required AsrConfig config,
            required bool allowDownload,
            required ModelProgress onModelProgress,
          }) async {
            onModelProgress('下载 model.tar.bz2（源 1/3）', 40, 100);
            return FakeTranscriber(
              language: config.language,
              text: text,
              liveSegments: liveSegments ?? const <Segment>[],
            );
          },
    );
  }

  Future<void> show(
    WidgetTester tester,
    TranscribeController controller, {
    PickFile? pickFile,
    PickBatchFiles? pickBatchFiles,
    PickBatchFiles? pickImportFiles,
    PickProjectFile? pickProjectFile,
    PickSubtitleFile? pickSubtitleFile,
    LoadProjectFile? loadProjectFile,
    SaveFile? saveFile,
    ProjectAutosaveStore? autosaveStore,
    MediaFileExists? mediaFileExists,
    BatchTranslationCache? batchTranslationCache,
    BatchQueueStore? batchQueueStore,
    PerformanceLogStore? performanceLogStore,
    AppSettingsRepository? settings,
    TranslationProviderFactory? translationProviderFactory,
    VideoPlaybackController? video,
    DownloadController? download,
    LibraryController? library,
    bool legacyStudio = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          key: ObjectKey(controller),
          controller: controller,
          pickFile: pickFile,
          pickBatchFiles: pickBatchFiles,
          pickImportFiles: pickImportFiles,
          pickProjectFile: pickProjectFile,
          pickSubtitleFile: pickSubtitleFile,
          loadProjectFile: loadProjectFile,
          saveFile: saveFile,
          autosaveStore: autosaveStore ?? _FakeAutosaveStore(),
          batchTranslationCache:
              batchTranslationCache ?? const _NoopBatchTranslationCache(),
          batchQueueStore: batchQueueStore ?? _FakeBatchQueueStore(),
          performanceLogStore:
              performanceLogStore ??
              PerformanceLogStore(rootDirectory: workspace),
          mediaFileExists:
              mediaFileExists ?? (String path) async => File(path).existsSync(),
          settings: settings,
          translationProviderFactory: translationProviderFactory,
          video: video,
          download: download,
          library: library,
          legacyStudio: legacyStudio,
        ),
      ),
    );
    // postFrameCallback 里的 refreshModel 是异步的，再走一帧才能看到结果
    await tester.pump();
    await tester.pump();
  }

  testWidgets('模型缺失时先显示下载页，下载完成后进入主界面', (WidgetTester tester) async {
    final TranscribeController controller = build(modelReady: false);
    addTearDown(controller.shutdown);
    await show(tester, controller);

    expect(find.text('首次使用需要下载模型'), findsOneWidget);
    expect(find.textContaining('依次尝试 GitHub 与两个镜像源'), findsOneWidget);
    expect(find.text('选择音频/视频'), findsNothing);

    await tester.tap(find.text('下载模型'));
    await tester.pump(); // 进入 preparingModel
    await tester.pump(); // 替身返回，模型就绪

    expect(find.text('选择音频/视频'), findsOneWidget);
    expect(find.text('选一个音频或视频文件开始'), findsOneWidget);
  });

  testWidgets('首页可以导入 SRT 字幕并生成当前结果', (WidgetTester tester) async {
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickSubtitleFile: () async => SubtitleFileData(
        name: 'captions.srt',
        bytes: Uint8List.fromList(
          utf8.encode('1\n00:00:00,000 --> 00:00:01,500\n外部字幕\n'),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('importSubtitle')));
    await tester.pumpAndSettle();

    expect(controller.result?.segments.single.text, '外部字幕');
    expect(find.text('外部字幕'), findsOneWidget);
    expect(find.textContaining('已导入字幕：captions.srt'), findsOneWidget);
  });

  testWidgets('首页可以打开批量处理页并顺序完成多个文件', (WidgetTester tester) async {
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickBatchFiles: () async => <String>['/tmp/one.wav', '/tmp/two.wav'],
    );

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    expect(find.text('批量处理'), findsOneWidget);

    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    expect(find.text('one.wav'), findsOneWidget);
    expect(find.text('two.wav'), findsOneWidget);

    await tester.tap(find.byKey(const Key('batchStart')));
    await tester.pumpAndSettle();
    expect(find.text('已完成 2/2'), findsOneWidget);
    expect(controller.result, isNotNull);
    await tester.tap(find.byKey(const Key('batchPerformanceDiagnostics')));
    await tester.pumpAndSettle();
    expect(find.text('批量性能汇总'), findsOneWidget);
    expect(find.textContaining('RTF：'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('打开批处理前暂停正在播放的视频', (WidgetTester tester) async {
    final controller = build();
    final backend = _HomeVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(controller.shutdown);
    addTearDown(video.dispose);
    await video.open('/tmp/movie.mp4');
    backend.emitPlaying(true);
    await show(tester, controller, video: video);

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();

    expect(backend.playOrPauseCalls, 1);
    expect(find.text('批量处理'), findsOneWidget);
  });

  testWidgets('字幕生成期间仍可打开设置页', (WidgetTester tester) async {
    final decoded = Completer<Float32List>();
    final controller = build(decoder: _BlockingDecoder(decoded.future));
    final settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    addTearDown(controller.shutdown);
    await show(tester, controller, settings: settings);
    final running = controller.transcribeFile('/tmp/movie.mp4');
    await tester.pump();
    expect(controller.busy, isTrue);

    await tester.tap(find.byTooltip('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('识别设置'), findsOneWidget);

    decoded.complete(Float32List(16000));
    await running;
  });

  testWidgets('任务中心显示后台识别状态并可取消', (WidgetTester tester) async {
    final decoded = Completer<Float32List>();
    final controller = build(decoder: _BlockingDecoder(decoded.future));
    addTearDown(controller.shutdown);
    await show(tester, controller);

    await tester.tap(find.byKey(const Key('backgroundTaskCenter')));
    await tester.pumpAndSettle();
    expect(find.text('当前没有后台任务'), findsOneWidget);
    await tester.tap(find.byKey(const Key('closeBackgroundTaskCenter')));
    await tester.pumpAndSettle();

    final running = controller.transcribeFile('/tmp/background-movie.mp4');
    await tester.pump();
    expect(controller.busy, isTrue);
    expect(find.byTooltip('任务中心（1）'), findsOneWidget);

    await tester.tap(find.byKey(const Key('backgroundTaskCenter')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('taskCenterCurrentTask')), findsOneWidget);
    expect(find.text('background-movie.mp4'), findsOneWidget);
    expect(find.text('正在解码音频…'), findsOneWidget);
    expect(find.byKey(const Key('taskCenterResourceStatus')), findsOneWidget);

    await tester.tap(find.byKey(const Key('taskCenterCancelCurrent')));
    await tester.pump();
    expect(controller.statusText, '处理已取消');

    decoded.complete(Float32List(16000));
    await running;
    await tester.pumpAndSettle();
    expect(find.text('当前没有后台任务'), findsOneWidget);
  });

  testWidgets('后台识别期间可依次使用设置、播放器和任务中心', (WidgetTester tester) async {
    final Completer<Float32List> decoded = Completer<Float32List>();
    final TranscribeController controller = build(
      decoder: _BlockingDecoder(decoded.future),
    );
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    final _HomeVideoBackend backend = _HomeVideoBackend();
    final VideoPlaybackController video = VideoPlaybackController(
      backend: backend,
    );
    addTearDown(controller.shutdown);
    addTearDown(video.dispose);
    await show(tester, controller, settings: settings, video: video);

    final running = controller.transcribeFile(
      '/tmp/background-navigation.mp4',
    );
    await tester.pump();
    expect(controller.busy, isTrue);

    await tester.tap(find.byTooltip('设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('识别设置'), findsOneWidget);
    expect(controller.busy, isTrue);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('视频播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      DefaultTabController.of(tester.element(find.byType(TabBar))).index,
      1,
    );
    expect(find.byKey(const Key('videoSubtitleLoadMode')), findsOneWidget);
    expect(controller.busy, isTrue);

    await tester.tap(find.byKey(const Key('backgroundTaskCenter')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('taskCenterCurrentTask')), findsOneWidget);
    expect(find.textContaining('background-navigation.mp4'), findsWidgets);

    await tester.tap(find.byKey(const Key('taskCenterCancelCurrent')));
    await tester.pump();
    expect(controller.statusText, '处理已取消');
    decoded.complete(Float32List(16000));
    await running;
  });

  testWidgets('批量翻译复用配置的 provider 并显示翻译完成状态', (WidgetTester tester) async {
    final _FakeSecretStore secrets = _FakeSecretStore()
      ..values[kTranslationApiKeyStorageKey] = 'test-key';
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: secrets),
    );
    final _FakeTranslationProvider provider = _FakeTranslationProvider();
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      settings: settings,
      translationProviderFactory: (_) => provider,
      pickBatchFiles: () async => <String>['/tmp/one.wav', '/tmp/two.wav'],
    );

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchStart')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchTranslate')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续翻译'));
    await tester.pumpAndSettle();

    expect(provider.calls, 2);
    expect(find.text('已翻译 2/2'), findsOneWidget);
    expect(find.textContaining('已完成翻译'), findsNWidgets(2));
  });

  testWidgets('批量翻译命中本地缓存时不调用 provider', (WidgetTester tester) async {
    final TranscriptionResult cachedResult = const TranscriptionResult(
      language: 'auto',
      duration: 1,
      segments: <Segment>[
        Segment(
          text: '呢几个字都表达唔到',
          start: 0,
          end: 1,
          words: <Word>[Word(text: '呢几个字都表达唔到', start: 0, end: 1)],
          language: 'auto',
          index: 0,
          translation: '缓存译文',
        ),
      ],
    );
    final _MemoryBatchTranslationCache cache = _MemoryBatchTranslationCache(
      cachedResult,
    );
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    final _FakeTranslationProvider provider = _FakeTranslationProvider();
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      batchTranslationCache: cache,
      settings: settings,
      translationProviderFactory: (_) => provider,
      pickBatchFiles: () async => <String>['/tmp/cache.wav'],
    );
    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchStart')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchTranslate')));
    await tester.pumpAndSettle();

    expect(find.text('发现本地翻译缓存'), findsOneWidget);
    await tester.tap(find.text('复用缓存'));
    await tester.pumpAndSettle();

    expect(provider.calls, 0);
    expect(find.text('已翻译 1/1'), findsOneWidget);
    expect(find.textContaining('已复用 1 个本地翻译缓存'), findsOneWidget);
  });

  testWidgets('批量导出支持四种格式并为同名文件生成不冲突的文件名', (WidgetTester tester) async {
    final List<(String, String)> saved = <(String, String)>[];
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickBatchFiles: () async => <String>[
        '/tmp/left/episode.wav',
        '/tmp/right/episode.mp3',
      ],
      saveFile: (String name, String content) async {
        saved.add((name, content));
        return '/tmp/$name';
      },
    );

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchStart')));
    await tester.pumpAndSettle();

    for (final String format in kSubtitleFormats) {
      await tester.tap(find.byKey(const Key('batchExport')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('${format.toUpperCase()} —'));
      await tester.pumpAndSettle();
    }

    expect(saved.map((entry) => entry.$1), <String>[
      'episode.srt',
      'episode-2.srt',
      'episode.vtt',
      'episode-2.vtt',
      'episode.json',
      'episode-2.json',
      'episode.txt',
      'episode-2.txt',
    ]);
    expect(saved[0].$2, contains('00:00:00,000 --> 00:00:01,000'));
    expect(saved[2].$2, startsWith('WEBVTT'));
    expect(saved[4].$2, contains('"segments"'));
    expect(saved[6].$2, contains('呢几个字都表达唔到'));
  });

  testWidgets('批量导出取消一个保存后停止后续文件', (WidgetTester tester) async {
    int saveCalls = 0;
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickBatchFiles: () async => <String>['/tmp/one.wav', '/tmp/two.wav'],
      saveFile: (String name, String content) async {
        saveCalls++;
        return null;
      },
    );

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchStart')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchExport')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('SRT —'));
    await tester.pumpAndSettle();

    expect(saveCalls, 1);
    expect(find.textContaining('已导出 0/2 个文件，已取消剩余导出'), findsOneWidget);
  });

  testWidgets('模型准备失败时显示错误并把按钮改成重试', (WidgetTester tester) async {
    final TranscribeController controller = TranscribeController(
      models: ModelManager(root: workspace.path),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async => throw StateError('三个源都没下成：连接超时'),
    );
    addTearDown(controller.shutdown);
    await show(tester, controller);

    await tester.tap(find.text('下载模型'));
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('三个源都没下成'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('选中文件后列出分段、时间戳与语言，并显示统计', (WidgetTester tester) async {
    final TranscribeController controller = build(
      decoder: FakeDecoder(samples: 2 * kSampleRate),
    );
    final _MemoryPerformanceLogStore performanceLogStore =
        _MemoryPerformanceLogStore();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickFile: () async => '/tmp/yue.wav',
      performanceLogStore: performanceLogStore,
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }

    expect(find.text('呢几个字都表达唔到'), findsOneWidget);
    expect(find.textContaining('00:00:00.000 → 00:00:02.000'), findsOneWidget);
    expect(find.text('yue.wav'), findsOneWidget);
    // 底部统计与状态行都会提到段数，这里只认底部那条完整统计
    expect(find.textContaining('1 段　音频 2.00s'), findsOneWidget);
    expect(find.text('识别完成：1 段'), findsOneWidget);
    await tester.tap(find.byKey(const Key('performanceDiagnostics')));
    await tester.pumpAndSettle();
    expect(find.text('性能诊断报告'), findsOneWidget);
    expect(find.textContaining('RTF：'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    final List<PerformanceLogEntry> stored = await performanceLogStore.load();
    await tester.pump();
    expect(stored, isNotEmpty);
    await tester.tap(find.byKey(const Key('performanceHistory')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('性能历史'),
      ),
      findsOneWidget,
    );
    expect(find.text('文件转写'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clearPerformanceHistory')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('performanceHistory')), findsNothing);
  });

  testWidgets('打开项目文件后恢复字幕、媒体路径和配置', (WidgetTester tester) async {
    const String projectPath = '/tmp/demo.vsasr.json';
    final String restoredMediaPath = '${workspace.path}/restored.wav';
    File(restoredMediaPath).writeAsStringSync('media');
    final VsasrProject project = VsasrProject(
      mediaPath: restoredMediaPath,
      config: AsrConfig(language: 'en'),
      result: TranscriptionResult(
        language: 'en',
        duration: 1.5,
        segments: <Segment>[
          Segment(text: '恢复的字幕', start: 0, end: 1.5, language: 'en'),
        ],
      ),
    );
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickProjectFile: () async =>
          const PickedProjectFile(name: 'demo.vsasr.json', path: projectPath),
      loadProjectFile: (String path) async {
        expect(path, projectPath);
        return project;
      },
    );

    await tester.tap(find.text('打开项目'));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    // 字幕同时出现在监看层与文稿面板，这里只要求至少可见一处。
    expect(find.text('恢复的字幕'), findsWidgets);
    expect(controller.filePath, restoredMediaPath);
    expect(controller.language, 'en');
    expect(find.text('已打开项目：demo.vsasr.json'), findsOneWidget);
  });

  testWidgets('项目媒体缺失时可以重新定位并更新项目引用', (WidgetTester tester) async {
    final String missingMediaPath = '${workspace.path}/missing.wav';
    final String relocatedMediaPath = '${workspace.path}/relocated.wav';
    File(relocatedMediaPath).writeAsStringSync('media');
    final VsasrProject project = VsasrProject(
      mediaPath: missingMediaPath,
      config: AsrConfig(language: 'en'),
      result: const TranscriptionResult(
        language: 'en',
        duration: 1,
        segments: <Segment>[
          Segment(text: '媒体缺失字幕', start: 0, end: 1, language: 'en'),
        ],
      ),
    );
    final _FakeAutosaveStore autosave = _FakeAutosaveStore();
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      autosaveStore: autosave,
      pickFile: () async => relocatedMediaPath,
      pickProjectFile: () async => const PickedProjectFile(
        name: 'missing.vsasr.json',
        path: '/tmp/missing.vsasr.json',
      ),
      loadProjectFile: (String path) async => project,
    );

    await tester.tap(find.text('打开项目'));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('媒体文件不存在'), findsOneWidget);

    await tester.tap(find.text('重新选择媒体'));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(controller.filePath, relocatedMediaPath);
    expect(find.text('媒体文件已重新定位：relocated.wav'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(autosave.project?.mediaPath, relocatedMediaPath);
  });

  testWidgets('识别完成后会自动保存可恢复快照', (WidgetTester tester) async {
    final _FakeAutosaveStore autosave = _FakeAutosaveStore();
    final TranscribeController controller = build(text: '自动保存的字幕');
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      autosaveStore: autosave,
      pickFile: () async => '/tmp/autosave.wav',
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();

    expect(autosave.saves, 1);
    expect(autosave.project?.mediaPath, '/tmp/autosave.wav');
    expect(autosave.project?.result.segments.single.text, '自动保存的字幕');
  });

  testWidgets('启动时可以恢复上次自动保存的项目', (WidgetTester tester) async {
    final String recoveryMediaPath = '${workspace.path}/recovery.wav';
    File(recoveryMediaPath).writeAsStringSync('media');
    final VsasrProject project = VsasrProject(
      mediaPath: recoveryMediaPath,
      config: AsrConfig(language: 'en'),
      result: const TranscriptionResult(
        language: 'en',
        duration: 1,
        segments: <Segment>[
          Segment(text: '恢复快照字幕', start: 0, end: 1, language: 'en'),
        ],
      ),
    );
    final _FakeAutosaveStore autosave = _FakeAutosaveStore(project);
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(tester, controller, autosaveStore: autosave);
    await tester.pumpAndSettle();

    expect(find.text('发现未完成的项目'), findsOneWidget);
    await tester.tap(find.text('恢复项目'));
    await tester.pumpAndSettle();

    expect(controller.filePath, recoveryMediaPath);
    expect(controller.language, 'en');
    // 字幕同时出现在监看层与文稿面板，这里只要求至少可见一处。
    expect(find.text('恢复快照字幕'), findsWidgets);
  });

  testWidgets('异常退出后可以恢复批量任务队列', (WidgetTester tester) async {
    final _FakeAutosaveStore autosave = _FakeAutosaveStore()
      ..previousSessionUnclean = true;
    final _FakeBatchQueueStore queue = _FakeBatchQueueStore(
      const BatchQueueSnapshot(
        items: <BatchItem>[
          BatchItem(path: '/tmp/recover.wav'),
          BatchItem(
            path: '/tmp/failed.wav',
            status: BatchItemStatus.failed,
            errorText: '解码失败',
          ),
        ],
      ),
    );
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      autosaveStore: autosave,
      batchQueueStore: queue,
    );
    await tester.pumpAndSettle();

    expect(find.text('发现未完成的批量任务'), findsOneWidget);
    await tester.tap(find.text('恢复任务'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();

    expect(find.text('recover.wav'), findsOneWidget);
    expect(find.text('failed.wav'), findsOneWidget);
    expect(find.textContaining('已恢复 2 个批量任务'), findsOneWidget);
  });

  testWidgets('放弃批量任务恢复时会清理队列快照', (WidgetTester tester) async {
    final _FakeAutosaveStore autosave = _FakeAutosaveStore()
      ..previousSessionUnclean = true;
    final _FakeBatchQueueStore queue = _FakeBatchQueueStore(
      const BatchQueueSnapshot(
        items: <BatchItem>[BatchItem(path: '/tmp/discard.wav')],
      ),
    );
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      autosaveStore: autosave,
      batchQueueStore: queue,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('放弃任务'));
    await tester.pumpAndSettle();

    expect(queue.clears, 1);
    expect(queue.snapshot, isNull);
  });

  testWidgets('批量队列变化会自动保存快照', (WidgetTester tester) async {
    final _FakeBatchQueueStore queue = _FakeBatchQueueStore();
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      batchQueueStore: queue,
      pickBatchFiles: () async => <String>['/tmp/persisted.wav'],
    );

    await tester.tap(find.byKey(const Key('openBatchProcessing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batchPickFiles')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();

    expect(queue.saves, greaterThanOrEqualTo(1));
    expect(queue.snapshot?.items.single.path, '/tmp/persisted.wav');
  });

  testWidgets('没有本地路径时也可以从 SAF 字节打开项目', (WidgetTester tester) async {
    final String safMediaPath = '${workspace.path}/saf.wav';
    File(safMediaPath).writeAsStringSync('media');
    final VsasrProject project = VsasrProject(
      mediaPath: safMediaPath,
      config: AsrConfig(language: 'zh'),
      result: const TranscriptionResult(
        language: 'zh',
        duration: 1,
        segments: <Segment>[
          Segment(text: 'SAF 字节字幕', start: 0, end: 1, language: 'zh'),
        ],
      ),
    );
    final Uint8List bytes = Uint8List.fromList(
      utf8.encode(jsonEncode(project.toJson())),
    );
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickProjectFile: () async =>
          PickedProjectFile(name: 'saf.vsasr.json', bytes: bytes),
    );

    await tester.tap(find.text('打开项目'));
    for (int i = 0; i < 4; i++) {
      await tester.pump();
    }

    // 字幕同时出现在监看层与文稿面板，这里只要求至少可见一处。
    expect(find.text('SAF 字节字幕'), findsWidgets);
    expect(controller.filePath, safMediaPath);
  });

  testWidgets('保存项目会交给保存器并保留项目 JSON', (WidgetTester tester) async {
    final List<(String, String)> saved = <(String, String)>[];
    final TranscribeController controller = build(text: '可保存的字幕');
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickFile: () async => '/tmp/save.wav',
      saveFile: (String name, String content) async {
        saved.add((name, content));
        return '/tmp/$name';
      },
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    await tester.tap(find.text('保存项目'));
    for (int i = 0; i < 4; i++) {
      await tester.pump();
    }

    expect(saved, hasLength(1));
    expect(saved.single.$1, 'VoiceSmallASR.vsasr.json');
    expect(saved.single.$2, contains('voicesmallasr.project'));
    expect(saved.single.$2, contains('可保存的字幕'));
    expect(find.text('项目已保存到 /tmp/VoiceSmallASR.vsasr.json'), findsOneWidget);
  });

  testWidgets('保存项目后会出现在最近项目菜单，并可再次打开', (WidgetTester tester) async {
    bool openedRecent = false;
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
    );
    final TranscribeController controller = build(text: '最近项目字幕');
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      settings: settings,
      pickFile: () async => '/tmp/recent.wav',
      saveFile: (String name, String content) async => '/tmp/recent.vsasr.json',
      loadProjectFile: (String path) async {
        expect(path, '/tmp/recent.vsasr.json');
        openedRecent = true;
        return controller.projectSnapshot;
      },
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    await tester.tap(find.text('保存项目'));
    for (int i = 0; i < 4; i++) {
      await tester.pump();
    }

    await tester.tap(find.byKey(const Key('recentProjects')));
    await tester.pumpAndSettle();
    expect(find.text('recent.vsasr.json'), findsOneWidget);
    await tester.tap(find.text('recent.vsasr.json'));
    for (int i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(openedRecent, isTrue);
    expect(find.text('最近项目字幕'), findsOneWidget);
  });

  testWidgets('解码失败时把中文说明显示在错误框里', (WidgetTester tester) async {
    final TranscribeController controller = build(
      decodeFailure: const AudioDecodeException('系统无法解码该格式（mkv / webm 需先转码）'),
    );
    addTearDown(controller.shutdown);
    await show(tester, controller, pickFile: () async => '/tmp/a.mkv');

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }

    expect(find.textContaining('mkv / webm 需先转码'), findsOneWidget);
    expect(find.text('解码失败'), findsOneWidget);
    expect(find.text('选一个音频或视频文件开始'), findsOneWidget);
  });

  testWidgets('导出：选格式 → 交给保存器 → 提示落地位置', (WidgetTester tester) async {
    final List<(String, String)> saved = <(String, String)>[];
    final TranscribeController controller = build(text: '开饭时间早上9点至下午5点。');
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      pickFile: () async => '/tmp/zh.wav',
      saveFile: (String name, String content) async {
        saved.add((name, content));
        return '/Users/me/Desktop/$name';
      },
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }

    await tester.tap(find.text('导出字幕'));
    await tester.pumpAndSettle();
    expect(find.text('导出格式'), findsOneWidget);
    // 四种格式都在
    for (final String format in <String>['SRT', 'VTT', 'JSON', 'TXT']) {
      expect(find.textContaining('$format — '), findsOneWidget);
    }

    await tester.tap(find.textContaining('SRT — '));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.$1, 'zh.srt'); // 文件名跟着音频名走
    expect(saved.single.$2, contains('00:00:00,000 --> 00:00:01,000'));
    expect(saved.single.$2, contains('开饭时间早上9点至下午5点。'));
    expect(
      find.textContaining('已导出到 /Users/me/Desktop/zh.srt'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('performanceDiagnostics')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exportPerformanceReport')));
    await tester.pumpAndSettle();
    expect(saved, hasLength(2));
    expect(saved.last.$1, 'zh.performance.json');
    expect(saved.last.$2, contains('decode_elapsed_ms'));
  });

  testWidgets('没有结果时导出按钮是禁用的', (WidgetTester tester) async {
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(tester, controller);

    final Finder button = find.ancestor(
      of: find.text('导出字幕'),
      matching: find.byType(OutlinedButton),
    );
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
  });

  testWidgets('配置 API Key 后可以把识别结果翻译为中文', (WidgetTester tester) async {
    final _FakeSecretStore secrets = _FakeSecretStore()
      ..values[kTranslationApiKeyStorageKey] = 'test-key';
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: secrets),
    );
    final _FakeTranslationProvider provider = _FakeTranslationProvider();
    final TranscribeController controller = build(text: 'hello');
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      settings: settings,
      translationProviderFactory: (_) => provider,
      pickFile: () async => '/tmp/en.wav',
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('translateSubtitle')));
    await tester.pumpAndSettle();
    expect(find.text('发送字幕到第三方服务？'), findsOneWidget);
    await tester.tap(find.text('继续翻译'));
    await tester.pumpAndSettle();

    expect(provider.calls, 1);
    expect(controller.result?.segments.single.translation, '译文：hello');
    expect(find.text('译文：hello'), findsOneWidget);
    expect(find.text('翻译完成：1 段'), findsOneWidget);
  });

  testWidgets('没有 API Key 时翻译入口提示先配置设置', (WidgetTester tester) async {
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      settings: settings,
      pickFile: () async => '/tmp/en.wav',
    );

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('translateSubtitle')));
    await tester.pump();

    expect(find.text('请先在设置中保存第三方翻译 API Key'), findsOneWidget);
  });

  testWidgets('切换语言后新识别结果用新语言', (WidgetTester tester) async {
    final TranscribeController controller = build();
    addTearDown(controller.shutdown);
    await show(tester, controller, pickFile: () async => '/tmp/a.wav');

    await tester.tap(find.byKey(const Key('languagePickerButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('粤语').last);
    await tester.pumpAndSettle();
    expect(controller.language, 'yue');

    await tester.tap(find.text('选择音频/视频'));
    for (int i = 0; i < 6; i++) {
      await tester.pump();
    }
    expect(controller.result?.segments.single.language, 'yue');
    expect(find.text('粤语'), findsWidgets); // 下拉里选中的 + 分段行里的语言标签
  });

  testWidgets('影视墙播放器手动识别：字幕轨写进资料库条目，下次打开不用重识别', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 预先造好一个没有字幕的条目（早期导入、或自动识别没跑完的情形）。
    final Directory libraryDir = Directory(p.join(workspace.path, '影视库.vimpo'));
    final String video = p.join(workspace.path, '手动识别.mp4');
    File(video).writeAsBytesSync(List<int>.filled(32, 0));
    final Directory itemDir =
        Directory(p.join(libraryDir.path, '手动识别.mp4 [MANUAL01]'));
    await tester.runAsync(() async {
      await const MediaLibraryStore().create(libraryDir.path, title: '影视库');
      await const MediaLibraryStore().saveItemAt(
        itemDir.path,
        LibraryItem(id: 'manual-item', title: '手动识别.mp4', linkedVideo: video),
      );
    });
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _MemoryPreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    await settings.saveLibraryPath(libraryDir.path);

    final TranscribeController controller = build(
      // 手动识别走后台流式转写：结果来自 live 会话段流（isFinal 段），
      // 不是 transcribe() 的返回值。
      liveSegments: <Segment>[
        Segment(
          text: '呢几个字都表达唔到',
          start: 0.0,
          end: 1.0,
          language: 'auto',
          index: 0,
        ),
      ],
    );
    addTearDown(controller.shutdown);
    await show(tester, controller, legacyStudio: false, settings: settings);

    Future<void> pumpUntil(bool Function() ready, {int rounds = 600}) async {
      for (int i = 0; i < rounds && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 5));
      }
    }

    // 影视墙扫描是真实 IO，等卡片出现；此时卡片标着「还没有字幕」。
    await pumpUntil(() => find.text('手动识别.mp4').evaluate().isNotEmpty);
    expect(find.text('手动识别.mp4'), findsWidgets);
    expect(find.text('还没有字幕'), findsOneWidget);

    // 点卡片进播放器，再点「开始识别字幕」。
    await tester.tap(find.text('手动识别.mp4').first);
    await pumpUntil(() => find.text('开始识别字幕').evaluate().isNotEmpty);
    expect(find.text('开始识别字幕'), findsOneWidget);
    await tester.tap(find.text('开始识别字幕'));
    await tester.pump();
    // 手动识别走后台通道：主控制器不进入忙碌态，播放与切换影片都不受影响；
    // 播放器用自己的状态文案提示识别中。
    expect(controller.busy, isFalse, reason: '播放器手动识别不该占用主控制器');
    expect(find.textContaining('后台识别中'), findsWidgets);

    // 识别与写库都是真实 IO：等 item.json 并进字幕轨、srt 落盘。
    final File itemFile = File(p.join(itemDir.path, 'item.json'));
    final File srtFile = File(p.join(itemDir.path, 'video.auto.srt'));
    bool persisted() {
      if (!itemFile.existsSync() || !srtFile.existsSync()) return false;
      try {
        return LibraryItem.fromJson(
          jsonDecode(itemFile.readAsStringSync()),
        ).subtitles.isNotEmpty;
      } catch (_) {
        return false;
      }
    }

    await pumpUntil(persisted);
    expect(persisted(), isTrue, reason: '手动识别的字幕要写回资料库条目');
    final LibraryItem item = LibraryItem.fromJson(
      jsonDecode(itemFile.readAsStringSync()),
    );
    expect(item.subtitles.single.origin, LibrarySubtitleOrigin.recognized);
    expect(item.subtitles.single.isOriginal, isTrue);
    expect(item.linkedVideo, video, reason: '写回只并字幕轨，其余字段原样保留');
    expect(srtFile.readAsStringSync(), contains('呢几个字都表达唔到'));

    // 完成提示收进消息通知中心：等待未读徽标就绪后点开查看。
    await pumpUntil(
      () => find.byTooltip('消息通知（1 条未读）').evaluate().isNotEmpty,
      rounds: 100,
    );
    await tester.tap(find.byKey(const Key('messageCenterButton')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('字幕已写入影视库'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump(const Duration(milliseconds: 300));
    // 仍停在这个条目：识别结果直接上屏，不用重新打开。
    await pumpUntil(
      () => find.textContaining('识别完成：1 段').evaluate().isNotEmpty,
      rounds: 100,
    );
    expect(find.textContaining('识别完成：1 段'), findsWidgets);
    expect(find.text('呢几个字都表达唔到'), findsWidgets);
    expect(controller.busy, isFalse);
    await pumpUntil(
      () => tester.widgetList(find.byType(LinearProgressIndicator)).isEmpty,
      rounds: 100,
    );
    await tester.pumpAndSettle();
  });

  testWidgets('影视墙批量导入：后台自动识别并把字幕轨写进资料库条目', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final Directory libraryDir = Directory(p.join(workspace.path, '影视库.vimpo'));
    // 建库走真实文件 IO，路径落在临时工作区，不碰用户机器上的默认影视库。
    await tester.runAsync(
      () => const MediaLibraryStore().create(libraryDir.path, title: '影视库'),
    );
    final AppSettingsRepository settings = AppSettingsRepository(
      // _FakePreferenceStore 的写操作是 no-op，这里必须用能真正存取的内存存储，
      // 否则 loadLibraryPath 会回落到用户真实的默认影视库路径。
      preferences: _MemoryPreferenceStore(),
      secrets: TranslationSecrets(store: _FakeSecretStore()),
    );
    await settings.saveLibraryPath(libraryDir.path);

    final String first = p.join(workspace.path, '第一集.mp4');
    final String second = p.join(workspace.path, '第二集.mp4');
    File(first).writeAsBytesSync(List<int>.filled(32, 0));
    File(second).writeAsBytesSync(List<int>.filled(32, 0));

    final TranscribeController controller = build(
      // 流式转写的结果来自 live 会话段流（isFinal 段），不是 transcribe() 的返回值。
      liveSegments: <Segment>[
        Segment(
          text: '呢几个字都表达唔到',
          start: 0.0,
          end: 1.0,
          language: 'auto',
          index: 0,
        ),
      ],
    );
    addTearDown(controller.shutdown);
    await show(
      tester,
      controller,
      legacyStudio: false,
      settings: settings,
      pickImportFiles: () async => <String>[first, second],
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择音频/视频'));
    await tester.pump();

    // 导入流水线含真实文件 IO 与后台识别，交给真实事件循环推进；
    // 两个条目目录都出现「item.json + srt」即视为完成。
    bool itemsReady() {
      final List<Directory> items = libraryDir
          .listSync()
          .whereType<Directory>()
          .toList();
      if (items.length < 2) return false;
      int ready = 0;
      for (final Directory item in items) {
        final File itemFile = File(p.join(item.path, 'item.json'));
        if (!itemFile.existsSync()) continue;
        // srt 文件先写、字幕轨后并进 item.json；只看到文件会踩在两者之间的窗口上。
        bool hasTrack = false;
        try {
          final Map<String, dynamic> data =
              jsonDecode(itemFile.readAsStringSync()) as Map<String, dynamic>;
          hasTrack =
              (data['subtitles'] as List<dynamic>? ?? const <dynamic>[]).isNotEmpty;
        } catch (_) {}
        final bool hasSrt = item
            .listSync()
            .whereType<File>()
            .any((File file) => file.path.endsWith('.srt'));
        if (hasTrack && hasSrt) ready++;
      }
      return ready >= 2;
    }

    // 流水线里的文件 IO 需要真实事件循环（runAsync），而挂在 fake async
    // 队列上的后续续体要靠 pump 冲掉；两者交替推进。
    for (int i = 0; i < 600 && !itemsReady(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(itemsReady(), isTrue, reason: '批量导入应在后台完成识别并写出字幕');

    // 字幕内容与资料库字幕轨都对得上（替身识别语言是 auto，只写原文轨）。
    final Directory firstItem = libraryDir
        .listSync()
        .whereType<Directory>()
        .firstWhere((Directory dir) => dir.path.contains('第一集'));
    final LibraryItem item = LibraryItem.fromJson(
      jsonDecode(File(p.join(firstItem.path, 'item.json')).readAsStringSync()),
    );
    expect(item.subtitles, hasLength(1));
    expect(item.subtitles.single.origin, LibrarySubtitleOrigin.recognized);
    expect(item.subtitles.single.languageCode, 'auto');
    expect(
      File(p.join(firstItem.path, 'video.auto.srt')).readAsStringSync(),
      contains('呢几个字都表达唔到'),
    );

    // 最后一次 _scanLibrary 是真实 IO，卡片上的不定量进度条要等它刷完才消失；
    // 不等到就 pumpAndSettle，不定量进度条会让它永远停不下来。
    bool wallSettled() =>
        tester.widgetList(find.byType(LinearProgressIndicator)).isEmpty;
    for (int i = 0; i < 100 && !wallSettled(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(wallSettled(), isTrue, reason: '识别完成后卡片不应残留进度条');

    await tester.pumpAndSettle();
    // 影视墙刷新后能看到两部新影片。
    expect(find.textContaining('第一集'), findsWidgets);
    expect(find.textContaining('第二集'), findsWidgets);

    // 收尾：把完成提示的 SnackBar 队列走完（每条展示 4 秒），避免挂起 Timer。
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  });

  group('影视墙删除条目', () {
    late Directory libraryDir;
    late Directory trashHome;
    late MediaLibraryStore store;
    late LibraryController library;
    late AppSettingsRepository settings;

    setUp(() async {
      libraryDir = Directory(p.join(workspace.path, '影视库.vimpo'));
      // 废纸篓指到临时 HOME 下：测试绝不能把目录丢进用户真正的废纸篓。
      trashHome = Directory(p.join(workspace.path, 'home'))..createSync();
      store = MediaLibraryStore(
        trash: TrashService(environment: <String, String>{'HOME': trashHome.path}),
      );
      await store.create(libraryDir.path, title: '影视库');
      final LibraryController seed = LibraryController(store: store);
      await seed.open(libraryDir.path);
      await seed.addVideo('/tmp/演示影片.mp4', title: '演示影片');
      seed.dispose();
      library = LibraryController(store: store);
      // 主页面的 open 走真实文件 IO，在 widget 测试的 fake async 里推不动，删除守卫会一直
      // 看到 loading。先在 set 阶段（真实事件循环）打开好；页面 _syncLibraryController
      // 发现路径一致会跳过，不会重复打开。
      await library.open(libraryDir.path);
      settings = AppSettingsRepository(
        preferences: _MemoryPreferenceStore(),
        secrets: TranslationSecrets(store: _FakeSecretStore()),
      );
      await settings.saveLibraryPath(libraryDir.path);
    });
    tearDown(() => library.dispose());

    /// 打开资料库、删除与重新扫描都是真实文件 IO，要在真实事件循环上多走几轮。
    Future<void> settleIo(WidgetTester tester) async {
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
    }

    List<Directory> itemDirs() => libraryDir
        .listSync()
        .whereType<Directory>()
        .where((Directory dir) => File(p.join(dir.path, 'item.json')).existsSync())
        .toList();

    /// 临时废纸篓（macOS `.Trash`、Linux `Trash/files`）里收到的条目。
    List<File> trashedItems() => trashHome
        .listSync(recursive: true)
        .whereType<File>()
        .where((File file) => p.basename(file.path) == 'item.json')
        .toList();

    /// 右键卡片，点菜单里的「移到废纸篓」，停在确认框上。
    Future<void> openDeleteDialog(WidgetTester tester) async {
      await tester.tap(find.text('演示影片'), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mediaCardDelete')));
      await tester.pumpAndSettle();
    }

    testWidgets('右键「移到废纸篓」：取消不动，确认后条目进临时废纸篓并从墙上消失',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final TranscribeController controller = build();
      addTearDown(controller.shutdown);
      await show(
        tester,
        controller,
        legacyStudio: false,
        settings: settings,
        library: library,
      );
      await settleIo(tester);
      expect(find.text('演示影片'), findsOneWidget);
      expect(itemDirs(), hasLength(1));

      // 取消：什么都不删。链接入库的条目要说明原视频不受影响。
      await openDeleteDialog(tester);
      expect(find.textContaining('原视频文件不受影响'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancelDeleteMedia')));
      await tester.pumpAndSettle();
      expect(itemDirs(), hasLength(1));
      expect(find.text('演示影片'), findsOneWidget);

      // 确认：条目目录进注入的临时废纸篓，影视墙刷新后卡片消失。
      await openDeleteDialog(tester);
      await tester.tap(find.byKey(const Key('confirmDeleteMedia')));
      await settleIo(tester);
      if (!store.trash.supported) {
        // 没有废纸篓的平台会再问一次是否永久删除。
        await tester.tap(find.byKey(const Key('confirmDeleteMedia')));
        await settleIo(tester);
      }
      expect(itemDirs(), isEmpty);
      expect(find.text('演示影片'), findsNothing);
      if (store.trash.supported) {
        expect(trashedItems(), hasLength(1));
        expect(find.textContaining('已移到废纸篓'), findsOneWidget);
      }
      // 把 SnackBar 走完，避免测试结束时还挂着 Timer。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  group('影视墙粘贴链接', () {
    late Directory tools;
    late AppSettingsRepository settings;

    setUp(() async {
      tools = Directory.systemTemp.createTempSync('vsasr_tools');
      final Directory libraryDir =
          Directory(p.join(workspace.path, '影视库.vimpo'));
      await const MediaLibraryStore().create(libraryDir.path, title: '影视库');
      settings = AppSettingsRepository(
        preferences: _MemoryPreferenceStore(),
        secrets: TranslationSecrets(store: _FakeSecretStore()),
      );
      await settings.saveLibraryPath(libraryDir.path);
    });
    tearDown(() => tools.deleteSync(recursive: true));

    DownloadController newDownload({required bool hasYtDlp}) =>
        DownloadController(
          tools: ExternalToolManager(
            runner: _PathToolRunner(hasYtDlp: hasYtDlp),
            toolsDirectory: tools,
          ),
          downloaderBuilder: (String executable) => const _FailingDownloader(),
          outputRoot: tools,
        );

    /// 在影视墙顶部的链接框里粘贴并回车；工具探测与下载页里都有真实文件 IO，
    /// 要在真实事件循环上多走几轮。
    Future<void> pasteLink(WidgetTester tester, String url) async {
      final Finder field = find
          .descendant(of: find.byType(WallView), matching: find.byType(TextField))
          .first;
      await tester.enterText(field, url);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
    }

    /// 把 SnackBar（每条 4 秒）走完，避免测试结束时还挂着 Timer。
    Future<void> drainSnackBars(WidgetTester tester) async {
      for (int i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
    }

    /// 从平台通道回灌 desktop_drop 的消息，模拟系统把文件拖到影视墙上。
    Future<void> sendDrop(WidgetTester tester, String method, Object? args) {
      return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'desktop_drop',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
    }

    /// 影视库里已登记的条目目录（有 item.json 的那些）。
    List<Directory> itemDirs() => Directory(p.join(workspace.path, '影视库.vimpo'))
        .listSync()
        .whereType<Directory>()
        .where((Directory dir) => File(p.join(dir.path, 'item.json')).existsSync())
        .toList();

    testWidgets('没有 yt-dlp：切到下载页并说明原因，不入队', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final DownloadController download = newDownload(hasYtDlp: false);
      addTearDown(download.dispose);
      final TranscribeController controller = build();
      addTearDown(controller.shutdown);
      await show(
        tester,
        controller,
        legacyStudio: false,
        settings: settings,
        download: download,
      );
      await tester.pumpAndSettle();

      await pasteLink(tester, 'https://www.bilibili.com/video/BV1xx');

      expect(find.byType(DownloadPage), findsOneWidget);
      expect(find.textContaining('未找到 yt-dlp'), findsWidgets);
      expect(download.tasks, isEmpty);
      await drainSnackBars(tester);
    });

    testWidgets('有 yt-dlp：加入下载队列并切到下载页', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final DownloadController download = newDownload(hasYtDlp: true);
      addTearDown(download.dispose);
      final TranscribeController controller = build();
      addTearDown(controller.shutdown);
      await show(
        tester,
        controller,
        legacyStudio: false,
        settings: settings,
        download: download,
      );
      await tester.pumpAndSettle();

      await pasteLink(tester, 'https://www.bilibili.com/video/BV1xx');

      expect(find.byType(DownloadPage), findsOneWidget);
      expect(download.tasks.single.url, 'https://www.bilibili.com/video/BV1xx');
      expect(find.textContaining('已加入下载队列'), findsOneWidget);
      await drainSnackBars(tester);
    });

    testWidgets('拖放：全是不支持的文件时只提示忽略，影视库不新增条目', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final TranscribeController controller = build();
      addTearDown(controller.shutdown);
      await show(tester, controller, legacyStudio: false, settings: settings);
      await tester.pumpAndSettle();

      final Offset center = tester.getCenter(find.byType(DropTarget));
      await sendDrop(tester, 'entered', <double>[center.dx, center.dy]);
      await tester.pump();
      await sendDrop(
        tester,
        'performOperation',
        <String>['/tmp/notes.txt', '/tmp/readme.pdf'],
      );
      await tester.pump();

      expect(find.text('已忽略 2 个不支持的文件，只导入音频和视频'), findsOneWidget);
      expect(find.byType(MediaImportDialog), findsNothing);
      expect(itemDirs(), isEmpty);
      await drainSnackBars(tester);
    });

    testWidgets('拖放：音视频入库并后台识别，夹带的其他文件只计数提示', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final String first = p.join(workspace.path, '拖入一.mp4');
      final String second = p.join(workspace.path, '拖入二.mp4');
      File(first).writeAsBytesSync(List<int>.filled(32, 0));
      File(second).writeAsBytesSync(List<int>.filled(32, 0));

      final TranscribeController controller = build(
        liveSegments: <Segment>[
          Segment(
            text: '拖进来嘅字幕',
            start: 0.0,
            end: 1.0,
            language: 'auto',
            index: 0,
          ),
        ],
      );
      addTearDown(controller.shutdown);
      await show(
        tester,
        controller,
        legacyStudio: false,
        settings: settings,
        // 注入了选文件回调就不弹导入方式对话框，按默认策略直接入库。
        pickImportFiles: () async => const <String>[],
      );
      await tester.pumpAndSettle();

      final Offset center = tester.getCenter(find.byType(DropTarget));
      await sendDrop(tester, 'entered', <double>[center.dx, center.dy]);
      await tester.pump();
      await sendDrop(tester, 'performOperation', <String>[first, '/tmp/notes.txt', second]);
      await tester.pump();
      expect(find.text('已忽略 1 个不支持的文件，只导入音频和视频'), findsOneWidget);

      // 两部影片走后台识别，等两个条目都有「item.json + 字幕轨 + srt」才算完成，
      // 否则测试结束时后台任务还挂着。
      bool itemsReady() {
        int ready = 0;
        for (final Directory item in itemDirs()) {
          bool hasTrack = false;
          try {
            final Map<String, dynamic> data =
                jsonDecode(File(p.join(item.path, 'item.json')).readAsStringSync())
                    as Map<String, dynamic>;
            hasTrack =
                (data['subtitles'] as List<dynamic>? ?? const <dynamic>[]).isNotEmpty;
          } catch (_) {}
          final bool hasSrt = item
              .listSync()
              .whereType<File>()
              .any((File file) => file.path.endsWith('.srt'));
          if (hasTrack && hasSrt) ready++;
        }
        return ready >= 2;
      }

      for (int i = 0; i < 600 && !itemsReady(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(itemsReady(), isTrue, reason: '拖入的两部影片应在后台完成识别并写出字幕');
      final List<String> names =
          itemDirs().map((Directory dir) => p.basename(dir.path)).toList();
      expect(names.where((String name) => name.contains('拖入一')), hasLength(1));
      expect(names.where((String name) => name.contains('拖入二')), hasLength(1));
      expect(names.any((String name) => name.contains('notes')), isFalse);

      // 最后一次 _scanLibrary 是真实 IO，卡片上的不定量进度条要等它刷完才消失，
      // 否则 pumpAndSettle 永远停不下来。
      bool wallSettled() =>
          tester.widgetList(find.byType(LinearProgressIndicator)).isEmpty;
      for (int i = 0; i < 100 && !wallSettled(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 5));
      }
      expect(wallSettled(), isTrue, reason: '识别完成后卡片不应残留进度条');
      await tester.pumpAndSettle();
      expect(find.textContaining('拖入一'), findsWidgets);
      expect(find.textContaining('拖入二'), findsWidgets);

      // 忽略提示、导入提示与完成提示排成 SnackBar 队列（每条 4 秒），全部走完再结束。
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
    });
  });
}

/// 工具探测替身：只决定 PATH 里有没有 yt-dlp，其他一律找不到。
class _PathToolRunner implements ToolProcessRunner {
  const _PathToolRunner({required this.hasYtDlp});

  final bool hasYtDlp;

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async => hasYtDlp && path == 'yt-dlp' ? 'yt-dlp 2026.01.01' : null;
}

/// 不真的下载：队列拿到任务就报失败，用例只看入队与导航。
class _FailingDownloader implements VideoDownloader {
  const _FailingDownloader();

  @override
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  }) async => throw const DownloadException('测试环境不下载');
}

class _FakeTranslationProvider implements TranslationProvider {
  int calls = 0;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async {
    calls++;
    return texts.map((String text) => '译文：$text').toList();
  }
}

class _NoopBatchTranslationCache extends BatchTranslationCache {
  const _NoopBatchTranslationCache();

  @override
  Future<TranscriptionResult?> read({
    required String mediaPath,
    required TranscriptionResult source,
    required String targetLanguage,
    required String providerScope,
  }) => Future<TranscriptionResult?>.value();

  @override
  Future<void> write({
    required String mediaPath,
    required TranscriptionResult translated,
    required String targetLanguage,
    required String providerScope,
  }) => Future<void>.value();
}

class _MemoryPerformanceLogStore extends PerformanceLogStore {
  _MemoryPerformanceLogStore() : super(rootDirectory: Directory.systemTemp);

  final List<PerformanceLogEntry> entries = <PerformanceLogEntry>[];

  @override
  Future<List<PerformanceLogEntry>> load() async =>
      List<PerformanceLogEntry>.of(entries);

  @override
  Future<void> append(PerformanceLogEntry entry) async {
    entries.removeWhere((PerformanceLogEntry item) => item.key == entry.key);
    entries.add(entry);
  }

  @override
  Future<void> clear() async => entries.clear();
}

class _FakeBatchQueueStore extends BatchQueueStore {
  _FakeBatchQueueStore([this.snapshot]);

  BatchQueueSnapshot? snapshot;
  int saves = 0;
  int clears = 0;

  @override
  Future<BatchQueueSnapshot?> load() async => snapshot;

  @override
  Future<void> save(BatchQueueSnapshot value) async {
    snapshot = value;
    saves++;
  }

  @override
  Future<void> clear() async {
    snapshot = null;
    clears++;
  }
}

class _MemoryBatchTranslationCache extends BatchTranslationCache {
  _MemoryBatchTranslationCache(this.cachedResult);

  final TranscriptionResult? cachedResult;
  final Map<String, TranscriptionResult> values =
      <String, TranscriptionResult>{};

  @override
  Future<TranscriptionResult?> read({
    required String mediaPath,
    required TranscriptionResult source,
    required String targetLanguage,
    required String providerScope,
  }) => Future<TranscriptionResult?>.value(
    cachedResult ?? values[_key(mediaPath, targetLanguage, providerScope)],
  );

  @override
  Future<void> write({
    required String mediaPath,
    required TranscriptionResult translated,
    required String targetLanguage,
    required String providerScope,
  }) async {
    values[_key(mediaPath, targetLanguage, providerScope)] = translated;
  }

  String _key(String path, String target, String provider) =>
      '$path\n$target\n$provider';
}

class _FakeAutosaveStore implements ProjectAutosaveStore {
  _FakeAutosaveStore([this.project]) : previousSessionUnclean = project != null;

  VsasrProject? project;
  int saves = 0;
  int clears = 0;
  bool sessionActive = false;
  bool previousSessionUnclean;

  @override
  Future<bool> wasPreviousSessionUnclean() async => previousSessionUnclean;

  @override
  Future<void> beginSession() async {
    sessionActive = true;
    previousSessionUnclean = false;
  }

  @override
  Future<void> endSession() async {
    sessionActive = false;
  }

  @override
  Future<VsasrProject?> load() async => project;

  @override
  Future<void> save(VsasrProject value) async {
    project = value;
    saves++;
  }

  @override
  Future<void> clear() async {
    project = null;
    clears++;
  }
}

/// 带真实读写的内存偏好存储：自动导入用例必须真正存住影视库路径。
class _MemoryPreferenceStore implements PreferenceStore {
  final Map<String, Object?> _values = <String, Object?>{};

  @override
  Future<String?> readString(String key) async => _values[key] as String?;

  @override
  Future<bool?> readBool(String key) async => _values[key] as bool?;

  @override
  Future<int?> readInt(String key) async => _values[key] as int?;

  @override
  Future<double?> readDouble(String key) async => _values[key] as double?;

  @override
  Future<void> writeString(String key, String value) async =>
      _values[key] = value;

  @override
  Future<void> writeBool(String key, bool value) async => _values[key] = value;

  @override
  Future<void> writeInt(String key, int value) async => _values[key] = value;

  @override
  Future<void> writeDouble(String key, double value) async =>
      _values[key] = value;
}

class _FakePreferenceStore implements PreferenceStore {
  @override
  Future<String?> readString(String key) async => null;

  @override
  Future<bool?> readBool(String key) async => null;

  @override
  Future<int?> readInt(String key) async => null;

  @override
  Future<double?> readDouble(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async {}

  @override
  Future<void> writeBool(String key, bool value) async {}

  @override
  Future<void> writeInt(String key, int value) async {}

  @override
  Future<void> writeDouble(String key, double value) async {}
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

class _HomeVideoBackend implements VideoPlayerBackend {
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final _durations = StreamController<Duration>.broadcast(sync: true);
  final _playing = StreamController<bool>.broadcast(sync: true);
  int playOrPauseCalls = 0;

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => _positions.stream;

  @override
  Stream<Duration> get duration => _durations.stream;

  @override
  Stream<bool> get playing => _playing.stream;

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async => playOrPauseCalls++;

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await Future.wait<void>(<Future<void>>[
      _positions.close(),
      _durations.close(),
      _playing.close(),
    ]);
  }

  void emitPlaying(bool value) => _playing.add(value);
}

class _BlockingDecoder implements AudioDecoder {
  const _BlockingDecoder(this.result);

  final Future<Float32List> result;

  @override
  Future<Float32List> decodeFile(String path) => result;
}
