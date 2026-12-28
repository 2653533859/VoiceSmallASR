import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/player/cinema_scrubber.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/translation_secrets.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

class _TestSecrets extends TranslationSecrets {
  @override
  Future<String?> readApiKey() async => 'offline-fixture';
}

class _Settings extends AppSettingsRepository {
  _Settings(this.library) : super(secrets: _TestSecrets());

  TranslationApiSettings translation = const TranslationApiSettings(
    endpoint: 'https://translator.example/v1/chat/completions',
  );
  @override
  Future<TranslationApiSettings> loadTranslationApiSettings({
    TranslationApiSettings? fallback,
  }) async => translation;

  @override
  Future<void> saveTranslationApiSettings(
    TranslationApiSettings settings,
  ) async {
    translation = settings;
  }

  SubtitleStyle style = SubtitleStyle.defaults;
  @override
  Future<SubtitleStyle> loadSubtitleStyle({SubtitleStyle? fallback}) async =>
      style;
  @override
  Future<void> saveSubtitleStyle(SubtitleStyle next) async {
    style = SubtitleStyle.fromJson(next.toJson());
  }

  final String library;
  String? history;

  @override
  Future<String> loadLibraryPath() async => library;
  @override
  Future<Map<String, WatchEntry>> loadWatchHistory() async =>
      WatchEntry.decode(history);
  @override
  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) async {
    history = jsonEncode(entries);
  }

  @override
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      const VideoViewingSettings();
}

