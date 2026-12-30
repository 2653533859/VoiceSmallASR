import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/trash.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/library/media_library_card.dart';
import 'package:vsasr_app/src/ui/library/media_relink_dialog.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/player/audio_waveform.dart';
import 'package:vsasr_app/src/ui/player/frame_timeline.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart'
    show formatVideoDuration;
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

import '../test/support/fake_asr.dart';

class _Settings extends AppSettingsRepository {
  _Settings(this.library);
  final String library;
  String? history;
  bool showDirectThumbnails = true;

  @override
  Future<bool> loadDirectThumbnails() async => showDirectThumbnails;

  @override
  Future<void> saveDirectThumbnails(bool show) async {
    showDirectThumbnails = show;
  }

  // 拖动文稿会保存宽度。只在本次用例内复用，避免多次运行累积到 540 点上限。
  ReaderPreferences? _reader;

  @override
  Future<ReaderPreferences?> loadReaderPreferences() async => _reader;

  @override
  Future<void> saveReaderPreferences(ReaderPreferences value) async {
    _reader = value;
  }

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

// 播放竖片后可能恢复为窄窗，收起的侧栏用图标提示取代文字。
Future<void> _navigate(
  WidgetTester tester,
  String label,
  VimpoNavSection section,
) async {
  final sidebar = find.byType(VimpoSidebar);
  final collapsed = tester.widget<VimpoSidebar>(sidebar).collapsed;
  final item = find.descendant(
    of: sidebar,
    matching: collapsed ? find.byTooltip(label) : find.text(label),
  );
  // 只在导航项离开可视区时滚动，避免把原本可见的前几项推到屏幕外。
  if (item.hitTestable().evaluate().isEmpty) {
    final scroll = find
        .descendant(of: sidebar, matching: find.byType(Scrollable))
        .first;
    final current = tester.widget<VimpoSidebar>(sidebar).currentSection;
    await tester.scrollUntilVisible(
      item,
      section.index < current.index ? -70 : 70,
      scrollable: scroll,
      maxScrolls: 8,
    );
  }
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(item.hitTestable());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 280));
  expect(tester.widget<VimpoSidebar>(sidebar).currentSection, section);
  debugPrint('片库导航 · $label · ${collapsed ? '图标' : '文字'}');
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
  if (Platform.isMacOS && Platform.environment['VSASR_TEST_WINDOW'] == '1') {
    // 后台窗口被遮挡时 AppKit 会暂停绘制，逐帧核验需要可见的画面。
    const window = MethodChannel('vsasr/player_window');
    setUp(() => window.invokeMethod<bool>('setPinned', true));
    tearDown(() => window.invokeMethod<bool>('setPinned', false));
  }
  final brightness = Platform.environment['VSASR_LIGHT'] == '1'
      ? Brightness.light
      : Brightness.dark;
  StudioColors.applyTheme(
    brightness: brightness,
    accent: AppThemeAccent.graphite,
  );
  final playerTheme = StudioTheme.getThemeData(
    accent: AppThemeAccent.graphite,
    brightness: brightness,
  );
  final path = Platform.environment['VSASR_LOCAL_VIDEO'];
  if (path != null && Platform.isMacOS) {
    testWidgets('失效影片批量移除、找回保护和有效原片调速', (tester) async {
      final root = await Directory.systemTemp.createTemp('missing-actions-');
      addTearDown(() => root.delete(recursive: true));
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = _Settings('${root.path}/电影.vlib');
      final store = MediaLibraryStore(
        trash: TrashService(environment: {'HOME': root.path}),
      );
      final library = LibraryController(store: store);
      addTearDown(library.dispose);
      await store.create(settings.library);
      final history = <String, WatchEntry>{};
      final now = DateTime.now();
      final source = await File(path).copy('${root.path}/海上灯塔.mp4');
      final restored = File('${root.path}/归航.mp4');
      for (final title in ['海上灯塔', '远山来信', '旧港之夜', '归航']) {
        final directory = '${settings.library}/$title';
        final time = now.subtract(Duration(days: history.length));
        await store.saveItemAt(
          directory,
          LibraryItem(
            id: title,
            title: title,
            linkedVideo: '${root.path}/$title.mp4',
            createdAt: time,
            duration: const Duration(seconds: 90),
          ),
        );
        history[directory] = WatchEntry(
          playedAt: time.microsecondsSinceEpoch,
          position: const Duration(seconds: 9),
          duration: const Duration(seconds: 90),
          favorite: true,
        );
      }
      final direct = '${root.path}/临时打开.mp4';
      history[direct] = WatchEntry(
        direct: true,
        favorite: true,
        playedAt: now.microsecondsSinceEpoch,
        position: const Duration(seconds: 15),
        duration: const Duration(seconds: 80),
      );
      await settings.saveWatchHistory(history);
      final controller = TranscribeController(offlineMode: true);
      final video = VideoPlaybackController();
      addTearDown(controller.shutdown);
      addTearDown(video.dispose);
      final boundary = GlobalKey();
      Finder key(String id) => find.byKey(Key(id));
      Future<void> wait(bool Function() ready, String label) async {
        final timer = Stopwatch()..start();
        while (!ready()) {
          if (timer.elapsed.inSeconds > 15) {
            await _captureLibrary(tester, boundary, 'actions-timeout');
            fail('等待$label 超时');
          }
          await tester.pump(const Duration(milliseconds: 60));
        }
        debugPrint('$label · ${video.actualPosition} · ${video.rate}×');
      }

      Future<void> tap(String id) async {
        await wait(() => key(id).hitTestable().evaluate().isNotEmpty, id);
        await tester.tap(key(id).hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 270));
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              controller: controller,
              video: video,
              settings: settings,
              library: library,
              subtitleCache: VideoSubtitleCache(rootDirectory: root),
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
            ),
          ),
        ),
      );
      await tap('wallMissingOnly');
      await tap('wallSelectAllMissing');
      expect(find.text('已选 3 / 3'), findsOneWidget);
      await _captureLibrary(tester, boundary, 'missing-selected');
      await tap('wallRemoveMissing');
      await _captureLibrary(tester, boundary, 'missing-confirm');
      await tap('cancelDeleteMedia');
      expect((await store.open(settings.library)).items, hasLength(4));
      expect(find.text('已选 3 / 3'), findsOneWidget);
      await tap('wallRemoveMissing');
      await source.copy(restored.path);
      await tap('confirmDeleteMedia');
      await wait(() => find.text('没有失效文件').evaluate().isNotEmpty, '重查后跳过已找回影片');
      expect(
        (await store.open(settings.library)).items.map((e) => e.title),
        unorderedEquals(['海上灯塔', '归航']),
      );
      expect(await Directory('${root.path}/.Trash').list().length, 2);
      expect(await source.exists(), isTrue);
      expect(await restored.exists(), isTrue);
      await _captureLibrary(tester, boundary, 'missing-finished');
      await tap('wallMissingOnly');

      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      await tap('wallMissingOnly');
      await tap('wallSelectAllMissing');
      await tap('wallRemoveMissing');
      await tap('confirmDeleteMedia');
      await wait(() => find.text('没有失效文件').evaluate().isNotEmpty, '仅移除最近播放记录');
      final forgotten = (await settings.loadWatchHistory())[direct]!;
      expect(forgotten.playedAt, 0);
      expect(forgotten.favorite, isTrue);
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      await tap('wallMissingOnly');
      await tap('wallSelectAllMissing');
      await tap('wallRemoveMissing');
      await tap('confirmDeleteMedia');
      await wait(() => find.text('没有失效文件').evaluate().isNotEmpty, '仅取消失效收藏');
      expect(
        (await settings.loadWatchHistory()).keys,
        unorderedEquals(['${settings.library}/海上灯塔', '${settings.library}/归航']),
      );
      await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
      await tap('${settings.library}/海上灯塔');
      await wait(
        () => video.playing && video.duration > Duration.zero,
        '原片仍可播放',
      );
      await video.setVolume(0);
      await video.pause();
      await wait(() => !video.playing && !video.seeking, '暂停调速');
      final position = video.actualPosition;
      await tap('cinemaRate');
      await _captureLibrary(tester, boundary, 'rate-menu');
      await tap('ratePreset-1.75×');
      await wait(() => video.rate == 1.75, '预设倍速');
      await tap('cinemaRate');
      await tap('rateSlower');
      await wait(() => video.rate == 1.7, '减速微调');
      await _captureLibrary(tester, boundary, 'rate-fine');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 350));
      expect(key('rateSlider'), findsNothing);
      expect(video.playing, isFalse);
      expect(
        (video.actualPosition - position).inMilliseconds.abs(),
        lessThan(100),
      );
      await video.playOrPause();
      await wait(
        () => video.playing && video.actualPosition > position,
        '新倍速继续播放',
      );
      final start = video.actualPosition;
      final watch = Stopwatch()..start();
      await wait(() => watch.elapsedMilliseconds >= 1500, '采样播放时钟');
      final ratio =
          (video.actualPosition - start).inMicroseconds /
          watch.elapsedMicroseconds;
      debugPrint('1.70× 实测播放进度比 ${ratio.toStringAsFixed(2)}');
      expect(ratio, closeTo(1.7, 0.35));
      await tap('cinemaRate');
      await tap('ratePreset-1×');
      await wait(() => video.rate == 1 && video.playing, '播放中恢复原速');
      await video.pause();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  final sampleDir = Platform.environment['VSASR_LIBRARY_SAMPLES'];
  if (sampleDir != null && Platform.isMacOS) {
    testWidgets('播放状态统一 · 直开关联、字幕筛选、同名片和复制副本', (tester) async {
      if (Platform.environment['VSASR_REVIEW'] != null) {
        await tester.binding.setSurfaceSize(const Size(924, 520));
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      final root = await Directory.systemTemp.createTemp('wall-state-');
      addTearDown(() => root.delete(recursive: true));
      final settings = _Settings('${root.path}/放映室.vlib');
      const store = MediaLibraryStore();
      await store.create(settings.library);
      final other = await root.createTemp('other-');
      final voice = (await File(
        '$sampleDir/海上灯塔.mp4',
      ).copy('${root.path}/远方的声音.mp4')).path;
      final different = (await File(
        '$sampleDir/岸边.mp4',
      ).copy('${other.path}/远方的声音.mp4')).path;
      final ferry = (await File(
        '$sampleDir/海上灯塔.mp4',
      ).copy('${root.path}/渡口.mp4')).path;
      final audio = '$sampleDir/雨夜独白.wav';
      final srt = File('${root.path}/中英.srt');
      final text = List.generate(30, (i) {
        final sec = i.toString().padLeft(2, '0');
        return '${i + 1}\n00:00:$sec,000 --> 00:00:$sec,900\n渡船到岸了。\nThe ferry has arrived.\n\n';
      }).join();
      await srt.writeAsString(text);
      final pref = PlaybackSubtitles(
        external: ExternalSubtitle.fromText(srt.path, text, split: true),
        mode: 'off',
        offsetMs: 1100,
        translationFirst: true,
      );
      final now = DateTime.now().microsecondsSinceEpoch;
      final history = <String, WatchEntry>{};
      for (final (i, file) in [voice, ferry, different, audio].indexed) {
        history[file] = WatchEntry(
          direct: true,
          hasEmbedded: false,
          favorite: i == 0,
          playedAt: now - i,
          duration: Duration(seconds: [96, 96, 13, 83][i]),
          position: Duration(seconds: [18, 10, 4, 5][i]),
          mediaSignature: await LibraryItem.sampleMedia(file),
          subtitles: i == 1 ? pref : const PlaybackSubtitles(),
        );
      }
      await settings.saveWatchHistory(history);
      await settings.appendDirectClip(
        voice,
        const LibraryClip(
          start: Duration(seconds: 7),
          end: Duration(seconds: 10),
          label: '原片标记',
        ),
      );
      final controller = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      addTearDown(controller.shutdown);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final cache = VideoSubtitleCache(rootDirectory: root);
      final transcript = TranscriptionResult(
        language: 'zh',
        duration: 96,
        segments: [
          for (var i = 0; i < 13; i++)
            Segment(
              text: '本地语音第${i + 1}句',
              start: i * 6.0,
              end: i * 6.0 + 4,
              language: 'zh',
              index: i,
            ),
        ],
      );
      await cache.write(
        voice,
        transcript,
        configurationScope: localSubtitleCacheScope(controller.config),
      );
      final boundary = GlobalKey();
      final wall = find.byType(WallView);
      final player = find.byType(VimpoPlayerView);
      WallView view() => tester.widget<WallView>(wall);
      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> shot(String name) => _captureLibrary(tester, boundary, name);
      Future<void> wait(bool Function() done, String label) async {
        final timer = Stopwatch()..start();
        do {
          await tester.pump(const Duration(milliseconds: 80));
          if (timer.elapsed.inSeconds > 15) {
            await shot('unified-timeout');
            fail('$label 超时 · ${video.actualPosition} · ${video.errorText}');
          }
        } while (!done());
        debugPrint('$label · ${video.actualPosition}');
      }

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable().first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> back() async {
        await tap(key('playerBackButton'));
        await wait(() => wall.evaluate().isNotEmpty, '返回影视库');
      }

      Future<void> filter(String name) async {
        await tap(find.byTooltip('筛选字幕'));
        // CheckedPopupMenuItem 的文字忽略点击，实际手势由外层菜单项接收。
        final choice = find.text(name).last;
        await tester.tapAt(tester.getCenter(choice));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
      }

      Future<void> addVideo({bool copy = false}) async {
        view().onDropMedia!([voice]);
        await wait(
          () => key('importAutoTranslate').evaluate().isNotEmpty,
          '导入选项',
        );
        if (copy) await tap(find.textContaining('拷贝迁移至影视库'));
        final translate = find.descendant(
          of: key('importAutoTranslate'), matching: find.byType(Checkbox),
        );
        expect(tester.widget<Checkbox>(translate).value, isFalse);
        final recognize = find.descendant(
          of: key('importAutoTranscribe'), matching: find.byType(Checkbox),
        );
        expect(tester.widget<Checkbox>(recognize).value, isFalse);
        expect(find.textContaining('本机模型未就绪'), findsOneWidget);
        expect(find.text('导入后立即打开'), findsOneWidget);
        if (copy) {
          await tester.ensureVisible(key('importAutoOpen'));
          await tester.pumpAndSettle();
          await tap(key('importAutoOpen'));
        }
        await tap(key('confirmMediaImportButton'));
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              controller: controller,
              video: video,
              settings: settings,
              subtitleCache: cache,
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
            ),
          ),
        ),
      );
      await wait(
        () => wall.evaluate().isNotEmpty && view().captions[voice]?.lines == 13,
        '直开缓存已核实',
      );
      expect(find.byTooltip('显示文件名'), findsWidgets);
      expect(find.text('远方的声音.mp4'), findsNothing);
      expect(find.textContaining('渡船到岸'), findsNothing);
      await shot('direct-start');
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      expect(view().captions[ferry]?.lines, 30);
      expect(view().captions[different]?.available, isFalse);
      expect(find.textContaining('渡船到岸'), findsNothing);
      await shot('direct-recent');
      await filter('原文字幕');
      expect(key(voice), findsOneWidget);
      expect(key(different), findsNothing);
      await shot('direct-cache');
      await addVideo();
      await wait(
        () =>
            player.evaluate().isNotEmpty &&
            video.actualPosition.inSeconds >= 17 &&
            controller.result?.length == 13,
        '关联打开续播 18 秒并复用 13 句',
      );
      await video.pause();
      expect(video.actualPosition.inSeconds, lessThan(23));
      expect(
        tester.widget<VimpoPlayerView>(player).session!.clips.single.label,
        '原片标记',
      );
      // 核实自动续播后再固定截图帧，避免解码速度影响跨版本对照。
      if (Platform.environment['VSASR_REVIEW'] != null) {
        const at = Duration(seconds: 18);
        await video.seek(at);
        await wait(
          () =>
              !video.seeking &&
              (video.actualPosition - at).abs().inMilliseconds < 60,
          '定格关联影片第 18 秒',
        );
      }
      await shot('linked-play');
      await back();
      await wait(() => view().items.length == 1, '引用入库只增加一个条目');
      final dir = view().items.single.itemDirectory!;
      await wait(() => view().captions[dir]?.lines == 13, '缓存状态随条目迁移');
      expect(view().history, hasLength(4));
      expect(view().history[dir]?.favorite, isTrue);
      expect(view().history.containsKey(voice), isFalse);
      expect((await store.readItemAt(dir))!.clips, isEmpty);
      await _navigate(tester, '继续观看', VimpoNavSection.resume);
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      await shot('linked-original');
      await filter('全部');
      final linkedCard = tester.widget<MediaLibraryCard>(key(dir));
      expect(linkedCard.item.lineCount, 13);
      expect(linkedCard.onRecognize, isNull, reason: '已核实的缓存不应再引导重复识别');
      expect(find.byKey(ValueKey(voice)), findsNothing);
      expect(find.byKey(ValueKey(different)), findsOneWidget);
      expect(key('sidebar-settings').hitTestable(), findsOneWidget);
      expect(key('libraryModels').hitTestable(), findsOneWidget);
      await shot('linked-recent');
      await filter('双语字幕');
      expect(key(ferry), findsOneWidget);
      expect(key(dir), findsNothing);
      await shot('external-filter');
      await tap(key(ferry));
      await wait(
        () =>
            player.evaluate().isNotEmpty &&
            video.actualPosition.inSeconds >= 9 &&
            controller.result?.length == 30,
        '换片恢复 30 句双语与进度',
      );
      await video.pause();
      final actual = tester
          .widget<VimpoPlayerView>(player)
          .session!
          .subtitlePreferences;
      expect(actual.mode, 'off');
      expect(actual.offsetMs, 1100);
      expect(actual.translationFirst, isTrue);
      expect(
        controller.result!.segments.last.translation,
        'The ferry has arrived.',
      );
      await cache.deleteMedia(voice);
      await srt.rename('${srt.path}.moved');
      await back();
      await wait(
        () =>
            view().captions[dir]?.available == false &&
            view().captions[ferry]?.brokenExternal == true,
        '清缓存和移走外挂后不再命中原筛选',
      );
      await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      expect(find.textContaining('0 / 4 部影片'), findsOneWidget);
      await filter('全部');
      await shot('unavailable');
      await addVideo(copy: true);
      await wait(() => view().items.length == 2, '复制入库产生独立条目');
      final copied = view().items.singleWhere(
        (item) => item.itemDirectory != dir,
      );
      expect(copied.mediaPath, isNot(voice));
      expect(await File(copied.mediaPath).exists(), isTrue);
      expect(view().history.containsKey(copied.watchKey), isFalse);
      expect(view().history, hasLength(4));
      final original = view().items.singleWhere(
        (item) => item.itemDirectory == dir,
      );
      final position = view().history[dir]!.position;
      // 只在临时副本上模拟挂载路径复用。原记录不能悄悄续播到另一部影片。
      await File(voice).rename('$voice.held');
      await File(different).copy(voice);
      view().onOpenMedia(original);
      await wait(
        () => find.byType(MediaRelinkDialog).evaluate().isNotEmpty,
        '同路径换片先找回原片',
      );
      expect(video.filePath, ferry);
      expect(find.textContaining('原位置的文件与原片不符'), findsOneWidget);
      await shot('changed-media');
      await tap(find.text('取消'));
      expect(view().history[dir]?.position, position);
      expect(view().history[dir]?.favorite, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('混合片库 · 查找、失效重连、跳过失效项和原片续播', (tester) async {
      if (Platform.environment['VSASR_REVIEW'] != null) {
        // 与第九阶段优化前的同场景截图保持相同窗口尺寸。
        await tester.binding.setSurfaceSize(const Size(800, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      // Release 不接受匿名输入客户端，先登记测试输入法再用 ⌘F 聚焦。
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final root = await Directory.systemTemp.createTemp('wall-relink-');
      addTearDown(() => root.delete(recursive: true));
      final settings = _Settings('${root.path}/放映室.vlib');
      const store = MediaLibraryStore();
      await store.create(settings.library);
      final original = await File('$sampleDir/海上灯塔.mp4')
          .copy('${root.path}/海上灯塔.mp4');
      final audio = (await File(
        '$sampleDir/雨夜独白.wav',
      ).copy('${root.path}/雨夜独白.wav')).path;
      final short = '$sampleDir/岸边.mp4';
      final cache = VideoSubtitleCache(rootDirectory: root);
      final movieDir = '${settings.library}/海上灯塔 [sea]';
      final now = DateTime.now();
      final history = <String, WatchEntry>{};
      const longTitle = '沿海公路 · 从海边到群山深处的漫长旅程（国际电影节修复版 4K）';
      Future<void> add(
        String id,
        String title,
        String source,
        int duration, {
        int elapsed = 0,
        bool favorite = false,
        bool subtitles = false,
      }) async {
        final dir = '${settings.library}/$title [$id]';
        final time = now.subtract(Duration(days: history.length));
        final cover = source == audio
            ? null
            : id == 'sea'
            ? '封面.jpg'
            : '远山.jpg';
        await store.saveItemAt(
          dir,
          LibraryItem(
            id: id,
            title: title,
            linkedVideo: source,
            coverFile: cover,
            mediaSignature: await LibraryItem.sampleMedia(source),
            createdAt: time,
            duration: Duration(seconds: duration),
            subtitles: subtitles
                ? const [
                    LibrarySubtitleTrack(
                      fileName: '原文.srt',
                      languageCode: 'zh',
                      isOriginal: true,
                      origin: LibrarySubtitleOrigin.imported,
                      lineCount: 2,
                    ),
                  ]
                : const [],
            clips: subtitles
                ? const [
                    LibraryClip(
                      start: Duration(seconds: 12),
                      end: Duration(seconds: 15),
                      label: '日落前',
                    ),
                  ]
                : const [],
          ),
        );
        if (cover != null) await File('$sampleDir/$cover').copy('$dir/$cover');
        if (subtitles) {
          await File('$dir/原文.srt').writeAsString(
            '1\n00:00:01,000 --> 00:00:04,000\n港口起雾了。\n\n2\n00:00:11,000 --> 00:00:16,000\n灯塔亮起来了。\n',
          );
        }
        if (elapsed > 0) {
          history[dir] = WatchEntry(
            playedAt: time.microsecondsSinceEpoch,
            position: Duration(seconds: elapsed),
            duration: Duration(seconds: duration),
            favorite: favorite,
          );
        }
      }

      await add(
        'sea',
        '海上灯塔',
        original.path,
        96,
        elapsed: 12,
        favorite: true,
        subtitles: true,
      );
      await add('lost', '远山来信', '${root.path}/外接盘/远山.mp4', 96, elapsed: 30);
      await add('rain', '雨夜独白', audio, 83, elapsed: 2);
      await add('road', longTitle, short, 13);
      settings.history = jsonEncode(history);
      final controller = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      addTearDown(controller.shutdown);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final boundary = GlobalKey();
      String? selected;
      final search = find.byKey(const Key('wallSearchField'));
      Future<void> wait(bool Function() ready, String label) async {
        final clock = Stopwatch()..start();
        do {
          await tester.pump(const Duration(milliseconds: 80));
          if (clock.elapsed.inSeconds > 14) {
            await _captureLibrary(tester, boundary, 'library-timeout');
            fail(
              '$label 超时 · ${video.filePath} · ${video.actualPosition} · 播放 ${video.playing} · ${video.errorText}',
            );
          }
        } while (!ready());
        debugPrint('$label · ${video.actualPosition}');
      }

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable().first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> shot(String name) => _captureLibrary(tester, boundary, name);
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
                pickFile: () async => selected,
                subtitleCache: cache,
                autosaveStore: FileProjectAutosaveStore(rootDirectory: session),
              ),
            ),
          ),
        );
        await wait(() => find.text('海上灯塔').evaluate().isNotEmpty, '加载混合片库');
      }

      await mount();
      await shot('library-grid');
      await tap(find.byTooltip(RegExp('^列表视图')));
      await shot('library-list');
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      await shot('library-recent');
      await _navigate(tester, '继续观看', VimpoNavSection.resume);
      await shot('library-resume');
      Finder key(String name) => find.byKey(Key(name));
      Future<void> keyPress(
        LogicalKeyboardKey logical,
        PhysicalKeyboardKey physical, {
        bool command = false,
      }) async {
        if (command) {
          await tester.sendKeyDownEvent(
            LogicalKeyboardKey.metaLeft,
            physicalKey: PhysicalKeyboardKey.metaLeft,
          );
        }
        await tester.sendKeyEvent(logical, physicalKey: physical);
        if (command) {
          await tester.sendKeyUpEvent(
            LogicalKeyboardKey.metaLeft,
            physicalKey: PhysicalKeyboardKey.metaLeft,
          );
        }
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> pause() async {
        if (video.playing) {
          await keyPress(LogicalKeyboardKey.space, PhysicalKeyboardKey.space);
        }
        await wait(
          () => !video.playing && key('playerBackButton').evaluate().isNotEmpty,
          '播放器已暂停',
        );
      }

      Future<void> back() async {
        await tap(key('playerBackButton'));
        await wait(() => search.evaluate().isNotEmpty, '回到片库');
      }

      expect(find.text('剩余 1 分 21 秒'), findsOneWidget);
      expect(find.textContaining('已听 00:02'), findsOneWidget);
      expect(find.byKey(const ValueKey('recognize-lost')), findsNothing);
      await keyPress(
        LogicalKeyboardKey.keyF,
        PhysicalKeyboardKey.keyF,
        command: true,
      );
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.enterText(search, '无匹配');
      await tester.pump();
      await shot('library-empty');
      expect(find.textContaining('未找到'), findsOneWidget);
      await tap(find.text('清除筛选'));
      await tap(key('wallMissingOnly'));
      expect(find.text('海上灯塔'), findsNothing);
      await tap(find.text('远山来信'));
      await wait(() => key('mediaRecovery').evaluate().isNotEmpty, '失效项打开找回窗口');
      await shot('library-missing');
      await tap(key('relinkRetry'));
      expect(find.textContaining('仍无法读取'), findsOneWidget);
      selected = short;
      await tap(key('relinkChoose'));
      await wait(
        () => find.textContaining('时长不符').evaluate().isNotEmpty,
        '旧条目拒绝片长不符的文件',
      );
      await tap(key('relinkCancel'));
      await tap(key('wallMissingOnly'));
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      await tap(find.byKey(const ValueKey('favorite-sea')));
      expect(find.text('海上灯塔'), findsNothing);
      await tap(find.text('撤销'));
      expect(find.text('海上灯塔'), findsOneWidget);
      expect((await settings.loadWatchHistory())[movieDir]!.favorite, isTrue);
      await _navigate(tester, '本地影片', VimpoNavSection.localImport);
      await keyPress(
        LogicalKeyboardKey.digit2,
        PhysicalKeyboardKey.digit2,
        command: true,
      );
      expect(find.byTooltip(RegExp('^封面视图')), findsOneWidget);
      expect(find.text(longTitle), findsOneWidget);
      Future<void> fileCommand(String name) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'vsasr/file_menu',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('command', name),
          ),
          (_) {},
        );
        await tester.pump(const Duration(milliseconds: 200));
      }

      await fileCommand('file.find');
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.enterText(search, '岸边.mp4');
      await tester.pump();
      expect(find.text(longTitle), findsOneWidget);
      expect(find.text('远山来信'), findsNothing);
      await shot('library-filename');
      await fileCommand('file.grid');
      expect(find.byTooltip(RegExp('^列表视图')), findsOneWidget);
      await fileCommand('file.list');
      expect(find.byTooltip(RegExp('^封面视图')), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, '岸边.mp4');
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(find.text(longTitle), findsOneWidget);
      debugPrint('窗口命令切换封面和列表，保留搜索词与输入焦点');
      await tap(find.byTooltip('清除搜索'));
      await keyPress(
        LogicalKeyboardKey.digit1,
        PhysicalKeyboardKey.digit1,
        command: true,
      );
      expect(find.byTooltip(RegExp('^列表视图')), findsOneWidget);
      await _navigate(tester, '继续观看', VimpoNavSection.resume);
      await tap(find.byKey(const ValueKey('resume-sea')));
      await wait(
        () =>
            video.playing &&
            video.filePath == original.path &&
            video.actualPosition.inSeconds >= 11,
        '从第 12 秒继续播放',
      );
      await pause();
      expect(controller.result!.segments.last.text, '灯塔亮起来了。');
      await tap(key('cinemaPlaylist'));
      await wait(() => key('playlistRow1').evaluate().isNotEmpty, '续播队列跳过失效项');
      expect(key('playlistRow2'), findsNothing);
      expect(
        find.descendant(of: key('playlistRow1'), matching: find.text('雨夜独白')),
        findsOneWidget,
      );
      await shot('library-queue');
      await tap(key('playlistRow1'));
      await wait(
        () => video.playing && video.filePath == audio,
        '从影片切换到 83 秒音频',
      );
      await pause();
      await back();
      expect(
        tester.widget<VimpoSidebar>(find.byType(VimpoSidebar)).currentSection,
        VimpoNavSection.resume,
      );
      final before = (await settings.loadWatchHistory())[movieDir]!;
      final first = await original.rename('${root.path}/改名后的灯塔.mp4');
      await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
      await wait(
        () => find.byKey(const ValueKey('relink-sea')).evaluate().isNotEmpty,
        '移走原片后卡片标记失效',
      );
      final info = File('$movieDir/item.json');
      final raw = await info.readAsString();
      await tester.tap(find.text('海上灯塔'), buttons: kSecondaryMouseButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 380));
      expect(find.text('重新定位'), findsWidgets);
      await tap(find.text('查看字幕'));
      await wait(() => find.text('灯塔亮起来了。').evaluate().isNotEmpty, '离线阅读原片文稿');
      expect(video.filePath, audio);
      expect(video.playing, isFalse);
      await shot('library-offline');
      await tap(find.text('返回'));
      selected = null;
      await tap(key('relinkChoose'));
      expect(await info.readAsString(), raw);
      final folder = await root.createTemp('other-');
      final bytes = await first.readAsBytes();
      bytes[bytes.length ~/ 2] ^= 1;
      final wrong = await File('${folder.path}/海上灯塔.mp4').writeAsBytes(bytes);
      expect(await wrong.length(), await first.length());
      selected = wrong.path;
      await tap(key('relinkChoose'));
      await wait(
        () => find.textContaining('内容与原片不符').evaluate().isNotEmpty,
        '拒绝同名、等长但内容不同的副本',
      );
      await shot('library-rejected');
      expect(await info.readAsString(), raw);
      await wrong.copy(original.path);
      await tap(key('relinkRetry'));
      await wait(
        () => find.textContaining('内容与原片不符').evaluate().isNotEmpty,
        '原位置出现同名错误副本，重试拒绝误绑',
      );
      expect(await info.readAsString(), raw);
      selected = first.path;
      await tap(key('relinkChoose'));
      await wait(() => key('relinkConfirm').evaluate().isNotEmpty, '定位须明确确认');
      await shot('library-confirm');
      await tap(key('relinkCancel'));
      expect(await info.readAsString(), raw);
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
      await wait(
        () => find.byKey(const ValueKey('relink-sea')).evaluate().isNotEmpty,
        '切换分类后仍拦截原位置的错误副本',
      );
      await tap(find.byKey(const ValueKey('relink-sea')));
      await wait(() => key('relinkConfirm').evaluate().isNotEmpty, '重新选中改名文件');
      await tap(key('relinkConfirm'));
      await wait(() => key('mediaRecovery').evaluate().isEmpty, '沿用原条目更新位置');
      final relinked = await store.readItemAt(movieDir);
      expect(relinked!.linkedVideo, first.path);
      expect(relinked.title, '海上灯塔');
      expect(relinked.clips.single.label, '日落前');
      expect(relinked.subtitles.single.fileName, '原文.srt');
      expect(
        (await settings.loadWatchHistory())[movieDir]!.position,
        before.position,
      );
      expect((await settings.loadWatchHistory())[movieDir]!.favorite, isTrue);
      await shot('library-relinked');
      await tap(find.text('海上灯塔'));
      await wait(
        () =>
            video.filePath == first.path &&
            video.playing &&
            (video.actualPosition - before.position).inMilliseconds.abs() <
                1500,
        '新路径续播位置和字幕恢复',
      );
      await pause();
      expect(controller.result!.segments.last.text, '灯塔亮起来了。');
      expect(find.textContaining('已重新定位到'), findsNothing);
      await shot('library-player');
      await back();
      await tap(find.text('远山来信'));
      await wait(() => key('relinkRetry').evaluate().isNotEmpty, '失效项等待外接卷');
      final mountFolder = await Directory('${root.path}/外接盘').create();
      await first.copy('${mountFolder.path}/远山.mp4');
      await tap(key('relinkRetry'));
      await wait(
        () => find.byKey(const ValueKey('relink-lost')).evaluate().isEmpty,
        '重试发现原路径已恢复',
      );
      await tap(find.text('远山来信'));
      await wait(
        () => video.playing && video.actualPosition.inSeconds >= 29,
        '原路径恢复后从 30 秒续播',
      );
      await pause();
      // 选中播放后才拔掉下一项，手动切换沿原可见方向继续。
      final parked = await File(audio).rename('${root.path}/暂时移出.wav');
      await keyPress(
        LogicalKeyboardKey.arrowRight,
        PhysicalKeyboardKey.arrowRight,
        command: true,
      );
      await wait(
        () => video.filePath == short && video.playing,
        '播放途中移走下一项，跳到后继短片',
      );
      await wait(
        () => find.text('已跳过 1 个失效文件').evaluate().isNotEmpty,
        '播放区单次提示失效项',
      );
      expect(find.byType(SnackBar), findsNothing);
      await shot('library-skipped-notice');
      await pause();
      await tap(key('cinemaPlaylist'));
      await wait(() => key('playlistRow2').evaluate().isNotEmpty, '剩余三项仍按原顺序');
      expect(key('playlistRow3'), findsNothing);
      for (final (i, title) in ['海上灯塔', '远山来信', longTitle].indexed) {
        expect(
          find.descendant(of: key('playlistRow$i'), matching: find.text(title)),
          findsOneWidget,
        );
      }
      await shot('library-skip');
      await parked.rename(audio);
      await back();

      // 未入库的本地播放记录以原文件路径为键，重新定位时迁移缓存和本地标记。
      final local = await File(audio).copy('${root.path}/临时收听.wav');
      final scope = localSubtitleCacheScope(controller.config);
      await cache.write(
        local.path,
        const TranscriptionResult(
          segments: [Segment(index: 0, text: '耳边的雨声', start: 3, end: 10)],
          duration: 83,
          language: 'zh',
        ),
        configurationScope: scope,
      );
      await settings.appendDirectClip(
        local.path,
        const LibraryClip(
          start: Duration(seconds: 3),
          end: Duration(seconds: 4),
          label: '本机标记',
        ),
      );
      selected = local.path;
      await tap(key('libraryPlayLocal'));
      await wait(
        () =>
            video.filePath == local.path &&
            video.playing &&
            controller.result?.length == 1,
        '未入库音频加载本机字幕',
      );
      await pause();
      await video.seek(const Duration(seconds: 8));
      await wait(
        () => !video.seeking && video.actualPosition.inSeconds >= 7,
        '保存直接播放的进度',
      );
      await back();
      final directNew = await local.rename('${root.path}/雨落时分.wav');
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      final recover = find.byKey(ValueKey('relink-${local.path}'));
      await wait(() => recover.evaluate().isNotEmpty, '直接打开的音频也能找回');
      final occupied = await directNew.copy('${root.path}/已保存其他字幕.wav');
      await cache.write(
        occupied.path,
        const TranscriptionResult(
          segments: [Segment(index: 0, text: '另一份文稿', start: 3, end: 10)],
          duration: 83,
        ),
        configurationScope: scope,
      );
      selected = occupied.path;
      await tap(recover);
      await wait(
        () => key('relinkConfirm').evaluate().isNotEmpty,
        '检查已有独立缓存的位置',
      );
      await tap(key('relinkConfirm'));
      await wait(
        () => find.textContaining('已有其他字幕缓存').evaluate().isNotEmpty,
        '字幕缓存冲突时保留原记录，不写入片段',
      );
      expect(await settings.loadDirectClips(occupied.path), isEmpty);
      expect((await settings.loadWatchHistory())[local.path], isNotNull);
      expect(
        (await cache.read(
          occupied.path,
          configurationScope: scope,
        ))!.segments.single.text,
        '另一份文稿',
      );
      selected = directNew.path;
      await tap(key('relinkChoose'));
      await wait(
        () => key('relinkConfirm').evaluate().isNotEmpty,
        '确认迁移直接打开的播放记录',
      );
      await tap(key('relinkConfirm'));
      await wait(
        () => find.text('雨落时分.wav').evaluate().isNotEmpty,
        '改名后历史仅保留新位置',
      );
      final saved = await settings.loadWatchHistory();
      expect(saved[local.path], isNull);
      expect(
        saved[directNew.path]!.position.inSeconds,
        greaterThanOrEqualTo(7),
      );
      expect(
        (await settings.loadDirectClips(directNew.path)).single.label,
        '本机标记',
      );
      expect(
        (await cache.read(
          directNew.path,
          configurationScope: scope,
        ))!.segments.single.text,
        '耳边的雨声',
      );
      await tap(find.text('雨落时分.wav'));
      await wait(
        () =>
            video.filePath == directNew.path &&
            video.playing &&
            video.actualPosition.inSeconds >= 7 &&
            controller.result?.segments.firstOrNull?.text == '耳边的雨声',
        '未入库文件恢复缓存字幕、标记和续播',
      );
      await pause();
      await shot('library-audio-return');
      await back();

      // 整个资料库不可用时保留本机播放记录，重新连接后再显示库内条目。
      final detached = await Directory(settings.library)
          .rename('${root.path}/离线.vlib');
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      final retry = key('wallReconnectLibrary');
      await wait(() => retry.evaluate().isNotEmpty, '整个影视库离线时提示连接磁盘');
      expect(find.text('海上灯塔'), findsNothing);
      await tap(retry);
      await wait(
        () => find.textContaining('仍无法连接').evaluate().isNotEmpty,
        '重试不在原路径创建空库',
      );
      expect(await Directory(settings.library).exists(), isFalse);
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      expect(find.text('雨落时分.wav'), findsOneWidget);
      await shot('library-disconnected');
      await detached.rename(settings.library);
      await tap(retry);
      await wait(
        () =>
            retry.evaluate().isEmpty && find.text('海上灯塔').evaluate().isNotEmpty,
        '重新连接原影视库和观看记录',
      );
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      expect(find.text('海上灯塔'), findsOneWidget);
      await keyPress(
        LogicalKeyboardKey.keyF,
        PhysicalKeyboardKey.keyF,
        command: true,
      );
      await tester.enterText(search, '改名后的灯塔');
      await tester.pump(const Duration(milliseconds: 200));
      await tap(find.text('海上灯塔'));
      await wait(
        () => video.filePath == first.path && video.playing,
        '按改名后文件名搜索，打开原收藏',
      );
      await pause();
      await back();
      expect(tester.widget<TextField>(search).controller!.text, '改名后的灯塔');
      expect(
        tester.widget<VimpoSidebar>(find.byType(VimpoSidebar)).currentSection,
        VimpoNavSection.favorites,
      );
      await shot('library-search-return');

      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('启动页直接打开、本地续播、隐藏文件名与网址串流隔离', (tester) async {
    var selectedFile = path;
    final root = await Directory.systemTemp.createTemp('library-open-');
    addTearDown(() => root.delete(recursive: true));
    final settings = _Settings('${root.path}/我的影视库.vlib');
    await const MediaLibraryStore().create(settings.library);
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    final controller = TranscribeController(
      models: ModelManager(root: root.path),
      offlineMode: true,
    );
    addTearDown(controller.shutdown);
    final boundary = GlobalKey();

    Future<void> wait(bool Function() ready, String label) async {
      final timer = Stopwatch()..start();
      while (!ready()) {
        if (timer.elapsed.inSeconds > 14) {
          fail('等待$label超时，${video.position} ${video.errorText}');
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      debugPrint('$label · ${video.actualPosition}');
    }

    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(item.hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: playerTheme,
          home: HomePage(
            controller: controller,
            video: video,
            settings: settings,
            pickFile: () async => selectedFile,
            subtitleCache: VideoSubtitleCache(rootDirectory: root),
            autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
          ),
        ),
      ),
    );
    final local = find.byKey(const Key('playerQuickOpenLocal'));
    final back = find.byKey(const Key('playerBackButton'));
    final openUrl = find.byKey(const Key('playerQuickOpenStream'));
    await wait(() => local.hitTestable().evaluate().isNotEmpty, '打开文件入口');
    await _captureLibrary(tester, boundary, 'welcome');
    await tap(local);
    await wait(() => video.playing && video.duration.inSeconds > 20, '无模型直接播放');
    await video.seek(const Duration(seconds: 9));
    await wait(
      () => !video.seeking && video.actualPosition.inSeconds >= 9,
      '定位到 9 秒',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await wait(
      () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
      '暂停',
    );
    await video.seek(const Duration(seconds: 18));
    await wait(
      () =>
          !video.seeking &&
          (WatchEntry.decode(settings.history)[path]?.position.inSeconds ??
                  0) >=
              18,
      '暂停后定位至 18 秒，返回前已写入观看记录',
    );
    expect(video.playing, isFalse);
    await tap(back);
    await wait(
      () => find.byKey(const Key('continueLatest')).evaluate().isNotEmpty,
      '未入库的本地文件可续播',
    );
    expect(find.text(path!.split('/').last), findsNothing);
    final thumbnail = find.byKey(ValueKey('direct-thumbnail-$path'));
    expect(thumbnail, findsNothing);
    expect(find.text('直接播放 · 1 条记录'), findsOneWidget);
    expect(find.textContaining('剩余'), findsWidgets);
    await _captureLibrary(tester, boundary, 'recent-start');
    await tap(find.byTooltip('显示文件名'));
    expect(find.text(path.split('/').last), findsOneWidget);
    expect(thumbnail, findsNothing);
    await tap(find.byTooltip('隐藏文件名'));
    final saved = (await settings.loadWatchHistory())[path]!;
    expect(saved.resumable && saved.direct, isTrue);
    await tap(find.byKey(const Key('continueLatest')));
    await wait(
      () =>
          video.playing &&
          !video.seeking &&
          (video.actualPosition - saved.position).inMilliseconds.abs() < 1200,
      '从首页恢复进度',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await wait(
      () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
      '续播后暂停',
    );
    await tap(back);
    await tap(find.byKey(const Key('showAllRecent')));
    expect(find.text(path.split('/').last), findsOneWidget);
    if (Platform.isMacOS) {
      bool hasFrame() {
        final frames = find.descendant(
          of: thumbnail,
          matching: find.byType(RawImage),
        );
        return frames.evaluate().isNotEmpty &&
            tester.widget<RawImage>(frames).image != null;
      }

      await wait(hasFrame, '最近播放列表读取本地缩略图');
      final first = tester.widget<Image>(thumbnail).image;
      await _captureLibrary(tester, boundary, 'direct-list');
      await tap(find.byTooltip(RegExp('^封面视图')));
      await wait(hasFrame, '网格复用列表画面');
      expect(tester.widget<Image>(thumbnail).image, same(first));
      await _captureLibrary(tester, boundary, 'direct-grid');
      await tap(find.byTooltip(RegExp('^列表视图')));
      await _navigate(tester, '继续观看', VimpoNavSection.resume);
      await wait(hasFrame, '继续观看复用同一画面');
      expect(tester.widget<Image>(thumbnail).image, same(first));

      await _navigate(tester, '设置', VimpoNavSection.settings);
      await tester.binding.setSurfaceSize(const Size(415, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pump(const Duration(milliseconds: 350));
      final setting = find.byKey(const Key('showDirectThumbnails'));
      final libraryName = find.byKey(const Key('currentLibraryName'));
      await tester.pump(const Duration(milliseconds: 200));
      await _captureLibrary(tester, boundary, 'direct-settings');
      expect(tester.widget<Text>(libraryName).data, '我的影视库');
      expect(libraryName.hitTestable(), findsOneWidget);
      expect(find.text('切换…').hitTestable(), findsOneWidget);
      expect(setting.hitTestable(), findsOneWidget);
      await tap(setting);
      expect(settings.showDirectThumbnails, isFalse);
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      expect(thumbnail, findsNothing);
      expect(find.text(path.split('/').last), findsOneWidget);
      await _captureLibrary(tester, boundary, 'direct-hidden');
      await _navigate(tester, '设置', VimpoNavSection.settings);
      await tap(setting);
      expect(settings.showDirectThumbnails, isTrue);
      await tester.binding.setSurfaceSize(null);
      await tester.pump(const Duration(milliseconds: 300));
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
      await wait(hasFrame, '重新打开预览后重新取帧');
      expect(tester.widget<Image>(thumbnail).image, isNot(same(first)));
      expect((await settings.loadWatchHistory())[path]!.resumable, isTrue);
    }
    await _captureLibrary(tester, boundary, 'recent-single');
    await tap(find.byTooltip('加入收藏'));
    if (Platform.isMacOS) {
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      await wait(() => thumbnail.evaluate().isNotEmpty, '收藏复用直开画面');
      await _captureLibrary(tester, boundary, 'direct-favorite');
      await _navigate(tester, '最近播放', VimpoNavSection.recent);
    }
    await tap(find.byTooltip('更多操作'));
    await tap(find.text('移除播放记录'));
    expect((await settings.loadWatchHistory())[path]!.favorite, isTrue);
    expect((await settings.loadWatchHistory())[path]!.playedAt, 0);
    expect(await File(path).exists(), isTrue);
    await tap(find.text('撤销'));
    expect((await settings.loadWatchHistory())[path]!.resumable, isTrue);
    debugPrint('移除与撤销未更改源文件和收藏');
    await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
    final previous = settings.history;

    // 只在本机回环地址提供指定的测试片源，不依赖外部服务或用户凭据。
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final media = File(path);
    final size = await media.length();
    var requests = 0;
    // 可选 60 秒 HLS 点播样片。只允许清单与编号的 MPEG-TS 分片。
    final hls = Platform.environment['VSASR_HLS_DIR'];
    var available = false;
    var rejected = 0;
    final segments = <String>{};
    final live = Stopwatch();
    var refreshes = 0;
    server.listen((request) async {
      final res = request.response;
      try {
        final parts = request.uri.pathSegments;
        final name = parts.length == 1 ? parts.single : '';
        final manifest = name == 'index.m3u8';
        if (hls != null &&
            (manifest || RegExp(r'^seg[0-9]+\.ts$').hasMatch(name))) {
          if (!available) {
            rejected++;
            res.statusCode = HttpStatus.notFound;
          } else if (manifest && request.uri.queryParameters['live'] == '1') {
            // 每两秒滚动一个分片，不发 ENDLIST，验证播放器会持续刷新清单。
            if (!live.isRunning) live.start();
            refreshes++;
            final first = (live.elapsed.inSeconds ~/ 2).clamp(0, 26);
            res.headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            );
            res.write(
              [
                '#EXTM3U',
                '#EXT-X-VERSION:3',
                '#EXT-X-TARGETDURATION:2',
                '#EXT-X-MEDIA-SEQUENCE:$first',
                for (var i = first; i < first + 4; i++) ...[
                  '#EXTINF:2.0,',
                  'seg${i.toString().padLeft(3, '0')}.ts',
                ],
                '',
              ].join('\n'),
            );
          } else {
            final file = File('$hls/$name');
            if (!manifest) segments.add(name);
            res.headers.contentType = manifest
                ? ContentType('application', 'vnd.apple.mpegurl')
                : ContentType('video', 'mp2t');
            res.contentLength = await file.length();
            if (request.method != 'HEAD') await res.addStream(file.openRead());
          }
        } else if (request.uri.path != '/sample.mp4') {
          res.statusCode = HttpStatus.notFound;
        } else {
          requests++;
          res.headers.contentType = ContentType('video', 'mp4');
          res.headers.set('Accept-Ranges', 'bytes');
          final range = request.headers.value('range');
          final start =
              int.tryParse(range?.split('=').last.split('-').first ?? '') ?? 0;
          if (start >= size || start < 0) {
            res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          } else {
            if (range != null) {
              res.statusCode = HttpStatus.partialContent;
              res.headers.set(
                'Content-Range',
                'bytes $start-${size - 1}/$size',
              );
            }
            res.contentLength = size - start;
            if (request.method != 'HEAD') {
              await res.addStream(media.openRead(start));
            }
          }
        }
        await res.close();
      } on SocketException {
        // 播放器跳转或关闭时可以提前结束当前请求。
      }
    });
    await tap(openUrl);
    final input = find.byKey(const Key('videoStreamUrl'));
    await tester.enterText(input, 'https:///clip.mp4');
    await tap(find.text('播放'));
    expect(find.text('请检查网址中的主机名和端口'), findsOneWidget);
    expect(requests, 0);
    final url = 'http://127.0.0.1:${server.port}/sample.mp4?part=1';
    await tap(find.byKey(const Key('clearStreamUrl')));
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tap(input);
    await tester.enterText(input, '  $url  ');
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.widget<TextField>(input).controller!.text.trim(), url);
    expect(find.text('请检查网址中的主机名和端口'), findsNothing);
    await _captureLibrary(tester, boundary, 'open-url');
    await tap(find.text('播放'));
    await wait(
      () =>
          video.isRemote &&
          video.playing &&
          video.actualPosition.inMilliseconds > 300,
      '本机 HTTP 直链实际播放',
    );
    expect(requests, greaterThan(0));
    expect(video.filePath, url);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await wait(
      () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
      '串流暂停',
    );
    await tap(back);
    await wait(() => local.evaluate().isNotEmpty, '从网址返回影视库');
    expect(settings.history, previous);
    expect(await scanVimpoLibrary(settings.library), isEmpty);
    debugPrint('直接播放未入库，网址未写入本机观看记录');

    if (hls != null) {
      final address =
          'http://127.0.0.1:${server.port}/index.m3u8?token=test-only';
      await tap(openUrl);
      await tester.enterText(input, address);
      await tap(find.text('播放'));
      await wait(() => rejected > 0, 'HLS 清单返回 404');
      await wait(
        () => find.byKey(const Key('videoErrorState')).evaluate().isNotEmpty,
        '串流失败显示恢复操作',
      );
      expect(video.errorText, isNot(contains('test-only')));
      expect(find.textContaining('test-only'), findsNothing);
      expect(settings.history, previous);
      await _captureLibrary(tester, boundary, 'network-error');
      available = true;
      final timer = Stopwatch()..start();
      await tap(find.byKey(const Key('retryNetworkPlayback')));
      await wait(
        () =>
            video.isRemote &&
            video.playing &&
            video.actualPosition.inMilliseconds > 300,
        '重试同一地址并开始 HLS 播放',
      );
      debugPrint('HLS 点击重试至播放超过 300 ms · ${timer.elapsedMilliseconds} ms');
      expect(video.errorText, isNull);
      expect(video.filePath, address);
      await video.seek(const Duration(seconds: 32));
      await wait(
        () => !video.seeking && video.actualPosition.inSeconds >= 32,
        'HLS 跨分片定位',
      );
      expect(segments.length, greaterThan(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await wait(() => !video.playing, 'HLS 暂停');
      expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
      await tap(find.text('工作室'));
      final timeline = tester.widget<StudioTimeline>(
        find.byType(StudioTimeline),
      );
      expect(timeline.mediaPath, isNull);
      expect(timeline.onSaveClip, isNull);
      expect(find.byKey(const Key('studioSaveClip')), findsNothing);
      await tap(find.byKey(const Key('timelineMarkIn')));
      await video.seek(const Duration(seconds: 34));
      await wait(
        () => !video.seeking && video.actualPosition.inSeconds == 34,
        '串流选区定位',
      );
      await tap(find.byKey(const Key('timelineMarkOut')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(
        () => video.playing && video.actualPosition.inSeconds == 32,
        '串流临时预览',
      );
      await wait(
        () => !video.playing && video.actualPosition.inSeconds == 34,
        '串流临时预览停止',
      );
      await _captureLibrary(tester, boundary, 'network-studio');
      await tap(find.text('影院'));
      await tap(back);
      await wait(() => local.evaluate().isNotEmpty, '从 HLS 返回影视库');
      expect(settings.history, previous);

      segments.clear();
      await tap(openUrl);
      await tester.enterText(input, '$address&live=1');
      await tap(find.text('播放'));
      await wait(
        () => video.playing && video.actualPosition.inMilliseconds > 300,
        '直播开始播放',
      );
      final firstPosition = video.actualPosition;
      await wait(
        () =>
            refreshes > 1 &&
            segments.contains('seg004.ts') &&
            video.actualPosition - firstPosition >= const Duration(seconds: 6),
        'HLS 直播更新清单并连续播放',
      );
      debugPrint('HLS 直播 · $refreshes 次清单请求 · ${segments.length} 个分片');
      expect(video.errorText, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await wait(
        () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
        '直播暂停',
      );
      await tap(back);
      await wait(() => local.evaluate().isNotEmpty, '直播返回影视库');
      expect(settings.history, previous);
      await tap(local);
      await wait(
        () =>
            video.filePath == path &&
            video.playing &&
            video.actualPosition.inSeconds >= 18,
        '串流返回后从原有位置继续本地播放',
      );
      expect(video.errorText, isNull);
      expect(await scanVimpoLibrary(settings.library), isEmpty);

      // 同样的 404 发生在本地音频的附加画面时，不能让可用的音频停摆。
      final audio = Platform.environment['VSASR_AUDIO'];
      if (audio != null) {
        await video.pause();
        await wait(() => !video.playing, '暂停本地视频');
        await tap(back);
        selectedFile = audio;
        await tap(local);
        await wait(
          () =>
              video.filePath == audio &&
              video.playing &&
              video.duration.inSeconds > 10,
          '打开本地音频',
        );
        await video.seek(const Duration(seconds: 8));
        await wait(
          () => !video.seeking && video.actualPosition.inSeconds >= 8,
          '音频定位',
        );
        available = false;
        final previousRejections = rejected;
        await video.usePictureOverride(address);
        await wait(() => rejected > previousRejections, '音频联机画面返回 404');
        await wait(
          () =>
              !video.usingPictureOverride &&
              video.playing &&
              video.actualPosition.inSeconds >= 9,
          '画面失败后原位恢复本地音频',
        );
        expect(video.errorText, isNull);
        await video.pause();
        await wait(
          () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
          '暂停恢复的音频',
        );
        expect(video.restoredLocalAudio, isTrue);
        await _captureLibrary(tester, boundary, 'audio-fallback');
        await tap(back);
        final saved = (await settings.loadWatchHistory())[audio]!;
        expect(saved.position.inSeconds, greaterThanOrEqualTo(9));
        expect(
          (saved.position - video.actualPosition).abs().inMilliseconds,
          lessThan(500),
        );
        debugPrint('音频回退后影视库记录 · ${saved.position}');
        expect(settings.history, isNot(contains('test-only')));
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: path == null);

  // 可选本地样片。至少 30 秒、24 fps，含音轨。只编辑临时副本。
  final studioSample = Platform.environment['VSASR_STUDIO_VIDEO'];
  if (studioSample != null) {
    testWidgets('工作室精剪 · 直接打开、逐帧、回放和跨页面重载', (tester) async {
      // 竖片会自动调整窗口比例。分隔线手势需要左右并排的工作区。
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final root = await Directory.systemTemp.createTemp('studio-trim-');
      addTearDown(() => root.delete(recursive: true));
      final path = (await File(studioSample).copy('${root.path}/剪辑样片.mp4'))
          .path;
      final settings = _Settings('${root.path}/测试.vlib');
      await const MediaLibraryStore().create(settings.library);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final controller = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      addTearDown(controller.shutdown);
      final boundary = GlobalKey();
      Finder key(String name) => find.byKey(Key(name));
      bool visible(Finder target) => target.hitTestable().evaluate().isNotEmpty;
      StudioTimeline timeline() => tester.widget(find.byType(StudioTimeline));
      bool at(double seconds) =>
          !video.seeking &&
          (video.actualPosition.inMicroseconds / 1e6 - seconds).abs() < .02;
      Future<void> wait(bool Function() done, String label) async {
        final timeout = Stopwatch()..start();
        while (!done()) {
          if (timeout.elapsed.inSeconds > 12) {
            fail(
              '等待$label超时，${video.position} / ${video.actualPosition} ${video.errorText}',
            );
          }
          await tester
              .pump(const Duration(milliseconds: 60))
              .timeout(
                const Duration(seconds: 5),
                onTimeout: () => fail(
                  '等待$label时渲染超时，${video.actualPosition} '
                  'playing=${video.playing} seeking=${video.seeking}',
                ),
              );
        }
        debugPrint('$label · ${video.actualPosition}');
      }

      // 播放器的进度事件不依赖下一次窗口重绘。先核对真实落点，再检查界面。
      Future<void> waitMedia(bool Function() done, String label) async {
        final timer = Stopwatch()..start();
        while (!done()) {
          if (timer.elapsed.inSeconds > 10) {
            fail(
              '等待$label超时，${video.actualPosition} playing=${video.playing} '
              'seeking=${video.seeking} completed=${video.completed}',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        debugPrint('$label · ${video.actualPosition}');
        await tester.pump().timeout(const Duration(seconds: 10));
      }

      Future<void> tap(Finder target) async {
        await tester.tap(target.hitTestable());
        await tester
            .pump(const Duration(milliseconds: 120))
            .timeout(const Duration(seconds: 10));
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump(const Duration(milliseconds: 80));
      }

      Future<void> enter() async {
        final local = key('playerQuickOpenLocal');
        await wait(() => visible(local), '直接打开入口');
        await tap(local);
        await wait(
          () => video.playing && video.duration.inSeconds >= 30,
          '正常播放',
        );
        await video.pause();
        await wait(() => !video.playing && visible(find.text('工作室')), '暂停');
        await tap(find.text('工作室'));
        await wait(
          () => visible(key('studioRuler')) && video.frameRate != null,
          '工作室帧率就绪',
        );
        expect(video.frameRate, closeTo(24, .01));
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              controller: controller,
              video: video,
              settings: settings,
              pickFile: () async => path,
              subtitleCache: VideoSubtitleCache(rootDirectory: root),
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
            ),
          ),
        ),
      );
      await enter();
      final monitor = key('studioMonitor');
      final ruler = key('studioRuler');
      final before = tester.getSize(monitor);
      final width = tester.getSize(ruler).width;
      expect(width, tester.getSize(find.byType(HomePage)).width);
      await tester.drag(key('studioSidebarResize'), const Offset(-90, 0));
      await tester.pump();
      await tester.drag(key('studioTimelineResize'), const Offset(0, -50));
      await tester.pump();
      expect(tester.getSize(monitor).width, lessThan(before.width));
      expect(tester.getSize(monitor).height, lessThan(before.height));
      expect(tester.getSize(ruler).width, width);
      await wait(
        () =>
            key('studioWindowFrames').evaluate().isNotEmpty &&
            key('studioWindowWaveform').evaluate().isNotEmpty,
        '通栏缩略图、音轨波形和分隔线联动',
      );
      await video.seek(const Duration(seconds: 12));
      await wait(() => at(12), '第 288 帧');
      await press(LogicalKeyboardKey.bracketRight);
      await wait(() => at(289 / 24), '下一帧');
      await press(LogicalKeyboardKey.bracketLeft);
      await wait(() => at(12), '上一帧');
      final rect = tester.getRect(ruler);
      final anchor = rect.topLeft + Offset(width * .4, 10);
      final pinch = await tester.startGesture(
        anchor,
        kind: ui.PointerDeviceKind.trackpad,
      );
      await pinch.panZoomUpdate(anchor, scale: 1.5);
      await tester.pump();
      await pinch.panZoomUpdate(anchor, scale: 2);
      await pinch.panZoomEnd();
      await tester.pump();
      expect(find.text('15 s'), findsOneWidget);
      final strip = tester.widget<FrameTimeline>(find.byType(FrameTimeline));
      expect(strip.visibleStart, const Duration(seconds: 6));
      expect(strip.visibleDuration, const Duration(seconds: 15));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final select = await tester.startGesture(
        anchor,
        kind: ui.PointerDeviceKind.mouse,
      );
      await select.moveBy(Offset(2 * width / 15, 0));
      await select.up();
      await select.removePointer();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await wait(() => at(14), '触控板以第 12 秒为锚点，拖选至第 14 秒');
      expect(timeline().inPoint, 12);
      expect(timeline().outPoint, 14);
      await press(LogicalKeyboardKey.keyZ);
      expect(find.text('2.5 s'), findsOneWidget);
      await wait(
        () =>
            key('studioWindowFrames').evaluate().isNotEmpty &&
            key('studioWindowWaveform').evaluate().isNotEmpty,
        '放大到选区后重建局部音画',
      );
      await _captureLibrary(tester, boundary, 'trim-selection');
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(
        tester.getCenter(find.byType(FrameTimeline)) + Offset(width / 30, 0),
      );
      await wait(
        () => key('studioPreciseFrame').evaluate().isNotEmpty,
        '悬停定位第 314 帧',
      );
      expect(find.text('00:13.083'), findsOneWidget);
      await _captureLibrary(tester, boundary, 'trim-frame');
      expect(at(14), isTrue, reason: '悬停不移动播放头');
      await mouse.moveTo(Offset.zero);
      await mouse.removePointer();
      await tester.pump();
      expect(key('studioHoverFrame'), findsNothing);
      await press(LogicalKeyboardKey.enter);
      await wait(() => video.playing && !video.seeking, '回车预览');
      await press(LogicalKeyboardKey.escape);
      await wait(
        () => !video.playing && !timeline().playingSelection,
        'Esc 停止且保留选区',
      );
      expect(timeline().inPoint, 12);
      expect(timeline().outPoint, 14);
      await tap(key('studioLoopSelection'));
      await waitMedia(
        () => video.playing && video.actualPosition.inSeconds == 13,
        '循环推进',
      );
      await waitMedia(
        () => video.playing && video.actualPosition.inSeconds == 12,
        '选区循环返回入点',
      );
      await tap(key('studioPreviewSelection'));
      await waitMedia(() => !video.playing && at(14), '单次预览在出点暂停');
      await tap(key('studioSaveClip'));
      await wait(
        () => video.playing && timeline().clips.length == 1,
        '直接播放写入成功后回放',
      );
      await waitMedia(() => !video.playing && at(14), '保存片段回放至出点');
      final original = (await settings.loadDirectClips(path)).single;
      expect(original.start.inMilliseconds, 12000);
      expect(original.end.inMilliseconds, 14000);
      expect(timeline().inPoint, isNull);
      await _captureLibrary(tester, boundary, 'trim-saved');
      await tester.tapAt(Offset(rect.center.dx, rect.bottom - 12));
      await wait(
        () => video.playing && video.actualPosition.inSeconds == 12,
        '点击已存片段轨回放',
      );
      await tap(key('studioPreviewSelection'));
      await wait(() => !video.playing, '停止片段回放');
      await tap(key('studioReplayLast'));
      await wait(() => video.playing, '快捷回放上个片段');
      await tap(find.text('影院'));
      await waitMedia(() => !video.playing && at(14), '切回影院仍按出点停止');
      await tap(key('playerBackButton'));
      await enter();
      await tap(find.text('精彩片段'));
      await wait(() => visible(key('clipRestore0')), '重新打开后恢复片段');
      await tap(key('clipRestore0'));
      await wait(() => at(12) && !video.playing, '重载到选区并暂停在入点');
      expect(timeline().outPoint, 14);
      final restoredFrames = find.descendant(
        of: key('studioWindowFrames'),
        matching: find.byType(RawImage),
      );
      await wait(
        () => tester
            .widgetList<RawImage>(restoredFrames)
            .any((frame) => frame.image != null),
        '重载选区的缩略图已绘制',
      );
      await _captureLibrary(tester, boundary, 'trim-restored');
      await tap(find.byTooltip('跳到出点'));
      await wait(() => at(14), '跳到出点');
      await press(LogicalKeyboardKey.bracketLeft);
      await wait(() => at(14 - 1 / 24), '向前收短一帧');
      await press(LogicalKeyboardKey.keyO);
      await tap(key('studioSaveClip'));
      await wait(
        () => video.playing && timeline().clips.length == 2,
        '保留原片段并另存',
      );
      await waitMedia(() => !video.playing && at(14 - 1 / 24), '新片段准确停在前一帧');
      final saved = await settings.loadDirectClips(path);
      expect(saved.first.end, original.end);
      expect(saved.last.end.inMilliseconds, closeTo(13958, 1));
      expect(await scanVimpoLibrary(settings.library), isEmpty);
      await _captureLibrary(tester, boundary, 'trim-versions');
      await tap(key('clipRestore0'));
      await wait(() => at(12), '重新载入原版');
      await press(LogicalKeyboardKey.bracketRight);
      await wait(() => at(289 / 24), '前进一步后重定出点');
      await press(LogicalKeyboardKey.keyO);
      await press(LogicalKeyboardKey.keyZ);
      expect(find.text('500 ms'), findsOneWidget);
      await tap(find.byTooltip('跳到入点'));
      await wait(() => at(12), '单帧选区起点');
      // 先移到不在选区内的出点，确保回车确实执行了单帧定位。
      await tap(find.byTooltip('跳到出点'));
      await wait(() => at(289 / 24), '单帧选区出点');
      await press(LogicalKeyboardKey.enter);
      await wait(
        () => !video.playing && !timeline().playingSelection && at(12),
        '单帧预览定格在唯一入选的第 288 帧',
      );
      expect(timeline().inPoint, 12);
      expect(timeline().outPoint, closeTo(289 / 24, .000001));
      await tap(find.byTooltip('显示全片'));
      final full = tester.getRect(ruler);
      final end = video.duration.inMicroseconds / 1e6;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final tail = await tester.startGesture(
        full.topRight + Offset(-1.6 * full.width / end, 10),
      );
      await tail.moveTo(full.topRight + const Offset(-.1, 10));
      await tail.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(timeline().outPoint, closeTo(end, .001));
      await wait(() => !video.seeking, '选区出点位于片尾');
      await press(LogicalKeyboardKey.keyB);
      await waitMedia(
        () =>
            video.playing &&
            !video.seeking &&
            video.actualPosition.inMilliseconds >
                video.duration.inMilliseconds - 700,
        '片尾循环接近末帧',
      );
      await waitMedia(
        () =>
            video.playing &&
            !video.seeking &&
            video.actualPosition.inMilliseconds <
                video.duration.inMilliseconds - 1000,
        '到达媒体末尾后继续选区循环',
      );
      await waitMedia(
        () =>
            video.playing &&
            !video.seeking &&
            video.actualPosition.inMilliseconds >
                video.duration.inMilliseconds - 900,
        '循环回跳后持续播放',
      );
      await press(LogicalKeyboardKey.escape);
      await wait(() => !video.playing && !timeline().loopSelection, '停止片尾循环');
      await press(LogicalKeyboardKey.enter);
      await waitMedia(() => video.playing && !video.seeking, '退出循环后再次预览');
      await waitMedia(
        () =>
            !video.playing &&
            !video.seeking &&
            (video.actualPosition - video.duration).abs() <
                const Duration(milliseconds: 50),
        '片尾单次预览停在末帧',
      );
      expect(timeline().playingSelection, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('片库收藏、播放、进度保存、重建片库、续播与取消收藏', (tester) async {
    // 该用例还验证工作室缩略图轨道。紧凑布局会主动收起此轨道。
    if (Platform.environment['VSASR_REVIEW'] != null) {
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final root = await Directory.systemTemp.createTemp('library-play-');
    addTearDown(() => root.delete(recursive: true));
    writeFakeModel(root.path);
    final settings = _Settings('${root.path}/我的影视库.vlib');
    const store = MediaLibraryStore();
    await store.create(settings.library);
    await store.saveItemAt(
      '${settings.library}/Sample [sample01]',
      LibraryItem(id: 'sample01', title: '湖畔暮光', linkedVideo: path!),
    );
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
              autosaveStore: FileProjectAutosaveStore(rootDirectory: session),
            ),
          ),
        ),
      );
      await until(() => find.text('湖畔暮光').evaluate().isNotEmpty, '临时片库加载');
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
    }

    final review = Platform.environment['VSASR_REVIEW'];
    Future<void> reviewPage(String name, {String? output, double scale = 1}) async {
      final capture = output ?? (review == null ? null : '$review/$name.png');
      if (capture == null) return;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final layer =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await layer.toImage(pixelRatio: scale);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(capture).writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
    }

    await mount();
    await reviewPage('wall');
    await tap(find.byTooltip('加入收藏'));
    await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
    expect(find.text('湖畔暮光'), findsOneWidget);
    await tap(find.byTooltip(RegExp('^列表视图')));
    await reviewPage('favorites');
    await tap(find.text('湖畔暮光'));
    await until(() => video.duration.inSeconds > 20, '从收藏列表打开');
    final favorite = find.byKey(const Key('playerFavorite'));
    await tap(favorite);
    await until(() => video.playing, '点击收藏影片直接播放');
    final unfavorited = (await settings.loadWatchHistory()).values.single;
    expect(unfavorited.favorite, isFalse);
    expect(unfavorited.playedAt, greaterThan(0));
    await tap(favorite);
    expect((await settings.loadWatchHistory()).values.single.favorite, isTrue);
    if (!video.playing) await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => video.playing, '开始播放');
    await video.seek(const Duration(seconds: 15));
    await until(
      () => !video.seeking && video.actualPosition.inSeconds >= 15,
      '定位',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => !video.playing, '暂停进入工作室');
    await tester.pump(const Duration(milliseconds: 1200));
    await reviewPage('cinema');
    expect(find.text('文稿'), findsNothing);
    final stage = find.byKey(const Key('cinemaStage'));
    final viewport = tester.getRect(stage);
    await tap(find.byKey(const Key('cinemaSettings')));
    await reviewPage('quick');
    expect(tester.getRect(stage), viewport);
    await tap(find.text('16:9'));
    await tap(find.text('90°'));
    expect(
      tester
          .widget<RotatedBox>(find.byKey(const Key('videoRotation')))
          .quarterTurns,
      1,
    );
    await tap(find.text('0°'));
    await tap(find.text('原始'));
    await tap(find.text('音频'));
    await reviewPage('audio-panel');
    await tap(find.text('字幕'));
    await reviewPage('captions');
    await tap(find.text('识别模型…'));
    await until(() => find.text('模型管理').evaluate().isNotEmpty, '播放器打开模型管理');
    await reviewPage('models');
    await tap(find.text('完成'));
    expect(tester.getRect(stage), viewport);
    expect(video.playing, isFalse);
    expect(video.actualPosition.inMilliseconds, closeTo(15000, 150));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    await tap(find.byKey(const Key('cinemaPlaylist')));
    await reviewPage('playlist');
    expect(find.byKey(const ValueKey('playlistRow0')), findsOneWidget);
    await tester.tapAt(viewport.topLeft + const Offset(90, 150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    expect(video.playing, isFalse);
    await tap(find.byKey(const Key('cinemaEndTime')));
    expect(video.actualPosition.inSeconds, 15);
    final left = formatVideoDuration(
      video.duration - const Duration(seconds: 15),
    );
    expect(find.text('−$left'), findsOneWidget);
    debugPrint('剩余时码 · 总长 ${video.duration} · 已播 00:15 · 剩余 −$left');
    await tap(find.byKey(const Key('cinemaEndTime')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await until(
      () => !video.seeking && video.position.inSeconds == 10,
      '打开跳转前先退 5 秒',
    );
    await tap(find.byKey(const Key('cinemaCurrentTime')));
    final input = find.byKey(const Key('playerJumpInput'));
    await tester.enterText(input, '12。5');
    await tap(find.text('跳转'));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 12500).abs() < 50,
      '中文输入法小数秒跳转',
    );
    await tap(find.byKey(const Key('cinemaCurrentTime')));
    await tester.enterText(input, '00:15.000');
    await tap(find.text('跳转'));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 15000).abs() < 100,
      '按时间码跳转',
    );
    if (review != null) {
      controller.applyEditedResult(
        const TranscriptionResult(
          duration: 60,
          segments: [
            Segment(
              index: 0,
              text: 'We took the last ferry.',
              translation: '我们搭上了最后一班渡轮。',
              start: 0,
              end: 4,
            ),
            Segment(
              index: 1,
              text: 'The lake was quiet.',
              translation: '湖面很安静。',
              start: 4,
              end: 8,
            ),
            Segment(
              index: 2,
              text: 'Do you see the shore?',
              translation: '你看见对岸了吗？',
              start: 8,
              end: 12,
            ),
            Segment(
              index: 3,
              text: 'The last light lingers on the lake.',
              translation: '最后一抹晚霞还映在湖面上。',
              start: 12,
              end: 18,
            ),
            Segment(
              index: 4,
              text: 'Listen to the oars.',
              translation: '听，是划桨的声音。',
              start: 18,
              end: 22,
            ),
            Segment(
              index: 5,
              text: 'Night falls slowly here.',
              translation: '这里的夜晚来得很慢。',
              start: 22,
              end: 26,
            ),
            Segment(
              index: 6,
              text: 'A bell rings in the distance.',
              translation: '远处传来一阵钟声。',
              start: 26,
              end: 30,
            ),
            Segment(
              index: 7,
              text: 'We should head back.',
              translation: '我们也该回去了。',
              start: 30,
              end: 34,
            ),
          ],
        ),
      );
      await until(
        () => find.byKey(const Key('playerSubtitleText')).evaluate().isNotEmpty,
        '双语字幕渲染',
      );
      await tester.pump(const Duration(milliseconds: 1500));
      await reviewPage('bilingual');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      final reader = find.byKey(const Key('cinemaPanelPosition'));
      await until(
        () => find
            .byKey(const ValueKey('transcriptRow3'))
            .hitTestable()
            .evaluate()
            .isNotEmpty,
        '浮动文稿定位当前句，台词可点击',
      );
      // 等原生滚动指示条收起，保留可复查的阅读状态。
      await tester.pump(const Duration(milliseconds: 1100));
      await reviewPage('transcript', scale: 2);
      final selected = find.byKey(const ValueKey('transcriptRow2'));
      final before = tester.getRect(selected);
      final pointer = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(before.center);
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.getRect(selected), before);
      expect(find.byKey(const Key('sentenceLoop2')).hitTestable(), findsOneWidget);
      await tap(find.byKey(const Key('sentenceActions2')));
      expect(find.byKey(const Key('copySentence2')).hitTestable(), findsOneWidget);
      await reviewPage('sentence-actions', scale: 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 350));
      await pointer.removePointer();
      expect(find.byKey(const Key('cinemaPanel')), findsOneWidget);
      final width = tester.getSize(reader).width;
      await tester.drag(
        find.byKey(const Key('readerResize')),
        const Offset(-68, 0),
      );
      await tester.pump(const Duration(milliseconds: 320));
      expect(tester.getSize(reader).width, greaterThan(width + 30));
      expect(tester.getRect(stage), viewport);
      await tap(find.byKey(const Key('readerTiming')));
      await reviewPage('timing', scale: 2);
      expect(
        find.byKey(const ValueKey('subtitleOffset1000')).hitTestable(),
        findsOneWidget,
      );
      await tap(find.byKey(const Key('readerActions')));
      expect(
        find.byKey(const Key('copyTranscript')).hitTestable(),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('cinemaPanel')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 250));
    }
    controller.applyEditedResult(
      const TranscriptionResult(
        duration: 60,
        segments: [
          Segment(index: 0, text: '开始剪辑', start: 9, end: 12),
          Segment(index: 1, text: '拖动字幕边缘', start: 13, end: 16),
          Segment(index: 2, text: '预览选区', start: 17, end: 20),
          Segment(index: 3, text: '返回影院', start: 21, end: 24),
        ],
      ),
    );
    await tap(find.text('工作室'));
    final ruler = find.byKey(const Key('studioRuler'));
    final rect = tester.getRect(ruler);
    await tester.dragFrom(
      rect.topLeft + Offset(rect.width * 16 / 30, 44),
      Offset(rect.width * .5 / 30, 0),
    );
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 16500).abs() < 200,
      '字幕边缘微调',
    );
    expect(controller.result!.segments[1].end, closeTo(16.5, .01));
    await tap(find.byTooltip('撤销时间修改'));
    expect(controller.result!.segments[1].end, 16);
    await tap(find.byTooltip('重做时间修改'));
    expect(controller.result!.segments[1].end, closeTo(16.5, .01));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pump();
    expect(controller.result!.segments[1].end, 16);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(controller.result!.segments[1].end, closeTo(16.5, .01));
    debugPrint('时间轴按钮与 ⌘Z、⇧⌘Z 可撤销重做字幕边缘调整');
    await tester.tapAt(rect.topLeft + Offset(rect.width * .4, 10));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 12000).abs() < 200,
      '刻度定位',
    );
    await tap(find.byKey(const Key('timelineMarkIn')));
    final before = video.position;
    await tap(find.byTooltip('下一帧 (])'));
    await until(() => !video.seeking && video.actualPosition > before, '向前逐帧');
    expect((video.position - before).inMilliseconds, lessThan(200));
    await tap(find.byTooltip('上一帧 ([)'));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition - before).inMilliseconds.abs() < 100,
      '向后逐帧',
    );
    await tester.dragFrom(
      rect.topLeft + Offset(rect.width * .45, 10),
      Offset(rect.width * .15, 0),
    );
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 18000).abs() < 200,
      '拖动至出点',
    );
    await tap(find.byKey(const Key('timelineMarkOut')));
    await tester.dragFrom(
      rect.bottomLeft + Offset(rect.width * .6, -12),
      Offset(rect.width / 30, 0),
    );
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 19000).abs() < 200,
      '微调出点',
    );
    await tap(find.byTooltip('放大时间轴 (+)'));
    if (review != null && studioSample != null) {
      await until(
        () => find.byKey(const Key('studioWindowFrames')).evaluate().isNotEmpty,
        '缩放后重建片库影片缩略图',
      );
    }
    await reviewPage(
      'studio',
      output: Platform.environment['VSASR_STUDIO_PREVIEW'],
    );
    if (review != null) {
      final strip = find.byType(FrameTimeline);
      await until(() => strip.evaluate().isNotEmpty, '工作室缩略图加载');
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(strip));
      if (studioSample != null) {
        await until(
          () =>
              find.byKey(const Key('studioPreciseFrame')).evaluate().isNotEmpty,
          '片库悬停原帧到达',
        );
      }
      await reviewPage('hover');
      final preview = find.byKey(const Key('studioHoverFrame'));
      expect(
        tester.getBottomLeft(preview).dy,
        lessThan(tester.getTopLeft(strip).dy),
      );
      expect(video.actualPosition.inMilliseconds, closeTo(19000, 200));
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(preview, findsNothing);
      await mouse.removePointer();
      await tap(find.text('字幕样式'));
      await reviewPage('style');
      await tap(find.text('精彩片段'));
      await reviewPage('clips');
      await tap(find.text('文稿'));
    }
    await tap(find.byTooltip('跳到入点'));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 12000).abs() < 200,
      '回到入点',
    );
    await tap(find.byKey(const Key('studioSaveClip')));
    await until(
      () => video.playing && video.actualPosition.inMilliseconds >= 12000,
      '保存后快速回放',
    );
    await video.pause();
    await video.seek(const Duration(seconds: 12));
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 12000).abs() < 200,
      '回放后回到入点',
    );
    final item = await store.readItemAt(
      '${settings.library}/Sample [sample01]',
    );
    expect(item!.clips.single.start.inMilliseconds, closeTo(12000, 200));
    expect(item.clips.single.end.inMilliseconds, closeTo(19000, 200));
    await tap(find.text('影院'));
    expect(video.actualPosition.inMilliseconds, closeTo(12000, 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(
      () => video.playing && video.actualPosition.inMilliseconds > 12200,
      '影院接续播放',
    );
    final back = find.byKey(const Key('playerBackButton'));
    await tap(back);
    await until(() => !video.playing, '返回暂停');
    final saved = (await settings.loadWatchHistory()).values.single;
    expect(saved.favorite, isTrue);
    expect(saved.resumable, isTrue);
    await mount();
    expect(find.byKey(const Key('continueLatest')), findsOneWidget);
    await reviewPage(
      'library',
      output: Platform.environment['VSASR_LIBRARY_PREVIEW'],
    );
    await _navigate(tester, '最近播放', VimpoNavSection.recent);
    await reviewPage('recent');
    expect(find.text('湖畔暮光'), findsOneWidget);
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    await _navigate(tester, '继续观看', VimpoNavSection.resume);
    await reviewPage('resume');
    final search = find.byKey(const Key('wallSearchField'));
    await tester.enterText(search, '湖畔');
    await tester.pump(const Duration(milliseconds: 200));
    await tap(find.text('湖畔暮光'));
    final resumeTimer = Stopwatch()..start();
    await until(
      () =>
          video.playing &&
          !video.seeking &&
          (video.actualPosition - saved.position).inMilliseconds.abs() < 1500,
      '自动续播',
    );
    expect(resumeTimer.elapsed.inSeconds, lessThan(5));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => !video.playing && back.evaluate().isNotEmpty, '暂停续播');
    await tester.pump(const Duration(milliseconds: 300));
    await tap(find.text('工作室'));
    await tap(find.text('精彩片段'));
    final restore = find.byKey(const Key('clipRestore0'));
    await until(
      () => restore.hitTestable().evaluate().isNotEmpty,
      '重建片库后找回已存片段',
    );
    await tap(restore);
    final clip = item.clips.single;
    await until(
      () =>
          !video.playing &&
          !video.seeking &&
          (video.actualPosition - clip.start).abs().inMilliseconds < 50,
      '从继续观看重载选区并暂停在原入点',
    );
    final timeline = tester.widget<StudioTimeline>(find.byType(StudioTimeline));
    expect(timeline.inPoint, clip.start.inMicroseconds / 1e6);
    expect(timeline.outPoint, clip.end.inMicroseconds / 1e6);
    await reviewPage('resume-clip');
    await tap(find.text('影院'));
    await tap(back);
    expect(
      tester.widget<VimpoSidebar>(find.byType(VimpoSidebar)).currentSection,
      VimpoNavSection.resume,
    );
    expect(tester.widget<TextField>(search).controller!.text, '湖畔');
    debugPrint('从播放器返回继续观看，搜索条件仍在');
    await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    await tap(find.byTooltip('取消收藏'));
    expect(find.text('湖畔暮光'), findsNothing);
    expect((await settings.loadWatchHistory()).values.single.favorite, isFalse);
    await _navigate(tester, '最近播放', VimpoNavSection.recent);
    expect(find.text('湖畔暮光'), findsOneWidget);
    await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
    await tap(find.text('从头播放'));
    await until(
      () =>
          video.playing &&
          !video.busy &&
          !video.seeking &&
          video.actualPosition.inSeconds < 2 &&
          back.hitTestable().evaluate().isNotEmpty,
      '从头播放',
    );
    await tap(back);
    await until(
      () =>
          !video.playing &&
          back.evaluate().isEmpty &&
          find.text('湖畔暮光').evaluate().isNotEmpty,
      '从头播放后返回片库',
    );
    if (review != null) {
      await _navigate(tester, '下载', VimpoNavSection.downloads);
      await reviewPage('downloads');
      await _navigate(tester, '设置', VimpoNavSection.settings);
      await reviewPage('settings');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: path == null);

  // 使用无字幕的长视频（至少两小时）和纯音频（至少一分钟）。
  final longPath = Platform.environment['VSASR_LONG_VIDEO'];
  final audioPath = Platform.environment['VSASR_AUDIO'];
  testWidgets('播放会话 · 旧空快照、退出收尾、跨启动续播和字幕草稿', (tester) async {
    final drafts = find.byKey(const Key('wallOpenDrafts'));
    final root = await Directory.systemTemp.createTemp('playback-recovery-');
    addTearDown(() => root.delete(recursive: true));
    final settings = _Settings('${root.path}/留影.vlib');
    final key = '${settings.library}/audio';
    const library = MediaLibraryStore();
    await library.create(settings.library);
    await library.saveItemAt(
      key,
      LibraryItem(
        id: 'audio',
        title: '雨夜独白 · 纯音频',
        linkedVideo: audioPath!,
        duration: const Duration(seconds: 83),
      ),
    );
    await settings.saveWatchHistory({
      key: const WatchEntry(
        position: Duration(seconds: 2),
        duration: Duration(seconds: 83),
        playedAt: 1,
      ),
    });
    final recovery = FileProjectAutosaveStore(rootDirectory: root);
    await recovery.beginSession();
    await const ProjectFileStore().save(
      '${root.path}/recovery/autosave.vsasr.json',
      VsasrProject(
        mediaPath: audioPath,
        config: AsrConfig(),
        result: const TranscriptionResult(duration: 83, segments: []),
      ),
    );
    final boundary = GlobalKey();
    final resume = find.byKey(const Key('continueLatest'));
    Future<void> waitFor(bool Function() predicate, String name) async {
      final timer = Stopwatch()..start();
      while (!predicate()) {
        if (timer.elapsed > const Duration(seconds: 12)) fail('等待$name超时');
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Future<VideoPlaybackController> launch() async {
      final c = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      final video = VideoPlaybackController();
      addTearDown(c.shutdown);
      addTearDown(video.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: playerTheme,
            debugShowCheckedModeBanner: false,
            home: HomePage(
              controller: c,
              settings: settings,
              video: video,
              autosaveStore: recovery,
            ),
          ),
        ),
      );
      await waitFor(() => resume.evaluate().isNotEmpty, '续播卡');
      await tester.pump(const Duration(milliseconds: 500));
      return video;
    }

    Future<void> quit() async {
      expect(
        await tester.binding.handleRequestAppExit(),
        ui.AppExitResponse.exit,
      );
      expect(await recovery.wasPreviousSessionUnclean(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      // 测试在同一个 macOS 窗口内重建会话。待旧画面和窗口尺寸更新完成后再启动。
      await tester.pumpAndSettle();
    }

    final video = await launch();
    await _captureLibrary(tester, boundary, 'session-start');
    expect(find.text('发现未保存的字幕草稿'), findsNothing);
    expect(drafts, findsNothing);
    await tester.tap(resume.hitTestable());
    await waitFor(
      () => video.actualPosition.inSeconds >= 2 && !video.seeking,
      '打开音频',
    );
    await video.pause();
    await waitFor(() => !video.playing, '暂停');
    await video.seek(const Duration(milliseconds: 18420));
    await waitFor(
      () => !video.seeking && video.actualPosition.inSeconds == 18,
      '确认进度',
    );
    // 暂停音频时后端可能报告略早的采样点。确认已到目标后按用户看到的进度落盘。
    final confirmed = video.position;
    expect(confirmed, const Duration(milliseconds: 18420));
    expect(
      (video.actualPosition - confirmed).abs(),
      lessThan(const Duration(milliseconds: 2)),
    );
    debugPrint('暂停音频 · 解码 ${video.actualPosition} · 显示 $confirmed');
    await quit();
    final saved = (await settings.loadWatchHistory())[key]!;
    expect(saved.position, confirmed);
    expect(await recovery.load(), isNull);
    debugPrint('关窗前播放器位置 $confirmed · 退出保存 ${saved.position} · 无字幕草稿');

    for (int i = 1; i <= 2; i++) {
      final next = await launch();
      expect(find.text('发现未保存的字幕草稿'), findsNothing);
      expect(find.text('有未保存的字幕草稿'), findsNothing);
      expect(drafts, findsNothing);
      await tester.tap(resume.hitTestable());
      await waitFor(
        () => !next.seeking && next.actualPosition.inSeconds >= 18,
        '第 $i 次续播',
      );
      final deviation = (next.actualPosition - confirmed).abs();
      expect(deviation, lessThanOrEqualTo(const Duration(seconds: 1)));
      debugPrint(
        '第 $i 次续播 ${next.actualPosition} · 与初始确认位置相差 ${deviation.inMilliseconds} ms',
      );
      await quit();
    }
    await recovery.beginSession();
    await recovery.save(
      VsasrProject(
        mediaPath: audioPath,
        config: AsrConfig(),
        result: const TranscriptionResult(
          duration: 83,
          segments: [Segment(text: '上次校对的内容', start: 0, end: 1)],
        ),
      ),
    );
    final recovered = await launch();
    await waitFor(() => find.text('有未保存的字幕草稿').evaluate().isNotEmpty, '字幕草稿');
    await _captureLibrary(tester, boundary, 'session-draft');
    await tester.tap(find.text('稍后'));
    await tester.pump(const Duration(milliseconds: 300));
    await _captureLibrary(tester, boundary, 'session-later');
    await tester.tap(drafts);
    await tester.pump(const Duration(milliseconds: 420));
    await tester.tap(find.text('恢复字幕草稿'));
    await waitFor(
      () =>
          recovered.filePath == audioPath &&
          recovered.actualPosition.inSeconds >= 18 &&
          !recovered.seeking,
      '恢复原媒体',
    );
    expect(recovered.playing, isFalse);
    final home = tester.widget<HomePage>(find.byType(HomePage));
    expect(home.controller.result?.text, '上次校对的内容');
    await recovered.seek(const Duration(seconds: 27));
    await waitFor(
      () => !recovered.seeking && recovered.actualPosition.inSeconds >= 26,
      '暂停时重新定位',
    );
    await quit();
    expect(
      (await settings.loadWatchHistory())[key]?.position.inMilliseconds,
      recovered.actualPosition.inMilliseconds,
    );
    await launch();
    expect(find.text('有未保存的字幕草稿'), findsNothing);
    expect(find.text('发现未保存的字幕草稿'), findsNothing);
    expect(drafts, findsOneWidget);
    await quit();
    debugPrint('稍后 → 手动取回 → 原媒体暂停 → 重启无重复恢复提示');
  }, skip: audioPath == null);

  testWidgets('跨小时定位、无字幕选区、音频波形和跨媒体状态隔离', (tester) async {
    final root = await Directory.systemTemp.createTemp('studio-media-');
    addTearDown(() => root.delete(recursive: true));
    // 模拟新设备已有影视库，但未安装识别模型且处于离线状态。
    final settings = _Settings('${root.path}/test.vlib');
    const store = MediaLibraryStore();
    await store.create(settings.library);
    final files = {
      '长视频': longPath!,
      '纯音频': audioPath!,
      '失效条目': '${root.path}/missing.mp4',
    };
    for (final entry in files.entries) {
      await store.saveItemAt(
        '${settings.library}/${entry.key}',
        LibraryItem(id: entry.key, title: entry.key, linkedVideo: entry.value),
      );
    }
    final controller = TranscribeController(
      models: ModelManager(root: root.path),
      offlineMode: true,
    );
    addTearDown(controller.shutdown);
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    Future<void> waitFor(bool Function() ready, String label) async {
      final watch = Stopwatch()..start();
      do {
        await tester.pump(const Duration(milliseconds: 80));
        if (watch.elapsed.inSeconds >= 12) {
          fail(
            '$label 超时，${video.actualPosition} / ${video.duration} ${video.errorText}',
          );
        }
      } while (!ready());
      debugPrint('$label · ${video.actualPosition}');
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    bool near(Duration target) =>
        !video.seeking &&
        (video.actualPosition - target).inMilliseconds.abs() < 400;
    final back = find.byKey(const Key('playerBackButton'));
    Future<void> tapCard(String title) async {
      final wall = find.byType(CustomScrollView);
      final card = find.descendant(of: wall, matching: find.text(title));
      await waitFor(() => wall.evaluate().isNotEmpty, '返回片库查找$title');
      if (card.hitTestable().evaluate().isEmpty) {
        final scroll = find
            .descendant(of: wall, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          card,
          140,
          scrollable: scroll,
          maxScrolls: 8,
        );
        await tester.pump(const Duration(milliseconds: 240));
      }
      await waitFor(
        () => card.hitTestable().evaluate().isNotEmpty,
        '片库显示$title',
      );
      await tap(card.hitTestable().last);
    }

    Future<void> open(String title) async {
      await tapCard(title);
      await waitFor(
        () =>
            video.filePath == files[title] &&
            video.duration > Duration.zero &&
            !video.busy &&
            back.evaluate().isNotEmpty,
        '打开$title',
      );
    }

    Future<void> start() async {
      if (!video.playing) await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await waitFor(
        () => video.playing && video.actualPosition.inMilliseconds > 200,
        '播放推进',
      );
    }

    Future<void> pause() async {
      if (video.playing) await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await waitFor(() => !video.playing && back.evaluate().isNotEmpty, '暂停');
      await tester.pump(const Duration(milliseconds: 280));
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: playerTheme,
        home: HomePage(
          controller: controller,
          video: video,
          settings: settings,
          autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
        ),
      ),
    );
    await open('长视频');
    expect(controller.modelReady, isFalse);
    expect(video.duration.inHours, greaterThanOrEqualTo(2));
    expect(find.text('文稿'), findsNothing);
    if (video.noAudio) {
      expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
      await pause();
      await tap(find.byTooltip('展开侧栏'));
      expect(find.byKey(const Key('readerRecognize')), findsNothing);
      expect(find.textContaining('影片没有音轨'), findsOneWidget);
      expect(find.text('导入字幕文件'), findsOneWidget);
      debugPrint('无音轨长视频仅提供字幕导入');
    } else {
      expect(find.text('识别字幕'), findsOneWidget);
      await tap(find.byKey(const Key('stageGenerateSubtitles')));
      final setup = find.byKey(const Key('playerModelSetup'));
      expect(setup, findsOneWidget);
      final recognize = find.byKey(const Key('setupRecognize'));
      await waitFor(
        () =>
            recognize.evaluate().isNotEmpty &&
            tester.widget<FilledButton>(recognize).onPressed != null,
        '本机模型检查结束，识别操作可用',
      );
      expect(find.text('下载并识别'), findsOneWidget);
      await tap(find.text('返回影片'));
      expect(video.filePath, files['长视频']);
      expect(video.playing, isFalse);
      await tap(find.byTooltip('展开侧栏'));
      expect(find.text('准备识别模型…'), findsOneWidget);
      await tap(find.byKey(const Key('readerRecognize')));
      expect(setup, findsOneWidget);
      expect(find.textContaining('仅使用本机模型'), findsOneWidget);
      await tap(find.text('返回影片'));
      debugPrint('有音轨长视频可从顶栏和文稿准备识别模型');
    }
    expect(controller.busy, isFalse);
    expect(video.filePath, files['长视频']);
    await tap(find.byTooltip('关闭面板 (Esc)'));
    expect(controller.result?.segments, isEmpty);
    await start();
    await pause();
    await tap(find.text('工作室'));
    final ruler = find.byKey(const Key('studioRuler'));
    await tap(find.byTooltip('显示全片'));
    final rect = tester.getRect(ruler);
    await tester.tapAt(rect.topLeft + Offset(rect.width * .75, 10));
    final target = video.duration * .75;
    await waitFor(() => near(target), '长视频全片刻度 75%');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await waitFor(() => near(target + const Duration(seconds: 5)), '跨小时快进');
    await tap(find.byKey(const Key('timelineMarkIn')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await waitFor(() => near(target + const Duration(seconds: 10)), '无字幕出点');
    await tap(find.byKey(const Key('timelineMarkOut')));
    await tap(find.byKey(const Key('studioSaveClip')));
    await waitFor(
      () => video.playing && (video.actualPosition - target).inSeconds == 5,
      '长视频保存并回放',
    );
    await pause();
    final item = await store.readItemAt('${settings.library}/长视频');
    expect(
      item!.clips.single.start.inMilliseconds,
      closeTo(target.inMilliseconds + 5000, 400),
    );
    expect(
      item.clips.single.end.inMilliseconds,
      closeTo(target.inMilliseconds + 10000, 400),
    );
    // 模拟切片前已编辑过的字幕，保留旧回调以检查延迟操作不会覆盖下一份字幕。
    StudioTimeline timeline() =>
        tester.widget<StudioTimeline>(find.byType(StudioTimeline));
    controller.applyEditedResult(
      const TranscriptionResult(
        duration: 7200,
        segments: [Segment(index: 0, text: '仅长视频', start: 5, end: 10)],
      ),
    );
    await tester.pump();
    timeline().onTimingChanged!(0, 5, 11);
    await tester.pump();
    final oldUndo = timeline().onUndo!;
    await tap(find.byTooltip('撤销时间修改'));
    final oldRedo = timeline().onRedo!;
    await tap(find.text('影院'));
    expect(video.actualPosition.inHours, target.inHours);
    final total = video.duration.toString().split('.').first;
    expect(find.text(total.padLeft(8, '0')), findsOneWidget);
    await tap(back);
    final last = (await settings.loadWatchHistory()).values.single.position;
    expect(last.inHours, target.inHours);
    final resumeButton = find.byKey(const Key('continueLatest'));
    await waitFor(() => resumeButton.evaluate().isNotEmpty, '返回影视库有续播记录');
    // 返回时保留的是上一次滚动位置，最上方的续播推荐可能已在屏幕外。
    if (resumeButton.hitTestable().evaluate().isEmpty) {
      await tester.ensureVisible(resumeButton);
      await tester.pump(const Duration(milliseconds: 220));
    }
    await waitFor(
      () => resumeButton.hitTestable().evaluate().isNotEmpty,
      '滚动到继续播放按钮',
    );
    await tap(resumeButton);
    await waitFor(
      () =>
          video.playing &&
          !video.seeking &&
          (video.actualPosition - last).inMilliseconds.abs() < 1200,
      '长视频续播',
    );
    await pause();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tap(find.text('纯音频'));
    await waitFor(
      () => video.filePath == audioPath && video.playing,
      '播放列表从长视频切到音频',
    );
    await pause();
    await tap(back);
    await open('纯音频');
    expect(video.isLocalAudioOnly, isTrue);
    expect(video.duration.inSeconds, greaterThanOrEqualTo(60));
    final wave = find.byKey(const Key('audioWaveformSeek'));
    await waitFor(
      () =>
          wave.evaluate().isNotEmpty &&
          tester
              .widget<AudioWaveform>(find.byType(AudioWaveform))
              .peaks
              .values
              .isNotEmpty,
      '真实音频波形',
    );
    await start();
    await pause();
    await tester.tapAt(
      tester.getTopLeft(wave) + Offset(tester.getSize(wave).width * .25, 100),
    );
    await waitFor(() => near(video.duration * .25) && !video.playing, '影院点击波形');
    await tap(find.text('工作室'));
    expect(find.byType(FrameTimeline), findsNothing);
    expect(timeline().onUndo, isNull);
    expect(timeline().onRedo, isNull);
    oldUndo();
    oldRedo();
    await tester.pump();
    expect(controller.result?.segments, isEmpty);
    await tester.dragFrom(
      tester.getTopLeft(wave) + const Offset(15, 90),
      Offset(tester.getSize(wave).width * .5 - 15, 0),
    );
    await waitFor(() => near(video.duration * .5), '工作室拖动波形');
    await tester.tapAt(
      tester.getTopLeft(ruler) + Offset(tester.getSize(ruler).width * .25, 10),
    );
    await waitFor(() => !video.seeking, '音频入点');
    final clipStart = video.position;
    await tap(find.byKey(const Key('timelineMarkIn')));
    await video.seek(clipStart + const Duration(seconds: 2));
    await waitFor(() => near(clipStart + const Duration(seconds: 2)), '音频出点');
    await tap(find.byKey(const Key('timelineMarkOut')));
    final clipEnd = Duration(
      microseconds: (timeline().outPoint! * 1000000).round(),
    );
    await tap(find.byKey(const Key('studioLoopSelection')));
    await waitFor(
      () =>
          video.playing &&
          !video.seeking &&
          (video.actualPosition - clipStart).inMilliseconds.abs() < 1000,
      '开启选区循环',
    );
    await waitFor(
      () => video.actualPosition > clipStart + const Duration(seconds: 1),
      '循环推进',
    );
    await waitFor(() => video.playing && near(clipStart), '自动回到入点');
    await tap(find.byKey(const Key('studioPreviewSelection')));
    await waitFor(
      () =>
          !video.playing &&
          !video.seeking &&
          (video.actualPosition - clipEnd).inMilliseconds.abs() < 50,
      '单次预览出点暂停',
    );
    await tap(find.byKey(const Key('studioLoopSelection')));
    expect(timeline().loopSelection, isTrue);
    await tap(find.byTooltip('清除选区'));
    expect(find.byKey(const Key('studioLoopSelection')), findsNothing);
    await pause();
    await tap(find.byKey(const Key('timelineMarkIn')));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await waitFor(() => !video.seeking, '重新标记选区');
    await tap(find.byKey(const Key('timelineMarkOut')));
    expect(timeline().loopSelection, isFalse);
    expect(video.playing, isFalse);
    await tap(back);
    await tapCard('失效条目');
    await waitFor(
      () => find.byKey(const Key('mediaRecovery')).evaluate().isNotEmpty,
      '失效文件可找回，保留刚刚播放的音频',
    );
    await tap(find.byKey(const Key('relinkCancel')));
    expect(back, findsNothing);
    expect(video.filePath, audioPath);
    expect(controller.filePath, audioPath);
    expect(video.playing, isFalse);
    expect((await settings.loadWatchHistory()).length, 2);
    // 播放记录的顺序与整库不同，未观看的失效条目不能跟进播放列表。
    await _navigate(tester, '最近播放', VimpoNavSection.recent);
    await open('长视频');
    await pause();
    await tap(find.byKey(const Key('cinemaPlaylist')));
    final firstRow = find.byKey(const ValueKey('playlistRow0'));
    expect(find.descendant(of: firstRow, matching: find.text('纯音频')), findsOneWidget);
    expect(find.byKey(const ValueKey('playlistRow1')), findsOneWidget);
    expect(find.byKey(const ValueKey('playlistRow2')), findsNothing);
    await tap(firstRow);
    await waitFor(
      () => video.filePath == audioPath && video.playing && video.isLocalAudioOnly,
      '最近播放队列按可见顺序切换，不包含失效条目',
    );
    await pause();
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: longPath == null || audioPath == null);

  // 可选的本地语音样片与 VSASR_MODEL_DIR，测试全程禁用模型下载。
  final speech = Platform.environment['VSASR_PLAYER_SPEECH_SAMPLE'];
  if (speech != null) {
    testWidgets('封面识别不中断浏览，切换分类后字幕写回原影片', (tester) async {
      final root = await Directory.systemTemp.createTemp('library-cover-');
      addTearDown(() => root.delete(recursive: true));
      final settings = _Settings('${root.path}/我的影视库.vlib');
      const store = MediaLibraryStore();
      await store.create(settings.library);
      final samples = [
        ('中文访谈', audioPath, 75),
        ('湖畔暮光', path, 60),
        ('雾中的山谷', Platform.environment['VSASR_PORTRAIT_VIDEO'], 45),
        ('极地之蓝', Platform.environment['VSASR_SHORT_VIDEO'], 5),
        ('漫长的夜晚', longPath, 7450),
        ('离线语音样片', speech, 0),
      ];
      for (final (i, (title, file, seconds)) in samples.indexed) {
        if (file == null) continue;
        final dir = '${settings.library}/clip$i';
        await store.saveItemAt(
          dir,
          LibraryItem(
            id: 'clip$i',
            title: title,
            linkedVideo: file,
            duration: Duration(seconds: seconds),
            createdAt: DateTime.now().subtract(Duration(days: i)),
          ),
        );
        if (file.endsWith('.mp4')) {
          await const FfmpegCoverExtractor().extractCover(
            videoPath: file,
            outputDirectory: dir,
            seekTo: const Duration(seconds: 1),
          );
        }
      }
      final controller = TranscribeController(offlineMode: true);
      addTearDown(controller.shutdown);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final boundary = GlobalKey();
      Future<void> waitFor(bool Function() ready, String description) async {
        final watch = Stopwatch()..start();
        while (!ready()) {
          if (watch.elapsed.inSeconds > 60) {
            fail('等待$description超时，${controller.errorText}');
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        debugPrint(description);
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              settings: settings,
              controller: controller,
              video: video,
              subtitleCache: VideoSubtitleCache(rootDirectory: root),
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
            ),
          ),
        ),
      );
      final title = find.text('中文访谈');
      await waitFor(
        () =>
            title.hitTestable().evaluate().isNotEmpty && controller.modelReady,
        '封面与本地识别模型已就绪',
      );
      final mouse = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      final cover = find.byKey(ValueKey('${settings.library}/clip0'));
      await mouse.moveTo(tester.getCenter(cover));
      await tester.pump();
      final start = find.byKey(const ValueKey('recognize-clip0'));
      await waitFor(
        () => start.hitTestable().evaluate().isNotEmpty,
        '悬停可直接从封面识别字幕',
      );
      final unplayed = tester.widget<MediaLibraryCard>(cover);
      expect(unplayed.item.awaitingRecognition, isFalse);
      expect(unplayed.onRecognize, isNotNull);
      await _captureLibrary(tester, boundary, 'gallery');
      await tester.tap(start);
      await tester.pump();
      await waitFor(
        () => find.textContaining('识别中 ').evaluate().isNotEmpty,
        '封面按已识别音频时长显示进度',
      );
      await _captureLibrary(tester, boundary, 'recognition');
      await _navigate(tester, '我的收藏', VimpoNavSection.favorites);
      await _navigate(tester, '全部影片', VimpoNavSection.allVideos);
      await waitFor(
        () => find.text('原文字幕').evaluate().isNotEmpty,
        '切换分类后识别仍完成并刷新字幕标识',
      );
      final dir = '${settings.library}/clip0';
      final track = (await store.readItemAt(dir))!.originalTrack!;
      expect(track.origin, LibrarySubtitleOrigin.recognized);
      expect(track.lineCount, greaterThan(0));
      expect(
        await File('$dir/${track.fileName}').readAsString(),
        contains('-->'),
      );
      expect(
        (await store.readItemAt('${settings.library}/clip5'))!.originalTrack,
        isNull,
      );
      expect(settings.history, isNull);
      expect(video.filePath, isNull);
      debugPrint('未打开播放器或写入历史，原条目生成 ${track.lineCount} 条字幕');
      await mouse.moveTo(tester.getCenter(cover));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('play-clip0')));
      await waitFor(
        () => video.playing && controller.result?.segments.isNotEmpty == true,
        '点击已识别的封面进入播放器，加载原文字幕',
      );
      expect(video.filePath, audioPath);
      expect(controller.result!.length, track.lineCount);
      await tester.pumpWidget(const SizedBox.shrink());
    }, skip: audioPath == null);

    testWidgets('本地模型从影院识别、字幕落库并重新加载', (tester) async {
      final root = await Directory.systemTemp.createTemp('library-speech-');
      addTearDown(() => root.delete(recursive: true));
      final settings = _Settings('${root.path}/test.vlib');
      final itemDirectory = '${settings.library}/speech';
      final cache = VideoSubtitleCache(rootDirectory: root);
      const store = MediaLibraryStore();
      await store.create(settings.library);
      await store.saveItemAt(
        itemDirectory,
        LibraryItem(id: 'speech', title: '离线语音样片', linkedVideo: speech),
      );
      final controller = TranscribeController(offlineMode: true);
      addTearDown(controller.shutdown);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      Future<void> waitFor(bool Function() ready, String action) async {
        final watch = Stopwatch()..start();
        while (!ready()) {
          final error = find.textContaining('识别失败');
          if (error.evaluate().isNotEmpty) {
            fail(tester.widget<Text>(error.first).data ?? '识别失败');
          }
          if (watch.elapsed.inSeconds > 90) {
            fail(
              '等待$action超时，${controller.statusText} ${controller.errorText} ${video.errorText}',
            );
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        debugPrint(action);
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: playerTheme,
          home: HomePage(
            controller: controller,
            video: video,
            subtitleCache: cache,
            settings: settings,
            autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
          ),
        ),
      );
      final title = find.text('离线语音样片');
      final generate = find.byKey(const Key('stageGenerateSubtitles'));
      final back = find.byKey(const Key('playerBackButton'));
      await waitFor(
        () =>
            title.hitTestable().evaluate().isNotEmpty && controller.modelReady,
        '本地模型与片库就绪',
      );
      await tester.tap(title.hitTestable().first);
      await waitFor(
        () =>
            generate.hitTestable().evaluate().isNotEmpty &&
            video.duration > Duration.zero,
        '播放器打开无字幕样片',
      );
      await tester.tap(generate);
      await tester.pump();
      await waitFor(
        () => controller.result?.segments.isNotEmpty == true,
        '离线模型已生成字幕',
      );
      final first = controller.result!.segments.first;
      expect(first.text.trim(), isNotEmpty);
      final cached = await cache.read(
        speech,
        configurationScope: localSubtitleCacheScope(controller.config),
      );
      expect(cached?.text, controller.result!.text);
      final saved = await store.readItemAt(itemDirectory);
      final track = saved!.originalTrack!;
      expect(track.origin, LibrarySubtitleOrigin.recognized);
      expect(track.lineCount, controller.result!.length);
      final file = File('$itemDirectory/${track.fileName}');
      expect(await file.readAsString(), contains(first.text.trim()));
      debugPrint('SRT 已写入，共 ${track.lineCount} 段');
      // 识别期间持续播放时，顶部控制条会自动收起。
      if (video.playing) await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await waitFor(
        () => !video.playing && back.hitTestable().evaluate().isNotEmpty,
        '识别完成后暂停并显示返回按钮',
      );
      await tester.tap(back);
      await waitFor(
        () =>
            title.hitTestable().evaluate().isNotEmpty &&
            back.evaluate().isEmpty,
        '返回临时片库',
      );
      controller.clearResult();
      await tester.tap(title.hitTestable().first);
      await waitFor(
        () =>
            back.evaluate().isNotEmpty &&
            controller.result?.segments.isNotEmpty == true,
        '重新打开并载入识别结果',
      );
      expect(controller.result!.segments.first.text, first.text);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await waitFor(
        () => find
            .byKey(const ValueKey('transcriptRow0'))
            .hitTestable()
            .evaluate()
            .isNotEmpty,
        '识别字幕在文稿中可点击',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
