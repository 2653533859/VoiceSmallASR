// macOS 真机用例。VSASR_TRACKS_DIR 中 A 为中文、英语，B 反序，AutoEN 默认第二轨。
// 使用本机模型和临时影视库，所有识别均离线进行。
import 'dart:async';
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
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

/// 只延迟第一轨的一次回调，文件读写、媒体校验和识别仍使用正式实现。
class _Cache extends VideoSubtitleCache {
  _Cache(Directory root) : super(rootDirectory: root);
  Completer<void>? delay;

  @override
  Future<TranscriptionResult?> read(
    String mediaPath, {
    String configurationScope = '',
  }) async {
    final pending = delay;
    final result = await super.read(
      mediaPath,
      configurationScope: configurationScope,
    );
    if (pending != null) await pending.future;
    return result;
  }
}

class _Settings extends AppSettingsRepository {
  _Settings(this.root);
  final String root;
  String get library => '$root/test.vlib';
  File get history => File('$root/history.json');

  @override
  Future<String> loadLibraryPath() async => library;

  @override
  Future<Map<String, WatchEntry>> loadWatchHistory() async => WatchEntry.decode(
    await history.exists() ? await history.readAsString() : null,
  );

  @override
  Future<void> saveWatchHistory(Map<String, WatchEntry> entries) async {
    await history.writeAsString(jsonEncode(entries));
  }

  @override
  Future<AsrConfig> loadConfig({AsrConfig? fallback}) async => AsrConfig();

