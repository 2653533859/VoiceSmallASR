import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

class _Secrets extends TranslationSecrets {
  bool configured = true;
  int reads = 0;

  @override
  Future<String?> readApiKey() async {
    reads++;
    return configured ? 'local-test-only' : null;
  }
}

class _Settings extends AppSettingsRepository {
  _Settings(this.library, this.port, _Secrets secrets)
    : super(secrets: secrets);
  final String library;
  final int port;
  String target = 'zh-CN';
  int window = 2;
  String model = 'local-manual';

  @override
  Future<TranslationApiSettings> loadTranslationApiSettings({
    TranslationApiSettings? fallback,
  }) async => TranslationApiSettings(
    endpoint: 'http://127.0.0.1:$port/v1/chat/completions',
    model: '$model-$port',
    glossary: 'harbor=港口',
    customPrompt: '保留地名',
    contextWindowSize: window,
    targetLanguage: target,
  );

  @override
  Future<void> saveTranslationTargetLanguage(String value) async =>
      target = value;
  @override
  Future<AsrConfig> loadConfig({AsrConfig? fallback}) async => AsrConfig();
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

/// 输入为本机英语对白测试片，推理使用本地模型，HTTP 仅连接回环模拟服务。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  StudioColors.applyTheme(
    brightness: Brightness.dark,
    accent: AppThemeAccent.graphite,
  );
  final source = Platform.environment['VSASR_ENGLISH_VIDEO'];
  testWidgets('本机识别、可选翻译与导入隐私', (tester) async {
    final root = await Directory.systemTemp.createTemp('optional-subtitles-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final payloads = <Map<String, dynamic>>[];
    final raw = <String>[];
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      raw.add(body);
      final messages = (jsonDecode(body) as Map)['messages'] as List;
      final payload = jsonDecode(
        messages.last['content'] as String,
      ) as Map<String, dynamic>;
      payloads.add(payload);
      final texts = (payload['texts'] as List).cast<String>();
      final translations = texts.map((line) {
        if (payloads.length == 3) return '灯塔的光洒在海湾上。';
        final value = line.toLowerCase();
        if (value.contains('lighthouse')) return '灯塔照亮了海湾。';
        if (value.contains('ferry') || value.contains('minutes')) {
          return '渡轮将在二十分钟后出发。';
        }
        if (value.contains('window')) return '坐在窗边吧。';
        if (value.contains('wind')) return '海面平静，微风轻拂。';
        return '日落前，我们到了港口。';
      }).toList();
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {'content': jsonEncode(translations)},
            },
          ],
        }),
      );
      await request.response.close();
    });

    final secrets = _Secrets();
    final settings = _Settings('${root.path}/电影.vlib', server.port, secrets);
    await const MediaLibraryStore().create(settings.library);
    final controller = TranscribeController(offlineMode: true);
    addTearDown(controller.shutdown);
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    final boundary = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(900, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final wall = find.byType(WallView);
    final player = find.byType(VimpoPlayerView);
    PlayerSessionController session() =>
        tester.widget<VimpoPlayerView>(player).session!;
    Finder key(String id) => find.byKey(Key(id));
    Future<void> shot(String name) async {
      final output = Platform.environment['VSASR_REVIEW'];
      if (output == null) return;
      await tester.pump(const Duration(milliseconds: 250));
      final layer =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await layer.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    }

    Future<void> wait(bool Function() ready, String label) async {
      final timer = Stopwatch()..start();
      do {
        await tester.pump(const Duration(milliseconds: 85));
        if (timer.elapsed.inSeconds > 40) {
          await shot('timeout');
          fail(
            '$label 超时 · ${controller.statusText} · ${controller.errorText} · ${payloads.length} 次',
          );
        }
      } while (!ready());
      debugPrint('$label · HTTP ${payloads.length} 次');
    }

    Future<void> tap(Finder finder) async {
      expect(finder.hitTestable(), findsWidgets);
      await tester.tap(finder.hitTestable().first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
    }

    Future<void> importMedia(
      List<String> names, {
      bool translate = false,
    }) async {
      await wait(() => wall.evaluate().isNotEmpty, '打开影视库');
      final paths = <String>[];
      for (final name in names) {
        final file = await File(source!).copy('${root.path}/$name.mp4');
        paths.add(file.path);
      }
      tester.widget<WallView>(wall).onDropMedia!(paths);
      await wait(
        () => key('importAutoTranslate').evaluate().isNotEmpty,
        '显示导入选项',
      );
      await tester.pump(const Duration(milliseconds: 350));
      final option = key('importAutoTranslate');
      final check = find.descendant(
        of: option,
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(check).value, isFalse);
      if (translate) await tap(option);
      expect(tester.widget<Checkbox>(check).value, translate);
      await shot('import-${names.length}-${translate ? "on" : "off"}');
      await tap(key('confirmMediaImportButton'));
      if (names.length > 1) return;
      await wait(
        () =>
            player.evaluate().isNotEmpty &&
            video.filePath == paths.single &&
            video.duration.inSeconds > 0,
        '导入后播放原片',
      );
      await video.setVolume(0);
      await video.pause();
      await video.seek(const Duration(seconds: 1));
    }

    int tracks() =>
        Directory(settings.library)
            .listSync(recursive: true)
            .where((f) => f.path.endsWith('.srt'))
            .length;

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: StudioTheme.getThemeData(accent: AppThemeAccent.graphite),
          home: HomePage(
            controller: controller,
            video: video,
            settings: settings,
            subtitleCache: VideoSubtitleCache(rootDirectory: root),
            autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
          ),
        ),
      ),
    );

    await importMedia(['日落前的港口']);
    await wait(
      () => session().subtitleStorage == '已写入影视库' && !controller.busy,
      '单片本机原文入库',
    );
    final original = controller.result!;
    expect(original.segments.length, greaterThanOrEqualTo(4));
    expect(payloads, isEmpty);
    expect(secrets.reads, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await wait(
      () => key('translateSubtitle').hitTestable().evaluate().isNotEmpty,
      '打开原文文稿',
    );
    await shot('english-original');
    await tap(key('readerActions'));
    await tap(key('readerLanguage'));
    await shot('choose-language');
    await tap(key('translationTarget-en'));
    await wait(
      () => key('chooseTranslationLanguage').evaluate().isNotEmpty,
      '与原文同语种时优先选语言',
    );
    expect(payloads, isEmpty);
    await tap(key('chooseTranslationLanguage'));
    await tap(key('translationTarget-zh-TW'));
    expect(settings.target, 'zh-TW');
    expect(find.text('翻译为繁体中文'), findsOneWidget);
    await tap(key('readerActions'));
    await tap(key('readerLanguage'));
    await tap(key('translationTarget-zh-CN'));
    expect(controller.result, same(original));
    expect(secrets.reads, 0);
    await tap(key('translateSubtitle'));
    final sender = find.textContaining('127.0.0.1:${server.port}');
    expect(sender, findsOneWidget);
    expect(find.textContaining('前后各最多 2 句'), findsOneWidget);
    expect(find.textContaining('术语表'), findsOneWidget);
    expect(find.textContaining('local-test-only'), findsNothing);
    await shot('confirm-manual');
    await tap(find.text('取消'));
    expect(payloads, isEmpty);
    expect(controller.result, same(original));
    await tap(key('translateSubtitle'));
    expect(payloads, isEmpty);
    await tap(find.text('继续翻译'));
    await wait(
      () =>
          !controller.busy &&
          controller.result!.translationLanguage == 'zh-CN' &&
          tracks() == 2,
      '手动翻译完成并入库',
    );
    expect(payloads.length, 2);
    final first = payloads.singleWhere((p) => (p['texts'] as List).length == 1);
    final rest = payloads.singleWhere((p) => (p['texts'] as List).length > 1);
    expect(
      first['context_after'],
      original.segments.skip(1).take(2).map((s) => s.text.trim()).toList(),
    );
    expect(rest['context_before'], [original.segments.first.text.trim()]);
    expect(
      raw.every((body) => body.contains('保留地名') && body.contains('harbor')),
      isTrue,
    );
    expect(
      controller.result!.segments.every(
        (s) => s.translation?.isNotEmpty == true,
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await shot('manual-bilingual');
    settings.window = 0;
    session().onRetranslateSegment!(1);
    await wait(() => find.text('重新翻译本句').evaluate().isNotEmpty, '单句确认');
    expect(find.textContaining('不附加上下文'), findsOneWidget);
    await tap(find.text('重新翻译本句'));
    await wait(() => payloads.length == 3, '单句翻译不添加上下文');
    expect(payloads.last['texts'], [original.segments[1].text.trim()]);
    expect(payloads.last.containsKey('context_after'), isFalse);
    expect(payloads.last.containsKey('context_before'), isFalse);
    await wait(() => session().subtitleStorage == '译文待导出', '单句重译后标明保存状态');
    expect(controller.result!.segments[1].translation, '灯塔的光洒在海湾上。');
    await tap(key('playerBackButton'));

    final reads = secrets.reads;
    await importMedia(['夜色中的灯塔', '窗边的座位']);
    await wait(() => tracks() == 4, '批量本机原文入库');
    expect(secrets.reads, reads);
    expect(payloads, hasLength(3));
    settings.target = 'ja';
    settings.model = 'local-single';
    await importMedia(['出发的渡轮'], translate: true);
    await wait(() => sender.evaluate().isNotEmpty, '自动翻译发送前确认');
    expect(find.textContaining('目标语言  简体中文'), findsOneWidget);
    expect(find.textContaining('不附加上下文'), findsOneWidget);
    expect(payloads, hasLength(3));
    await shot('confirm-import');
    await tap(find.text('继续翻译'));
    await wait(
      () => tracks() == 6 && controller.result?.translationLanguage == 'zh-CN',
      '原片直接显示自动译文',
    );
    expect(payloads, hasLength(4));
    expect(payloads.last['target_language'], 'zh-CN');
    expect(payloads.last.containsKey('context_after'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await wait(() => key('transcriptRow0').evaluate().isNotEmpty, '自动翻译文稿');
    await shot('import-bilingual');
    await tap(key('playerBackButton'));

    settings.model = 'local-batch';
    await importMedia(['海湾的风', '天边的云'], translate: true);
    await wait(() => sender.evaluate().isNotEmpty, '批量外发前确认');
    expect(find.textContaining('本次导入的 2 个文件'), findsOneWidget);
    await shot('confirm-batch');
    await tap(find.text('只保留原文'));
    await wait(() => tracks() == 8, '拒绝整批翻译仍有两条原文轨');
    expect(payloads, hasLength(4));
    expect(sender, findsNothing);

    settings.model = 'local-batch-allowed';
    await importMedia(['远方的海', '夜里的船'], translate: true);
    await wait(() => sender.evaluate().isNotEmpty, '新一批独立确认');
    await tap(find.text('继续翻译'));
    await wait(() => tracks() == 12, '接受整批翻译，两片均有双语轨');
    expect(payloads.length, inInclusiveRange(5, 6));
    final films = tester.widget<WallView>(wall).items;
    for (final name in ['海湾的风', '天边的云', '远方的海', '夜里的船']) {
      final film = films.singleWhere(
        (item) => item.mediaPath.endsWith('/$name.mp4'),
      );
      final files = Directory(film.itemDirectory!)
          .listSync()
          .where((file) => file.path.endsWith('.srt'));
      final declined = name == '海湾的风' || name == '天边的云';
      expect(files, hasLength(declined ? 1 : 2), reason: name);
    }
    debugPrint('逐片核对通过，拒绝批次各 1 条原文，接受批次各 2 条字幕轨');
    expect(sender, findsNothing);
    final allowed = payloads.length;
    secrets.configured = false;
    await importMedia(['最后的海风'], translate: true);
    await wait(
      () =>
          !controller.busy &&
          tracks() == 13 &&
          session().subtitleStorage == '已写入影视库',
      '未配置翻译仍然打开、识别和入库',
    );
    expect(payloads, hasLength(allowed));
    expect(sender, findsNothing);
    expect(
      controller.result!.segments.every((s) => s.translation == null),
      isTrue,
    );
    expect(
      raw.every(
        (b) =>
            !b.contains(root.path) &&
            !b.contains('.mp4') &&
            !b.contains('日落前的港口'),
      ),
      isTrue,
    );
    debugPrint('本机模拟服务共 $allowed 次请求。关闭、取消、未配置各场景均未新增请求，字幕文件 ${tracks()} 个。');
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: source == null);
}
