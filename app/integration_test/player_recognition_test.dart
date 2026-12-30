import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/asr/transcription_worker.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/settings/vimpo_settings_hub_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

/// 可控的磁盘读取时序，实际读写仍由播放器原缓存完成。
class _Cache extends VideoSubtitleCache {
  _Cache(Directory root) : super(rootDirectory: root);

  Completer<void>? pending;

  @override
  Future<TranscriptionResult?> read(
    String mediaPath, {
    String configurationScope = '',
  }) async {
    if (pending != null) await pending!.future;
    return super.read(mediaPath, configurationScope: configurationScope);
  }
}

class _Settings extends AppSettingsRepository {
  _Settings(this.library);
  final String library;
  AsrConfig? saved;

  @override
  Future<AsrConfig> loadConfig({AsrConfig? fallback}) async =>
      saved ?? fallback ?? AsrConfig();
  @override
  Future<void> saveConfig(AsrConfig config) async {
    saved = config;
  }

  @override
  Future<String> loadLibraryPath() async => library;
  @override
  Future<Map<String, WatchEntry>> loadWatchHistory() async => {};
  @override
  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) async {}
  @override
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      const VideoViewingSettings(fullscreenOnOpen: false);
}

// 使用已安装的 SenseVoice 和长视频。下载重试仅访问测试进程的本机服务。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  StudioColors.applyTheme(
    brightness: Brightness.dark,
    accent: AppThemeAccent.graphite,
  );
  final source = Platform.environment['VSASR_RECOGNITION_VIDEO'];
  testWidgets('直接播放 · 增量识别、取消、重试、选区预览和离线缓存', (tester) async {
    if (Platform.environment['VSASR_REVIEW'] != null) {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final root = await Directory.systemTemp.createTemp('player-asr-');
    addTearDown(() => root.delete(recursive: true));
    if (Platform.isMacOS) {
      const window = MethodChannel('vsasr/player_window');
      await window.invokeMethod<bool>('setPinned', true);
      addTearDown(() => window.invokeMethod<bool>('setPinned', false));
    }
    final media = await File(source!).copy('${root.path}/本地语音示例.mp4');
    final subtitle = await File('${root.path}/外部校对.srt')
        .writeAsString('1\n00:00:00,000 --> 00:00:05,000\n手工校对稿\n');
    final settings = _Settings('${root.path}/test.vlib');
    await const MediaLibraryStore().create(settings.library);
    final cache = _Cache(root);
    final boundary = GlobalKey();
    late VideoPlaybackController video;
    late TranscribeController c;
    late FileProjectAutosaveStore recovery;
    var nextPath = media.path;
    Finder byKey(String id) => find.byKey(Key(id));
    final player = find.byType(VimpoPlayerView);
    PlayerSessionController session() =>
        tester.widget<VimpoPlayerView>(player).session!;
    Future<void> until(bool Function() ready, String label) async {
      final timer = Stopwatch()..start();
      while (!ready()) {
        if (timer.elapsed.inSeconds > 45) {
          fail(
            '等待$label超时 · ${c.statusText} · ${video.position} · ${video.errorText}',
          );
        }
        await tester.pump(const Duration(milliseconds: 60));
      }
      debugPrint('$label · ${video.actualPosition}');
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    Future<void> capture(String name) async {
      final output = Platform.environment['VSASR_REVIEW'];
      if (output == null) return;
      await tester.pump();
      final layer =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await layer.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    }

    Future<void> mount({
      bool withModel = true,
      bool viaLibrary = false,
      bool inLibrary = false,
      TranscribeController? controller,
    }) async {
      final folder = await root.createTemp('session-');
      recovery = FileProjectAutosaveStore(rootDirectory: folder);
      c =
          controller ??
          TranscribeController(
            offlineMode: true,
            models: withModel
                ? ModelManager()
                : ModelManager(root: folder.path),
          );
      addTearDown(c.shutdown);
      video = VideoPlaybackController();
      addTearDown(video.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: StudioTheme.getThemeData(accent: AppThemeAccent.graphite),
            home: HomePage(
              controller: c,
              video: video,
              settings: settings,
              pickFile: () async => nextPath,
              translationProviderResolver: () async => null,
              pickSubtitleFile: () async =>
                  SubtitleFileData(name: '外部校对.srt', path: subtitle.path),
              subtitleCache: cache,
              autosaveStore: recovery,
            ),
          ),
        ),
      );
      await until(
        () => byKey('sidebar-nowPlaying').evaluate().isNotEmpty,
        '载入播放器',
      );
      if (inLibrary) return;
      if (viaLibrary) {
        await until(() => find.text('加入影视库').evaluate().isNotEmpty, '等待导入入口');
        await tap(find.text('加入影视库'));
        await until(
          () =>
              player.evaluate().isNotEmpty &&
              video.filePath == nextPath &&
              video.duration.inSeconds > 0,
          '导入后进入播放器',
        );
        await video.setVolume(0);
        return;
      }
      await tap(byKey('sidebar-nowPlaying'));
      await tap(byKey('playerQuickOpenLocal'));
      await until(
        () => video.playing && video.actualPosition.inMilliseconds > 150,
        '直接播放',
      );
      await video.setVolume(0);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await until(() => !video.playing && video.duration.inSeconds > 0, '暂停');
    }

    Future<void> modelSetupAndSwitch() async {
      // 仅连接测试进程的本机服务，复现离开窗口、下载中断和重试补齐断句模型。
      final folder = await root.createTemp('install-');
      final installed = await ModelManager().resolvePaths();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final dismissed = Completer<void>();
      final interrupted = Completer<void>();
      var requests = 0;
      server.listen((request) async {
        requests++;
        final response = request.response;
        if (requests <= 2) {
          final release = requests == 1 ? dismissed : interrupted;
          response.headers.chunkedTransferEncoding = true;
          response.add(List.filled(16384, 0));
          await response.flush();
          await release.future;
        } else if (request.uri.path.endsWith(kVadModelName)) {
          final vad = File(installed.vadModel);
          response.contentLength = await vad.length();
          await response.addStream(vad.openRead());
        } else {
          response.statusCode = 404;
        }
        await response.close();
      });
      final models = ModelManager(
        root: folder.path,
        baseUrls: ['http://127.0.0.1:${server.port}'],
      );
      final controller = TranscribeController(
        offlineMode: true,
        models: models,
        launch:
            ({
              required config,
              required allowDownload,
              required onModelProgress,
            }) async {
              await models.ensure(
                option: asrModelById(config.modelId),
                allowDownload: allowDownload,
                progress: onModelProgress,
              );
              // 真实推理使用相同的本地 SenseVoice 权重，禁用推理端的网络下载。
              return launchWorkerIsolate(
                config: config,
                allowDownload: false,
                onModelProgress: onModelProgress,
              );
            },
      );
      await mount(inLibrary: true, controller: controller);
      await tap(byKey('sidebar-settings'));
      await tap(byKey('settingsTab_speech'));
      await tester.pump(const Duration(milliseconds: 430));
      final hubs = find.byType(VimpoSettingsHubView, skipOffstage: false);
      final original = tester.state(hubs);
      await tap(byKey('libraryModels'));
      await tester.pump(const Duration(milliseconds: 450));
      expect(hubs, findsOneWidget);
      expect(tester.state(hubs), same(original));
      expect(find.text('推理线程数'), findsNothing);
      expect(find.text('下载镜像源'), findsNothing);
      expect(find.textContaining('约 155 MB'), findsWidgets);
      debugPrint(
        '点击模型后仍为同一设置页 · ${tester.view.physicalSize / tester.view.devicePixelRatio}',
      );
      await capture('setup-models');
      await tap(byKey('settingsTab_translate'));
      await tester.pump(const Duration(milliseconds: 420));
      expect(find.textContaining('Vimpo'), findsNothing);
      expect(find.text('系统提示词'), findsNothing);
      await capture('setup-translate');
      await tap(byKey('libraryModels'));
      await tester.pump(const Duration(milliseconds: 420));
      expect(hubs, findsOneWidget);
      expect(tester.state(hubs), same(original));
      expect(byKey('currentAsrModel').hitTestable(), findsOneWidget);
      expect(requests, 0);
      expect(c.modelReady, isFalse);
      expect(c.offlineMode, isTrue);
      if (Abi.current() == Abi.macosArm64) {
        for (final option in ['高级识别选项', '提速 · 4 线程', '均衡 · 2 线程']) {
          final choice = find.text(option);
          await tester.ensureVisible(choice);
          await tap(choice);
          if (option == '提速 · 4 线程') {
            expect(c.config.numThreads, 4);
            await capture('asr-threads');
          }
        }
        expect(c.config.numThreads, 2);
        expect(requests, 0);
        debugPrint('切换 4 线程后恢复 2 线程，未触发模型下载');
      }
      await tap(byKey('sidebar-nowPlaying'));
      final first = (await media.copy('${root.path}/原声回廊.mp4')).path;
      final second = (await media.copy('${root.path}/下一部影片.mp4')).path;
      nextPath = first;
      await tap(byKey('playerQuickOpenLocal'));
      await until(
        () => video.playing && video.duration.inSeconds > 15,
        '无模型直接播放原片',
      );
      await video.setVolume(0);
      await video.pause();
      await video.seek(const Duration(seconds: 13));
      await until(
        () => !video.seeking && video.position.inSeconds == 13,
        '准备前暂停',
      );
      final position = video.position;
      final dialog = byKey('playerModelSetup');
      await tap(byKey('stageGenerateSubtitles'));
      await tester.pump(const Duration(milliseconds: 430));
      expect(dialog, findsOneWidget);
      expect(hubs, findsNothing);
      expect(find.text('下载并识别'), findsOneWidget);
      expect(find.textContaining('仅使用本机模型'), findsOneWidget);
      expect(requests, 0);
      await capture('setup-missing');
      await tap(find.text('返回影片'));
      expect(video.position, position);
      expect(video.playing, isFalse);
      expect(requests, 0);

      // 模拟启动检查后磁盘上的权重损坏。仅操作此测试独占的临时目录。
      final local = await models.resolvePaths();
      await File(local.asrModel).parent.create(recursive: true);
      // 大文件也应拒绝损坏的权重，覆盖 macOS 原生校验分支。
      await File(local.asrModel).writeAsBytes(Uint8List(1024 * 1024 + 17));
      for (final file in [local.tokens, local.vadModel]) {
        await File(file).writeAsString('truncated');
      }
      await c.refreshModel();
      expect(c.modelReady, isTrue);
      c.setOfflineMode(false);
      await tester.pump();
      await tap(byKey('stageGenerateSubtitles'));
      await until(() => session().recognitionError != null, '加载损坏模型时不自动联网');
      expect(c.modelReady, isFalse);
      expect(session().recognitionError, contains('损坏'));
      expect(session().recognitionError, isNot(contains(folder.path)));
      expect(requests, 0);
      expect(video.position, position);
      c.setOfflineMode(true);
      await tap(byKey('stageGenerateSubtitles'));
      expect(dialog, findsOneWidget);
      expect(requests, 0);
      await tap(byKey('setupRecognize'));
      await until(
        () => requests == 1 && c.statusText.contains('下载'),
        '仅在点击后开始准备模型',
      );
      expect(session().isTranscribing, isFalse);
      expect(session().progress, isNull);
      expect(find.textContaining('识别中'), findsNothing);
      await capture('setup-loading');
      await tap(find.text('返回影片'));
      expect(dialog, findsNothing);
      expect(c.busy, isTrue);
      expect(find.text('准备模型'), findsOneWidget);
      expect(session().recognition, isNull);
      dismissed.complete();
      await until(() => !c.busy, '返回影片后结束准备，不启动识别');
      expect(session().recognition, isNull);
      expect(video.position, position);
      await tap(byKey('stageGenerateSubtitles'));
      await tap(byKey('setupRecognize'));
      await until(() => requests == 2 && c.busy, '重新准备模型');
      interrupted.complete();
      await until(
        () => byKey('playerModelError').evaluate().isNotEmpty,
        '下载中断后留在原片',
      );
      expect(find.text('重试下载'), findsOneWidget);
      expect(c.modelReady, isFalse);
      expect(video.position, position);
      expect(
        folder.listSync(recursive: true).where((f) => f.path.endsWith('.part')),
        isEmpty,
      );
      expect(c.result, isNull);
      await capture('setup-retry');
      await File(local.asrModel).parent.create(recursive: true);
      await File(installed.asrModel).copy(local.asrModel);
      await File(installed.tokens).copy(local.tokens);
      await File(local.vadModel).delete();
      expect(find.semantics.byLabel('重新扫描本机模型'), findsOne);
      await tap(byKey('setupRescan'));
      await until(
        () => find.text('修复并识别').evaluate().isNotEmpty,
        '现场补入权重后只缺 VAD',
      );
      debugPrint('VAD 补缺 · ${c.currentInspection?.detail} · ${c.currentInspection?.downloadLabel}');
      expect(find.textContaining('约 629 KB'), findsOneWidget);
      expect(find.textContaining('155 MB'), findsNothing);
      expect(find.textContaining('缺少语音活动检测'), findsOneWidget);
      expect(requests, 2);
      final weightsDate = await File(local.asrModel).lastModified();
      await capture('setup-vad');
      await tap(byKey('setupRecognize'));
      await until(
        () => c.modelReady && session().recognition?.preview?.isEmpty == false,
        '补齐模型后在 A 片显示增量字幕',
      );
      expect(dialog, findsNothing);
      expect(requests, 3);
      expect(await File(local.asrModel).lastModified(), weightsDate);
      expect(await File(local.vadModel).length(), kVadDownloadBytes);
      expect(video.position, position);
      expect(video.playing, isFalse);
      expect(video.filePath, first);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 370));
      await until(() => session().recognition!.completedLines >= 2, '增量显示多句');
      expect(byKey('playerRecognitionProgress'), findsOneWidget);
      expect(find.textContaining('完成后缓存到本机'), findsOneWidget);
      await capture('setup-live');
      final task = session().recognition!;
      final oldCancel = session().onCancelRecognition!;
      expect(task.path, first);
      nextPath = second;
      session().onOpenLocalFile!();
      await until(
        () =>
            video.filePath == second &&
            video.playing &&
            video.duration.inSeconds > 7 &&
            session().videoTitle == '下一部影片.mp4',
        '识别 A 时播放 B',
      );
      expect(task.saving, isFalse);
      oldCancel();
      expect(task.cancelled, isFalse);
      expect(session().recognition, isNull);
      expect(session().recognitionError, isNull);
      expect(session().result, isNull);
      expect(session().isTranscribing, isFalse);
      expect(session().progress, isNull);
      await tester.pump(const Duration(milliseconds: 300));
      await capture('setup-switch');
      await video.pause();
      // 暂停回调和解码器末帧可能先后到达。用 B 片已确认的独立位置检查串片。
      await video.seek(const Duration(seconds: 7));
      await until(
        () => !video.playing && !video.seeking && video.position.inSeconds == 7,
        'B 片暂停并定位',
      );
      final secondPosition = video.position;
      session().onImportSubtitle!();
      await until(() => c.result?.text == '手工校对稿', 'B 导入外挂，无需翻译服务');
      await until(() => task.saving, '切换后仍完成 A 的任务');
      final scope = localSubtitleCacheScope(c.config);
      TranscriptionResult? saved;
      for (var i = 0; i < 100 && saved == null; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        saved = await cache.read(first, configurationScope: scope);
      }
      expect(saved?.isEmpty, isFalse);
      expect(await cache.read(second, configurationScope: scope), isNull);
      expect(c.result?.text, '手工校对稿');
      expect(video.filePath, second);
      expect(video.playing, isFalse);
      expect(video.position, secondPosition);
      expect(session().onDiagnostics, isNull, reason: 'B 不应展示 A 的识别报告');
      expect(requests, 3);
      debugPrint('A 完成 ${saved!.length} 句，仅 A 命中缓存，B 保留校对稿和暂停位置');
      await tester.pump(const Duration(milliseconds: 410));
      await capture('setup-protected');
      nextPath = first;
      session().onOpenLocalFile!();
      await until(
        () => video.filePath == first && session().result?.text == saved!.text,
        '切回 A 优先使用已缓存文稿',
      );
      expect(session().recognition, isNull);
      expect(requests, 3);
      await tester.pumpWidget(const SizedBox.shrink());
      nextPath = media.path;
    }

    if (Platform.isMacOS) await modelSetupAndSwitch();
    await mount();
    expect(c.modelReady, isTrue);
    final embedded = video.embeddedSubtitleTracks.firstOrNull;
    if (embedded != null) {
      await video.selectEmbeddedSubtitleTrack(embedded.id);
      expect(video.selectedEmbeddedSubtitleTrackId, embedded.id);
    }
    final scope = localSubtitleCacheScope(c.config);
    Future<TranscriptionResult?> cached() =>
        cache.read(media.path, configurationScope: scope);
    final watch = Stopwatch()..start();
    await tap(byKey('stageGenerateSubtitles'));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await until(
      () => session().recognition?.preview?.isEmpty == false,
      '首批增量字幕',
    );
    debugPrint('从点击识别到首批增量字幕 · ${watch.elapsedMilliseconds} ms');
    expect(session().result?.isEmpty, isFalse);
    expect(c.result?.isEmpty ?? true, isTrue);
    expect(await cached(), isNull);
    await tap(byKey('cancelPlayerRecognition'));
    await until(() => session().recognition == null, '中途取消');
    if (embedded != null) {
      expect(video.selectedEmbeddedSubtitleTrackId, embedded.id);
      debugPrint('取消后保留原内嵌轨');
      await video.selectEmbeddedSubtitleTrack(null);
    }
    expect(c.result?.isEmpty ?? true, isTrue);
    expect(session().recognitionError, isNull);
    expect(await cached(), isNull);

    if (Platform.isMacOS) {
      // 播放器仍持有原来的文件句柄，只给解码器一份损坏的临时文件。
      final parked = await media.rename('${media.path}.parked');
      try {
        await media.writeAsString('invalid test media');
        await tap(byKey('readerRecognize'));
        await until(() => session().recognitionError != null, '损坏音轨给出可操作的提示');
        final error = session().recognitionError!;
        expect(error, contains('解码'));
        expect(error, isNot(contains(root.path)));
        expect(error, isNot(contains('退出码')));
        expect(video.playing, isFalse);
        expect(await cached(), isNull);
        await capture('asr-decode-error');
        await tap(find.text('识别详情…'));
        expect(byKey('playerRecognitionDetails'), findsOneWidget);
        expect(find.textContaining(root.path), findsNothing);
        expect(find.text('未生成'), findsOneWidget);
        await capture('asr-error-details');
        await tap(
          find.descendant(
            of: byKey('playerRecognitionDetails'),
            matching: find.byTooltip('关闭'),
          ),
        );
        expect(byKey('playerRecognitionDetails'), findsNothing);
        expect(video.playing, isFalse);
      } finally {
        await parked.rename(media.path);
      }
    }

    watch.reset();
    await tap(byKey('readerRecognize'));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(
      () => video.playing && video.actualPosition.inMilliseconds > 750,
      '边播边识别',
    );
    await until(() {
      final task = session().recognition;
      return task?.remaining != null && task!.completedLines > 1;
    }, '进度与剩余时间');
    final task = session().recognition!;
    expect(task.progress, inExclusiveRange(0, 1));
    expect(byKey('playerRecognitionProgress'), findsOneWidget);
    debugPrint('${task.status} · ${task.completedLines} 句');
    await capture('asr-progress');
    await tap(byKey('transcriptRow0'));
    await tester.pump(const Duration(milliseconds: 360));
    await until(
      () =>
          !video.seeking &&
          byKey('sentenceLoop0').hitTestable().evaluate().isNotEmpty,
      '定位到首句',
    );
    await tap(byKey('sentenceLoop0'));
    expect(find.text('单句循环 ×'), findsOneWidget);
    final lines = task.completedLines;
    await until(() => task.completedLines > lines, '单句循环期间追加字幕');
    expect(find.text('单句循环 ×'), findsOneWidget);
    await tap(byKey('sentenceLoop0'));
    await until(
      () => c.result?.isEmpty == false && session().recognition == null,
      '完整结果',
    );
    final complete = c.result!;
    expect(complete.segments.every((s) => s.isFinal), isTrue);
    expect((await cached())?.text, complete.text);
    debugPrint('缓存与确认结果一致 · ${complete.length} 句');
    debugPrint('从重新识别到缓存确认 · ${watch.elapsedMilliseconds} ms');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => !video.playing, '暂停检查字幕');
    await tester.pump(const Duration(milliseconds: 650));
    expect(await recovery.load(), isNull, reason: '已缓存的识别原稿无需重复恢复');
    // 转写速度会影响播放到哪一句。先让自动跟随回到开头，再点第二行。
    await video.seek(const Duration(seconds: 2));
    await until(
      () =>
          !video.seeking &&
          byKey('transcriptRow1').hitTestable().evaluate().isNotEmpty,
      '第二句已进入文稿可见区',
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(session().subtitleStorage, '仅缓存到本机');
    if (complete.segments.every((s) => s.language == 'zh')) {
      expect(byKey('chooseTranslationLanguage').hitTestable(), findsOneWidget);
      expect(find.text('翻译为简体中文'), findsNothing);
    }
    await capture('asr-result');
    await tap(byKey('transcriptRow1'));
    final expected = complete.segments[1].start;
    await until(
      () => (video.position.inMilliseconds / 1000 - expected).abs() < 0.5,
      '点击台词定位',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    if (video.playing) await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await video.seek(Duration.zero);
    await until(
      () => !video.seeking && video.actualPosition.inMilliseconds < 250,
      '回到开头',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await until(
      () => !video.seeking && video.actualPosition.inMilliseconds >= 4500,
      '划定选区',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(byKey('cinemaSettings'));
    await tap(find.text('字幕'));
    if (Platform.isMacOS) {
      final position = video.actualPosition;
      await tester.ensureVisible(find.text('识别详情…'));
      await tap(find.text('识别详情…'));
      expect(byKey('playerRecognitionDetails'), findsOneWidget);
      expect(find.text('首句定稿'), findsOneWidget);
      expect(find.text('处理耗时'), findsOneWidget);
      expect(find.text('应用内存峰值（采样）'), findsOneWidget);
      expect(find.textContaining(root.path), findsNothing);
      await capture('asr-details');
      await tap(find.text('技术信息'));
      await tester.ensureVisible(find.text('ONNX Runtime'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('模型准备'), findsOneWidget);
      await capture('asr-metrics');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(byKey('playerRecognitionDetails'), findsNothing);
      expect(video.playing, isFalse);
      expect(video.actualPosition, position);
      expect(c.result, same(complete));
      debugPrint('查看本机识别详情、展开技术信息并按 Esc 返回，暂停位置与文稿不变');
    }
    await tester.ensureVisible(find.text('识别选区…'));
    await tap(find.text('识别选区…'));
    await tap(find.text('识别并预览'));
    final replacement = find.widgetWithText(FilledButton, '确认替换');
    await until(
      () => tester.widget<FilledButton>(replacement).onPressed != null,
      '局部识别预览',
    );
    expect(c.result, same(complete));
    await tester.ensureVisible(find.text('新字幕（替换后需重新翻译，可撤销）'));
    await tester.pump(const Duration(milliseconds: 260));
    await capture('asr-range');
    await tap(replacement);
    expect(c.result!.segments.last.text, complete.segments.last.text);
    await tester.pump(const Duration(milliseconds: 650));
    expect(
      (await recovery.load())?.result.text,
      c.result!.text,
      reason: '局部替换后应继续自动保存，允许恢复手动修改',
    );
    expect(session().onUndoTiming, isNotNull);
    session().onUndoTiming!();
    await tester.pump();
    expect(c.result!.text, complete.text);
    expect((await cached())?.text, complete.text);
    await tester.ensureVisible(find.text('识别模型…'));
    await tap(find.text('识别模型…'));
    await until(() => find.text('模型管理').evaluate().isNotEmpty, '模型管理');
    await tester.pump(const Duration(milliseconds: 400));
    await tap(byKey('prepareCurrentModel'));
    await until(() => !c.busy, '离线检查本地模型');
    expect(c.modelReady, isTrue);
    expect(c.errorText, isNull);
    expect(find.text('模型文件校验通过'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 250));
    await capture('asr-model');
    final other = await media.copy('${root.path}/其他测试视频.mp4');
    await cache.write(other.path, complete, configurationScope: scope);
    // 影院可能还原为窄窗口，模型页的缓存和模型选择分处滚动区域两端。
    Future<void> tapSetting(String id) async {
      final target = byKey(id);
      await tester.ensureVisible(target);
      await tester.pump();
      await until(() => target.hitTestable().evaluate().isNotEmpty, '$id 可点击');
      await tap(target);
    }

    await tapSetting('managePlayerSubtitleCache');
    await until(
      () => find.byTooltip('当前使用中，暂不能删除').evaluate().isNotEmpty,
      '检查缓存条目',
    );
    await tester.pump(const Duration(milliseconds: 350));
    await capture('asr-cache');
    await tap(find.text('清理其他缓存'));
    await tap(find.text('取消'));
    expect(find.text('其他测试视频.mp4'), findsOneWidget);
    await tap(find.text('清理其他缓存'));
    await tap(find.text('确认清理'));
    await until(
      () => find.text('其他测试视频.mp4').evaluate().isEmpty,
      '清理缓存时保护当前视频',
    );
    expect((await cached())?.text, complete.text);
    expect(await cache.read(other.path, configurationScope: scope), isNull);
    await tap(find.widgetWithText(FilledButton, '关闭'));
    await tapSetting('chooseAsrModel');
    await tester.pump(const Duration(milliseconds: 320));
    await capture('asr-options');
    if (!await c.isModelReady(asrModelById('whisper-tiny'))) {
      final original = c.config;
      final saved = settings.saved;
      final revision = c.projectRevision;
      await tapSetting('asrModelTile-whisper-tiny');
      await until(() => find.text('下载识别模型？').evaluate().isNotEmpty, '未安装模型提示');
      expect(c.config, same(original));
      await tester.pump(const Duration(milliseconds: 350));
      await capture('model-download-confirm');
      await tap(find.text('稍后'));
      expect(c.modelReady, isTrue);
      expect(c.config, same(original));
      expect(settings.saved, same(saved));
      expect(c.projectRevision, revision);
      expect(c.result!.text, complete.text);
      expect((await cached())?.text, complete.text);
      await capture('model-declined');
      await tap(find.text('完成'));

      Future<void> reopen() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 350));
        await mount(
          controller: TranscribeController(
            offlineMode: true,
            config: await settings.loadConfig(fallback: original),
          ),
        );
      }

      await reopen();
      await until(() => c.result?.text == complete.text, '稍后再打开仍自动恢复全文');
      expect(c.modelReady, isTrue);
      expect(session().recognition, isNull);

      // 兼容旧版已保存未安装模型的用户。首次打开须隔离，切回后原地恢复。
      await settings.saveConfig(original.copyWith(modelId: 'whisper-tiny'));
      await reopen();
      await tester.pump(const Duration(milliseconds: 600));
      expect(c.modelReady, isFalse);
      expect(c.result?.isEmpty ?? true, isTrue);
      expect(
        await cache.read(
          media.path,
          configurationScope: localSubtitleCacheScope(c.config),
        ),
        isNull,
      );
      final position = video.actualPosition;
      tester.widget<VimpoPlayerView>(player).onModelSettings!();
      await until(() => find.text('模型管理').evaluate().isNotEmpty, '打开旧版模型配置');
      await tester.pump(const Duration(milliseconds: 450));
      await tapSetting('chooseAsrModel');
      await tapSetting('asrModelTile-$kSenseVoiceModelId');
      await until(
        () => settings.saved?.modelId == kSenseVoiceModelId && c.modelReady,
        '切回已安装的 SenseVoice 并保存',
      );
      await tap(find.text('完成'));
      await until(() => c.result?.text == complete.text, '切回原模型后原地恢复全文');
      expect(video.actualPosition, position);
      expect(session().recognition, isNull);
      expect((await cached())?.text, complete.text);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await until(
        () => byKey('transcriptRow0').evaluate().isNotEmpty,
        '文稿可直接定位',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await capture('model-restored');
      await reopen();
      await until(() => c.result?.text == complete.text, '重启后仍使用已保存的模型和缓存');
      expect(session().recognition, isNull);
      expect(c.config.modelId, kSenseVoiceModelId);

      session().onImportSubtitle!();
      await until(() => c.result?.text == '手工校对稿', '手工挂载字幕优先');
      await c.applyConfig(original.copyWith(modelId: 'whisper-tiny'));
      await c.applyConfig(original);
      await tester.pump(const Duration(milliseconds: 500));
      expect(c.result?.text, '手工校对稿');
      expect((await cached())?.text, complete.text);
      debugPrint('切回缓存匹配的模型后仍保留外挂校对稿');
    } else {
      await tap(find.text('完成'));
    }

    final silent = Platform.environment['VSASR_SILENT_VIDEO'];
    if (silent != null) {
      await tester.pumpWidget(const SizedBox.shrink());
      nextPath = silent;
      await mount();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.pump(const Duration(milliseconds: 350));
      await tap(byKey('readerRecognize'));
      await until(() => session().recognitionError != null, '静音素材提示重试');
      expect(session().recognitionError, contains('没有检测到语音'));
      await capture('asr-silent');
      await tap(byKey('readerRecognize'));
      await until(() => session().recognitionError != null, '静音重试后仍保留导入入口');
      expect(await cache.read(silent, configurationScope: scope), isNull);
      await tap(find.text('导入字幕文件'));
      await until(() => c.result?.text == '手工校对稿', '识别失败后导入字幕');
      expect(session().recognitionError, isNull);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    nextPath = media.path;
    cache.pending = Completer<void>();
    await mount(withModel: false);
    await tap(byKey('stageGenerateSubtitles'));
    expect(byKey('playerModelSetup'), findsNothing);
    expect(session().recognition, isNull);
    cache.pending!.complete();
    cache.pending = null;
    await until(() => c.result?.isEmpty == false, '无模型时恢复本地字幕');
    await until(
      () => byKey('transcriptRow0').evaluate().isNotEmpty,
      '读取时点击识别优先打开缓存文稿',
    );
    expect(byKey('playerModelSetup'), findsNothing);
    expect(c.modelReady, isFalse);
    expect(c.result!.text, complete.text);
    expect(session().recognition, isNull);
    await video.seek(const Duration(seconds: 2));
    await until(() => !video.seeking, '缓存字幕可以定位');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 650));
    expect(byKey('transcriptRow0'), findsOneWidget);
    expect(find.textContaining('已复用本地字幕'), findsWidgets);
    expect(await recovery.load(), isNull, reason: '读取缓存不应创建待恢复项目');
    await capture('asr-restore');
    if (Platform.isMacOS) {
      // 只替代原生面板选中的路径。播放器、file_picker 落盘和成功提示都走实际逻辑。
      var output = File('${root.path}/独立导出 01.srt');
      var format = 'srt';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      messenger.setMockMethodCallHandler(picker, (call) async {
        expect(call.method, 'save');
        expect((call.arguments as Map)['fileName'], endsWith('.$format'));
        return output.path;
      });
      try {
        await tap(byKey('readerActions'));
        await tap(byKey('exportSubtitle'));
        await tap(find.textContaining('SRT —'));
        await until(
          () => find.text('已导出 · 独立导出 01.srt').evaluate().isNotEmpty,
          '无模型导出缓存文稿，路径保留中文和空格',
        );
        expect(await output.readAsString(), c.renderResult('srt'));
        expect(video.playing, isFalse);
        expect(c.modelReady, isFalse);
        expect(session().subtitleStorage, '已导出文件');
        await capture('asr-export');
        output = File('${root.path}/快速导出 02.vtt');
        format = 'vtt';
        expect(find.semantics.byLabel('导出字幕文件…'), findsOne);
        expect(byKey('readerQuickExport').hitTestable(), findsOneWidget);
        await tap(byKey('readerQuickExport'));
        await capture('asr-quick-export');
        await tap(byKey('export-vtt'));
        await until(() => output.existsSync() && output.lengthSync() > 0, '文稿直接导出 VTT');
        expect(await output.readAsString(), c.renderResult('vtt'));
        expect(session().subtitleStorage, '已导出文件');
      } finally {
        messenger.setMockMethodCallHandler(picker, null);
      }
    }
    await media.setLastModified(DateTime(2020));
    expect(await cached(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await mount();
    expect(c.result?.isEmpty ?? true, isTrue);
    await tap(byKey('stageGenerateSubtitles'));
    await until(
      () => session().recognition?.preview?.isEmpty == false,
      '文件变动后重新识别',
    );
    session().onImportSubtitle!();
    await until(() => c.result?.text == '手工校对稿', '识别期间导入字幕');
    await until(() => session().recognition == null, '识别完成后保留外部字幕');
    expect(c.result?.text, '手工校对稿');
    expect(session().result?.text, '手工校对稿');
    expect(await cached(), isNull);
    expect((await recovery.load())?.result.text, '手工校对稿');
    await tap(byKey('cinemaSettings'));
    await tap(find.text('字幕'));
    final again = find.text('重新识别整部影片…');
    await tester.ensureVisible(again);
    await tap(again);
    await tap(find.text('保留当前字幕'));
    expect(session().recognition, isNull);
    expect(c.result?.text, '手工校对稿');
    await tap(again);
    await tap(find.text('重新识别'));
    await until(
      () => session().recognition?.preview?.isEmpty == false,
      '整片重识别先显示预览',
    );
    expect(byKey('cancelPlayerRecognition').hitTestable(), findsOneWidget);
    expect(byKey('transcriptRow0'), findsOneWidget);
    await tap(byKey('cancelPlayerRecognition'));
    await until(() => session().recognition == null, '取消重识别恢复校对稿');
    expect(session().result?.text, '手工校对稿');
    expect(await cached(), isNull);

    final reviewed = c.result!.copyWith(
      language: 'en', translationLanguage: 'ja',
      segments: [c.result!.segments.single.copyWith(translation: '校正原稿')],
    );
    c.applyEditedResult(reviewed);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(byKey('cinemaSettings'));
    if (again.evaluate().isEmpty) await tap(find.text('字幕'));
    await tester.ensureVisible(again);
    await tap(again);
    expect(find.textContaining('当前译文会从新稿中移除'), findsOneWidget);
    await capture('asr-confirm-replace');
    await tap(find.text('重新识别'));
    await until(
      () => session().recognition == null && c.result!.length > 1,
      '重识别整片并保留校对稿备份',
    );
    expect(c.result!.translationLanguage, isEmpty);
    final backups = await recovery.drafts();
    expect(backups, isNotEmpty);
    final backup = await backups.first.load();
    expect(backup!.result.segments.single.translation, '校正原稿');
    await tap(byKey('readerActions'));
    await tap(byKey('readerUndo'));
    expect(c.result!.text, '手工校对稿');
    expect(c.result!.segments.single.translation, '校正原稿');
    expect(c.result!.translationLanguage, 'ja');
    expect(await subtitle.readAsString(), contains('手工校对稿'));
    await tap(byKey('readerActions'));
    await tap(byKey('readerRedo'));
    expect(c.result!.length, greaterThan(1));
    debugPrint('重识别后撤销及重做通过 · 保留校对、原译文、外挂文件与独立草稿');
    await tester.pumpWidget(const SizedBox.shrink());

    nextPath = other.path;
    await mount(viaLibrary: true);
    await until(() => session().recognition?.progress != null, '导入后自动识别进度');
    await tap(byKey('stageGenerateSubtitles'));
    await until(() => byKey('transcriptRow0').evaluate().isNotEmpty, '导入后增量字幕');
    await until(() => !c.busy && session().recognition == null, '自动识别完成');
    expect(c.result?.isEmpty, isFalse);
    expect(
      (await cache.read(nextPath, configurationScope: scope))?.text,
      c.result!.text,
    );
    await until(
      () =>
          Directory(settings.library)
              .listSync(recursive: true)
              .any((f) => f.path.endsWith('.srt')),
      '导入结果写入影视库',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: source == null);
}