  @override
  Future<VideoViewingSettings> loadVideoViewingSettings() async =>
      const VideoViewingSettings(fullscreenOnOpen: false);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final source = Platform.environment['VSASR_TRACKS_DIR'];
  final review = Platform.environment['VSASR_REVIEW'];
  testWidgets(
    'Mac 播放器 · 双语音轨切换、离线识别、分轨复用和恢复',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('vsasr-tracks-');
      addTearDown(() => root.delete(recursive: true));
      final settings = _Settings(root.path);
      await const MediaLibraryStore().create(settings.library);
      final cache = _Cache(root);
      final manual = await File('${root.path}/手工.srt')
          .writeAsString('1\n00:00:00,000 --> 00:00:04,000\n手工校对稿\n');
      final boundary = GlobalKey();
      late VideoPlaybackController video;
      late TranscribeController c;
      late String path;
      final player = find.byType(VimpoPlayerView);
      PlayerSessionController session() =>
          tester.widget<VimpoPlayerView>(player).session!;
      Finder key(String name) => find.byKey(Key(name));
      Future<void> until(bool Function() ready, String label) async {
        final timer = Stopwatch()..start();
        while (!ready()) {
          if (timer.elapsed.inSeconds > 35) {
            fail(
              '等待$label超时 · ${video.errorText} · ${c.statusText} · ${video.audioTracks} · ${video.audioStream?.index} · ${player.evaluate().isEmpty ? null : session().recognitionError}',
            );
          }
          await tester.pump(const Duration(milliseconds: 50));
        }
        debugPrint(
          '$label · ${video.position} · ${video.audioTrackId == null ? '自动' : '手动'}'
          ' · ${video.recognitionTrackName ?? (video.noAudio ? '无音轨' : '待选轨')}',
        );
      }

      Future<void> capture(String name) async {
        if (review == null) return;
        await tester.pump(const Duration(milliseconds: 300));
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await layer.toImage(pixelRatio: 1.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$review/$name.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      }

      Future<void> tap(Finder item) async {
        expect(item, findsOneWidget);
        await tester.ensureVisible(item);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tap(item);
        await tester.pump(const Duration(milliseconds: 280));
      }

      Future<void> closePanel() async {
        if (key('cinemaPanel').evaluate().isEmpty) return;
        await tester.sendKeyEvent(
          LogicalKeyboardKey.escape,
          physicalKey: PhysicalKeyboardKey.escape,
        );
        await tester.pump(const Duration(milliseconds: 350));
      }

      Future<void> open(
        String file, {
        bool mount = false,
        bool viaLibrary = false,
      }) async {
        path = viaLibrary
            ? (await File('$source/$file').copy('${root.path}/入库-$file')).path
            : '$source/$file';
        if (mount) {
          final folder = await root.createTemp('session-');
          c = TranscribeController(offlineMode: true);
          video = VideoPlaybackController();
          addTearDown(c.shutdown);
          addTearDown(video.dispose);
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: StudioTheme.getThemeData(
                  accent: AppThemeAccent.graphite,
                ),
                home: HomePage(
                  controller: c,
                  video: video,
                  settings: settings,
                  pickFile: () async => path,
                  translationProviderResolver: () async => null,
                  pickSubtitleFile: () async =>
                      SubtitleFileData(name: '手工.srt', path: manual.path),
                  subtitleCache: cache,
                  autosaveStore: FileProjectAutosaveStore(
                    rootDirectory: folder,
                  ),
                ),
              ),
            ),
          );
          await until(
            () => key('sidebar-nowPlaying').evaluate().isNotEmpty,
            '载入播放器',
          );
          await video.setVolume(0);
          if (viaLibrary) {
            await until(
              () => find.text('加入影视库').evaluate().isNotEmpty,
              '载入临时影视库',
            );
            await tap(find.text('加入影视库'));
            await until(
              () =>
                  player.evaluate().isNotEmpty &&
                  !video.busy &&
                  video.filePath == path &&
                  video.duration.inSeconds > 0,
              '入库 $file',
            );
            return;
          }
          await tap(key('sidebar-nowPlaying'));
          await tap(key('playerQuickOpenLocal'));
        } else {
          await closePanel();
          session().onOpenLocalFile!();
        }
        await until(
          () =>
              video.filePath == path &&
              !video.busy &&
              video.playing &&
              video.duration.inSeconds > 10 &&
              video.actualPosition.inMilliseconds > 100,
          '播放 $file',
        );
        await video.pause();
        await until(() => !video.playing, '暂停');
        await tester.pump(const Duration(milliseconds: 350));
        expect(c.modelReady, isTrue);
      }

      Future<void> audio(int? index, int actual, {String? shot}) async {
        final paused = !video.playing;
        final position = video.actualPosition;
        final id = index == null
            ? null
            : video.audioTracks.keys.elementAt(index);
        await closePanel();
        await tester.sendKeyEvent(
          LogicalKeyboardKey.keyS,
          physicalKey: PhysicalKeyboardKey.keyS,
        );
        await tester.pump(const Duration(milliseconds: 350));
        await tap(find.text('音频'));
        await tap(find.text(id == null ? '自动选择' : video.audioTracks[id]!));
        await until(
          () =>
              !video.switchingAudio &&
              video.audioTrackId == id &&
              video.audioStream?.index == actual,
          '选择音轨 ${actual + 1}',
        );
        if (shot != null) await capture(shot);
        await closePanel();
        if (paused) {
          expect(video.playing, isFalse);
          expect(
            (video.actualPosition - position).abs().inMilliseconds,
            lessThan(300),
          );
        }
      }

      Future<void> reader() async {
        await closePanel();
        await tester.sendKeyEvent(
          LogicalKeyboardKey.keyT,
          physicalKey: PhysicalKeyboardKey.keyT,
        );
        await tester.pump(const Duration(milliseconds: 350));
        // 从工作室回到影院会保留上次查看的「精彩片段」页签。
        final transcript = find.text('文稿').hitTestable();
        if (transcript.evaluate().isNotEmpty) await tap(transcript.first);
      }

      Future<TranscriptionResult?> cached(int index) => cache
          .forAudioTrack(index)
          .read(path, configurationScope: localSubtitleCacheScope(c.config));
      Future<String> recognize(
        int index,
        String word,
        String name, {
        bool library = false,
      }) async {
        expect(c.result?.isEmpty ?? true, isTrue);
        expect(await cached(index), isNull);
        await reader();
        await tap(key('readerRecognize'));
        var incremental = false;
        await until(() {
          final task = session().recognition;
          if (task?.preview?.isEmpty == false) {
            expect(task!.audioTrackIndex, index);
            incremental = true;
          }
          return session().recognitionError != null ||
              (task == null && c.result?.isEmpty == false);
        }, '识别 $name');
        expect(session().recognitionError, isNull);
        final result = c.result!;
        debugPrint(
          '$name · ${result.length} 句 · 增量 $incremental · ${result.segments.first.text}',
        );
        expect(result.text.toLowerCase(), contains(word));
        expect((await cached(index))?.text, result.text);
        expect(session().subtitleStorage, library ? '已写入影视库' : '仅缓存到本机');
        if (review != null) {
          await File('$review/$name.srt')
              .writeAsString(renderSubtitles(result, 'srt'));
        }
        await capture(name);
        return result.text;
      }

      await open('Dual-A.mp4', mount: true);
      expect(video.audioTracks.length, 2);
      expect(video.audioStream?.index, 0);
      await video.seek(const Duration(seconds: 6));
      await until(
        () => !video.seeking && video.position.inSeconds == 6,
        '定位至 6 秒',
      );
      await audio(1, 1, shot: 'audio-selection');
      await tap(find.text('工作室'));
      await until(() => key('studioRuler').evaluate().isNotEmpty, '工作室就绪');
      await video.seek(Duration.zero);
      await until(
        () => !video.seeking && video.position.inMilliseconds < 200,
        '选区起点',
      );
      await tester.sendKeyEvent(
        LogicalKeyboardKey.keyI,
        physicalKey: PhysicalKeyboardKey.keyI,
      );
      await video.seek(const Duration(seconds: 5));
      await until(
        () => !video.seeking && video.position.inSeconds == 5,
        '选区终点',
      );
      await tester.sendKeyEvent(
        LogicalKeyboardKey.keyO,
        physicalKey: PhysicalKeyboardKey.keyO,
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tap(find.text('精彩片段'));
      await tap(key('recognizeMarkedRange'));
      await tap(find.text('识别并预览'));
      await until(
        () => find.textContaining('harbor').evaluate().isNotEmpty,
        '工作室选区识别为英语',
      );
      await tester.ensureVisible(find.textContaining('harbor').last);
      await capture('studio-range');
      await tap(find.text('取消'));
      expect(await cached(1), isNull);
      expect(c.result?.isEmpty ?? true, isTrue);
      if (find.text('文稿').hitTestable().evaluate().isNotEmpty) {
        await tap(find.text('文稿').hitTestable().first);
      }
      await tap(find.text('影院'));
      await video.seek(const Duration(seconds: 6));
      await until(
        () => !video.seeking && video.position.inSeconds == 6,
        '返回影院，保持音轨',
      );
      expect(video.audioStream?.index, 1);
      final en = await recognize(1, 'harbor', 'A2-en');
      expect(session().onDiagnostics, isNotNull);
      expect(await cached(0), isNull);
      await audio(0, 0);
      expect(session().result?.isEmpty ?? true, isTrue);
      expect(session().onDiagnostics, isNull, reason: '中文音轨不应沿用英文识别报告');
      final zh = await recognize(0, '海边', 'A1-zh');
      expect(session().onDiagnostics, isNotNull);
      expect((await cached(1))?.text, en);
      await audio(null, 0);
      expect(c.result?.text, zh);
      await audio(1, 1);
      await until(() => c.result?.text == en, '切回英文缓存');
      expect(session().recognition, isNull);
      expect(session().onDiagnostics, isNull, reason: '缓存命中不应展示另一音轨的耗时');
      debugPrint('切换音轨及恢复缓存时，识别详情不跨音轨显示');
      final slow = cache.delay = Completer<void>();
      await video.selectAudioTrack(video.audioTracks.keys.first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.result?.isEmpty ?? true, isTrue);
      await video.selectAudioTrack(video.audioTracks.keys.last);
      await until(() => c.result?.text == en, '快速往返切轨，第二轨先命中');
      slow.complete();
      cache.delay = null;
      await tester.pump(const Duration(milliseconds: 350));
      expect(c.result?.text, en);
      debugPrint('第一轨迟到的缓存没有覆盖第二轨');
      expect((await cache.inspect()).entries.length, 2);
      expect((await settings.loadWatchHistory())[path]?.audioTrackIndex, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
      await open('Dual-A.mp4', mount: true);
      await until(
        () =>
            video.audioTrackId != null &&
            video.audioStream?.index == 1 &&
            c.result?.text == en,
        '重建播放器，恢复选轨与英文缓存',
      );
      expect(session().recognition, isNull);
      await audio(null, 0);
      await until(() => c.result?.text == zh, '自动选择恢复中文');
      await tester.sendKeyEvent(
        LogicalKeyboardKey.space,
        physicalKey: PhysicalKeyboardKey.space,
      );
      await until(() => video.playing, '播放中切换配音');
      final before = video.actualPosition;
      await audio(1, 1);
      await until(
        () =>
            video.playing &&
            video.actualPosition > before &&
            c.result?.text == en,
        '播放不中断，字幕同步切换',
      );
      await video.pause();
      await until(() => !video.playing, '暂停并校对');
      // media_kit 到达片尾会清空轨道，回退后 mpv 并不会重新发送列表。
      await video.seek(video.duration - const Duration(seconds: 1));
      await until(() => !video.seeking, '跳到片尾前');
      await video.playOrPause();
      await until(() => video.completed && !video.playing, '播放到片尾');
      await tester.pump(const Duration(milliseconds: 300));
      expect(video.audioTracks.length, 2);
      expect(video.audioTrackId, video.audioTracks.keys.last);
      expect(video.audioStream?.index, 1);
      await audio(0, 0, shot: 'end-selection');
      await until(() => c.result?.text == zh, '片尾能切回中文缓存');
      await video.seek(const Duration(seconds: 6));
      await until(
        () => !video.seeking && video.position.inSeconds == 6,
        '片尾回退',
      );
      await audio(1, 1);
      await until(() => c.result?.text == en, '回退后能切回英文缓存');
      expect(session().recognition, isNull);
      final original = c.result!;
      final correction = original.copyWith(
        segments: [
          original.segments.first.copyWith(text: '校对后的英文'),
          ...original.segments.skip(1),
        ],
      );
      c.applyEditedResult(correction);
      await audio(0, 0);
      await until(() => c.result?.text == zh, '中文轨没有混入校对内容');
      await audio(1, 1);
      await until(() => c.result?.text == correction.text, '切回英文保留未导出的校对');
      expect((await cached(1))?.text, en);
      await open('Dual-B.mp4');
      await reader();
      await tap(key('readerRecognize'));
      await until(() => session().recognition != null, '第一轨任务已启动');
      final old = session().recognition!;
      await video.selectAudioTrack(video.audioTracks.keys.last);
      await until(() => session().recognition == null, '切轨取消旧任务');
      expect(old.cancelled, isTrue);
      await closePanel();
      await recognize(1, '海边', 'B2-zh');
      expect(await cached(0), isNull);
      await open('AutoEN.mp4');
      expect(video.audioTrackId, isNull);
      expect(video.audioStream?.index, 1);
      await recognize(1, 'harbor', 'default-en');
      expect(await cached(0), isNull);
      await open('Dual-A.mkv');
      await audio(1, 1);
      await recognize(1, 'harbor', 'mkv-en');
      expect(await cached(0), isNull);
      // 第三轨前穿插一条字幕流，容器流编号、音频序号和源轨 ID 均不同。
      if (await File('$source/Interleaved.mp4').exists()) {
        await open('Interleaved.mp4');
        expect(video.audioTracks.length, 3);
        expect(video.embeddedSubtitleTracks, isNotEmpty);
        await audio(2, 2);
        await recognize(2, 'harbor', 'third-en');
        expect(await cached(0), isNull);
        expect(await cached(1), isNull);
      }
      await open('NoAudio.mp4');
      expect(video.noAudio, isTrue);
      await reader();
      expect(session().onTranscribe, isNull);
      expect(key('readerRecognize'), findsNothing);
      expect(find.textContaining('影片没有音轨'), findsOneWidget);
      await capture('silent');
      await open('Dual-A.mp4');
      session().onImportSubtitle!();
      await until(() => c.result?.text == '手工校对稿', '导入外挂字幕');
      await audio(1, 1);
      expect(c.result?.text, '手工校对稿');
      expect((await cached(1))?.text, en);
      expect((await cached(0))?.text, zh);
      debugPrint('两轨缓存和手工外挂互不覆盖');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
      await open('AutoEN.mp4', mount: true, viaLibrary: true);
      await until(
        () => session().recognition == null && c.result?.isEmpty == false,
        '入库自动识别结束',
      );
      expect(video.audioStream?.index, 1);
      final alternate = c.result!.text;
      expect(alternate.toLowerCase(), contains('harbor'));
      expect((await cached(1))?.text, alternate);
      expect(await cached(0), isNull);
      List<File> originals() =>
          Directory(settings.library)
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.srt'))
              .toList();
      expect(originals(), isEmpty);
      await audio(0, 0);
      await recognize(0, '海边', 'library-zh', library: true);
      await until(() => originals().isNotEmpty, '第一音轨写入影视库');
      final libraryText = await originals().single.readAsString();
      expect(libraryText, contains('海边'));
      await audio(1, 1);
      await until(() => c.result?.text == alternate, '库内切回第二音轨缓存');
      expect(await originals().single.readAsString(), libraryText);
      debugPrint('库内原轨保留，第二音轨仅写本机缓存');
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !Platform.isMacOS || source == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