Future<void> _captureLibrary(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final folder = Platform.environment['VSASR_REVIEW'];
  if (folder == null) return;
  await tester.pump(const Duration(milliseconds: 300));
  final layer =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await layer.toImage();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  await File('$folder/$name.png').writeAsBytes(png!.buffer.asUint8List());
  image.dispose();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  StudioColors.applyTheme(
    brightness: Brightness.dark,
    accent: AppThemeAccent.graphite,
  );
  final playerTheme = StudioTheme.getThemeData(accent: AppThemeAccent.graphite);
  final path = Platform.environment['VSASR_LOCAL_VIDEO'];
  testWidgets('影院文稿 · 中英双轨、搜索与逐句观看', (tester) async {
    final root = await Directory.systemTemp.createTemp('subtitle-reader-');
    addTearDown(() => root.delete(recursive: true));
    final settings = _Settings('${root.path}/影院文稿.vlib');
    const store = MediaLibraryStore();
    await store.create(settings.library);
    final dir = '${settings.library}/长日微光 [paired93]';
    await store.saveItemAt(
      dir,
      LibraryItem(
        id: 'paired93',
        title: '长日微光',
        linkedVideo: path!,
        subtitles: const [
          LibrarySubtitleTrack(
            fileName: 'video.zh.srt',
            languageCode: 'zh',
            isOriginal: true,
            origin: LibrarySubtitleOrigin.recognized,
            lineCount: 24,
          ),
          LibrarySubtitleTrack(
            fileName: 'video.en.srt',
            languageCode: 'en',
            isOriginal: false,
            origin: LibrarySubtitleOrigin.translated,
            lineCount: 24,
          ),
        ],
      ),
    );
    const lines = [
      ('我们总在天亮前出发。', 'We always leave before sunrise.'),
      ('今天的第一班车会准点吗？', 'Is the first bus on time today?'),
      ('看，远处是灯塔。', 'Look, there’s the lighthouse.'),
      ('我在这里等你。', 'I’ll wait for you here.'),
      ('潮水把脚印带走了。', 'The tide washed away our footprints.'),
      ('风从海面上吹过。', 'A breeze swept across the sea.'),
      ('天色已经亮了。', 'It was already light outside.'),
      ('离第一班车还有多久？', 'How long until the first bus?'),
      ('我把相机放在窗边。', 'I left my camera by the window.'),
      (
        '我们沿着堤岸走了很久，穿过一片安静的树林，走到海湾尽头时还能听见远处传来的汽笛声。',
        'We walked along the shore, past the quiet woods, all the way to the end of the bay where we could still hear a distant whistle.',
      ),
      ('还有几分钟。', 'A few minutes to go.'),
      ('我带了两张票。', 'I have two tickets.'),
      ('路口的灯亮了。', 'The streetlights came on.'),
      ('我们赶上了第一班车。', 'We caught the first bus.'),
      ('坐在窗边吧。', 'Take the window seat.'),
      ('我们没走错路。', 'We took the right road.'),
      ('还记得这片海吗？', 'Remember this stretch of coastline?'),
      ('回头看看。', 'Look back.'),
      ('车站已经很远了。', 'The station is far behind us.'),
      ('第一班车驶向海边。', 'The first bus heads to the coast.'),
      ('薄雾散开了。', 'The mist is lifting.'),
      ('远处飘来一片云。', 'A cloud drifts into view.'),
      ('就快到了。', 'Almost there.'),
      ('明天见。', 'See you tomorrow.'),
    ];
    for (final lang in ['zh', 'en']) {
      final cues = [
        for (final (i, line) in lines.indexed)
          '${i + 1}\n${formatTimestamp(i * 4.0)} --> ${formatTimestamp((i + 1) * 4.0)}\n${lang == 'zh' ? line.$1 : line.$2}\n',
      ];
      await File('$dir/video.$lang.srt').writeAsString(cues.join('\n'));
    }
    final controller = TranscribeController(
      models: ModelManager(root: root.path),
      offlineMode: true,
    );
    addTearDown(controller.shutdown);
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    Future<void> until(bool Function() ready, String action) async {
      final timer = Stopwatch()..start();
      while (!ready()) {
        if (timer.elapsed.inSeconds > 12) {
          fail('等待$action超时 ${video.position} ${video.errorText}');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      debugPrint('$action · ${video.actualPosition}');
    }

    final boundary = GlobalKey();
    Future<void> mount() async {
      final session = await root.createTemp('session-');
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              key: UniqueKey(),
              controller: controller,
              video: video,
              settings: settings,
              translationProviderFactory: (_) => fail('取消前不应创建翻译服务'),
              autosaveStore: FileProjectAutosaveStore(rootDirectory: session),
            ),
          ),
        ),
      );
      await until(() => find.text('长日微光').evaluate().isNotEmpty, '临时片库加载');
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
    }

    final window = const MethodChannel('vsasr/player_window');
    await window.invokeMethod<bool>('setPinned', true);
    addTearDown(() async {
      await window.invokeMethod<bool>('setPinned', false);
    });
    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> shot(String tag) =>
        _captureLibrary(tester, boundary, 'reading-$tag');
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 330));
    }

    await mount();
    await shot('library');
    final item = (await scanVimpoLibrary(settings.library)).single;
    expect(item.lineCount, 24);
    expect(item.unalignedTranslationCount, isNull);
    debugPrint('片库计数 ${item.lineCount} 句');
    await tap(find.text('长日微光'));
    await until(
      () =>
          video.playing &&
          !video.busy &&
          video.duration.inSeconds > 20 &&
          controller.result?.length == 24,
      '从片库播放 24 对中英字幕',
    );
    await video.setVolume(0);
    await video.pause();
    await video.seek(const Duration(seconds: 13));
    await until(() => !video.playing && !video.seeking, '暂停到第 4 句');
    await tester.pump(const Duration(milliseconds: 400));
    Future<void> modified(
      LogicalKeyboardKey modifier,
      LogicalKeyboardKey letter,
    ) async {
      await tester.sendKeyDownEvent(modifier);
      await press(letter);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
    }

    final field = key('transcriptSearchField');
    Future<void> locate(int second, String action) async {
      await until(
        () =>
            !video.seeking &&
            (video.actualPosition.inMilliseconds - second * 1000).abs() < 110,
        action,
      );
      expect(video.playing, isFalse);
    }

    VideoSurface surface() =>
        tester.widget<VideoSurface>(find.byType(VideoSurface));
    void selected(int i) {
      expect(surface().current?.text, lines[i].$1);
      expect(surface().current?.translation, lines[i].$2);
      expect(
        tester.widget<Semantics>(key('readerCueState$i')).properties.selected,
        isTrue,
      );
    }

    await modified(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyF);
    await until(
      () =>
          field.evaluate().isNotEmpty &&
          tester.widget<TextField>(field).focusNode!.hasFocus,
      '⌘F 直接打开并聚焦文稿',
    );
    expect(find.text('当前字幕  中文 / 英语'), findsOneWidget);
    expect(find.text('24 句'), findsOneWidget);
    selected(3);
    await shot('reader');
    void checkOrder(bool originalFirst) {
      for (final container in [
        key('playerSubtitleText'),
        key('transcriptRow3'),
      ]) {
        double y(String text) => tester
            .getTopLeft(
              find.descendant(of: container, matching: find.text(text)),
            )
            .dy;
        expect(y(lines[3].$1) < y(lines[3].$2), originalFirst);
      }
      expect(video.playing, isFalse);
    }

    checkOrder(true);
    await tap(find.text('字幕样式'));
    await tap(find.text('译文在上'));
    await tap(find.text('文稿'));
    await until(
      () =>
          WatchEntry.decode(
                settings.history,
              )[dir]?.subtitles.translationFirst ==
              true &&
          surface().style.bilingualOrder ==
              SubtitleBilingualOrder.translationFirst,
      '为本片保存译文在上，画面和文稿同步',
    );
    expect(settings.style.bilingualOrder, SubtitleBilingualOrder.originalFirst);
    checkOrder(false);
    expect(find.text('当前字幕  英语 / 中文'), findsOneWidget);
    await shot('reversed');
    await tap(find.text('字幕样式'));
    await tap(find.text('原文在上'));
    await tap(find.text('文稿'));
    await until(
      () =>
          WatchEntry.decode(
            settings.history,
          )[dir]?.subtitles.translationFirst ==
          false,
      '还原本片原文在上',
    );
    await modified(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyF);
    await until(
      () => tester.widget<TextField>(field).focusNode!.hasFocus,
      '还原原文在上并再次聚焦',
    );
    checkOrder(true);
    final before = video.actualPosition;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 360));
    expect(video.actualPosition, before);
    expect(video.playing, isFalse);
    await tester.enterText(field, 'first bus');
    await tester.pump(const Duration(milliseconds: 260));
    expect(find.text('共 4 条'), findsOneWidget);
    for (final arrow in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await press(arrow);
      expect(video.actualPosition, before);
      expect(video.playing, isFalse);
    }
    debugPrint('输入搜索词时空格及方向键不改变暂停与播放位置');
    await shot('matches');
    for (final (i, time) in [4, 28, 52, 76].indexed) {
      await press(LogicalKeyboardKey.enter);
      await locate(time, '回车定位第 ${i + 1} 条匹配');
      expect(find.text('${i + 1} / 4'), findsOneWidget);
      selected(time ~/ 4);
    }
    await modified(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.enter);
    await locate(52, '⇧↩ 返回第三条');
    await tap(key('readerPreviousMatch'));
    await locate(28, '上一条匹配');
    await tap(key('readerNextMatch'));
    await locate(52, '下一条匹配');
    await tap(key('readerNextMatch'));
    await locate(76, '到第四条匹配');
    await tester.tap(key('transcriptRow13'));
    await locate(52, '单击第三条保持暂停');
    await shot('selected');
    final row = key('transcriptRow7');
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(row);
    await until(
      () =>
          video.playing &&
          !video.seeking &&
          video.actualPosition.inMilliseconds >= 28000 &&
          video.actualPosition.inMilliseconds < 29000,
      '双击第二条从 28 秒起播',
    );
    await shot('loop');
    await until(
      () => video.actualPosition.inMilliseconds >= 31600,
      '接近 32 秒出点',
    );
    await until(
      () =>
          video.playing &&
          !video.seeking &&
          video.actualPosition.inMilliseconds >= 28000 &&
          video.actualPosition.inMilliseconds < 29000,
      '循环回到 28 秒',
    );
    await video.pause();
    await until(() => !video.playing, '暂停循环');
    await tap(key('sentenceLoop7'));
    await tap(key('readerFollow'));
    await until(
      () => key('transcriptRow7').hitTestable().evaluate().isNotEmpty,
      '回到当前句',
    );
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await video.seek(const Duration(milliseconds: 52042));
    await until(() => !video.seeking, '定位到第 14 句开头');
    await tester.pump(const Duration(milliseconds: 300));
    selected(13);
    final pausedAt = video.actualPosition;
    await tap(key('readerTiming'));
    await tap(key('subtitleOffset100'));
    selected(12);
    expect(video.actualPosition, pausedAt);
    await shot('offset');
    await tap(key('subtitleOffset0'));
    selected(13);
    expect(video.actualPosition, pausedAt);
    debugPrint('延后 +0.1 秒及复位，画面和文稿从 14 → 13 → 14，视频保持在 $pausedAt');
    await tap(key('readerTiming'));
    await tap(key('readerPreviousCue'));
    await locate(48, '上一句');
    await modified(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.arrowRight);
    await locate(52, '⌥→ 下一句');
    await video.seek(const Duration(seconds: 37));
    await until(() => !video.seeking, '定位到长句');
    await tester.pump(const Duration(milliseconds: 320));
    selected(9);
    await shot('long');
    await press(LogicalKeyboardKey.keyZ);
    expect(find.textContaining('提前 −0.1 秒'), findsWidgets);
    await press(LogicalKeyboardKey.keyX);
    await press(LogicalKeyboardKey.keyX);
    expect(find.textContaining('延后 +0.1 秒'), findsWidgets);
    await press(LogicalKeyboardKey.keyC);
    expect(find.text('字幕偏移已复位'), findsOneWidget);
    selected(9);
    await modified(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.comma);
    await tap(key('settingsTab_translate'));
    await tap(find.text('简体中文').first);
    await tap(find.text('日本語').last);
    await until(
      () => settings.translation.targetLanguage == 'ja',
      '只改下次翻译目标为日文',
    );
    await tap(find.text('完成'));
    expect(find.text('当前字幕  中文 / 英语'), findsOneWidget);
    final original = controller.result;
    selected(9);
    await tap(key('readerActions'));
    expect(find.text('重新翻译为日文…'), findsOneWidget);
    await tap(key('translateSubtitle'));
    expect(find.text('重新翻译字幕？'), findsOneWidget);
    expect(find.textContaining('translator.example'), findsOneWidget);
    expect(find.textContaining('24 句原文'), findsOneWidget);
    expect(find.textContaining('目标语言  日文'), findsOneWidget);
    await shot('confirmation');
    await tap(find.text('取消'));
    expect(controller.result, same(original));
    selected(9);
    await tap(key('playerModeSwitch'));
    await modified(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyF);
    await until(() => field.evaluate().isNotEmpty, '工作室打开同一份文稿');
    debugPrint(
      '工作室文稿窗口 ${tester.view.physicalSize / tester.view.devicePixelRatio}',
    );
    await shot('studio-ready');
    expect(find.text('当前字幕  中文 / 英语'), findsOneWidget);
    expect(find.text('24 句'), findsWidgets);
    await tester.enterText(field, '灯塔');
    await tester.pump(const Duration(milliseconds: 300));
    await press(LogicalKeyboardKey.enter);
    await locate(8, '工作室搜索原文并定位');
    selected(2);
    await shot('studio');
    await tap(key('readerFollow'));
    await tap(key('playerModeSwitch'));
    await until(() => key('playerBackButton').evaluate().isNotEmpty, '回到影院');
    expect(video.playing, isFalse);
    expect(controller.result, same(original));
    expect(tester.takeException(), isNull);
    await tap(key('playerBackButton'));
    await until(() => find.text('长日微光').evaluate().isNotEmpty, '回到片库');
  }, skip: !Platform.isMacOS || path == null);

  testWidgets('并排跟读 · 固定帧遮挡、切换长短句、查找与全屏', (tester) async {
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    final boundary = GlobalKey();
    final size = ValueNotifier<Size?>(const Size(924, 520));
    addTearDown(size.dispose);
    const window = MethodChannel('vsasr/player_window');
    await window.invokeMethod<bool>('setPinned', true);
    addTearDown(() async {
      if (await window.invokeMethod<bool>('isFullscreen') == true) {
        await window.invokeMethod<bool>('toggleFullscreen');
      }
      await window.invokeMethod<bool>('setPinned', false);
    });
    const lines = [
      ('我们在港口等船。', 'We waited at the harbor.'),
      ('你听见海风了吗？', 'Do you hear the sea breeze?'),
      ('看，远处是灯塔。', 'Look, there’s the lighthouse.'),
      (
        '日落之前，最后一班渡轮要从对岸的港口出发，绕过北边那片礁石，再开到这里。',
        'Before the sun sets, the last ferry leaves the harbor across the bay, rounds the rocks to the north and sails all the way back here.',
      ),
      ('风小了。', 'The wind has dropped.'),
      ('换到靠窗的位置吧。', 'Let’s take a window seat.'),
      ('灯塔亮起来了。', 'The lighthouse is glowing.'),
      ('潮水带走了脚印。', 'The tide washed away the footprints.'),
      ('远处传来汽笛声。', 'A horn sounded in the distance.'),
      ('我们沿着堤岸散步。', 'We walked along the shore.'),
      ('回头就能看见灯塔。', 'Look back to see the lighthouse.'),
      ('今天会下雨吗？', 'Will it rain today?'),
      ('这里很安静。', 'It’s quiet here.'),
      ('等一等。', 'Wait a moment.'),
      ('灯塔就在左边。', 'The lighthouse is on the left.'),
      ('我们赶上了渡轮。', 'We caught the ferry.'),
      ('记得把相机带上。', 'Remember your camera.'),
      ('好漂亮的海岸。', 'What a beautiful coast.'),
      ('灯塔渐渐远了。', 'The lighthouse faded into the distance.'),
      ('岸边亮起了灯。', 'Lights came on along the shore.'),
      ('我们明天再来。', 'We’ll come again tomorrow.'),
      ('晚安。', 'Good night.'),
    ];
    final result = TranscriptionResult(
      language: 'zh',
      translationLanguage: 'en',
      segments: [
        for (final (i, line) in lines.indexed)
          Segment(
            index: i,
            text: line.$1,
            translation: line.$2,
            start: i * 4.0 + (i > 3 ? 8 : 0),
            end: i * 4.0 + 4 + (i >= 3 ? 8 : 0),
          ),
      ],
    );
    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> until(bool Function() ready, String name) async {
      final timer = Stopwatch()..start();
      while (!ready()) {
        if (timer.elapsed.inSeconds > 12) {
          fail('$name 超时 ${video.position} ${video.errorText}');
        }
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
    }

    Future<void> press(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await settle();
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await settle();
    }

    Future<void> shot(String id) =>
        _captureLibrary(tester, boundary, 'layout-$id');
    Future<void> locate(int seconds) async {
      await until(
        () =>
            !video.seeking &&
            (video.actualPosition.inMilliseconds - seconds * 1000).abs() < 90,
        '定位到 $seconds',
      );
      await settle();
      expect(video.playing, isFalse);
    }

    Future<void> seek(int seconds) async {
      await video.seek(Duration(seconds: seconds));
      await locate(seconds);
    }

    // 读取变换后的原生纹理边界，避免把上下黑边误计为有效画面。
    Rect bounds(Finder target) {
      final box = tester.renderObject<RenderBox>(target);
      return MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
    }

    final texture = find.byType(Texture).first;
    final plate = key('playerSubtitlePlate');
    final controls = key('cinemaControls');
    final panel = key('cinemaPanelPosition');
    Finder onScreen(String text) =>
        find.descendant(of: plate, matching: find.text(text));
    Future<void> measure(String id, {bool checkTarget = false}) async {
      await settle();
      final picture = bounds(texture);
      final caption = bounds(plate);
      expect(caption.overlaps(bounds(controls)), isFalse);
      expect(caption.overlaps(bounds(panel)), isFalse);
      expect(bounds(controls).overlaps(bounds(panel)), isFalse);
      for (final text in [lines[3].$1, lines[3].$2]) {
        final rect = bounds(onScreen(text).last);
        expect(caption.inflate(1).contains(rect.topLeft), isTrue, reason: id);
        expect(
          caption.inflate(1).contains(rect.bottomRight),
          isTrue,
          reason: id,
        );
      }
      final overlap =
          picture.intersect(caption).height.clamp(0.0, picture.height) /
          picture.height;
      debugPrint(
        'MEASURE $id image $picture plate $caption overlap ${(100 * overlap).toStringAsFixed(1)}%',
      );
      if (checkTarget && (picture.size.aspectRatio - 16 / 9).abs() < .01) {
        expect(overlap, lessThanOrEqualTo(1 / 3));
      }
      expect(video.playing, isFalse);
      await shot(id);
    }

    // 保持同一解码实例和暂停帧，用独立约束测量不同窗口，不改写系统显示设置。
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: playerTheme,
        home: ValueListenableBuilder<Size?>(
          valueListenable: size,
          child: RepaintBoundary(
            key: boundary,
            child: VimpoPlayerView(
              controller: video,
              result: result,
              videoTitle: '最后一班渡轮',
              playlist: [
                MediaItemRecord(id: 'bay', title: '最后一班渡轮', mediaPath: path!),
              ],
              onPlayItem: (_) {},
              onBack: () {},
              onFavorite: () {},
              onTranslate: () {},
            ),
          ),
          builder: (context, box, child) => OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: box?.width,
            maxWidth: box?.width,
            minHeight: box?.height,
            maxHeight: box?.height,
            child: child,
          ),
        ),
      ),
    );
    await video.open(path);
    await until(
      () => video.displayAspectRatio != null && video.duration.inSeconds > 32,
      '打开影片',
    );
    await video.setVolume(0);
    await video.pause();
    await seek(13);
    await press(LogicalKeyboardKey.keyT);
    Future<void> exitFullscreen() async {
      await press(LogicalKeyboardKey.keyF);
      await until(
        () => find.byTooltip('全屏播放 (F)').evaluate().isNotEmpty,
        '退出原生全屏',
      );
      expect(await window.invokeMethod<bool>('isFullscreen'), isFalse);
    }

    final testWindow = Platform.environment['VSASR_TEST_WINDOW'] == '1';
    // macOS 可能把测试宿主恢复到上次的全屏空间。先核对系统与按钮的初始状态。
    if (testWindow && await window.invokeMethod<bool>('isFullscreen') == true) {
      expect(find.byTooltip('退出全屏 (F)'), findsOneWidget);
      await exitFullscreen();
      await settle();
    }
    await measure('reading', checkTarget: true);
    final fixed = bounds(texture);
    for (final second in [9, 25, 13]) {
      await seek(second);
      expect(bounds(texture), fixed);
      if (second == 25) await shot('short');
    }
    for (final (w, h) in [(701, 394), (520, 394), (520, 924), (1280, 720)]) {
      size.value = Size(w.toDouble(), h.toDouble());
      await measure('$w-$h', checkTarget: w == 701 || h == 924);
      if (w == 520) expect(find.text('画面仅原文'), findsOneWidget);
    }
    // 小窗恢复时宿主可能只有 701 × 394。OverflowBox 可绘制更大画面，
    // 但其外的进度条收不到鼠标事件，让测试视口包含完整的交互区域。
    await tester.binding.setSurfaceSize(const Size(1080, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    size.value = const Size(924, 520);
    await settle();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(90, 60));
    final seekBar = find.byType(CinemaScrubber);
    await mouse.moveTo(tester.getCenter(seekBar));
    await until(() => key('cinemaThumbnail').evaluate().isNotEmpty, '长句上方悬停预览');
    await settle();
    final preview = bounds(key('cinemaThumbnail'));
    expect(preview.overlaps(bounds(plate)), isFalse);
    expect(preview.overlaps(bounds(controls)), isFalse);
    expect(preview.overlaps(bounds(panel)), isFalse);
    await shot('hover');
    await mouse.moveTo(const Offset(90, 60));
    await settle();
    Offset grip() => bounds(controls).topCenter + const Offset(0, 5);
    final initial = bounds(controls);
    await mouse.down(grip());
    await mouse.moveBy(const Offset(0, -40));
    await tester.pump();
    await mouse.moveBy(const Offset(0, -365));
    await mouse.up();
    await settle();
    expect(bounds(controls).top, lessThan(initial.top - 150));
    await press(LogicalKeyboardKey.keyZ);
    expect(bounds(controls).overlaps(bounds(plate)), isFalse);
    expect(bounds(texture), fixed);
    await shot('controls');
    await press(LogicalKeyboardKey.keyC);
    await tester.tapAt(grip());
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tapAt(grip());
    await settle();
    await mouse.removePointer();
    expect(bounds(controls), initial);
    final before = bounds(panel).width;
    await tester.drag(key('readerResize'), const Offset(-52, 0));
    await settle();
    expect(bounds(panel).width, greaterThan(before + 24));
    expect(bounds(panel).overlaps(bounds(plate)), isFalse);
    expect(bounds(controls).overlaps(bounds(panel)), isFalse);
    await shot('resized');
    await tester.tap(key('readerResize'));
    await tester.pump(const Duration(milliseconds: 90));
    await tap(key('readerResize'));
    expect(bounds(texture), fixed);
    expect(video.playing, isFalse);
    expect(video.actualPosition.inMilliseconds, closeTo(13000, 90));
    await tap(key('readerOriginal'));
    expect(onScreen(lines[3].$2), findsNothing);
    expect(
      find.descendant(
        of: key('transcriptRow3'),
        matching: find.text(lines[3].$2),
      ),
      findsOneWidget,
    );
    await shot('original');
    await press(LogicalKeyboardKey.keyV);
    expect(onScreen(lines[3].$2), findsOneWidget);
    await tap(key('readerDock'));
    await measure('floating');
    await tap(key('readerDock'));
    expect(bounds(texture), fixed);
    await tap(find.text('字幕样式'));
    await tap(key('subtitlePresetcinema'));
    expect(
      tester.widget<ChoiceChip>(key('subtitlePresetcinema')).selected,
      isTrue,
    );
    await shot('preset');
    await tap(find.text('文稿'));
    await measure('cinema');
    await tap(find.text('字幕样式'));
    await tap(key('subtitlePresetlargeText'));
    await tap(find.text('文稿'));
    await measure('large');
    await tap(find.text('字幕样式'));
    await tap(key('subtitlePresetnormal'));
    await tap(find.text('文稿'));
    Future<void> command(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await press(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    }

    await command(LogicalKeyboardKey.keyF);
    await tester.enterText(key('transcriptSearchField'), 'lighthouse');
    await settle();
    expect(find.text('共 5 条'), findsOneWidget);
    for (final (i, second) in [8, 32].indexed) {
      await press(LogicalKeyboardKey.enter);
      await locate(second);
      expect(find.text('${i + 1} / 5'), findsOneWidget);
      debugPrint('lighthouse ${i + 1}/5 · ${video.actualPosition} · 仍暂停');
    }
    await shot('search');
    // 只替换剪贴板数据源，实际通过 ⌘V 触发文本编辑，避免访问个人剪贴板。
    await command(LogicalKeyboardKey.keyF);
    final input = tester.widget<TextField>(key('transcriptSearchField'));
    expect(
      input.controller!.selection.textInside(input.controller!.text),
      'lighthouse',
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      reads++;
      return {'text': 'harbor'};
    });
    try {
      await command(LogicalKeyboardKey.keyV);
      await settle();
    } finally {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    }
    expect(reads, 1);
    expect(input.controller!.text, 'harbor');
    expect(find.text('共 2 条'), findsOneWidget);
    expect(video.playing, isFalse);
    expect(video.actualPosition.inMilliseconds, closeTo(32000, 110));
    debugPrint('⌘V 替换选中的搜索词 · harbor 共 2 条 · 仍暂停在 32 秒');
    await tap(key('readerFollow'));
    await seek(13);
    await tester.binding.setSurfaceSize(null);
    if (testWindow) {
      size.value = null;
      await settle();
      expect(await window.invokeMethod<bool>('isFullscreen'), isFalse);
      expect(find.byTooltip('全屏播放 (F)'), findsOneWidget);
      await press(LogicalKeyboardKey.keyF);
      await until(
        () => find.byTooltip('退出全屏 (F)').evaluate().isNotEmpty,
        '进入原生全屏',
      );
      expect(await window.invokeMethod<bool>('isFullscreen'), isTrue);
      await measure('fullscreen');
      await exitFullscreen();
    }
    final portrait = Platform.environment['VSASR_PORTRAIT_VIDEO'];
    if (portrait != null) {
      size.value = const Size(520, 924);
      await video.open(portrait);
      await until(
        () => !video.busy && (video.displayAspectRatio ?? 1) < 1,
        '竖屏片源',
      );
      await video.pause();
      await seek(13);
      await press(LogicalKeyboardKey.keyT);
      await measure('portrait');
      expect(bounds(texture).overlaps(bounds(panel)), isFalse);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle();
  }, skip: !Platform.isMacOS || path == null);
}
