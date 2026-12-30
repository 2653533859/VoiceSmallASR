import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/player/cinema_scrubber.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

import '../test/support/fake_asr.dart';

class _WindowedSettings extends AppSettingsRepository {
  _WindowedSettings(this.library);
  final String library;

  @override
  Future<String> loadLibraryPath() async => library;

  @override
  Future<Map<String, WatchEntry>> loadWatchHistory() async => {};
  @override
  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) async {}

  SubtitleStyle style = SubtitleStyle.defaults;
  @override
  Future<SubtitleStyle> loadSubtitleStyle({SubtitleStyle? fallback}) async =>
      style;
  @override
  Future<void> saveSubtitleStyle(SubtitleStyle next) async {
    style = SubtitleStyle.fromJson(next.toJson());
  }

  @override
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      const VideoViewingSettings(fullscreenOnOpen: false);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final path = Platform.environment['VSASR_LOCAL_VIDEO'];
  testWidgets('影院直接播放、自动收起、暂停、跳转与返回', (tester) async {
    const window = MethodChannel('vsasr/player_window');
    final testWindow =
        Platform.isMacOS && Platform.environment['VSASR_TEST_WINDOW'] == '1';
    if (testWindow) {
      // 被完全遮挡时 macOS 可能暂停首帧绘制。仅在显式要求实机测试时
      // 保持测试窗口可见，不依赖外部工具读取或激活窗口。
      expect(await window.invokeMethod<bool>('setPinned', true), isTrue);
      addTearDown(() async {
        await window.invokeMethod<bool>('setPinned', false);
      });
    }
    final root = await Directory.systemTemp.createTemp('cinema-test-');
    addTearDown(() => root.delete(recursive: true));
    writeFakeModel(root.path);
    final controller = TranscribeController(
      models: ModelManager(root: root.path),
      offlineMode: true,
    );
    addTearDown(controller.shutdown);
    final settings = _WindowedSettings('${root.path}/cinema.vlib');
    await const MediaLibraryStore().create(settings.library);
    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    final audio = Platform.environment['VSASR_AUDIO'];
    String? appendPath;
    Future<void> until(bool Function() ready, String action) async {
      final watch = Stopwatch()..start();
      while (!ready()) {
        if (watch.elapsed.inSeconds > 10) {
          fail(
            '等待$action超时，${video.position} / ${video.duration}，${video.errorText}',
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      debugPrint('$action · ${video.actualPosition}');
    }

    final ready = Stopwatch()..start();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          settings: settings,
          video: video,
          autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
          pickFile: () async => path,
          pickImportFiles: () async {
            if (appendPath == null) fail('直接播放不应进入入库流程');
            return [path!, appendPath, appendPath];
          },
        ),
      ),
    );
    await tester.pump();
    final nowPlaying = find.byKey(const ValueKey('sidebar-nowPlaying'));
    await until(
      () => nowPlaying.hitTestable().evaluate().isNotEmpty,
      '当前播放入口就绪',
    );
    await tester.tap(nowPlaying);
    await tester.pump();
    expect(find.text('准备播放'), findsOneWidget);
    expect(find.text('打开视频开始播放'), findsNothing);
    final open = find.byKey(const Key('playerQuickOpenLocal')).hitTestable();
    expect(open, findsOneWidget);
    debugPrint('挂载首页至打开文件可点击 · ${ready.elapsedMilliseconds} ms');
    await tester.tap(open);
    await until(
      () => video.playing && video.actualPosition.inMilliseconds > 300,
      '开始播放',
    );
    expect(controller.busy, isFalse);
    expect(video.filePath, path);
    final back = find.byKey(const Key('playerBackButton'));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => !video.playing && back.evaluate().isNotEmpty, '开片后暂停');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await until(() => back.evaluate().isEmpty, '暂停时临时隐藏控制栏');
    await tester.pump(const Duration(seconds: 1));
    expect(video.playing, isFalse);
    expect(back, findsNothing);
    if (testWindow &&
        await window.invokeMethod<bool>('isFullscreen') == false) {
      expect(
        (await window.invokeMapMethod('windowState'))!['buttonsHidden'],
        isTrue,
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await until(() => back.evaluate().isNotEmpty, '暂停时恢复控制栏');
    if (testWindow &&
        await window.invokeMethod<bool>('isFullscreen') == false) {
      expect(
        (await window.invokeMapMethod('windowState'))!['buttonsHidden'],
        isFalse,
      );
      debugPrint('原生窗口按钮跟随暂停净屏隐藏及恢复');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => video.playing, '继续播放');
    if (Platform.isMacOS) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.pump(const Duration(milliseconds: 320));
      expect(back, findsNothing);
      expect(video.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await until(() => back.evaluate().isNotEmpty, '播放中 H 净屏、Esc 唤回');
    }
    await until(() => back.evaluate().isEmpty, '隐藏顶栏');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 150));
    await mouse.moveTo(const Offset(160, 160));
    await until(() => back.evaluate().isNotEmpty, '移动鼠标唤回顶栏');

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => !video.playing && back.evaluate().isNotEmpty, '暂停');
    final position = video.actualPosition;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await until(
      () => !video.seeking && (video.actualPosition - position).inSeconds >= 4,
      '向前跳转',
    );
    expect(video.playing, isFalse);
    await tester.pump(const Duration(milliseconds: 350));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
    }

    if (testWindow) {
      await until(() => video.displayAspectRatio != null, '读取解码画面比例');
      final aspect = video.displayAspectRatio!;
      await until(
        () => (tester.view.physicalSize.aspectRatio - aspect).abs() < .01,
        '窗口适配 $aspect',
      );
      final pin = find.byKey(const Key('cinemaPin'));
      expect(await window.invokeMethod<bool>('setPinned', false), isFalse);
      await tap(pin);
      expect(find.byTooltip('取消置顶 (⇧⌘T)'), findsOneWidget);
      await tap(pin);
      expect(find.byTooltip('窗口置顶 (⇧⌘T)'), findsOneWidget);
      // 测试宿主可能在后台。保持可见直到系统完成全屏切换，退出时检查置顶恢复。
      await tap(pin);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await until(
        () => find.byTooltip('退出全屏 (F)').evaluate().isNotEmpty,
        '全屏与置顶切换',
      );
      expect(await window.invokeMethod<bool>('isFullscreen'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('cinemaPanel')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('cinemaPanel')), findsNothing);
      expect(await window.invokeMethod<bool>('isFullscreen'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await until(() => pin.hitTestable().evaluate().isNotEmpty, '二次 Esc 退出全屏');
      expect(await window.invokeMethod<bool>('isFullscreen'), isFalse);
      expect(video.playing, isFalse);
      expect(
        (video.actualPosition - position).inMilliseconds,
        closeTo(5000, 250),
      );
      expect((await window.invokeMapMethod('windowState'))!['pinned'], isTrue);
    }

    final hud = find.byKey(const Key('cinemaControls'));
    final original = tester.getRect(hud);
    final grab = original.topCenter + const Offset(0, 6);
    await mouse.down(grab);
    await mouse.moveBy(const Offset(74, -128));
    await mouse.up();
    await tester.pump();
    final moved = tester.getRect(hud);
    expect(moved.top, lessThan(original.top - 70));
    expect(moved.left, greaterThan(original.left + 20));
    await tester.tapAt(moved.topCenter + const Offset(0, 6));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(moved.topCenter + const Offset(0, 6));
    await tester.pump(const Duration(milliseconds: 290));
    expect(tester.getRect(hud), original);
    await tap(find.byKey(const Key('cinemaVolume')));
    expect(video.volume, closeTo(50, 4));
    await tap(find.byKey(const Key('cinemaMute')));
    expect(video.muted, isTrue);
    await tap(find.byKey(const Key('cinemaMute')));
    expect(video.volume, closeTo(50, 4));
    await video.setVolume(100);
    await tap(find.byTooltip('前进 5 秒 (→)'));
    await until(
      () => !video.seeking && (video.actualPosition - position).inSeconds >= 9,
      '悬浮控制条前进',
    );
    await tap(find.byTooltip('后退 5 秒 (←)'));
    await until(
      () => !video.seeking && (video.actualPosition - position).inSeconds <= 5,
      '悬浮控制条后退',
    );
    if (Platform.environment['VSASR_TEST_TRACKS'] == '1') {
      await until(
        () =>
            video.audioTracks.length >= 2 &&
            video.embeddedSubtitleTracks.isNotEmpty,
        '识别多音轨与内嵌字幕',
      );
      await tap(find.byKey(const Key('cinemaSettings')));
      await tap(find.text('音频'));
      final second = video.audioTracks.entries.last;
      await tap(find.text(second.value));
      await until(() => video.audioTrackId == second.key, '切换第二音轨');
      await tap(find.text('自动选择'));
      await until(() => video.audioTrackId == null, '自动选择音轨');
      await tap(find.text('字幕'));
      final sub = video.embeddedSubtitleTracks.first;
      final panel = find.byKey(const Key('cinemaPanelPosition'));
      Future<void> tapSubtitleOption(Finder target) async {
        final option = find.descendant(of: panel, matching: target);
        // 矮窗口的字幕轨可能在列表可见区域之外，尚未创建。
        if (option.hitTestable().evaluate().isEmpty) {
          final list = find.descendant(
            of: panel,
            matching: find.byType(ListView),
          );
          await tester.scrollUntilVisible(
            option,
            120,
            scrollable: find
                .descendant(of: list, matching: find.byType(Scrollable))
                .first,
            maxScrolls: 8,
          );
          await tester.pump(const Duration(milliseconds: 150));
        }
        await tap(option.hitTestable().first);
      }

      // 仅在给定文字轨台词位置时检查排版，兼容无文字的图形字幕测试片。
      final cueMs = int.tryParse(
        Platform.environment['VSASR_TEST_CUE_MS'] ?? '',
      );
      if (Platform.isMacOS && cueMs != null) {
        await video.seek(Duration(milliseconds: cueMs));
        await until(() => !video.seeking, '暂停定位到内嵌台词区间');
      }
      final beforeTrack = video.actualPosition;
      await tapSubtitleOption(
        find.textContaining(sub.title ?? '字幕轨 ${sub.id}'),
      );
      await until(
        () => video.selectedEmbeddedSubtitleTrackId == sub.id,
        '启用内嵌字幕',
      );
      expect(find.text('双语'), findsNothing);
      if (Platform.isMacOS && cueMs != null) {
        final plate = find.byKey(const Key('playerSubtitlePlate'));
        await until(
          () =>
              !video.seeking &&
              video.embeddedSubtitleText?.isNotEmpty == true &&
              plate.evaluate().isNotEmpty,
          '暂停选轨后直接显示内嵌台词',
        );
        expect(video.playing, isFalse);
        expect(video.actualPosition, beforeTrack);
        expect(tester.getRect(plate).overlaps(tester.getRect(panel)), isFalse);
        await tap(find.byKey(const Key('cinemaClosePanel')));
        final fixed = tester.getRect(plate);
        final position = video.actualPosition;
        expect(fixed.overlaps(tester.getRect(hud)), isFalse);
        await mouse.moveTo(tester.getCenter(find.byType(CinemaScrubber)));
        final frame = find.byKey(const Key('cinemaThumbnail'));
        await until(() => frame.evaluate().isNotEmpty, '内嵌字幕悬停预览');
        final time = find.byKey(const Key('cinemaPreviewTime'));
        for (final view in [frame, time]) {
          expect(tester.getRect(view).overlaps(fixed), isFalse);
          expect(tester.getRect(view).overlaps(tester.getRect(hud)), isFalse);
        }
        expect(tester.getRect(plate), fixed);
        String band(Rect rect) =>
            '${rect.top.toStringAsFixed(1)}–${rect.bottom.toStringAsFixed(1)}';
        debugPrint(
          '纵向范围 · 内嵌字幕 ${band(fixed)} · 缩略图 ${band(tester.getRect(frame))} · 控制栏 ${band(tester.getRect(hud))}',
        );
        await mouse.moveTo(const Offset(100, 140));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await until(
          () => tester.getRect(plate).bottom > fixed.bottom,
          '浮栏淡出后字幕回到底部',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await until(() => tester.getRect(plate) == fixed, '恢复浮栏后字幕让位');
        expect(video.actualPosition, position);
        expect(video.playing, isFalse);
        await tester.binding.setSurfaceSize(const Size(320, 180));
        try {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final small = tester.getRect(plate);
          final lines = find.descendant(
            of: plate,
            matching: find.text(video.embeddedSubtitleText!),
          );
          final box = tester.renderObject<RenderBox>(lines.last);
          final painted = MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          );
          expect(small.inflate(1).contains(painted.topLeft), isTrue);
          expect(small.inflate(1).contains(painted.bottomRight), isTrue);
          expect(small.overlaps(tester.getRect(hud)), isFalse);
          await mouse.moveTo(tester.getCenter(find.byType(CinemaScrubber)));
          await until(() => time.evaluate().isNotEmpty, '小窗口进度时码预览');
          expect(frame, findsNothing);
          expect(tester.getRect(time).overlaps(small), isFalse);
          expect(tester.getRect(plate), small);
          await mouse.moveTo(const Offset(100, 70));
        } finally {
          await tester.binding.setSurfaceSize(null);
          await tester.pump();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await until(
          () => find.text('已启用内嵌字幕').evaluate().isNotEmpty,
          '文稿区正确区分内嵌字幕与可查找的文稿',
        );
        expect(find.text('当前影片暂无字幕'), findsNothing);
        expect(tester.getRect(plate).overlaps(tester.getRect(panel)), isFalse);
        await tap(find.byKey(const Key('cinemaClosePanel')));
        await tap(find.byKey(const Key('cinemaSettings')));
        await tap(find.text('字幕'));
      }
      await tapSubtitleOption(find.text('关闭内嵌字幕'));
      await until(
        () => video.selectedEmbeddedSubtitleTrackId == null,
        '无文稿时关闭内嵌字幕',
      );
      expect(find.byKey(const Key('playerSubtitlePlate')), findsNothing);
      await tap(find.byKey(const Key('cinemaClosePanel')));
    }
    if (testWindow) {
      // 在原生媒体键的通道边界注入事件，落点由实际解码器确认。
      Future<void> remote(String action, [double? seconds]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          window.name,
          window.codec.encodeMethodCall(
            MethodCall('remoteCommand', {
              'action': action,
              'seconds': ?seconds,
            }),
          ),
          null,
        );
        await tester.pump();
      }

      await remote('play');
      await until(() => video.playing, '媒体命令播放');
      await remote('pause');
      await until(() => !video.playing, '媒体命令暂停');
      for (final (action, seconds, target) in [
        ('seek', 9.25, 9250),
        ('forward', 5.0, 14250),
        ('back', -5.0, 9250),
      ]) {
        await remote(action, seconds);
        await until(
          () =>
              !video.seeking &&
              (video.actualPosition.inMilliseconds - target).abs() < 100,
          '媒体命令 $action',
        );
      }
    }
    expect(video.playing, isFalse);
    final track = tester.getRect(find.byType(CinemaScrubber));
    Offset point(double ratio) =>
        Offset(track.left + 4 + (track.width - 8) * ratio, track.center.dy);
    await mouse.moveTo(point(0.5));
    final decoded = find.descendant(
      of: find.byKey(const Key('cinemaThumbnail')),
      matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
    );
    await until(() => decoded.evaluate().isNotEmpty, '悬停缩略图');
    expect(find.byKey(const Key('cinemaPreviewTime')), findsOneWidget);
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
    final before = video.position;
    await mouse.down(point(0.25));
    await mouse.moveTo(point(0.5));
    await tester.pump();
    expect(video.position, before);
    await mouse.up();
    bool near(Duration target) =>
        !video.seeking &&
        (video.actualPosition - target).inMilliseconds.abs() < 900;
    Future<void> checkDrag(double fraction, String label) async {
      final target = video.duration * fraction;
      await until(() => near(target), label);
      final drift = (video.actualPosition - target).inMicroseconds;
      debugPrint('$label · 目标 $target · 落点误差 ${drift / 1000} ms');
    }

    await checkDrag(0.5, '暂停拖至中点');
    expect(video.playing, isFalse);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    const center = Offset(150, 180);
    Future<void> pan(Offset delta) async {
      await pad.panZoomStart(center);
      await pad.panZoomUpdate(center, pan: delta);
      await pad.panZoomEnd();
      await tester.pump();
    }

    final midpoint = video.position;
    await pan(const Offset(50, 2));
    await until(() => near(midpoint + const Duration(seconds: 5)), '触控板向右跳转');
    await pan(const Offset(-50, 0));
    await until(() => near(midpoint), '触控板向左跳转');
    await pan(const Offset(2, 60));
    expect(video.volume, 80);
    await pan(const Offset(0, -60));
    expect(video.volume, 100);
    expect(video.playing, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await until(() => video.playing && back.evaluate().isNotEmpty, '恢复播放');
    await mouse.down(point(0.5));
    await mouse.moveTo(point(0.25));
    await mouse.up();
    await checkDrag(0.25, '播放中拖至四分之一');
    expect(video.playing, isTrue);
    await mouse.moveTo(const Offset(100, 140));
    await until(() => back.evaluate().isEmpty, '播放拖动后自动收起');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await until(() => back.hitTestable().evaluate().isNotEmpty, 'Tab 唤回影院控件');
    await tester.pump(const Duration(seconds: 3));
    expect(video.playing, isTrue);
    // 直接检查辅助功能树，Release 中没有 RenderObject.debugSemantics。
    expect(back.hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('cinemaPlayPause')).hitTestable(),
      findsOneWidget,
    );
    expect(
      find.semantics.byLabel('返回影视库').evaluate().single,
      isSemantics(label: '返回影视库', isButton: true, hasTapAction: true),
    );
    expect(
      find.semantics.byLabel('暂停 (空格)').evaluate().single,
      isSemantics(label: '暂停 (空格)', isButton: true, hasTapAction: true),
    );
    expect(
      find.semantics.byLabel('播放进度').evaluate().single,
      isSemantics(
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    debugPrint('键盘停留 3 秒 · 返回影视库、暂停、播放进度均可操作');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await until(() => back.evaluate().isEmpty, 'Esc 后恢复自动收起');
    await video.pause();
    await until(() => !video.playing, '字幕测试暂停');
    const subtitles = TranscriptionResult(
      duration: 10,
      segments: [
        Segment(
          index: 7,
          start: 2,
          end: 4,
          text: 'First line',
          translation: '第一句',
        ),
        Segment(
          index: 19,
          start: 6,
          end: 7.5,
          text: 'Second line',
          translation: '第二句',
        ),
      ],
    );
    controller.applyImportedResult(subtitles, mediaPath: path);
    await tester.pump(const Duration(milliseconds: 400));
    if (find.text('文稿').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('展开侧栏'));
      await tester.pump(const Duration(milliseconds: 400));
    }
    final row = find.byKey(const ValueKey('transcriptRow1'));
    final overlay = find.byKey(const Key('playerSubtitleText'));
    await tap(find.byKey(const Key('readerTiming')));
    await tester.tap(find.byKey(const ValueKey('subtitleOffset1000')));
    await tester.pump();
    await tester.tap(row);
    await until(
      () => near(const Duration(seconds: 7)) && overlay.evaluate().isNotEmpty,
      '文稿点击，延后 1 秒',
    );
    expect(video.playing, isFalse);
    await video.seek(const Duration(milliseconds: 7750));
    await until(() => !video.seeking, '定位句中');
    final readerTrack = tester.getRect(find.byType(CinemaScrubber));
    await mouse.moveTo(readerTrack.center);
    await until(() => decoded.evaluate().isNotEmpty, '并排阅读时悬停缩略图');
    final caption = tester.getRect(overlay);
    final frame = tester.getRect(find.byKey(const Key('cinemaThumbnail')));
    final time = tester.getRect(find.byKey(const Key('cinemaPreviewTime')));
    expect(caption.overlaps(frame), isFalse);
    expect(caption.overlaps(time), isFalse);
    expect(tester.getRect(hud).overlaps(frame), isFalse);
    debugPrint('双语字幕 $caption · 进度缩略图 $frame · 播放控制 ${tester.getRect(hud)}');
    await mouse.moveTo(const Offset(100, 140));
    await tester.pump();
    await tester.tap(overlay);
    await until(
      () => !video.seeking && video.actualPosition.inMilliseconds < 7200,
      '画面点击重听',
    );
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(row);
    await until(
      () => video.playing && video.actualPosition.inMilliseconds > 8000,
      '双击循环首轮',
    );
    await until(
      () => video.actualPosition.inMilliseconds < 7500 && !video.seeking,
      '自动回跳句首',
    );
    final stop = find.byKey(const ValueKey('sentenceLoop1'));
    expect(stop.hitTestable(), findsOneWidget);
    await tester.tap(stop);
    await tester.pump();
    expect(find.text('单句循环 ×'), findsNothing);
    await until(() => video.actualPosition.inMilliseconds > 8600, '关闭循环后正常跨句');
    await video.pause();
    await until(() => !video.playing, '停止播放');
    await tester.tap(find.byKey(const ValueKey('subtitleOffset0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('subtitleOffset-100')));
    await tester.pump();
    await tester.tap(row);
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition.inMilliseconds - 5900).abs() < 150,
      '提前 100 毫秒',
    );
    expect(subtitles.segments.last.start, 6);
    expect(video.playing, isFalse, reason: '单击跳转应保持暂停');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('字幕样式'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final list = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    // 从音频或小窗返回时，列表可能已创建下一行，但它还在可点区域之外。
    for (final label in ['译文单独样式', '译文加粗']) {
      final toggle = find.text(label).hitTestable();
      await tester.scrollUntilVisible(toggle, 80, scrollable: list);
      await tester.tap(toggle);
      await tester.pump();
    }
    await until(() => settings.style.effectiveSecondaryBold, '译文独立加粗并保存');
    expect(settings.style.bold, isFalse);
    final translation = find.descendant(
      of: overlay,
      matching: find.text('第二句'),
    );
    expect(tester.widget<Text>(translation).style!.fontWeight, FontWeight.w700);
    expect(video.playing, isFalse, reason: '调整字幕样式不应启动播放');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await until(() => video.playing, '修改字幕样式后按 K 恢复播放');
    await until(() => back.hitTestable().evaluate().isNotEmpty, '返回键可点击');
    await mouse.moveTo(tester.getCenter(back));
    await tester.pump(const Duration(milliseconds: 350));
    expect(back.hitTestable(), findsOneWidget);
    await tester.tap(back);
    await mouse.removePointer();
    await until(
      () => !video.playing && find.byType(VimpoSidebar).evaluate().isNotEmpty,
      '返回并暂停',
    );
    // 重新进入播放器，经 desktop_drop 平台通道发送真实字幕和媒体路径。
    if (audio != null) {
      await tap(nowPlaying);
      final file = File('${root.path}/test.srt');
      await file.writeAsString('1\n00:00:00,000 --> 00:00:40,000\n外挂字幕示例\n');
      Future<void> drop(List<String> paths) async {
        for (final event in [
          const MethodCall('entered', [120.0, 160.0]),
          MethodCall('performOperation', paths),
        ]) {
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'desktop_drop',
            const StandardMethodCodec().encodeMethodCall(event),
            (_) {},
          );
          await tester.pump();
        }
      }

      await drop([file.path]);
      await until(() => find.text('外挂字幕示例').evaluate().isNotEmpty, '拖入外挂字幕');
      expect(video.filePath, path);
      expect(controller.filePath, path);
      expect(find.text('test.srt'), findsNothing);
      expect(find.text('已导入字幕：test.srt'), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      final search = find.byKey(const Key('transcriptSearchField'));
      await until(() => search.evaluate().isNotEmpty, '打开临时单语文稿');
      expect(find.text('当前字幕  未知语种'), findsOneWidget);
      expect(find.text('外挂字幕'), findsOneWidget);
      expect(find.byTooltip(RegExp('字幕已导入：1 句')), findsOneWidget);
      expect(find.text('1 句'), findsWidgets);
      expect(find.text('重新翻译'), findsNothing);
      await tester.enterText(search, '示例');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('共 1 条'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(
        () => !video.seeking && video.actualPosition.inSeconds < 2,
        '单语搜索回到首句',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 360));
      final portrait = Platform.environment['VSASR_PORTRAIT_VIDEO'];
      Size? portraitSize;
      if (testWindow && portrait != null) {
        await drop([portrait]);
        await until(() {
          final ratio = video.displayAspectRatio;
          return video.filePath == portrait &&
              video.playing &&
              ratio != null &&
              ratio < 1 &&
              (tester.view.physicalSize.aspectRatio - ratio).abs() < .01;
        }, '横屏切换竖屏，窗口与解码方向一致');
        portraitSize = tester.view.physicalSize;
      }
      await drop([audio, path!, audio]);
      await until(
        () =>
            video.filePath == audio &&
            video.playing &&
            video.duration > Duration.zero,
        '批量拖入后播放首项',
      );
      expect(video.displayAspectRatio, isNull);
      expect(video.isLocalAudioOnly, isTrue);
      // mpv 事件可能在上一帧绘制后到达。先核对媒体类型，再检查下一帧的实际画面。
      await tester.pump();
      expect(find.byKey(const Key('audioBackdrop')), findsOneWidget);
      expect(
        controller.result?.segments ?? [],
        isEmpty,
        reason: '换到音频时不沿用上一部影片的外挂',
      );
      if (portraitSize != null) {
        await until(
          () =>
              tester.view.physicalSize != portraitSize &&
              tester.view.physicalSize.aspectRatio > 1,
          '从竖屏切换到独立的音频窗口',
        );
      }
      await tap(find.byKey(const Key('cinemaPlaylist')));
      expect(find.byKey(const ValueKey('playlistRow1')), findsOneWidget);
      expect(find.byKey(const ValueKey('playlistRow2')), findsNothing);
      await tap(find.byKey(const ValueKey('playlistRow1')));
      await until(() => video.filePath == path && video.playing, '列表去重后切回视频');
      if (portraitSize != null) {
        await until(
          () => tester.view.physicalSize.aspectRatio > 1,
          '从音频切回横屏影片恢复比例',
        );
      }
      await until(
        () =>
            controller.result?.length == 1 &&
            controller.result?.segments.single.text == '外挂字幕示例',
        '从队列切回原片后恢复该片外挂',
      );
      expect(video.isLocalAudioOnly, isFalse);
      await tester.pump();
      expect(find.byKey(const Key('audioBackdrop')), findsNothing);
      debugPrint('音频切回视频后下一帧已移除波形背景');
      await video.pause();
      await until(() => !video.playing && !video.seeking, '续播定位完成并暂停准备追加');
      // mpv 在暂停事件之后还会报告最后一帧的精确时间。先让该帧到达，
      // 再对比追加前后的实际位置，避免把续播的毫秒取整误认为追加触发了跳转。
      await tester.pump(const Duration(milliseconds: 150));

      // 仅向本次运行的临时副本写片段标记，不使用原文件的观看记录。
      final copy = p.join(root.path, '追加${p.extension(audio)}');
      appendPath = (await File(audio).copy(copy)).path;
      final pausedAt = video.actualPosition;
      await tap(find.byKey(const Key('cinemaPlaylist')));
      await tap(find.byKey(const Key('playlistAppend')));
      expect(video.playing, isFalse);
      expect(video.filePath, path);
      expect(video.actualPosition, pausedAt);
      expect(find.byKey(const ValueKey('playlistRow3')), findsNothing);
      await tap(find.byKey(const ValueKey('playlistRow2')));
      await until(
        () =>
            video.filePath == appendPath &&
            video.playing &&
            video.duration > Duration.zero,
        '追加去重并手动播放新项',
      );
      await video.pause();
      await until(() => !video.playing, '标记前暂停');
      for (final marker in {
        4: LogicalKeyboardKey.keyI,
        7: LogicalKeyboardKey.keyO,
      }.entries) {
        final time = Duration(seconds: marker.key);
        await video.seek(time);
        await until(() => near(time), '片段标记 ${marker.key}s');
        await tester.sendKeyEvent(marker.value);
        await tester.pump();
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await until(
        () => video.playing && find.text('片段已保存到本机').evaluate().isNotEmpty,
        '直接打开的片段已保存并回放',
      );
      final saved = (await settings.loadDirectClips(appendPath)).single;
      expect(saved.start.inMilliseconds, closeTo(4000, 180));
      expect(saved.end.inMilliseconds, closeTo(7000, 180));
      final playlist = find.byKey(const Key('cinemaPlaylist'));
      await until(
        () =>
            !video.playing &&
            !video.seeking &&
            (video.actualPosition - saved.end).inMilliseconds.abs() < 180 &&
            playlist.hitTestable().evaluate().isNotEmpty,
        '保存后首次回放停在出点，控制栏可用',
      );
      await tap(playlist);
      await tap(find.byKey(const ValueKey('playlistRow1')));
      await until(() => video.filePath == path && video.playing, '切回影片');
      await video.pause();
      await until(
        () => !video.playing && playlist.hitTestable().evaluate().isNotEmpty,
        '影片暂停后可再次切换',
      );
      await tap(playlist);
      await tap(find.byKey(const ValueKey('playlistRow2')));
      await until(
        () =>
            video.filePath == appendPath &&
            video.playing &&
            tester
                .widget<VimpoPlayerView>(find.byType(VimpoPlayerView))
                .session!
                .clips
                .isNotEmpty,
        '再次打开后恢复本机标记',
      );
      await video.pause();
      await until(() => !video.playing, '打开精彩片段前暂停');
      await tap(find.byTooltip('展开侧栏'));
      await tap(find.text('精彩片段'));
      await tap(find.text('精彩片段 1'));
      await until(
        () =>
            video.playing &&
            (video.actualPosition - saved.start).inMilliseconds.abs() < 1200,
        '恢复的片段可以点击回放',
      );
      await until(
        () =>
            !video.playing &&
            !video.seeking &&
            (video.actualPosition - saved.end).inMilliseconds.abs() < 180,
        '回放到原出点自动暂停',
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: path == null);
}
