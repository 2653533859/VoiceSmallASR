import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

class _QueueSettings extends AppSettingsRepository {
  _QueueSettings(this.library);
  final String library;
  bool enabled = false;
  @override
  Future<String> loadLibraryPath() async => library;
  @override
  Future<Map<String, WatchEntry>> loadWatchHistory() async => {};
  @override
  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) async {}
  @override
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      const VideoViewingSettings();
  @override
  Future<bool> loadQueueAutoplay() async => enabled;
  @override
  Future<void> saveQueueAutoplay(bool value) async => enabled = value;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final env = Platform.environment;
  final path = env['VSASR_LOCAL_VIDEO'];
  final audio = env['VSASR_AUDIO'];
  final short = env['VSASR_SHORT_VIDEO'];
  final tall = env['VSASR_PORTRAIT_VIDEO'];
  const window = MethodChannel('vsasr/player_window');

  testWidgets(
    'macOS 队列编辑、自然结束、画中画、置顶与音频迷你播放器',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('queue-window-');
      addTearDown(() => root.delete(recursive: true));
      var selectedFile = path;
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final controller = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      addTearDown(controller.shutdown);
      final prefs = _QueueSettings('${root.path}/queue.vlib');
      await const MediaLibraryStore().create(prefs.library);
      final boundary = GlobalKey();
      final player = find.byType(VimpoPlayerView);
      VimpoPlayerView view() => tester.widget<VimpoPlayerView>(player);
      Finder key(String id) => find.byKey(ValueKey(id));
      List<String> order() =>
          view().playlist.map((item) => item.mediaPath).toList();
      Future<Map> state() async =>
          (await window.invokeMapMethod('windowState'))!;
      Future<void> wait(bool Function() ready, String label) async {
        final watch = Stopwatch()..start();
        while (!ready()) {
          if (watch.elapsed.inSeconds > 12) {
            fail(
              '等待$label超时 · ${video.actualPosition} · ${video.errorText} · ${await state()}',
            );
          }
          await tester.pump(const Duration(milliseconds: 100));
        }
        debugPrint('$label · ${video.actualPosition}');
      }

      Future<void> tap(String id) async {
        final target = key(id).hitTestable();
        expect(target, findsOneWidget, reason: id);
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360));
      }

      // 默认严格要求原生画中画。系统服务恢复时间不固定，超时专项仅允许
      // 经过完整等待才出现的备用窗口，并核对真实状态与用户看到的按钮。
      Future<bool> checkPicture(String action, {bool? previousNative}) async {
        final elapsed = Stopwatch()..start();
        if (previousNative == null) await tap('cinemaPicture');
        await wait(
          () => key('pictureReturn').hitTestable().evaluate().isNotEmpty,
          action,
        );
        final actual = await state();
        final native = actual['picture'] as bool;
        final name = native ? '画中画' : '视频小窗';
        debugPrint('$action · $name · ${elapsed.elapsedMilliseconds} ms');
        expect(actual['floatingPicture'], !native);
        expect(find.byTooltip('退出$name (⇧⌘P)'), findsWidgets);
        if (previousNative != null) {
          expect(native, previousNative);
        } else if (!native) {
          expect(env['VSASR_TEST_PIP_FALLBACK'], '1', reason: '未激活原生画中画');
          expect(elapsed.elapsedMilliseconds, greaterThanOrEqualTo(5000));
        }
        return native;
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
      }

      Future<void> capture(String name) async {
        if (env['VSASR_REVIEW'] == null) return;
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await layer.toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await File('${env['VSASR_REVIEW']}/$name.png')
            .writeAsBytes(data!.buffer.asUint8List());
      }

      Future<void> expectPlaying(String file) async {
        await wait(
          () =>
              video.filePath == file &&
              video.playing &&
              !video.busy &&
              video.duration > Duration.zero &&
              video.actualPosition.inMilliseconds > 120,
          '开始播放 ${file.split('/').last}',
        );
      }

      Future<void> pause() async {
        await video.pause();
        await wait(() => !video.playing && !video.seeking, '暂停');
        await tester.pump(const Duration(milliseconds: 320));
      }

      await window.invokeMethod<bool>('setPinned', true);
      addTearDown(() async {
        await window.invokeMethod<void>('stopPicture');
        await window.invokeMethod<bool>('setMini', false);
        await window.invokeMethod<bool>('setPinned', false);
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: StudioTheme.getThemeData(accent: AppThemeAccent.graphite),
            home: HomePage(
              controller: controller,
              video: video,
              settings: prefs,
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
              pickFile: () async => selectedFile,
              pickImportFiles: () async => [
                path!,
                audio!,
                short!,
                tall!,
                short,
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final nowPlaying = key('sidebar-nowPlaying');
      await wait(
        () => nowPlaying.hitTestable().evaluate().isNotEmpty,
        '当前播放入口就绪',
      );
      await tester.tap(nowPlaying);
      await tester.pump();
      await tap('playerQuickOpenLocal');
      await expectPlaying(path!);
      await video.setVolume(0);
      await pause();
      await wait(
        () => key('cinemaPin').hitTestable().evaluate().isNotEmpty,
        '标题栏就绪',
      );
      await window.invokeMethod<bool>('setPinned', false);
      await tap('cinemaPin');
      expect((await state())['pinned'], isTrue);
      await tap('cinemaPin');
      expect((await state())['pinned'], isFalse);
      await tap('playerMoreMenu');
      await tap('cinemaPinPlaying');
      expect((await state())['pinMode'], 'playing');
      expect((await state())['pinned'], isFalse);
      await press(LogicalKeyboardKey.space);
      await expectPlaying(path);
      expect((await state())['pinned'], isTrue);
      await pause();
      expect((await state())['pinned'], isFalse);
      await tap('cinemaPin');
      await press(LogicalKeyboardKey.keyF);
      await wait(
        () => find.byTooltip('退出全屏 (F)').evaluate().isNotEmpty,
        '进入全屏',
      );
      expect((await state())['pinned'], isFalse);
      await press(LogicalKeyboardKey.escape);
      await wait(
        () => key('cinemaPin').hitTestable().evaluate().isNotEmpty,
        '退出全屏',
      );
      expect((await state())['pinned'], isTrue);
      debugPrint('暂停、播放与全屏正确恢复置顶策略');
      await checkPicture('首次激活');
      expect((await state())['pinned'], isFalse);
      expect(key('pictureReturn'), findsOneWidget);
      await capture('picture-return');
      final start = video.actualPosition;
      await press(LogicalKeyboardKey.space);
      await wait(
        () => video.actualPosition > start + const Duration(milliseconds: 600),
        '画中画播放推进',
      );
      await pause();
      await tap('pictureReturn');
      await wait(
        () => find.byTooltip('进入画中画 (⇧⌘P)').evaluate().isNotEmpty,
        '画中画返回播放器',
      );
      expect((await state())['picture'], isFalse);
      expect((await state())['floatingPicture'], isFalse);
      expect((await state())['pinned'], isTrue);

      final before = video.actualPosition;
      await press(LogicalKeyboardKey.keyP);
      await tap('playlistAppend');
      expect(order(), [path, audio, short, tall]);
      expect(view().queueAutoplay, isFalse);
      final handle = key('playlistDrag2');
      final drag = await tester.startGesture(
        tester.getCenter(handle),
        kind: ui.PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 80));
      for (int i = 0; i < 7; i++) {
        await drag.moveBy(const Offset(0, -8));
        await tester.pump(const Duration(milliseconds: 36));
      }
      await tester.pump(const Duration(milliseconds: 260));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(order(), [path, short, audio, tall]);
      await tap('playlistRemove3');
      expect(order(), [path, short, audio]);
      view().onAppendFiles!([audio!, tall!, tall]);
      await tester.pump();
      expect(order(), [path, short, audio, tall]);
      await tap('playlistRemove3');
      expect(video.actualPosition, before);
      expect(video.playing, isFalse);
      final subtitle = File('${root.path}/原片.srt');
      await subtitle.writeAsString(
        '1\n00:00:00,000 --> 00:00:55,000\n远处就是灯塔。\n',
      );
      view().onAppendFiles!([subtitle.path]);
      await wait(() => controller.result?.length == 1, '载入原片外挂字幕');
      await tap('playlistAutoplay');
      expect(prefs.enabled, isTrue);
      if (env['VSASR_REVIEW'] != null) {
        await tester.pump(const Duration(seconds: 2));
        await capture('queue');
      }
      debugPrint('追加去重、拖动排序和移除均未改变播放位置');
      await tap('playlistRow1');
      await expectPlaying(short!);
      await pause();
      expect(controller.result?.isEmpty ?? true, isTrue);
      await video.seek(video.duration - const Duration(milliseconds: 950));
      await wait(() => !video.seeking, '暂停拖动到片尾');
      await tester.pump(const Duration(milliseconds: 440));
      expect(video.filePath, short);
      await checkPicture('片尾暂停时再次进入');
      await press(LogicalKeyboardKey.space);
      await expectPlaying(audio);
      await pause();
      await wait(() => key('pictureReturn').evaluate().isEmpty, '连播到音频自动收回画中画');
      expect((await state())['picture'], isFalse);
      expect((await state())['floatingPicture'], isFalse);
      expect((await state())['pinned'], isTrue);
      debugPrint('后端自然结束后按新顺序连播音频');
      // 画中画退回后，音频适配及 Flutter 的尺寸通知可能比第一帧慢。
      final untilFit = Stopwatch()..start();
      while ((await state())['audioWindow'] != true) {
        if (untilFit.elapsed.inSeconds >= 8) fail('音频窗口未适配 · ${await state()}');
        await tester.pump(const Duration(milliseconds: 100));
      }
      final normalFrame = (await state())['frame'] as List;
      await wait(() {
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        return (size.width - normalFrame[2]).abs() <= 1 &&
            (size.height - normalFrame[3]).abs() <= 1;
      }, '普通音频窗口与原生尺寸同步 · $normalFrame');
      final normalSize = tester.view.physicalSize;
      final speech = File('${root.path}/音频.srt');
      await speech.writeAsString(
        '1\n00:00:00,000 --> 00:00:10,000\n海面上亮起了灯。\n\n'
        '2\n00:00:10,000 --> 00:00:20,000\n渡轮正缓缓靠岸。\n',
      );
      view().onAppendFiles!([speech.path]);
      await wait(() => controller.result?.length == 2, '载入音频台词');
      await video.seek(const Duration(seconds: 5));
      await wait(
        () =>
            !video.seeking && key('playerSubtitlePlate').evaluate().isNotEmpty,
        '音频波形和当前台词就绪',
      );
      await tester.pump(const Duration(seconds: 2));
      final waveform = key('audioWaveformSeek');
      final plate = key('playerSubtitlePlate');
      final waveRect = tester.getRect(waveform);
      expect(waveRect.overlaps(tester.getRect(plate)), isFalse);
      expect(waveRect.overlaps(tester.getRect(key('cinemaTitleBar'))), isFalse);
      expect(waveform.hitTestable(), findsOneWidget);
      await capture('audio-normal');
      await tester.tapAt(waveRect.center);
      await wait(
        () =>
            !video.seeking &&
            (video.actualPosition - video.duration * .5).abs().inMilliseconds <
                400,
        '普通窗口波形跳到中点',
      );
      await tap('cinemaPicture');
      await wait(
        () =>
            key('audioMiniPlayer').evaluate().isNotEmpty &&
            tester.view.physicalSize.height < normalSize.height,
        '进入音频迷你播放器',
      );
      expect((await state())['mini'], isTrue);
      expect((await state())['pinned'], isTrue);
      expect(find.semantics.byLabel('播放进度'), findsOne);
      expect(find.semantics.byLabel('播放 (空格)'), findsOne);
      expect(find.semantics.byLabel('展开播放列表 (P)'), findsOne);
      await tap('miniPin');
      expect((await state())['pinned'], isFalse);
      await tap('miniPin');
      expect(video.muted, isTrue);
      await tap('miniMute');
      expect(video.muted, isFalse);
      await tap('miniMute');
      expect(video.muted, isTrue);
      await tap('miniPlayPause');
      await expectPlaying(audio);
      await tap('miniPlayPause');
      await wait(() => !video.playing, '迷你窗口暂停');
      await tap('miniWaveform');
      await wait(
        () =>
            !video.seeking &&
            (video.actualPosition - video.duration * .5).abs().inMilliseconds <
                400,
        '波形跳到中点',
      );
      await capture('audio-mini');
      await press(LogicalKeyboardKey.escape);
      await wait(() => tester.view.physicalSize == normalSize, '恢复原窗口大小');
      expect((await state())['frame'], normalFrame);
      expect((await state())['mini'], isFalse);
      expect((await state())['pinned'], isTrue);
      await tap('cinemaPicture');
      await wait(
        () =>
            key('audioMiniPlayer').evaluate().isNotEmpty &&
            tester.view.physicalSize.height < normalSize.height,
        '再次进入迷你播放器',
      );
      final miniSize = tester.view.physicalSize;
      await video.seek(const Duration(seconds: 5));
      await wait(
        () =>
            !video.seeking &&
            (video.actualPosition.inMilliseconds - 5000).abs() < 100,
        '音频暂停在第 5 秒',
      );
      final beforeQueue = video.actualPosition;
      final frame = (await state())['frame'];
      expect(frame, hasLength(4));
      Future<void> checkMini(bool pinned) async {
        await wait(
          () =>
              tester.view.physicalSize == miniSize &&
              key('audioMiniPlayer').evaluate().isNotEmpty &&
              key('playlistItems').evaluate().isEmpty &&
              key('cinemaPanel').evaluate().isEmpty,
          '回到原迷你窗口',
        );
        final native = await state();
        expect(native['frame'], frame);
        expect(native['mini'], isTrue);
        expect(native['pinned'], pinned);
        expect(video.filePath, audio);
        expect(video.playing, isFalse);
        expect(video.actualPosition, beforeQueue);
      }

      for (final pinned in [true, false]) {
        if (!pinned) await tap('miniPin');
        await press(LogicalKeyboardKey.keyP);
        await wait(
          () =>
              key('playlistItems').evaluate().isNotEmpty &&
              tester.view.physicalSize.height > miniSize.height,
          '在原迷你窗口展开队列',
        );
        expect((await state())['mini'], isTrue);
        expect((await state())['pinned'], pinned);
        expect(tester.view.physicalSize.width, miniSize.width);
        expect(key('miniPlayPause').hitTestable(), findsOneWidget);
        if (pinned) await capture('mini-playlist');
        await press(LogicalKeyboardKey.escape);
        await checkMini(pinned);
        await press(LogicalKeyboardKey.keyT);
        await wait(
          () =>
              tester.view.physicalSize == normalSize &&
              key('cinemaPanel').evaluate().isNotEmpty,
          '临时打开音频文稿',
        );
        expect((await state())['mini'], isFalse);
        expect(find.text('渡轮正缓缓靠岸。'), findsWidgets);
        if (pinned) await capture('audio-transcript');
        await press(LogicalKeyboardKey.escape);
        await checkMini(pinned);
        debugPrint('P → Esc、T → Esc · 置顶 $pinned · 暂停 $beforeQueue · $frame');
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 500));
      await checkMini(false);
      await tap('miniPlaylist');
      await tap('cinemaClosePanel');
      await checkMini(false);
      await tap('miniPin');
      await tap('miniPrevious');
      await expectPlaying(short);
      await wait(
        () => key('audioMiniPlayer').evaluate().isEmpty,
        '迷你窗口换到视频自动展开',
      );
      await expectPlaying(audio);
      await pause();
      await video.seek(video.duration - const Duration(milliseconds: 950));
      await wait(() => !video.seeking, '队尾准备完成');
      await press(LogicalKeyboardKey.space);
      await wait(() => video.completed && !video.playing, '队尾自然停止');
      expect(video.filePath, audio);
      await press(LogicalKeyboardKey.keyP);
      await tester.tap(find.text('已到队尾 · 播完停止'));
      await tester.pump();
      expect(prefs.enabled, isFalse);
      await tap('playlistMore');
      await tester.tap(find.text('移除当前项并播放上一项'));
      await tester.pump();
      await expectPlaying(short);
      await pause();
      expect(order(), [path, short]);
      expect(await File(audio).exists(), isTrue);
      await press(LogicalKeyboardKey.keyP);
      await tap('playlistRow0');
      await expectPlaying(path);
      await pause();
      expect(controller.result?.segments.single.text, '远处就是灯塔。');
      debugPrint('移除队尾保留源文件，回到原片恢复同一组外挂字幕');
      await press(LogicalKeyboardKey.keyP);
      await tap('playlistMore');
      await tester.tap(find.text('仅保留当前项'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(order(), [path]);
      expect(key('playlistAutoplay'), findsNothing);
      expect(find.byTooltip('上一项 (⌘←)'), findsNothing);
      expect(find.byTooltip('下一项 (⌘→)'), findsNothing);
      expect(key('playlistAppend').hitTestable(), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      view().onAppendFiles!([tall]);
      await tester.pump();
      final native = await checkPicture('从迷你播放器切回视频后进入');
      await press(LogicalKeyboardKey.keyP);
      await tap('playlistRow1');
      await expectPlaying(tall);
      await pause();
      await checkPicture('切到竖片后仍在播放窗口中', previousNative: native);
      expect(tester.view.physicalSize.aspectRatio, greaterThan(1));
      await tap('pictureReturn');
      await wait(
        () =>
            tester.view.physicalSize.aspectRatio < 1 &&
            key('pictureReturn').evaluate().isEmpty,
        '退出画中画后主窗口适配竖片',
      );
      await tap('playerBackButton');
      await wait(() => player.evaluate().isEmpty, '回到影视库');
      selectedFile = audio;
      await wait(
        () => key('playerQuickOpenLocal').hitTestable().evaluate().isNotEmpty,
        '启动页恢复',
      );
      await tap('playerQuickOpenLocal');
      await expectPlaying(audio);
      await pause();
      expect(order(), [audio]);
      await tap('cinemaPicture');
      await wait(
        () => key('miniPlayPause').hitTestable().evaluate().isNotEmpty,
        '单曲迷你窗口',
      );
      expect(key('miniPrevious'), findsNothing);
      expect(key('miniNext'), findsNothing);
      // 解码器返回音频采样点，例如 14.999937 秒。直接比较误差，避免整秒截断。
      bool near(int seconds) =>
          !video.seeking &&
          (video.actualPosition - Duration(seconds: seconds))
                  .abs()
                  .inMilliseconds <
              40;
      await video.seek(const Duration(seconds: 5));
      await wait(() => near(5), '单曲从 5 秒开始');
      await tap('miniForward');
      await wait(() => near(15), '单曲快进 10 秒');
      expect(
        find.text('00:15'),
        findsOneWidget,
        reason: '显示基准 ${video.position}',
      );
      await tap('miniRewind');
      await wait(() => near(5), '单曲后退 10 秒');
      expect(
        find.text('00:05'),
        findsOneWidget,
        reason: '显示基准 ${video.position}',
      );
      await capture('audio-single');
      final singleFrame = (await state())['frame'];
      final singleSize = tester.view.physicalSize;
      await press(LogicalKeyboardKey.keyP);
      expect(key('playlistAutoplay'), findsNothing);
      expect(key('playlistRow0').hitTestable(), findsOneWidget);
      await capture('mini-single-list');
      await tap('playlistAppend');
      await wait(() => order().length == 4, '迷你单曲追加文件并去重');
      await press(LogicalKeyboardKey.escape);
      await wait(
        () =>
            tester.view.physicalSize == singleSize &&
            key('playlistItems').evaluate().isEmpty,
        '追加后收起列表恢复单曲窗口',
      );
      expect((await state())['frame'], singleFrame);
      expect(video.playing, isFalse);
      expect(near(5), isTrue);
      await tap('miniReturn');
      await press(LogicalKeyboardKey.keyT);
      await press(LogicalKeyboardKey.escape);
      expect((await state())['mini'], isFalse, reason: '主动放大后不再自动收起');
      await tap('cinemaPicture');
      await press(LogicalKeyboardKey.keyT);
      await tap('playerModeSwitch');
      await wait(() => key('studioMonitor').evaluate().isNotEmpty, '临时文稿切换工作室');
      await press(LogicalKeyboardKey.escape);
      expect((await state())['mini'], isFalse);
      expect(video.playing, isFalse);
      expect(near(5), isTrue);
      await tap('playerModeSwitch');
      await tap('playerBackButton');
      await wait(() => player.evaluate().isEmpty, '单曲从工作室返回影视库');
      expect((await state())['pinned'], isFalse);
      expect((await state())['mini'], isFalse);
      expect((await state())['picture'], isFalse);
    },
    skip:
        !Platform.isMacOS ||
        env['VSASR_TEST_WINDOW'] != '1' ||
        path == null ||
        short == null ||
        tall == null ||
        audio == null,
  );
}
