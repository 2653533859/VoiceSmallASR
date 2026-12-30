import 'dart:async';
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
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_recovery.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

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
  // 需要能编码 H.264 和烧录字幕的 FFmpeg，以及 24 fps、至少 62 秒的竖屏素材。
  final vertical = Platform.environment['VSASR_STUDIO_MULTITRACK_VIDEO'];
  // 第二组用 30000/1001 fps、超过一小时两秒的横屏素材，另带至少一秒的配音。
  final longVideo = Platform.environment['VSASR_STUDIO_NTSC_VIDEO'];
  final voice = Platform.environment['VSASR_STUDIO_DUB_FILE'];
  for (final (studioSample, narration) in [
    if (vertical != null) (vertical, null),
    if (longVideo != null && voice != null) (longVideo, voice),
  ]) {
    final name = narration == null
        ? '工作室 · 单帧、已存片段、跨分钟多轨工程、字幕合成与成片回放'
        : '工作室 · 分数帧率、跨小时、配音定位和素材迁移';
    testWidgets(name, (tester) async {
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final root = await Directory.systemTemp.createTemp('studio-trim-');
      addTearDown(() => root.delete(recursive: true));
      final path = (await File(studioSample).copy('${root.path}/剪辑样片.mp4'))
          .path;
      String? selectedMedia = path;
      final settings = AppSettingsRepository(
        preferences: _MemoryPreferenceStore(),
      );
      final library = '${root.path}/测试.vlib';
      await const MediaLibraryStore().create(library);
      await settings.saveLibraryPath(library);
      final video = VideoPlaybackController();
      addTearDown(video.dispose);
      final controller = TranscribeController(
        models: ModelManager(root: root.path),
        offlineMode: true,
      );
      addTearDown(controller.shutdown);
      final cache = VideoSubtitleCache(rootDirectory: root);
      await settings.saveVideoSubtitleSettings(
        const VideoSubtitleSettings(
          subtitlesEnabled: true,
          displayMode: VideoSubtitleDisplayMode.original,
        ),
      );
      await cache.write(
        path,
        const TranscriptionResult(
          language: 'zh',
          duration: 64,
          segments: [
            Segment(
              index: 0,
              start: 26,
              end: 32,
              language: 'zh',
              text: '海岸的灯塔在落日下亮起。穿过海面的那束光，正好落在远处的帆船上。',
            ),
            Segment(index: 1, start: 57, end: 62, language: 'zh', text: '归航。'),
          ],
        ),
        configurationScope: localSubtitleCacheScope(controller.config),
      );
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
          if (timeout.elapsed.inSeconds > 30) {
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

      Future<void> tap(Finder target) async {
        expect(target, findsWidgets);
        if (!visible(target)) {
          await tester.ensureVisible(target.first);
          await tester.pump(const Duration(milliseconds: 120));
        }
        await tester.tap(target.hitTestable().first);
        await tester
            .pump(const Duration(milliseconds: 310))
            .timeout(const Duration(seconds: 10));
      }

      Future<void> press(LogicalKeyboardKey key) async {
        // Release 会移除 debugName，模拟按键需要明确提供物理键位。
        final physical = switch (key) {
          LogicalKeyboardKey.keyI => PhysicalKeyboardKey.keyI,
          LogicalKeyboardKey.keyO => PhysicalKeyboardKey.keyO,
          LogicalKeyboardKey.keyZ => PhysicalKeyboardKey.keyZ,
          LogicalKeyboardKey.bracketLeft => PhysicalKeyboardKey.bracketLeft,
          LogicalKeyboardKey.bracketRight => PhysicalKeyboardKey.bracketRight,
          LogicalKeyboardKey.escape => PhysicalKeyboardKey.escape,
          _ => throw ArgumentError.value(key),
        };
        await tester.sendKeyEvent(key, physicalKey: physical);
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
        expect(
          video.frameRate,
          closeTo(narration == null ? 24 : 30000 / 1001, .01),
        );
      }

      // 只替换系统面板的选址。真实编解码、读写、回放均在应用里完成。
      const menu = MethodChannel('vsasr/file_menu');
      final messenger = tester.binding.defaultBinaryMessenger;
      var incoming = <String>[];
      String? choice;
      PickedProjectFile? selectedProject;
      Map<Object?, Object?>? picker;
      messenger.setMockMethodCallHandler(menu, (call) async {
        if (call.method == 'takeOpenFiles') {
          final batch = incoming;
          incoming = [];
          return batch;
        }
        if (call.method == 'hasOpenFiles') return incoming.isNotEmpty;
        if (call.method != 'timelineFile') return null;
        picker = call.arguments as Map;
        return choice;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(menu, null));
      Future<void> pick(
        String button,
        String? target,
        List<String> extensions,
      ) async {
        picker = null;
        choice = target;
        await tap(key(button));
        expect(picker?['extensions'], extensions, reason: button);
        if (picker?['name'] != null) {
          expect(picker?['name'], endsWith('.${extensions.single}'));
        }
      }

      Future<void> mount(VideoPlaybackController playback) => tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: playerTheme,
            home: HomePage(
              controller: controller,
              video: playback,
              settings: settings,
              pickFile: () async => selectedMedia,
              pickProjectFile: () async => selectedProject,
              subtitleCache: cache,
              autosaveStore: FileProjectAutosaveStore(rootDirectory: root),
            ),
          ),
        ),
      );

      await mount(video);
      const window = MethodChannel('vsasr/player_window');
      final testWindow =
          Platform.isMacOS && Platform.environment['VSASR_TEST_WINDOW'] == '1';
      if (testWindow) {
        expect(await window.invokeMethod<bool>('setPinned', true), isTrue);
        addTearDown(() => window.invokeMethod<bool>('setPinned', false));
      }

      Future<Object?> frame() async {
        if (!Platform.isMacOS) return null;
        final state = await window.invokeMapMethod<String, dynamic>(
          'windowState',
        );
        debugPrint('影视库窗口 · ${state?['frame']}');
        return state?['frame'];
      }

      final libraryFrame = await frame();
      await enter();
      Future<void> returnToLibrary() async {
        await tap(key('playerBackButton'));
        await wait(() => visible(key('sidebar-settings')), '点击返回按钮回到影视库');
        expect(video.playing, isFalse);
        if (Platform.isMacOS) {
          expect(libraryFrame, isNotNull);
          expect(await frame(), libraryFrame, reason: '恢复影视库原来的窗口尺寸和位置');
        }
      }

      Future<void> shot(String name) => _captureLibrary(tester, boundary, name);
      // 使用验收样片时，直接读显示纹理的二进制帧号。播放头可能比解码先到。
      Future<void> displayed(int expected, {bool preview = false}) async {
        if (Platform.environment['VSASR_FRAME_CODES'] != '1') return;
        final surface = find.descendant(
          of: key(preview ? 'editorPreview' : 'studioMonitor'),
          matching: find.byType(Texture),
        );
        await wait(() => surface.evaluate().isNotEmpty, '视频图层就绪');
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final wide = narration != null;
        final watch = Stopwatch()..start();
        int? seen;
        do {
          await tester.pump(const Duration(milliseconds: 45));
          if (surface.evaluate().isEmpty) continue;
          final box = tester.renderObject<RenderBox>(surface.first);
          final rect = MatrixUtils.transformRect(
            box.getTransformTo(layer),
            Offset.zero & box.size,
          );
          // macOS 切入成片预览时纹理可能先于首个有效尺寸注册。
          if (!rect.isFinite || rect.isEmpty) continue;
          final image = await layer.toImage();
          try {
            final rgba = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            // 横屏样片为 192 × 108 的 18 位条码，竖屏为 720 × 1280 的 16 位条码。
            final y = (rect.top + rect.height * (wide ? 14 / 108 : 44 / 1280))
                .floor();
            var id = 0;
            for (var j = 0; j < (wide ? 18 : 16); j++) {
              final u = wide ? (28 + 8 * j) / 192 : (90 + 36 * j) / 720;
              final x = (rect.left + rect.width * u).floor();
              if (rgba.getUint8((y * image.width + x) * 4 + 1) > 128) {
                id |= 1 << j;
              }
            }
            seen = id;
          } finally {
            image.dispose();
          }
        } while (seen != expected && watch.elapsedMilliseconds < 3000);
        expect(seen, expected, reason: preview ? '成片画面' : '工作室监看画面');
        if (!preview) await wait(() => !video.locatingFrame, '定位提示已结束');
        debugPrint('画面核验 · ${preview ? '成片' : '原片'} · 源帧 $seen');
      }

      const subtitles = ['srt', 'vtt', 'ass', 'ssa'];
      const projectType = ['vtimeline'];
      late TimelineEditorController editor;
      Future<void> submit() async {
        await tap(key('clipSubmit'));
        await wait(() => key('clipSubmit').evaluate().isEmpty, '片段加入轨道');
      }

      Future<void> history({bool redo = false, bool menu = false}) async {
        if (menu) {
          await messenger.handlePlatformMessage(
            'vsasr/timeline_menu',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('command', redo ? 'timeline.redo' : 'timeline.undo'),
            ),
            (_) {},
          );
        } else {
          await tester.sendKeyDownEvent(
            LogicalKeyboardKey.metaLeft,
            physicalKey: PhysicalKeyboardKey.metaLeft,
          );
          if (redo) {
            await tester.sendKeyDownEvent(
              LogicalKeyboardKey.shiftLeft,
              physicalKey: PhysicalKeyboardKey.shiftLeft,
            );
          }
          await press(LogicalKeyboardKey.keyZ);
          if (redo) {
            await tester.sendKeyUpEvent(
              LogicalKeyboardKey.shiftLeft,
              physicalKey: PhysicalKeyboardKey.shiftLeft,
            );
          }
          await tester.sendKeyUpEvent(
            LogicalKeyboardKey.metaLeft,
            physicalKey: PhysicalKeyboardKey.metaLeft,
          );
        }
        await tester.pump(const Duration(milliseconds: 250));
      }

      Future<void> save(String file) async {
        await pick('editorSaveProject', file, projectType);
        await wait(
          () => editor.projectPath == file && !editor.modified,
          '保存工程',
        );
        expect(File(file).lengthSync(), greaterThan(0));
      }

      Future<void> render(String name) async {
        final target = '${root.path}/$name.mp4';
        await pick('editorExport', target, ['mp4']);
        await wait(() => !editor.exporting, '视频导出 $name');
        expect(editor.lastOutputPath, target, reason: editor.status);
        expect(File(target).lengthSync(), greaterThan(0));
        final folder = Platform.environment['VSASR_REVIEW'];
        if (folder != null) await File(target).copy('$folder/$name.mp4');
      }

      Future<void> back() async {
        await tap(key('multitrackBackButton'));
        await wait(() => visible(key('studioRuler')), '返回工作室');
        expect(video.filePath, path);
        expect(video.playing, isFalse);
      }

      if (narration != null) {
        // 107863..107922，共 60 帧。逐帧走出点，不从毫秒格式的界面字符串反算。
        Duration stamp(int frame) =>
            Duration(microseconds: (frame * 1001000 / 30).round());
        await video.seek(stamp(107863));
        await wait(() => at(107863 * 1001 / 30000), '跨小时前入点');
        await displayed(107863);
        await tester.binding.setSurfaceSize(const Size(800, 360));
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.shiftLeft,
          physicalKey: PhysicalKeyboardKey.shiftLeft,
        );
        await press(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.shiftLeft,
          physicalKey: PhysicalKeyboardKey.shiftLeft,
        );
        await wait(() => at(107863 * 1001 / 30000), '单帧快捷键保留原画面');
        expect(timeline().inPoint, stamp(107863).inMicroseconds / 1e6);
        expect(timeline().outPoint, stamp(107864).inMicroseconds / 1e6);
        await displayed(107863);
        await shot('compact-ntsc');
        await tap(find.byTooltip('清除选区'));
        await tester.binding.setSurfaceSize(const Size(1080, 720));
        await tester.pumpAndSettle();
        await press(LogicalKeyboardKey.keyI);
        await video.seek(stamp(107922));
        await wait(() => at(107922 * 1001 / 30000), '跨小时末帧');
        await displayed(107922);
        await press(LogicalKeyboardKey.bracketRight);
        await wait(() => at(107923 * 1001 / 30000), '跨小时后一帧');
        await displayed(107923);
        await press(LogicalKeyboardKey.keyO);
        await press(LogicalKeyboardKey.keyZ);
        expect(
          tester.widget<Text>(key('studioFrameNumber')).data,
          contains('107923'),
        );
        expect(timeline().inPoint, closeTo(3599.028767, .0000001));
        expect(timeline().outPoint, closeTo(3601.030767, .0000001));
        await wait(
          () => key('studioWindowFrames').evaluate().isNotEmpty,
          '长片局部缩略图就绪',
        );
        await shot('hour-selection');
        await tap(key('studioAddToEditor'));
        await wait(() => visible(key('clipTrack')), '跨小时片段加入剪辑');
        editor = tester.widget<EditorPage>(find.byType(EditorPage)).controller;
        expect(
          tester.widget<Text>(key('clipSourceRange')).data,
          '59:59.028 – 01:00:01.030  ·  60 帧',
        );
        expect(tester.widget<Text>(key('clipDuration')).data, '00:02.002');
        await shot('hour-dialog');
        await submit();
        await history();
        expect(editor.project.tracks, isEmpty);
        await history(redo: true);
        final main = editor.project.firstVideo!;
        expect(main.sourceStart, stamp(107863));
        expect(main.sourceEnd, stamp(107923));
        await render('hour-original');
        // 拼接 1.001 秒与 2.002 秒，同一素材按时间倒序入轨，验证 1 ms 余量。
        await tap(key('editorInsertSelection'));
        await tap(key('clipPrecision'));
        if (!tester.testTextInput.isRegistered) {
          tester.testTextInput.register();
          addTearDown(tester.testTextInput.unregister);
        }
        await tester.enterText(key('clipStart'), '0');
        await tester.enterText(key('clipEnd'), '1.001');
        await submit();
        final added = editor.project.videoTrack!.clips.last;
        await tap(key('editorClipMenu-${added.id}'));
        await tap(find.text('前移一位'));
        expect(editor.project.firstVideo!.id, added.id);
        await render('bridge');
        await history(menu: true);
        await history(menu: true);
        expect(editor.project.firstVideo, same(main));
        final audio = await File(narration).copy('${root.path}/旁白.wav');
        await tap(key('editorInsertSelection'));
        await tap(key('clipTrack'));
        await tap(find.text('新建音频轨'));
        selectedMedia = audio.path;
        await tap(key('clipPickSource'));
        for (final (field, value) in [
          ('clipStart', '0'),
          ('clipEnd', '1'),
          ('clipPosition', '0.5'),
        ]) {
          await tester.ensureVisible(key(field));
          await tester.enterText(key(field), value);
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(
          tester.widget<Text>(key('clipTimelineRange')).data,
          '00:00.500 – 00:01.500',
        );
        await shot('dub');
        await submit();
        expect(key('editorDubHint'), findsOneWidget);
        final dubbed = editor.project.tracks.last.clips.single;
        expect(dubbed.position.inMicroseconds, 500000);
        expect(dubbed.sourcePath, audio.path);
        await history(menu: true);
        expect(editor.project.tracks, hasLength(1));
        await history(redo: true, menu: true);
        expect(editor.selectedClipId, dubbed.id);
        final srt = File('${root.path}/时钟.srt')
          ..writeAsStringSync('1\n00:00:00,300 --> 00:00:01,800\n跨过整点\n');
        await pick('editorPickSubtitle', srt.path, subtitles);
        expect(editor.project.subtitlePath, srt.path);
        final project = '${root.path}/跨小时.vtimeline';
        await save(project);
        expect(key('editorSavedAt'), findsOneWidget);
        final snapshot = editor.project.toJson();
        final moved = await audio.rename('${root.path}/旁白（新位置）.wav');
        await pick('editorOpenProject', project, projectType);
        final relink = key('editorRelink-${dubbed.id}');
        await wait(() => visible(relink), '检测到配音已移动');
        expect(editor.canUndo, isFalse);
        expect(editor.project.toJson(), snapshot);
        await shot('missing');
        selectedMedia = null;
        await tap(relink);
        expect(editor.modified, isFalse);
        selectedMedia = moved.path;
        await tap(relink);
        expect(editor.project.tracks.last.clips.single.sourcePath, moved.path);
        expect(editor.modified, isTrue);
        await history();
        await wait(() => visible(relink), '撤销重新定位');
        expect(editor.modified, isFalse);
        await history(redo: true);
        expect(editor.project.tracks.last.clips.single.id, dubbed.id);
        await save(project);
        await pick('editorOpenProject', project, projectType);
        await wait(() => !editor.canUndo && !editor.modified, '重开已修复的配音工程');
        expect(editor.project.tracks.last.clips.single.sourcePath, moved.path);
        expect(editor.project.firstVideo!.sourceStart, stamp(107863));
        await shot('hour-loaded');
        await render('hour');
        await tap(key('editorPlayOutput'));
        await wait(
          () =>
              visible(key('editorPreviewProgress')) &&
              tester.widget<Slider>(key('editorPreviewProgress')).value > .2,
          '回放跨小时成片和配音',
        );
        await tap(key('editorPreviewToggle'));
        expect(
          tester.widget<Text>(key('editorPreviewTime')).data,
          endsWith(' / 00:02.002'),
        );
        await shot('hour-preview');
        await tap(key('editorClosePreview'));
        await back();
        expect(timeline().inPoint, closeTo(3599.028767, .0000001));
        expect(timeline().outPoint, closeTo(3601.030767, .0000001));
        expect(at(107923 * 1001 / 30000), isTrue);
        await returnToLibrary();
        await tester.pumpWidget(const SizedBox.shrink());
        return;
      }
      await video.seek(const Duration(microseconds: 28916667));
      await wait(() => at(694 / 24), '第 694 帧');
      await displayed(694);
      await press(LogicalKeyboardKey.keyI);
      await press(LogicalKeyboardKey.bracketRight);
      await wait(() => at(695 / 24), '第 695 帧');
      await displayed(695);
      if (Platform.environment['VSASR_FRAME_CODES'] == '1') {
        // 连续跨同一个帧边界，逐次核对纹理，避免只看到播放头更新。
        for (var i = 0; i < 5; i++) {
          await press(LogicalKeyboardKey.bracketLeft);
          await wait(() => at(694 / 24), '往返第 ${i + 1} 次 · 后退');
          await displayed(694);
          await press(LogicalKeyboardKey.bracketRight);
          await wait(() => at(695 / 24), '往返第 ${i + 1} 次 · 前进');
          await displayed(695);
        }
      }
      await press(LogicalKeyboardKey.keyO);
      await wait(() => timeline().outPoint != null, '设为单帧选区');
      await wait(
        () => key('studioWindowFrames').evaluate().isNotEmpty,
        '缩略图加载',
      );

      await wait(() => visible(key('studioToggleSubtitles')), '工作室载入本地长句字幕');
      VideoSurface monitor() => tester.widget(
        find.descendant(
          of: key('studioMonitor'),
          matching: find.byType(VideoSurface),
        ),
      );
      expect(monitor().current?.text, contains('灯塔'));
      final zoomButton = find.byTooltip('放大时间轴 (+)');
      final zoomAt = tester.getCenter(zoomButton);
      await press(LogicalKeyboardKey.keyO);
      expect(key('studioMarkerFeedback'), findsOneWidget);
      expect(
        find.descendant(
          of: key('studioMonitor'),
          matching: find.textContaining('已设出点'),
        ),
        findsNothing,
      );
      await shot('selection');
      final normalMargin = monitor().style.bottomMargin;
      await tester.binding.setSurfaceSize(const Size(640, 360));
      await tester.pumpAndSettle();
      final plate = key('playerSubtitlePlate');
      expect(tester.getSize(plate).height, greaterThan(8));
      expect(
        tester.getBottomRight(plate).dy,
        lessThanOrEqualTo(tester.getBottomRight(key('studioMonitor')).dy),
      );
      await shot('compact-captions');
      await tap(key('studioToggleSubtitles'));
      expect(plate, findsNothing);
      await tap(key('studioToggleSubtitles'));
      expect(tester.getSize(plate).height, greaterThan(8));
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      await tester.pumpAndSettle();
      expect(monitor().style.bottomMargin, normalMargin);
      await tap(key('studioToggleSubtitles'));
      expect(monitor().displayMode, VideoSubtitleDisplayMode.off);
      expect(monitor().current, isNull);
      expect(timeline().segments, hasLength(2));
      await shot('clean');
      await tap(key('studioToggleSubtitles'));
      expect(monitor().current?.text, contains('灯塔'));
      expect(tester.getCenter(zoomButton), zoomAt);
      if (Platform.environment['VSASR_STUDIO_EMBEDDED'] == '1') {
        await wait(() => video.embeddedSubtitleTracks.isNotEmpty, '读取内嵌字幕轨');
        final id = video.embeddedSubtitleTracks.first.id;
        await video.selectEmbeddedSubtitleTrack(id);
        await video.seek(const Duration(microseconds: 28958333));
        final line = find.textContaining('海岸灯塔 · 内嵌字幕');
        await wait(() => line.evaluate().isNotEmpty, '工作室显示内嵌字幕');
        await tap(key('studioToggleSubtitles'));
        expect(line, findsNothing);
        expect(video.selectedEmbeddedSubtitleTrackId, id);
        await tap(find.text('影院'));
        await wait(() => line.evaluate().isNotEmpty, '影院继续显示原轨字幕');
        await shot('embedded-cinema');
        await tap(find.text('工作室'));
        await wait(() => visible(key('studioToggleSubtitles')), '原选区返回工作室');
        expect(line, findsNothing);
        await tap(key('studioToggleSubtitles'));
        await wait(() => line.evaluate().isNotEmpty, '工作室重新显示内嵌字幕');
        await video.selectEmbeddedSubtitleTrack(null);
        await wait(() => !video.seeking && at(695 / 24), '字幕开关保留播放头');
      }
      final inTime = timeline().inPoint, outTime = timeline().outPoint;
      expect(inTime, closeTo(694 / 24, .000001));
      expect(outTime, closeTo(695 / 24, .000001));
      // 缩略图仍显示 30 秒，两个落点仅隔 1.5 像素。
      final ruler = tester.getRect(key('studioRuler'));
      final center = ruler.left + (inTime! + outTime!) / 2 / 30 * ruler.width;
      for (final (offset, frame) in [(-12.0, 694), (12.0, 695)]) {
        await tester.tapAt(Offset(center + offset, ruler.bottom - 10));
        await wait(() => at(frame / 24), '选中手柄 $frame');
        await displayed(frame);
      }
      await tap(key('timelineInEarlier'));
      await wait(() => at(693 / 24), '入点提前一帧');
      await displayed(693);
      expect(timeline().inPoint, closeTo(693 / 24, .000001));
      expect(timeline().outPoint, outTime);
      await tap(key('timelineInLater'));
      await wait(() => at(694 / 24), '复原入点');
      await displayed(694);
      await tap(key('timelineOutLater'));
      await wait(() => at(696 / 24), '出点延后一帧');
      await displayed(696);
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, closeTo(696 / 24, .000001));
      await tap(key('timelineOutEarlier'));
      await wait(() => at(695 / 24), '复原出点');
      await displayed(695);
      expect(timeline().outPoint, outTime);
      expect(
        tester.widget<IconButton>(key('timelineInLater')).onPressed,
        isNull,
      );
      expect(
        tester.widget<IconButton>(key('timelineOutEarlier')).onPressed,
        isNull,
      );
      // 在窄窗用真实菜单来回移动两个端点，核对解码画面和半开区间。
      await tester.binding.setSurfaceSize(const Size(520, 924));
      await tester.pumpAndSettle();
      for (final (menu, extend, shrink, frame, original) in [
        ('timelineInMenu', '入点提前一帧', '入点延后一帧', 693, 694),
        ('timelineOutMenu', '出点延后一帧', '出点提前一帧', 696, 695),
      ]) {
        await tap(key(menu));
        final disabled = tester.widget<PopupMenuItem<int>>(
          find.ancestor(
            of: find.text(shrink),
            matching: find.byType(PopupMenuItem<int>),
          ),
        );
        expect(disabled.enabled, isFalse);
        await shot('narrow-$menu');
        await tap(find.text(shrink));
        expect(find.text(extend), findsOneWidget);
        await tap(find.text(extend));
        await wait(() => at(frame / 24), '窄窗$extend');
        await displayed(frame);
        expect(
          timeline().outPoint! - timeline().inPoint!,
          closeTo(2 / 24, .000001),
        );
        await tap(key(menu));
        await tap(find.text(shrink));
        await wait(() => at(original / 24), '窄窗$shrink');
        await displayed(original);
        expect(timeline().inPoint, inTime);
        expect(timeline().outPoint, outTime);
      }
      await tester.binding.setSurfaceSize(const Size(640, 360));
      await tester.pumpAndSettle();
      for (final id in [
        'timelineMarkIn',
        'timelineMarkOut',
        'studioSelectFrame',
        'studioPreviewSelection',
        'studioLoopSelection',
        'studioSaveClip',
        'studioAddToEditor',
      ]) {
        expect(key(id).hitTestable(), findsOneWidget, reason: id);
        expect(tester.getBottomRight(key(id)).dy, lessThanOrEqualTo(360));
      }
      await tap(key('studioPreviewSelection'));
      await wait(() => !video.playing && at(694 / 24), '单帧定格在唯一的入选帧');
      await displayed(694);
      await tap(find.byTooltip('清除选区'));
      await tap(key('studioSelectFrame'));
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, outTime);
      await displayed(694);
      await shot('compact-640');
      final smallRuler = tester.getRect(key('studioRuler'));
      final drag = await tester.startGesture(
        smallRuler.bottomCenter - Offset(smallRuler.width / 24, 10),
      );
      await drag.moveBy(Offset(-smallRuler.width / 12, 0));
      await wait(() => at(693 / 24), '小窗拖动入点提前一帧');
      expect(timeline().inPoint, closeTo(693 / 24, .000001));
      await press(LogicalKeyboardKey.escape);
      await drag.up();
      await wait(() => at(694 / 24), 'Esc 取消拖动并恢复原帧');
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, outTime);
      await displayed(694);
      await tester.binding.setSurfaceSize(const Size(415, 300));
      await tester.pumpAndSettle();
      await tap(find.byTooltip('清除选区'));
      await tap(key('studioPrecisionMenu'));
      await shot('compact-menu');
      await tap(find.text('选中当前帧并放大 (⇧I)'));
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, outTime);
      await shot('compact-415');
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      await tester.pumpAndSettle();
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, outTime);
      await shot('single-frame');
      final playhead = video.position;
      await tap(key('playerOpenEditor'));
      await wait(() => visible(key('editorAddVideoTrack')), '打开空工程');
      editor = tester.widget<EditorPage>(find.byType(EditorPage)).controller;
      expect(key('editorProblems'), findsNothing);
      await shot('empty');

      String field(String name) =>
          tester.widget<TextField>(key(name)).controller!.text;
      await tap(key('editorInsertSelection'));
      expect(
        find.descendant(
          of: key('clipSourceName'),
          matching: find.text('剪辑样片.mp4'),
        ),
        findsOneWidget,
      );
      expect(key('clipStart'), findsNothing);
      await shot('insert');
      await tap(key('clipPrecision'));
      expect(field('clipStart'), '28.916667');
      expect(field('clipEnd'), '28.958333');
      final label = field('clipLabel');
      expect(label, contains('剪辑样片'));
      await shot('precision');
      await tap(key('clipSourceName'));
      expect(field('clipSource'), path);
      await tap(find.text('取消'));
      expect(editor.project.isEmpty, isTrue);
      await tap(key('editorInsertSelection'));
      await tester.binding.setSurfaceSize(const Size(640, 360));
      await tester.pumpAndSettle();
      expect(key('clipSubmit').hitTestable(), findsOneWidget);
      expect(key('clipFirstFrame').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomRight(key('clipFirstFrame')).dy,
        lessThan(tester.getTopLeft(key('clipSubmit')).dy),
      );
      expect(key('clipLabel').hitTestable(), findsOneWidget);
      await shot('compact-insert');
      await tap(key('clipPrecision'));
      expect(key('clipStart').hitTestable(), findsOneWidget);
      expect(key('clipEnd').hitTestable(), findsOneWidget);
      expect(field('clipStart'), '28.916667');
      expect(field('clipEnd'), '28.958333');
      await shot('compact-precision');
      await tester.enterText(key('clipEnd'), '28。9');
      await tap(key('clipSubmit'));
      await tester.pumpAndSettle();
      expect(editor.project.tracks, isEmpty);
      expect(find.text('出点必须晚于入点').hitTestable(), findsOneWidget);
      expect(key('clipEnd').hitTestable(), findsOneWidget);
      await shot('compact-error');
      await tester.enterText(key('clipEnd'), '28。958333');
      await tester.pumpAndSettle();
      expect(key('clipError'), findsNothing);
      await submit();
      await tester.pumpAndSettle();
      expect(key('editorUndo').hitTestable(), findsOneWidget);
      await shot('compact-track');
      await tap(key('editorUndo'));
      expect(editor.project.tracks, isEmpty);
      expect(key('editorRedo').hitTestable(), findsOneWidget);
      await tap(key('editorRedo'));
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      await tester.pumpAndSettle();
      final clip = editor.project.videoTrack!.clips.single;
      expect(clip.sourcePath, path);
      expect(clip.label, label);
      expect(clip.frameRate, 24);
      expect(clip.sourceStart.inMicroseconds, 28916667);
      expect(clip.sourceEnd.inMicroseconds, 28958333);
      expect(editor.project.outputSize, '720x1280');
      expect(editor.selectedClipId, clip.id);
      expect(find.text('已加入主视频轨'), findsOneWidget);
      expect(find.text('再次添加'), findsOneWidget);
      await shot('timeline');
      await history();
      expect(editor.project.tracks, isEmpty);
      expect(editor.modified, isFalse);
      await history(redo: true);
      expect(editor.selectedClipId, clip.id);
      await tap(key('editorInsertSelection'));
      expect(
        tester.widget<Text>(key('clipTimelineRange')).data,
        '00:00.041 – 00:00.083',
      );
      await tap(key('clipLabel'));
      await history();
      expect(editor.project.videoTrack!.clips.single.id, clip.id);
      await submit();
      expect(editor.project.videoTrack!.clips, hasLength(2));
      final secondId = editor.project.videoTrack!.clips.last.id;
      expect(editor.selectedClipId, secondId);
      await shot('repeat');
      await history(menu: true);
      expect(editor.project.videoTrack!.clips.single.id, clip.id);
      await history(redo: true, menu: true);
      expect(editor.selectedClipId, secondId);
      await tap(key('editorUndo'));
      expect(editor.selectedClipId, clip.id);
      expect(
        (video.position - playhead).abs().inMicroseconds,
        lessThanOrEqualTo(1000),
      );
      expect(at(694 / 24), isTrue);
      debugPrint('连续添加、输入保护、快捷键与菜单撤销重做通过');
      final projectFile = '${root.path}/单帧.vtimeline';
      final recovery = TimelineRecoveryStore(rootDirectory: root);
      final session = FileProjectAutosaveStore(rootDirectory: root);
      await editor.pendingRecovery;
      final originalEdit = editor.project.toJson();
      expect((await recovery.drafts()).single.project.toJson(), originalEdit);
      Future<void> cancelQuit(
        String step, {
        bool save = false,
        bool escape = false,
        String? target,
        String? screenshot,
      }) async {
        choice = target;
        final first = tester.binding.handleRequestAppExit();
        final second = tester.binding.handleRequestAppExit();
        await wait(() => visible(key('timelineSaveBeforeLeaving')), step);
        expect(key('timelineUnsaved'), findsOneWidget);
        if (screenshot != null) await shot(screenshot);
        if (escape) {
          await press(LogicalKeyboardKey.escape);
        } else if (!save) {
          await tap(find.text('取消'));
        } else {
          await tap(key('timelineSaveBeforeLeaving'));
          if (target != null) {
            await wait(() => visible(find.text('返回编辑')), '剪辑工程写入失败');
            await tap(find.text('返回编辑'));
          }
        }
        expect(await first, ui.AppExitResponse.cancel);
        expect(await second, ui.AppExitResponse.cancel);
        expect(await session.wasPreviousSessionUnclean(), isTrue);
        expect(editor.modified, isTrue);
        expect(
          (await recovery.drafts()).single.project.toJson(),
          editor.project.toJson(),
        );
      }

      await cancelQuit('多轨编辑取消退出', screenshot: 'quit-editor');
      await cancelQuit('另存面板取消退出', save: true);
      await cancelQuit('无效目录阻止退出', save: true, target: '$path/失败.vtimeline');
      expect(editor.project.toJson(), originalEdit);
      expect(video.playing, isFalse);
      expect(
        (video.position - playhead).abs().inMilliseconds,
        lessThanOrEqualTo(1),
      );

      await pick('editorSaveProject', null, projectType);
      expect(editor.modified, isTrue);
      await save(projectFile);
      await editor.pendingRecovery;
      expect(await recovery.drafts(), isEmpty);
      // 与 Finder 测试相同，从原生菜单回调开始。实际按键另用 Release 验收。
      Future<void> saveCommand({bool saveAs = false}) async {
        picker = null;
        choice = null;
        await messenger.handlePlatformMessage(
          'vsasr/timeline_menu',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('command', saveAs ? 'timeline.saveAs' : 'timeline.save'),
          ),
          (_) {},
        );
        await tester.pump(const Duration(milliseconds: 200));
      }

      editor.setExportMode(TimelineExportMode.fast);
      await tester.pump();
      await saveCommand(saveAs: true);
      expect(picker?['name'], '单帧.vtimeline');
      expect(editor.modified, isTrue);
      await saveCommand();
      await wait(() => !editor.modified, '原生菜单指令原位保存导出方式');
      expect(picker, isNull);
      expect(
        File(projectFile).readAsStringSync(),
        contains('"export_mode": "fast"'),
      );
      editor.setExportMode(TimelineExportMode.accurate);
      await tester.pump();
      await saveCommand();
      await wait(() => !editor.modified, '原生菜单指令再次保存帧精确工程');
      expect(editor.project.toJson(), originalEdit);
      expect(await recovery.drafts(), isEmpty);
      final xml = '${root.path}/主轨.fcpxml';
      await pick('editorExportFcpXml', xml, ['fcpxml']);
      await wait(() => File(xml).existsSync(), '导出 FCPXML');
      expect(File(xml).readAsStringSync(), contains('frameDuration="1/24s"'));

      final source = File(path).statSync();
      final originalProject = File(projectFile).readAsStringSync();
      await pick('editorExport', null, ['mp4']);
      expect(editor.lastOutputPath, isNull);
      await pick('editorExport', path, ['mp4']);
      await wait(
        () => !editor.exporting && editor.status?.contains('不能覆盖') == true,
        '拒绝覆盖原片',
      );
      expect(File(path).statSync().modified, source.modified);
      expect(File(path).lengthSync(), source.size);
      expect(File(projectFile).readAsStringSync(), originalProject);
      Future<void> saveWithSubtitles(String file, String subtitlesFile) async {
        await pick('editorPickSubtitle', subtitlesFile, subtitles);
        final before = editor.project.toJson();
        await save(file);
        await pick('editorOpenProject', file, projectType);
        await wait(() => !editor.canUndo && !editor.modified, '保存后重开含字幕片段');
        expect(editor.project.toJson(), before);
        expect(editor.project.subtitlePath, subtitlesFile);
      }

      final shortSub = File('${root.path}/灯塔.srt')
        ..writeAsStringSync('1\n00:00:00,000 --> 00:00:01,500\n灯塔\n');
      await saveWithSubtitles('${root.path}/单帧字幕.vtimeline', shortSub.path);
      await render('one');
      await tap(key('editorPlayOutput'));
      await wait(
        () => key('editorPreviewFrame').evaluate().isNotEmpty,
        '打开单帧成片',
      );
      expect(tester.widget<Text>(key('editorPreviewFrame')).data, '成片帧 0');
      await displayed(694, preview: true);
      await shot('one-preview');
      await tap(key('editorClosePreview'));
      await pick('editorOpenProject', projectFile, projectType);
      await wait(() => editor.projectPath == projectFile, '恢复单帧原工程');

      await back();
      expect(timeline().inPoint, inTime);
      expect(timeline().outPoint, outTime);
      expect(
        (video.position - playhead).abs().inMilliseconds,
        lessThanOrEqualTo(1),
      );
      await tester.binding.setSurfaceSize(const Size(640, 360));
      await tester.pumpAndSettle();
      expect(key('studioSaveClip').hitTestable(), findsOneWidget);
      await tap(key('studioSaveClip'));
      await wait(
        () =>
            timeline().clips.length == 1 &&
            timeline().inPoint == null &&
            !video.playing &&
            at(694 / 24),
        '保存并回放单帧标记',
      );
      final saved = (await settings.loadDirectClips(path)).single;
      expect(saved.start, clip.sourceStart);
      expect(saved.end, clip.sourceEnd);
      await displayed(694);
      await shot('compact-replay');
      await tester.binding.setSurfaceSize(const Size(1080, 720));
      await tester.pumpAndSettle();
      await tap(find.text('精彩片段'));
      await wait(() => visible(key('clipAddToEditor0')), '精彩片段入轨入口');
      await shot('saved');
      await tap(key('clipAddToEditor0'));
      await wait(() => visible(key('clipTrack')), '已存片段选择轨道');
      expect(key('clipStart'), findsNothing);
      await tap(key('clipPrecision'));
      expect(field('clipStart'), '28.916667');
      expect(field('clipEnd'), '28.958333');
      await tap(key('clipTrack'));
      await tap(find.text('新建叠加轨'));
      await submit();
      expect(editor.project.tracks.length, 2);
      expect(editor.project.videoTrack!.clips.single.id, clip.id);
      expect(
        editor.project.tracks.last.clips.single.sourceStart,
        clip.sourceStart,
      );
      await history(menu: true);
      expect(editor.project.tracks, hasLength(1));
      await history(redo: true, menu: true);
      expect(editor.project.tracks.last.kind, TimelineTrackKind.overlay);
      await shot('overlay');
      await pick('editorOpenProject', projectFile, projectType);
      await tap(find.text('取消'));
      expect(editor.project.tracks.length, 2);
      final invalid = File('${root.path}/损坏.vtimeline')..writeAsStringSync('{');
      await pick('editorOpenProject', invalid.path, projectType);
      await tap(key('editorConfirm'));
      await wait(() => editor.status?.contains('失败') == true, '无效工程保留原有轨道');
      expect(editor.modified, isTrue);
      expect(editor.project.tracks.length, 2);
      await back();
      await video.seek(const Duration(seconds: 59));
      await wait(() => at(59), '跨分钟入点');
      await press(LogicalKeyboardKey.keyI);
      await video.seek(const Duration(seconds: 61));
      await wait(() => at(61), '跨分钟出点');
      await press(LogicalKeyboardKey.keyO);
      await press(LogicalKeyboardKey.keyZ);
      expect(find.text('2.5 s'), findsOneWidget);
      await tap(key('studioAddToEditor'));
      await wait(() => visible(key('clipTrack')), '从选区直接加入已有工程');
      await tap(key('clipPrecision'));
      expect(field('clipStart'), '59');
      expect(field('clipEnd'), '61');
      await submit();
      expect(editor.project.videoTrack!.clips.length, 2);
      expect(editor.project.videoTrack!.clips.last.position, clip.duration);
      expect(editor.project.tracks.length, 2);
      final srt = File("${root.path}/对白 '访谈' 01.srt")
        ..writeAsStringSync(
          '1\n00:00:00,000 --> 00:00:01,500\n跨过一分钟。\n\n2\n00:00:01,500 --> 00:00:04,000\n第二段对白\n',
        );
      await pick('editorPickSubtitle', srt.path, subtitles);
      expect(editor.project.subtitlePath, srt.path);
      await pick('editorPickSubtitle', null, subtitles);
      expect(editor.project.subtitlePath, srt.path);
      final text = srt.readAsStringSync();
      final empty = File('${root.path}/空白.srt')..writeAsStringSync('');
      await pick('editorPickSubtitle', empty.path, subtitles);
      await wait(() => find.text('字幕文件为空').evaluate().isNotEmpty, '无效字幕保留原选择');
      expect(editor.project.subtitlePath, srt.path);
      final multi = '${root.path}/跨分钟.vtimeline';
      await save(multi);
      final tracks = editor.project.toJson();
      await pick('editorOpenProject', projectFile, projectType);
      await wait(() => editor.projectPath == projectFile, '重开单帧工程');
      expect(editor.project.tracks.length, 1);
      expect(editor.project.subtitlePath, isNull);
      await pick('editorOpenProject', multi, projectType);
      await wait(() => editor.projectPath == multi, '重开含字幕的多轨工程');
      await pick('editorSaveProject', null, projectType);
      expect(picker?['name'], '跨分钟.vtimeline');
      expect(editor.projectPath, multi);
      expect(editor.project.toJson(), tracks);
      await shot('loaded');
      await render('multi');
      expect(srt.readAsStringSync(), text);
      expect(File(projectFile).readAsStringSync(), originalProject);
      await shot('exported');
      await tap(key('editorPlayOutput'));
      double progress() =>
          tester.widget<Slider>(key('editorPreviewProgress')).value;
      await wait(
        () => visible(key('editorPreviewProgress')) && progress() > .03,
        '独立成片回放',
      );
      await tap(key('editorPreviewToggle'));
      final paused = progress();
      expect(
        tester.widget<Text>(key('editorPreviewTime')).data,
        endsWith(' / 00:02.041'),
      );
      await shot('preview');
      expect(progress(), closeTo(paused, .05));
      int outputFrame() => int.parse(
        tester.widget<Text>(key('editorPreviewFrame')).data!.split(' ').last,
      );
      final pausedFrame = outputFrame();
      await displayed(
        pausedFrame == 0 ? 694 : 1415 + pausedFrame,
        preview: true,
      );
      await press(LogicalKeyboardKey.bracketRight);
      await wait(() => outputFrame() == pausedFrame + 1, '成片向前逐帧');
      await displayed(1416 + pausedFrame, preview: true);
      await tap(key('editorPreviewPrevious'));
      await wait(() => outputFrame() == pausedFrame, '成片退回原帧');
      await displayed(
        pausedFrame == 0 ? 694 : 1415 + pausedFrame,
        preview: true,
      );
      await history(menu: true);
      expect(editor.project.toJson(), tracks);
      expect(at(61), isTrue);
      await tap(key('editorClosePreview'));
      await back();
      expect(timeline().inPoint, 59);
      expect(timeline().outPoint, 61);
      expect(find.text('2.5 s'), findsOneWidget);
      expect(at(61), isTrue);
      await displayed(1464);
      await shot('returned');
      await tap(key('playerOpenEditor'));
      await wait(() => visible(key('editorReset')), '单独导出跨分钟选区');
      await tap(key('editorReset'));
      await tap(key('editorConfirm'));
      await tap(key('editorInsertSelection'));
      await submit();
      await history();
      expect(editor.project.tracks, isEmpty);
      await history(redo: true);
      await saveWithSubtitles('${root.path}/两秒.vtimeline', srt.path);
      await render('version-a');
      await tap(key('editorPlayOutput'));
      await wait(
        () =>
            visible(key('editorPreviewProgress')) &&
            tester.widget<Slider>(key('editorPreviewProgress')).value > .03,
        '独立回放两秒成片',
      );
      await tap(key('editorClosePreview'));
      await back();
      await press(LogicalKeyboardKey.bracketRight);
      await wait(() => at(1465 / 24), '跨分钟出点延后一帧');
      await press(LogicalKeyboardKey.keyO);
      await tap(key('studioAddToEditor'));
      await wait(() => visible(key('clipTrack')), '版本 B');
      await tap(key('clipPrecision'));
      expect(field('clipEnd'), '61.041667');
      await tap(find.text('取消'));
      await tap(key('editorReset'));
      await tap(key('editorConfirm'));
      await tap(key('editorInsertSelection'));
      await submit();
      expect(
        editor.project.videoTrack!.clips.single.sourceEnd.inMicroseconds,
        61041667,
      );
      await render('version-b');
      await back();
      await tap(find.text('影院'));
      await video.playOrPause();
      await wait(
        () => video.playing && video.actualPosition.inMilliseconds > 61200,
        '原片在影院从原位置继续播放',
      );
      await cancelQuit('播放时按 Esc 取消退出', escape: true);
      await wait(() => video.playing, '取消退出后继续播放');
      await video.pause();
      await wait(() => !video.playing, '影院暂停');
      final lastEdit = editor.project.toJson();
      final lastPosition = video.actualPosition;
      await cancelQuit('退回影院后仍检查剪辑工程', screenshot: 'quit-player');
      expect(editor.project.toJson(), lastEdit);
      expect(video.actualPosition, lastPosition);
      Future<void> finder(List<String> paths) async {
        incoming = paths;
        unawaited(
          messenger.handlePlatformMessage(
            menu.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('filesAvailable'),
            ),
            (_) {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }

      await finder([multi, path]);
      await wait(
        () => find.text('请单独打开一个剪辑工程').evaluate().isNotEmpty,
        '混合打开不覆盖剪辑',
      );
      expect(editor.project.toJson(), lastEdit);
      await finder([multi]);
      await wait(() => visible(key('editorConfirm')), '通过系统打开工程前提示未保存的修改');
      await tap(find.text('取消'));
      expect(editor.project.toJson(), lastEdit);
      expect(editor.modified, isTrue);
      await finder([multi]);
      await wait(() => visible(key('editorConfirm')), '再次选择工程');
      await tap(key('editorConfirm'));
      await wait(() => visible(key('editorOpenProject')), '系统文件队列重开跨分钟工程');
      expect(editor.project.toJson(), tracks);
      expect(editor.modified, isFalse);
      expect(video.filePath, path);
      expect(video.playing, isFalse);
      expect(video.actualPosition, lastPosition);
      await tap(key('multitrackBackButton'));
      await wait(() => visible(key('playerBackButton')), '关闭工程返回原影片');
      await returnToLibrary();
      await tester.pumpWidget(const SizedBox.shrink());

      // 重建首页与视频控制器，把已保存的工程作为启动时唯一的外部文件。
      final fresh = VideoPlaybackController();
      addTearDown(fresh.dispose);
      incoming = [multi];
      await mount(fresh);
      await wait(() => visible(key('editorOpenProject')), '空会话直接重开跨分钟工程');
      // 原片退出时 AppKit 会撤销置顶。独立打开工程后仍需要窗口绘制每一帧。
      if (testWindow) {
        expect(await window.invokeMethod<bool>('setPinned', true), isTrue);
      }
      final restored = tester
          .widget<EditorPage>(find.byType(EditorPage))
          .controller;
      expect(restored.projectPath, multi);
      expect(restored.project.toJson(), tracks);
      expect(restored.modified, isFalse);
      expect(fresh.filePath, isNull);
      expect(fresh.playing, isFalse);
      await shot('reopened');
      await tap(key('multitrackBackButton'));
      await wait(() => visible(key('sidebar-settings')), '从剪辑工程返回影视库');
      expect(fresh.filePath, isNull);
      selectedProject = PickedProjectFile(
        name: '单帧.vtimeline',
        path: projectFile,
      );
      await tap(find.text('打开剪辑工程'));
      await wait(() => visible(key('editorOpenProject')), '首页打开已有项目进入单帧剪辑');
      expect(restored.projectPath, projectFile);
      expect(
        restored.project.videoTrack!.clips.single.sourceStart.inMicroseconds,
        28916667,
      );
      expect(fresh.filePath, isNull);
      await tap(key('editorAddAudioTrack'));
      await restored.pendingRecovery;
      final interrupted = restored.project.toJson();
      expect((await recovery.drafts()).single.project.toJson(), interrupted);
      debugPrint('重开工程后添加音轨，恢复草稿与轨道数据一致');
      await tap(key('multitrackBackButton'));
      await wait(() => visible(key('sidebar-settings')), '工程未保存返回片库');
      final quitFromLibrary = tester.binding.handleRequestAppExit();
      await wait(() => visible(key('timelineSaveBeforeLeaving')), '影视库退出保护');
      await tap(find.text('取消'));
      expect(await quitFromLibrary, ui.AppExitResponse.cancel);
      await wait(() => visible(key('resumeTimeline')), '片库可直接继续剪辑');
      await tap(key('resumeTimeline'));
      await wait(() => visible(key('editorOpenProject')), '继续剪辑不重新载入');
      expect(restored.project.toJson(), interrupted);
      expect(restored.modified, isTrue);
      await tap(key('multitrackBackButton'));
      await tester.pumpWidget(const SizedBox.shrink());
      // 释放页面不是放弃工程。新会话应能查看并恢复，直到成功另存。
      await mount(fresh);
      await wait(() => visible(key('reviewTimelineDraft')), '影视库显示本机剪辑草稿');
      await tap(key('reviewTimelineDraft'));
      await wait(() => visible(key('timelineRecover')), '预览将恢复的轨道和原素材');
      await shot('recover');
      await tap(key('timelineRecover'));
      await wait(() => visible(key('editorOpenProject')), '恢复到多轨工程');
      final recovered = tester
          .widget<EditorPage>(find.byType(EditorPage))
          .controller;
      expect(recovered.modified, isTrue);
      expect(recovered.projectPath, isNull);
      expect(recovered.project.toJson(), interrupted);
      expect(fresh.filePath, isNull);
      expect(File(projectFile).readAsStringSync(), originalProject);
      choice = '$path/不可写.vtimeline';
      final quitAndSave = tester.binding.handleRequestAppExit();
      await wait(() => visible(key('timelineSaveBeforeLeaving')), '退出前另存恢复工程');
      await tap(key('timelineSaveBeforeLeaving'));
      expect(picker?['name'], '单帧 - 副本.vtimeline');
      await wait(() => visible(key('timelineRetrySaveAs')), '写入失败后可直接另存');
      expect((await recovery.drafts()).single.project.toJson(), interrupted);
      expect(await session.wasPreviousSessionUnclean(), isTrue);
      await shot('save-error');
      choice = '${root.path}/取回的剪辑.vtimeline';
      await tap(key('timelineRetrySaveAs'));
      expect(await quitAndSave, ui.AppExitResponse.exit);
      expect(recovered.modified, isFalse);
      expect(recovered.projectPath, choice);
      expect(File(projectFile).readAsStringSync(), originalProject);
      expect(await recovery.drafts(), isEmpty);
      expect(await session.wasPreviousSessionUnclean(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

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
  Future<void> writeString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async => _values[key] = value;

  @override
  Future<void> writeInt(String key, int value) async => _values[key] = value;

  @override
  Future<void> writeDouble(String key, double value) async =>
      _values[key] = value;
}
