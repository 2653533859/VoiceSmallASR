import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';
import 'package:vsasr_app/src/ui/player/cinema_scrubber.dart';
import 'package:vsasr_app/src/ui/player/player_recognition.dart';
import 'package:vsasr_app/src/ui/player/player_session_controller.dart';
import 'package:vsasr_app/src/ui/studio/studio_timeline.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_dialogs.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart';

class _FakeVimpoVideoBackend implements VideoPlayerBackend {
  Duration currentPosition = const Duration(seconds: 2);
  bool isPlaying = false;
  int playOrPauseCalls = 0;
  final List<Duration> seeks = <Duration>[];
  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();

  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      const SizedBox.expand();

  @override
  Stream<Duration> get position => Stream<Duration>.value(currentPosition);

  @override
  Stream<Duration> get duration =>
      Stream<Duration>.value(const Duration(minutes: 44, seconds: 23));

  @override
  Stream<bool> get playing => _playingController.stream;

  @override
  Future<void> open(String path) async {}

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    isPlaying = !isPlaying;
    _playingController.add(isPlaying);
  }

  @override
  Future<void> seek(Duration position) async {
    currentPosition = position;
    seeks.add(position);
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {
    await _playingController.close();
  }
}

class _OverlayVideoBackend extends _FakeVimpoVideoBackend {
  @override
  Widget buildVideo({VideoOverlayBuilder? overlayBuilder}) =>
      overlayBuilder!(() async {});
}

class _QueueBackend extends _OverlayVideoBackend
    implements PlaybackCompletionBackend {
  final events = StreamController<bool>.broadcast(sync: true);
  @override
  Stream<bool> get completed => events.stream;

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _WindowBackend extends _OverlayVideoBackend
    implements VideoGeometryBackend {
  final geometry = StreamController<double?>.broadcast(sync: true);

  @override
  Stream<double?> get displayAspectRatio => geometry.stream;

  @override
  Future<void> dispose() async {
    await geometry.close();
    await super.dispose();
  }
}

Future<void> _openTranscript(WidgetTester tester) async {
  expect(find.text('文稿'), findsNothing);
  await tester.tap(find.byTooltip('展开侧栏'));
  await tester.pumpAndSettle();
  expect(find.text('文稿'), findsOneWidget);
}

void main() {
  testWidgets('连播仅响应新的结束信号，跟随重排，队尾不回绕，工作室不切片', (tester) async {
    final backend = _QueueBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    const a = MediaItemRecord(id: 'a', title: '一', mediaPath: '/a.mp4');
    const b = MediaItemRecord(id: 'b', title: '二', mediaPath: '/b.mp4');
    const c = MediaItemRecord(id: 'c', title: '三', mediaPath: '/c.mp4');
    final selected = <MediaItemRecord>[];
    await video.open(a.mediaPath);
    Future<void> build(
      List<MediaItemRecord> items, {
      bool autoplay = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: VimpoPlayerView(
            controller: video,
            playlist: items,
            queueAutoplay: autoplay,
            onPlayItem: selected.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await build([a, b, c], autoplay: false);
    backend.events.add(true);
    expect(selected, isEmpty);
    await build([b, a, c]);
    expect(selected, isEmpty);
    backend.events.add(false);
    await video.playOrPause();
    await tester.pump();
    await video.pause();
    await tester.pump();
    expect(selected, isEmpty);
    backend.events.add(true);
    backend.events.add(true);
    expect(selected, [c]);
    await video.open(c.mediaPath);
    await tester.pumpAndSettle();
    expect(video.completed, isFalse);
    backend.events.add(true);
    await tester.pump();
    expect(find.text('播放列表已播完'), findsOneWidget);
    expect(selected, [c]);
    await video.open(a.mediaPath);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('playerModeSwitch')));
    await tester.pumpAndSettle();
    backend.events.add(true);
    expect(selected, [c]);
  });

  testWidgets('窗口只初次适配，系统媒体命令按队列执行，离开时释放', (tester) async {
    const channel = MethodChannel('vsasr/player_window');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'isFullscreen' => false,
        'fitVideo' => true,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> send(String method, Object args) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        null,
      );
      await tester.pump();
    }

    final backend = _WindowBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/第一部.mp4');
    MediaItemRecord? next;
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [Segment(text: '台词', start: 0, end: 3)],
          ),
          playlist: const [
            MediaItemRecord(id: '1', title: '一', mediaPath: '/tmp/第一部.mp4'),
            MediaItemRecord(id: '2', title: '二', mediaPath: '/tmp/第二部.mp4'),
          ],
          onPlayItem: (item) => next = item,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fits = calls.where((call) => call.method == 'fitVideo');
    Map latest() =>
        calls.lastWhere((call) => call.method == 'nowPlaying').arguments as Map;
    expect(latest()['title'], '第一部.mp4');
    expect(latest()['previous'], false);
    expect(latest()['next'], true);
    backend.geometry.add(double.nan);
    expect(fits, isEmpty);
    backend.geometry.add(9 / 16);
    await tester.pump(const Duration(milliseconds: 60));
    expect(fits, isEmpty);
    backend.geometry.add(16 / 9);
    await tester.pump(const Duration(milliseconds: 180));
    backend.geometry.add(4 / 3);
    await tester.pump();
    expect(fits.single.arguments, {'ratio': 16 / 9, 'requested': false});
    await send('command', 'fitVideo');
    expect(fits.last.arguments, {'ratio': 4 / 3, 'requested': true});
    Map controlsState() =>
        calls.lastWhere((call) => call.method == 'playerControls').arguments
            as Map;
    final bar = find.byKey(const Key('cinemaControls'));
    final initial = tester.getRect(bar);
    // 鼠标快速拖动有时只收到一次合并的位移，不能丢掉按下到首个事件的距离。
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.down(initial.topCenter + const Offset(0, 5));
    await mouse.moveBy(const Offset(60, -80));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(controlsState()['moved'], isTrue);
    final travel = tester.getRect(bar).topLeft - initial.topLeft;
    expect(travel.dx, closeTo(60, .01));
    expect(travel.dy, closeTo(-80, .01));
    await send('command', 'resetControls');
    expect(controlsState()['moved'], isFalse);
    expect(tester.getRect(bar), initial);
    await send('command', 'toggleControls');
    expect(controlsState()['hideButtons'], isTrue);
    await send('command', 'toggleControls');
    expect(controlsState()['hideButtons'], isFalse);
    await send('command', 'findTranscript');
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('transcriptSearchField'));
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    expect(
      tester.getSemantics(search),
      isSemantics(isTextField: true, label: '查找台词或译文'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    await send('remoteCommand', {'action': 'play'});
    await send('remoteCommand', {'action': 'play'});
    expect(backend.playOrPauseCalls, 1);
    expect(latest()['playing'], true);
    await send('remoteCommand', {'action': 'pause'});
    await send('remoteCommand', {'action': 'pause'});
    expect(backend.playOrPauseCalls, 2);
    await send('remoteCommand', {'action': 'toggle'});
    expect(video.playing, true);
    await send('remoteCommand', {'action': 'seek', 'seconds': 9.25});
    await send('remoteCommand', {'action': 'back', 'seconds': -5});
    expect(backend.seeks.last, const Duration(milliseconds: 4250));
    await send('remoteCommand', {'action': 'previousItem'});
    expect(next, isNull);
    await send('remoteCommand', {'action': 'nextItem'});
    expect(next?.id, '2');
    await video.open('/tmp/原声.aiff');
    backend.geometry.add(1);
    await tester.pump();
    expect(video.displayAspectRatio, isNull);
    expect(latest()['audio'], true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(calls.where((call) => call.method == 'fitAudio'), hasLength(1));
    await send('fullscreenChanged', true);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cinemaPanel')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    final toggles = calls.where((call) => call.method == 'toggleFullscreen');
    expect(toggles, isEmpty);
    await video.open('https://example.org/token/movie.mp4?token=private');
    backend.geometry.add(9 / 16);
    await tester.pump(const Duration(milliseconds: 250));
    expect(fits.length, 2);
    expect(latest()['title'], 'example.org');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(toggles, hasLength(1));
    await send('fullscreenChanged', true);
    await send('fullscreenFailed', 'exit');
    expect(find.text('未能退出全屏'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(toggles, hasLength(2));
    await send('fullscreenChanged', false);
    await tester.pump(const Duration(milliseconds: 250));
    expect(fits, hasLength(3));
    expect(fits.last.arguments, {'ratio': 9 / 16, 'requested': false});
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await send('fullscreenChanged', false);
    await send('fullscreenFailed', 'enter');
    expect(find.text('未能进入全屏'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('未能进入全屏'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    expect(toggles, hasLength(4));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(toggles, hasLength(5));
    expect(search, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls.last.method, 'playerActive');
    expect(calls.last.arguments, isFalse);
  }, skip: !Platform.isMacOS);

  test('跳转时间码支持小时、分钟、纯秒和毫秒，拒绝溢出和非法输入', () {
    expect(
      parsePlayerTime('1:02:03.125'),
      const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 125),
    );
    expect(
      parsePlayerTime(' 90：15 '),
      const Duration(minutes: 90, seconds: 15),
    );
    expect(parsePlayerTime('125.5'), const Duration(milliseconds: 125500));
    expect(parsePlayerTime('12。5'), const Duration(milliseconds: 12500));
    expect(
      parsePlayerTime('1：02．125'),
      const Duration(minutes: 1, seconds: 2, milliseconds: 125),
    );
    for (final text in [
      '',
      '0:60',
      '1:60:00',
      '1:2:3:4',
      '-1',
      '1:2.',
      'NaN',
      '1:2.1234',
      '0：60。1',
      '12。5．6',
      '12．1234',
    ]) {
      expect(parsePlayerTime(text), isNull, reason: text);
    }
  });

  testWidgets('影片切换、时间码和文件快捷键互不干扰，弹窗拦截播放按键', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/current.mp4');
    var opened = 0;
    final played = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          onOpenLocalFile: () => opened++,
          playlist: const [
            MediaItemRecord(
              id: 'one',
              title: '当前',
              mediaPath: '/tmp/current.mp4',
            ),
            MediaItemRecord(
              id: 'two',
              title: '下一个',
              mediaPath: '/tmp/next.mp4',
            ),
          ],
          onPlayItem: (item) => played.add(item.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    await shortcut(LogicalKeyboardKey.keyO);
    expect(opened, 1);
    expect(find.textContaining('已设出点'), findsNothing);
    await shortcut(LogicalKeyboardKey.arrowRight);
    expect(played, ['two']);
    expect(backend.seeks, isEmpty);
    await shortcut(LogicalKeyboardKey.keyJ);
    final input = find.byKey(const Key('playerJumpInput'));
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.enterText(input, '1:00:00');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(backend.playOrPauseCalls, 0);
    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();
    expect(find.text('已超出媒体时长'), findsOneWidget);
    await tester.enterText(input, '12:34.567');
    await tester.tap(find.text('跳转'));
    await tester.pumpAndSettle();
    expect(
      backend.seeks.single,
      const Duration(minutes: 12, seconds: 34, milliseconds: 567),
    );
    expect(backend.isPlaying, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一个'));
    await tester.pumpAndSettle();
    expect(played, ['two', 'two']);
    expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('系统画中画未响应时标明视频小窗，返回保持原暂停位置', (tester) async {
    const channel = MethodChannel('vsasr/player_window');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'isFullscreen' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> picture(String state) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('pictureChanged', state)),
        null,
      );
      await tester.pump();
    }

    final video = VideoPlaybackController(backend: _WindowBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/海岸.mp4');
    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(controller: video)),
    );
    await tester.pumpAndSettle();
    final position = video.position;
    await picture('floating');
    final back = find.byKey(const Key('pictureReturn'));
    expect(back.hitTestable(), findsOneWidget);
    expect(find.text('视频小窗已暂停'), findsOneWidget);
    expect(find.byTooltip('退出画中画 (⇧⌘P)'), findsNothing);
    await tester.tap(back);
    await tester.pump();
    expect(calls, contains('stopPicture'));
    await picture('off');
    expect(back, findsNothing);
    expect(video.position, position);
    expect(video.playing, isFalse);
    await picture('active');
    expect(find.text('画中画已暂停'), findsOneWidget);
    await picture('off');
    await tester.pumpAndSettle();
  }, skip: !Platform.isMacOS);

  testWidgets('片库开片后立即点倍速，窗口等菜单收起再按最新比例适配一次', (tester) async {
    const channel = MethodChannel('vsasr/player_window');
    final messenger = tester.binding.defaultBinaryMessenger;
    final fits = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'fitVideo') fits.add(call.arguments);
      return switch (call.method) {
        'isFullscreen' => false,
        'fitVideo' => true,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final backend = _WindowBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/倍速.mp4');
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(controller: video, onBack: () {}),
      ),
    );
    await tester.pumpAndSettle();
    backend.geometry.add(9 / 16);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byKey(const Key('cinemaRate')));
    await tester.pump();
    backend.geometry.add(16 / 9);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fits, isEmpty);
    await tester.tap(find.byKey(const Key('ratePreset-1.75×')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(video.rate, 1.75);
    expect(fits.single, {'ratio': 16 / 9, 'requested': false});
  }, skip: !Platform.isMacOS);

  testWidgets('影院倍速可在窄窗口直接选择、微调、复位，Esc 只关闭菜单', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/speed.mp4');
    final position = backend.currentPosition;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(controller: video, onBack: () {}),
      ),
    );
    Finder key(String id) => find.byKey(Key(id));
    Future<void> tap(String id) async {
      await tester.tap(key(id));
      await tester.pumpAndSettle();
    }

    for (final width in [268.0, 320.0, 380.0, 420.0, 464.0, 900.0]) {
      tester.view.physicalSize = Size(width, 420);
      await tester.pumpAndSettle();
      await tap('cinemaRate');
      await tap('ratePreset-1.75×');
      expect(video.rate, 1.75);
      expect(key('rateSlider'), findsNothing);
      await tap('cinemaRate');
      await tap('rateSlower');
      expect(video.rate, 1.70);
      expect(tester.widget<Text>(key('rateValue')).data, '1.7×');
      await tap('rateFaster');
      expect(video.rate, 1.75);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('rateSlider'), findsNothing);
      await tap('cinemaRate');
      await tap('ratePreset-1×');
      expect(video.rate, 1);
      expect(tester.takeException(), isNull, reason: '宽度 $width');
    }
    await tap('cinemaRate');
    final slider = key('rateSlider');
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(25, 0));
    await tester.pump();
    expect(video.rate, 1);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(video.rate, greaterThan(1.75));
    await tap('ratePreset-3×');
    expect(video.rate, 3);
    await tap('cinemaRate');
    expect(tester.widget<IconButton>(key('rateFaster')).onPressed, isNull);
    await tap('ratePreset-0.5×');
    await tap('cinemaRate');
    expect(tester.widget<IconButton>(key('rateSlower')).onPressed, isNull);
    await tap('ratePreset-1.25×');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(key('rateValue')).data, '1.25×');
    await tester.ensureVisible(key('rateFaster'));
    await tap('rateFaster');
    expect(video.rate, 1.30);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.pump();
    expect(video.rate, 1.25);
    expect(backend.playOrPauseCalls, 0);
    expect(video.position, position);
  });

  testWidgets('Mac 快速设置切换页签后仍能通过读屏访问识别详情', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/asr-details.mp4');
    var opened = 0;
    final session = PlayerSessionController(
      playback: video,
      onDiagnostics: () => opened++,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(MaterialApp(home: VimpoPlayerView(session: session)));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pumpAndSettle();
    final localOverlay = find.descendant(
      of: find.byKey(const Key('cinemaPanel')),
      matching: find.byType(Overlay),
    );
    final sliders = find.descendant(
      of: localOverlay,
      matching: find.byType(Slider),
    );
    expect(sliders, findsOneWidget);
    await tester.tap(find.text('音频'));
    await tester.pumpAndSettle();
    expect(sliders, findsOneWidget);
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();
    expect(sliders, findsNothing);
    final details = find.bySemanticsLabel('识别详情…');
    expect(details, findsOneWidget);
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(backend.playOrPauseCalls, 0);
  }, skip: !Platform.isMacOS);

  testWidgets('影院在紧凑、普通和宽屏窗口保持控制条可见，浮层开合不影响播放状态', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/resizing.mp4');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          onBack: () {},
          onFavorite: () {},
          onTranscribe: () {},
          onModelSettings: () {},
          onOpenLocalFile: () {},
          onOpenNetworkStream: (_) {},
          playlist: const [
            MediaItemRecord(
              id: 'now',
              title: '当前',
              mediaPath: '/tmp/resizing.mp4',
            ),
          ],
          onPlayItem: (_) {},
        ),
      ),
    );
    final stage = find.byKey(const Key('cinemaStage'));
    for (final width in [
      320.0,
      348.0,
      370.0,
      440.0,
      445.0,
      520.0,
      564.0,
      680.0,
      800.0,
      1280.0,
    ]) {
      tester.view.physicalSize = Size(width, 480);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$width');
      expect(tester.getSize(stage), Size(width, 480));
      expect(
        find.byKey(const Key('cinemaPlayPause')).hitTestable(),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('播放 (空格)'), findsOneWidget);
      expect(find.bySemanticsLabel('播放进度'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pumpAndSettle();
      expect(tester.getSize(stage), Size(width, 480));
      expect(find.text('画面比例'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '快速设置 $width');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    }
    expect(backend.playOrPauseCalls, 0);
  });

  testWidgets('字幕面板和 V 只使用实际存在的字幕，文稿随目标语言更新', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/字幕模式.mp4');
    int translations = 0;
    Future<void> render(TranscriptionResult? result, String language) async {
      await tester.pumpWidget(
        MaterialApp(
          home: VimpoPlayerView(
            controller: video,
            result: result,
            sourceLanguage: '英文',
            targetLanguage: language,
            onTranslate: () => translations++,
            onImportSubtitle: () {},
            onTranscribe: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    VideoSubtitleDisplayMode mode() =>
        tester.widget<VideoSurface>(find.byType(VideoSurface)).displayMode;
    Future<void> pressV() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.pump();
    }

    await render(null, '日文');
    await pressV();
    await tester.pumpAndSettle();
    expect(mode(), VideoSubtitleDisplayMode.off);
    expect(find.text('暂无字幕'), findsOneWidget);
    expect(find.text('开始识别字幕'), findsOneWidget);
    expect(find.text('导入字幕文件…'), findsOneWidget);
    expect(find.text('双语'), findsNothing);
    expect(find.text('译文'), findsNothing);
    const original = TranscriptionResult(segments: [
      Segment(text: 'Morning', translation: '   ', start: 0, end: 6),
    ]);
    await render(original, '日文');
    expect(mode(), VideoSubtitleDisplayMode.original);
    expect(find.text('原文'), findsOneWidget);
    expect(find.text('译文'), findsNothing);
    await tester.tap(find.text('翻译为日文'));
    expect(translations, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await pressV();
    expect(mode(), VideoSubtitleDisplayMode.off);
    await pressV();
    expect(mode(), VideoSubtitleDisplayMode.original);
    await _openTranscript(tester);
    expect(find.byTooltip('翻译为日文'), findsOneWidget);
    await render(original, '繁体中文');
    expect(find.text('翻译为繁体中文'), findsOneWidget);
    expect(find.byTooltip('翻译为繁体中文'), findsOneWidget);
    await render(const TranscriptionResult(segments: [
      Segment(text: 'Morning', translation: '早安', start: 0, end: 6),
    ]), '繁体中文');
    expect(find.text('重新翻译'), findsOneWidget);
    await pressV();
    expect(mode(), VideoSubtitleDisplayMode.translation);
    await pressV();
    expect(mode(), VideoSubtitleDisplayMode.off);
    await pressV();
    expect(mode(), VideoSubtitleDisplayMode.bilingual);
    await render(
      const TranscriptionResult(
        language: 'zh',
        translationLanguage: 'en',
        unalignedTranslationCount: 2,
        segments: [
          Segment(text: '早安', translation: 'Morning', start: 0, end: 6),
        ],
      ),
      '日文',
    );
    expect(find.text('中文 1 句 · 英语 2 句'), findsOneWidget);
    expect(find.text('下次翻译为日文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄窗无字幕只保留底部入口，导入字幕与本机识别各触发一次', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/向晚.mp4');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(520, 924);
    var imports = 0;
    var recognizes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          onImportSubtitle: () => imports++,
          onTranscribe: () => recognizes++,
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    final panel = find.byKey(const Key('cinemaPanelPosition'));
    expect(tester.getRect(panel).top, greaterThan(840));
    expect(find.byKey(const Key('transcriptSearchField')), findsNothing);
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
    await tester.tap(find.text('导入字幕'));
    await tester.tap(find.text('本机识别'));
    expect((imports, recognizes), (1, 1));
    tester.view.physicalSize = const Size(320, 180);
    await tester.pumpAndSettle();
    expect(tester.getRect(panel).top, greaterThan(110));
    expect(
      find.byKey(const Key('cinemaPlayPause')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('纯音频无字幕时波形始终位于浮栏较宽敞的一侧', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/访谈.m4a');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 384);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(controller: video)),
    );
    await tester.pumpAndSettle();
    final wave = find.byKey(const Key('audioWaveformSeek'));
    final controls = find.byKey(const Key('cinemaControls'));
    expect(wave.hitTestable(), findsOneWidget);
    expect(tester.getRect(wave).bottom, lessThan(tester.getRect(controls).top));
    await tester.dragFrom(
      tester.getRect(controls).topCenter + const Offset(0, 6),
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    expect(wave.hitTestable(), findsOneWidget);
    expect(tester.getRect(wave).top, greaterThan(tester.getRect(controls).bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄窗无字幕时仍可查看并回放已保存的音频片段', (tester) async {
    final backend = _OverlayVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/访谈.m4a');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(520, 394);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          clips: const [
            LibraryClip(start: Duration(seconds: 4), end: Duration(seconds: 7)),
          ],
          onImportSubtitle: () {},
          onTranscribe: () {},
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    final clips = find.byKey(const Key('readerClips'));
    for (final size in [const Size(320, 180), const Size(520, 394)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(clips.hitTestable(), findsOneWidget);
      for (final key in [
        'readerImport',
        'readerRecognize',
        'cinemaClosePanel',
      ]) {
        expect(find.byKey(Key(key)).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
    await tester.tap(clips);
    await tester.pumpAndSettle();
    await tester.tap(find.text('精彩片段 1'));
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 4));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('精彩片段 1'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('窄窗从相邻句定位，全文与画面顺序一致，Esc 按输入、全文、跟读、循环退层', (tester) async {
    final backend = _OverlayVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/向晚.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 924);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          initialSubtitleStyle: const SubtitleStyle(
            bilingualOrder: SubtitleBilingualOrder.translationFirst,
          ),
          result: const TranscriptionResult(
            segments: [
              Segment(index: 10, text: 'A', start: 0, end: 1),
              Segment(index: 14, text: 'B', translation: '乙', start: 1, end: 4),
              Segment(index: 20, text: 'C', translation: '丙', start: 5, end: 8),
              Segment(index: 30, text: 'D', start: 10, end: 12),
            ],
          ),
        ),
      ),
    );
    Finder key(String name) => find.byKey(ValueKey(name));
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    void checkOrder() {
      final row = key('transcriptRow1');
      double y(String s) => tester
          .getTopLeft(find.descendant(of: row, matching: find.text(s)))
          .dy;
      expect(y('乙'), lessThan(y('B')));
    }

    await press(LogicalKeyboardKey.keyT);
    expect(tester.getRect(key('cinemaPanelPosition')).top, greaterThan(700));
    expect(key('transcriptRow0').hitTestable(), findsOneWidget);
    expect(key('transcriptRow2').hitTestable(), findsOneWidget);
    expect(key('transcriptRow3'), findsNothing);
    checkOrder();
    await tester.tap(key('readerExpand'));
    await tester.pumpAndSettle();
    checkOrder();
    await tester.enterText(key('transcriptSearchField'), 'B');
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.escape);
    expect(key('transcriptSearchField'), findsOneWidget);
    expect(
      tester.widget<TextField>(key('transcriptSearchField')).controller!.text,
      'B',
    );
    await press(LogicalKeyboardKey.escape);
    expect(key('readerExpand'), findsOneWidget);
    checkOrder();
    expect(backend.seeks, isEmpty);

    await tester.tap(key('transcriptRow2'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(backend.seeks.last, const Duration(seconds: 5));
    expect(backend.isPlaying, isFalse);
    await tester.pumpAndSettle();
    await tester.tap(key('transcriptRow2'));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(key('transcriptRow2'));
    await tester.pumpAndSettle();
    expect(find.text('单句循环 ×'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(key('cinemaPanel'), findsNothing);
    expect(find.text('单句循环 ×'), findsOneWidget);
    await press(LogicalKeyboardKey.escape);
    expect(find.text('单句循环 ×'), findsNothing);
    expect(backend.isPlaying, isTrue);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('进度悬停避让当前字幕和底部跟读，不写入播放位置', (tester) async {
    final backend = _OverlayVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/近海.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 924);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [
              Segment(
                text: '回望海岸。',
                translation: 'Looking back.',
                start: 0,
                end: 5,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 24));
    Rect rect(String key) => tester.getRect(find.byKey(Key(key)));
    for (final size in const [Size(520, 924), Size(924, 520), Size(320, 180)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final before = rect('playerSubtitlePlate');
      await mouse.moveTo(tester.getCenter(find.byType(CinemaScrubber)));
      await tester.pump();
      if (Platform.isMacOS) expect(rect('playerSubtitlePlate'), before);
      final text = rect('playerSubtitleText');
      final panel = rect('cinemaPanelPosition');
      final controls = rect('cinemaControls');
      final preview = rect('cinemaPreviewTime');
      expect(preview.overlaps(text), isFalse, reason: '$size');
      expect(preview.overlaps(panel), isFalse, reason: '$size');
      expect(text.overlaps(controls), isFalse, reason: '$size');
      expect(controls.overlaps(panel), isFalse, reason: '$size');
      expect(text.overlaps(panel), isFalse, reason: '$size');
      expect(preview.left, greaterThanOrEqualTo(0));
      expect(preview.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull, reason: '$size');
      await mouse.moveTo(const Offset(10, 24));
      await tester.pump();
    }
    await mouse.removePointer();
    expect(backend.seeks, isEmpty);
    expect(backend.isPlaying, isFalse);
  });

  testWidgets('Mac 净屏不被悬停退出和轻微移动打断，字幕等浮栏淡出再归位', (tester) async {
    if (!Platform.isMacOS) return;
    final backend = _OverlayVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/静止画面.mp4');
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [
              Segment(text: '落日', translation: 'Sunset', start: 0, end: 6),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(70, 80));
    final button = find.byKey(const Key('cinemaPlayPause')).hitTestable();
    final plate = find.byKey(const Key('playerSubtitlePlate'));
    final original = tester.getRect(plate);
    await mouse.moveTo(tester.getCenter(find.byType(CinemaScrubber)));
    await tester.pump();
    expect(find.byKey(const Key('cinemaPreviewTime')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(plate), original);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(tester.getRect(plate).bottom, greaterThan(original.bottom));
    expect(find.byKey(const Key('cinemaPreviewTime')), findsNothing);
    await mouse.moveBy(const Offset(2, 1));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    await mouse.moveBy(const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(tester.getRect(plate), original);
    expect(backend.seeks, isEmpty);
    expect(backend.playOrPauseCalls, 0);
    await mouse.removePointer();
  });

  testWidgets('横屏文稿可并排和浮动，暂停隐藏可唤回，播放中保留文稿收起控制', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/长日微光.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(924, 520);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [
              Segment(
                text: '风从海面吹过。',
                translation: 'A breeze.',
                start: 0,
                end: 5,
              ),
            ],
          ),
        ),
      ),
    );
    Finder key(String name) => find.byKey(ValueKey(name));
    final viewport = key('cinemaViewport');
    final pane = key('cinemaPanelPosition');
    await tester.pumpAndSettle();
    final normal = tester.getRect(viewport);
    await _openTranscript(tester);
    expect(tester.getRect(viewport).right, lessThan(tester.getRect(pane).left));
    expect(find.bySemanticsLabel('文稿浮在画面上'), findsOneWidget);
    expect(find.bySemanticsLabel('关闭面板 (Esc)'), findsOneWidget);
    expect(find.bySemanticsLabel('文稿操作'), findsOneWidget);
    await tester.tap(key('readerDock'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('画面与文稿并排'), findsOneWidget);
    expect(tester.getRect(viewport), normal);
    expect(
      tester.getRect(key('playerSubtitleText')).overlaps(tester.getRect(pane)),
      isFalse,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pumpAndSettle();
    expect(key('cinemaPlayPause').hitTestable(), findsNothing);
    expect(pane, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(40, 102));
    await mouse.moveTo(const Offset(86, 121));
    await tester.pumpAndSettle();
    expect(key('cinemaPlayPause').hitTestable(), findsOneWidget);
    await mouse.removePointer();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(key('cinemaPlayPause').hitTestable(), findsNothing);
    expect(pane, findsOneWidget);
    expect(video.playing, isTrue);
  });

  testWidgets('文稿宽度与停靠选择跨窗口恢复，预设保留逐片排序和上次自定义样式', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/harbor.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(924, 520);
    addTearDown(tester.view.reset);
    ReaderPreferences? saved;
    const custom = SubtitleStyle(
      textColor: 0xFFFFE299,
      fontFamily: 'Arial',
      secondaryFontSize: 15,
      bilingualOrder: SubtitleBilingualOrder.translationFirst,
    );
    var style = custom;
    final session = PlayerSessionController(
      playback: video,
      result: const TranscriptionResult(
        segments: [
          Segment(start: 0, end: 4, text: '海湾', translation: 'The bay'),
        ],
      ),
      loadReaderPreferences: () async => saved,
      saveReaderPreferences: (value) async {
        saved = value;
      },
      loadSubtitleStyle: () async => style,
      onSubtitleStyleChanged: (value) => style = value,
    );
    addTearDown(session.dispose);
    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: VimpoPlayerView(key: UniqueKey(), session: session),
        ),
      );
      await tester.pumpAndSettle();
      await _openTranscript(tester);
    }

    await open();
    await tester.drag(key('readerResize'), const Offset(-62, 0));
    await tester.pumpAndSettle();
    final width = tester.getSize(key('cinemaPanelPosition')).width;
    expect(saved?.width, width);
    await tap(key('readerDock'));
    expect(saved?.docked, isFalse);
    await tap(find.text('字幕样式'));
    await tap(key('subtitlePresetcinema'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(style.fontSize, 26);
    expect(style.bilingualOrder, custom.bilingualOrder);
    expect(saved?.customStyle, custom);
    await tap(key('subtitlePresetlargeText'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(saved?.customStyle, custom);
    await open();
    expect(tester.getSize(key('cinemaPanelPosition')).width, width);
    expect(tester.getSize(key('cinemaViewport')).width, 924);
    await tap(find.text('字幕样式'));
    expect(
      tester.widget<ChoiceChip>(key('subtitlePresetlargeText')).selected,
      isTrue,
    );
    await tap(key('restoreSubtitleCustom'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(style, custom);
    expect(find.text('正在使用自定义样式'), findsOneWidget);
    expect(video.playing, isFalse);
  });

  testWidgets('跟读临界宽度保持稳定，搜索和原文切换不修改影片的双语设置', (tester) async {
    final backend = _WindowBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/reading.mp4');
    backend.geometry.add(16 / 9);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(924, 520);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [
              Segment(start: 0, end: 5, text: '海湾', translation: 'The bay'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openTranscript(tester);
    Finder key(String id) => find.byKey(ValueKey(id));
    VideoSurface surface() =>
        tester.widget<VideoSurface>(key('cinemaViewport'));
    final frame = surface().videoAlignment;
    await tester.tap(key('readerOriginal'));
    await tester.pumpAndSettle();
    expect(surface().displayMode, VideoSubtitleDisplayMode.original);
    expect(surface().videoAlignment, frame);
    expect(
      find.descendant(
        of: key('transcriptRow0'),
        matching: find.text('The bay'),
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    expect(surface().displayMode, VideoSubtitleDisplayMode.bilingual);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.pumpAndSettle();
    expect(surface().displayMode, VideoSubtitleDisplayMode.bilingual);
    for (final (width, docked) in [
      (678, true),
      (660, false),
      (680, false),
      (700, true),
    ]) {
      tester.view.physicalSize = Size(width.toDouble(), 394);
      await tester.pumpAndSettle();
      expect(key('readerDock'), docked ? findsOneWidget : findsNothing);
      expect(key('readerExpand'), docked ? findsNothing : findsOneWidget);
      expect(
        tester
            .getRect(key('playerSubtitlePlate'))
            .overlaps(tester.getRect(key('cinemaControls'))),
        isFalse,
      );
    }
    final search = key('transcriptSearchField');
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    expect(tester.getSize(search).width, greaterThan(100));
    expect(backend.seeks, isEmpty);
    expect(backend.isPlaying, isFalse);
  });

  testWidgets('窄画面双语长句减少换行并保留点击，短句和宽屏保留字号', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/reading.mp4');
    var taps = 0;
    const long = '我们沿着堤岸走了很久，穿过一片安静的树林，走到海湾尽头时还能听见远处传来的汽笛声。';
    final cue = find.byKey(const Key('playerSubtitleText'));
    Future<double> show(double width, String content) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              height: 394,
              child: VideoSurface(
                controller: video,
                current: Segment(
                  text: content,
                  translation: content,
                  start: 0,
                  end: 4,
                ),
                style: const SubtitleStyle(secondaryFontSize: 16),
                displayMode: VideoSubtitleDisplayMode.bilingual,
                controls: null,
                quarterTurns: 0,
                onSubtitleTap: () => taps++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(cue.hitTestable(), findsOneWidget);
      return tester.getSize(cue).height;
    }

    final shortHeight = await show(365, '灯塔');
    final height = await show(365, long);
    expect(height, lessThan(120));
    await tester.tap(cue);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(await show(800, '灯塔'), shortHeight);
    expect(await show(800, long), lessThan(height));
  });

  testWidgets('并排跟读保留大字与系统缩放，滚动超长字幕不改变音量或进度', (tester) async {
    final backend = _WindowBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/large.mp4');
    backend.geometry.add(16 / 9);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(701, 394);
    addTearDown(tester.view.reset);
    final original = '沿着海湾可以望见远处的灯塔。' * 9;
    final translation = 'We can see the lighthouse across the bay. ' * 8;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(1.4),
            accessibleNavigation: true,
          ),
          child: child!,
        ),
        home: VimpoPlayerView(
          controller: video,
          initialSubtitleStyle: SubtitleStyle.largeText,
          result: TranscriptionResult(
            segments: [
              Segment(
                text: original,
                translation: translation,
                start: 0,
                end: 5,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openTranscript(tester);
    final caption = find.byKey(const Key('playerSubtitleText'));
    for (final line in [original, translation.trim()]) {
      final label = find.descendant(of: caption, matching: find.text(line));
      final text = tester.widget<Text>(label.last);
      expect(text.maxLines, isNull);
      expect(text.style!.fontSize, 32);
      expect(
        MediaQuery.textScalerOf(tester.element(label.last)).scale(32),
        44.8,
      );
    }
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: caption, matching: find.byType(Scrollable)),
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    expect(
      tester.getBottomLeft(caption).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('cinemaControls'))).dy),
    );
    final volume = video.volume;
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(caption),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(0));
    expect(video.volume, volume);
    expect(backend.seeks, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小窗双语字幕不遮挡控制栏，放大后还原用户底距', (tester) async {
    final video = VideoPlaybackController(backend: _OverlayVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/lines.mp4');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(340, 220);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          initialSubtitleStyle: const SubtitleStyle(
            bottomMargin: 194,
            fontSize: 26,
          ),
          result: const TranscriptionResult(
            duration: 20,
            segments: [
              Segment(
                index: 0,
                text: 'The last light lingers on the lake.',
                translation: '最后一抹晚霞还映在湖面上。',
                start: 0,
                end: 5,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final text = find.byKey(const Key('playerSubtitleText'));
    final controls = find.byKey(const Key('cinemaControls'));
    expect(
      tester.getBottomLeft(text).dy,
      lessThan(tester.getTopLeft(controls).dy),
    );
    expect(text.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final size in const [
      Size(320, 180),
      Size(380, 214),
      Size(420, 260),
      Size(496, 278),
      Size(680, 244),
      Size(800, 450),
      Size(416, 740),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final rect = tester.getRect(controls);
      final normalHeight = Platform.isMacOS ? 74 : 84;
      expect(rect.height, closeTo(size.height < 280 ? 68 : normalHeight, .01));
      if (Platform.isMacOS) expect(rect.width, lessThanOrEqualTo(500));
      expect(tester.getRect(text).bottom, lessThan(rect.top), reason: '$size');
      expect(tester.getSize(text).height, greaterThan(24), reason: '$size');
      expect(text.hitTestable(), findsOneWidget);
      for (final key in [
        'cinemaPlayPause',
        'cinemaSettings',
        'videoSubtitleLoadMode',
      ]) {
        expect(
          find.byKey(Key(key)).hitTestable(),
          findsOneWidget,
          reason: '$size',
        );
      }
      expect(find.byTooltip('前进 5 秒 (→)').hitTestable(), findsOneWidget);
      expect(find.byTooltip('后退 5 秒 (←)').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    for (final size in const [Size(320, 480), Size(420, 480), Size(840, 440)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byKey(const Key('cinemaPanelPosition')));
      expect(pane.overlaps(tester.getRect(text)), isFalse, reason: '$size');
      expect(pane.overlaps(tester.getRect(controls)), isFalse, reason: '$size');
      expect(text.hitTestable(), findsOneWidget, reason: '$size');
      expect(tester.takeException(), isNull);
    }
    tester.view.physicalSize = const Size(320, 180);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cinemaClosePanel')).hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('readerTiming')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    tester.view.physicalSize = const Size(1040, 620);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(text).dy, closeTo(620 - 194, 9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('通栏时间轴与预览区可分别调整，收起文稿和缩小窗口后仍能剪辑', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    addTearDown(video.dispose);
    await video.open('film.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          initialMode: VimpoPlayerMode.studio,
          result: const TranscriptionResult(
            duration: 60,
            segments: [Segment(start: 1, end: 4, text: '预览')],
          ),
          onSaveClip: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder key(String name) => find.byKey(Key(name));
    final monitor = key('studioMonitor');
    final ruler = key('studioRuler');
    final start = tester.getSize(monitor);
    expect(tester.getSize(ruler).width, 1100);
    await tester.drag(key('studioSidebarResize'), const Offset(-120, 0));
    await tester.pump();
    expect(tester.getSize(monitor).width, lessThan(start.width));
    expect(tester.getSize(ruler).width, 1100);
    await tester.drag(key('studioTimelineResize'), const Offset(0, -100));
    await tester.pump();
    expect(tester.getSize(monitor).height, lessThan(start.height));
    await tester.tap(key('studioTimelineResize'));
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(key('studioTimelineResize'));
    await tester.pump();
    expect(tester.getSize(monitor).height, start.height);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await video.seek(const Duration(seconds: 7));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    for (final size in [
      const Size(700, 420),
      const Size(520, 880),
      const Size(320, 340),
      const Size(924, 520),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.getSize(ruler).width, size.width);
      expect(key('studioSaveClip'), findsOneWidget);
      expect(key('studioPreviewSelection'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size');
    }
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    '工作室小窗首屏可精剪，切换尺寸不丢选区或挡住保存和入轨',
    (tester) async {
      final backend = _OverlayVideoBackend()
        ..currentPosition = const Duration(seconds: 37);
      final video = VideoPlaybackController(backend: backend);
      final editor = TimelineEditorController();
      addTearDown(editor.dispose);
      addTearDown(video.dispose);
      await video.open('film.mp4');
      video.frameRate = 24;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 360);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.getThemeData(accent: AppThemeAccent.graphite),
          home: VimpoPlayerView(
            controller: video,
            editor: editor,
            initialMode: VimpoPlayerMode.studio,
            initialSubtitleStyle: const SubtitleStyle(bottomMargin: 180),
            onSaveClip: (_) {},
            result: const TranscriptionResult(
              duration: 60,
              segments: [
                Segment(
                  start: 35,
                  end: 42,
                  text: '监看与时间轴',
                  translation: 'Monitor and timeline',
                ),
              ],
            ),
          ),
        ),
      );
      Finder key(String name) => find.byKey(Key(name));
      StudioTimeline timeline() => tester.widget(find.byType(StudioTimeline));
      Future<void> click(Finder target) async {
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.pumpAndSettle();
      await click(key('studioSelectFrame'));
      expect(timeline().inPoint, 37);
      expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
      await click(find.byTooltip('清除选区'));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI, character: 'i');
      await tester.pumpAndSettle();
      expect(timeline().inPoint, 37);
      expect(timeline().outPoint, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.capsLock);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI, character: 'I');
      await tester.sendKeyEvent(LogicalKeyboardKey.capsLock);
      await tester.pumpAndSettle();
      expect(timeline().outPoint, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI, character: 'I');
      await tester.pumpAndSettle();
      expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
      for (final size in const [
        Size(640, 360),
        Size(520, 320),
        Size(480, 270),
        Size(415, 300),
        Size(320, 240),
        Size(320, 180),
        Size(800, 300),
        Size(800, 360),
        Size(1120, 700),
        Size(640, 360),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size');
        for (final id in [
          'timelineMarkIn',
          'timelineMarkOut',
          'studioPreviewSelection',
          'studioLoopSelection',
          'studioSaveClip',
          'studioAddToEditor',
        ]) {
          final button = key(id);
          expect(button.hitTestable(), findsOneWidget, reason: '$size · $id');
          expect(
            tester.getBottomRight(button).dy,
            lessThanOrEqualTo(size.height),
          );
        }
        final monitor = tester.getRect(key('studioMonitor'));
        expect(
          monitor.height,
          greaterThanOrEqualTo(size.height >= 360 ? 125 : 44),
        );
        final plate = tester.getRect(key('playerSubtitlePlate'));
        expect(plate.height, greaterThan(8), reason: '$size');
        expect(plate.top, greaterThanOrEqualTo(monitor.top));
        expect(plate.bottom, lessThanOrEqualTo(monitor.bottom));
        expect(timeline().inPoint, 37);
        expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
        expect(find.text('500 ms'), findsOneWidget);
        if (size.width >= 510) {
          expect(key('studioSelectFrame').hitTestable(), findsOneWidget);
        } else {
          await click(key('studioPrecisionMenu'));
          await click(find.text('选中当前帧并放大 (⇧I)'));
          expect(timeline().inPoint, 37);
          await click(key('playerSidebar'));
          expect(key('studioInspector'), findsOneWidget);
          for (final tab in ['精彩片段', '字幕样式', '文稿']) {
            await click(find.text(tab));
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(key('studioInspector'), findsNothing);
        }
      }
      expect(find.text('保存片段'), findsOneWidget);
      expect(find.text('加入剪辑'), findsOneWidget);
      final ruler = tester.getRect(key('studioRuler'));
      final drag = await tester.startGesture(
        ruler.bottomCenter - Offset(ruler.width / 24, 10),
      );
      await drag.moveBy(Offset(-ruler.width / 12, 0));
      await tester.pump();
      expect(timeline().inPoint, closeTo(37 - 1 / 24, .000001));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await drag.up();
      await tester.pumpAndSettle();
      expect(timeline().inPoint, 37);
      expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
      await click(key('studioPreviewSelection'));
      expect(backend.seeks.last, const Duration(seconds: 37));
      await click(key('studioAddToEditor'));
      expect(key('clipLabel').hitTestable(), findsOneWidget);
      await click(key('clipPrecision'));
      expect(key('clipStart').hitTestable(), findsOneWidget);
      expect(key('clipEnd').hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(320, 180);
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('clipEnd'));
      await tester.pumpAndSettle();
      await tester.enterText(key('clipEnd'), '37');
      await click(key('clipSubmit'));
      expect(key('clipError').hitTestable(), findsOneWidget);
      expect(key('clipEnd').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomRight(key('clipError')).dy,
        lessThan(tester.getTopLeft(key('clipSubmit')).dy),
      );
      expect(editor.project.tracks, isEmpty);
      await tester.enterText(key('clipEnd'), '37。04.1667');
      await click(key('clipSubmit'));
      expect(find.text('请输入有效的非负秒数'), findsOneWidget);
      expect(editor.project.tracks, isEmpty);
      await tester.enterText(key('clipStart'), '37．0');
      await tester.enterText(key('clipEnd'), '37。041667');
      await tester.pumpAndSettle();
      expect(key('clipError'), findsNothing);
      tester.view.physicalSize = const Size(640, 360);
      await tester.pumpAndSettle();
      await click(key('clipSubmit'));
      expect(editor.project.firstVideo, isNotNull);
      expect(editor.project.firstVideo!.sourceStart.inMicroseconds, 37000000);
      expect(editor.project.firstVideo!.sourceEnd.inMicroseconds, 37041667);
      await click(key('editorUndo'));
      expect(editor.project.tracks, isEmpty);
      await click(key('editorRedo'));
      expect(editor.project.firstVideo!.sourceEnd.inMicroseconds, 37041667);
      await click(key('editorUndo'));
      await click(key('multitrackBackButton'));
      expect(timeline().inPoint, 37);
      expect(find.text('500 ms'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    skip: !Platform.isMacOS,
  );

  testWidgets('工作室窄窗的单帧选区可从两端微调，入轨和撤销后保留精度', (tester) async {
    const start = Duration(seconds: 37);
    final backend = _FakeVimpoVideoBackend()..currentPosition = start;
    final video = VideoPlaybackController(backend: backend);
    final editor = TimelineEditorController();
    addTearDown(editor.dispose);
    addTearDown(video.dispose);
    await video.open('film.mp4');
    video.frameRate = 24;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 924);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          editor: editor,
          initialMode: VimpoPlayerMode.studio,
          onSaveClip: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder key(String name) => find.byKey(Key(name));
    StudioTimeline timeline() => tester.widget(find.byType(StudioTimeline));
    Future<void> click(Finder target) async {
      expect(target.hitTestable(), findsOneWidget);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('00:37.000  ·  帧  888'), findsOneWidget);
    for (final shortcut in [
      LogicalKeyboardKey.keyI,
      LogicalKeyboardKey.bracketRight,
      LogicalKeyboardKey.keyO,
      LogicalKeyboardKey.keyZ,
    ]) {
      await tester.sendKeyEvent(shortcut);
      await tester.pumpAndSettle();
    }
    expect(find.text('500 ms'), findsOneWidget);
    for (final (menu, extend, shrink) in [
      ('timelineInMenu', '入点提前一帧', '入点延后一帧'),
      ('timelineOutMenu', '出点延后一帧', '出点提前一帧'),
    ]) {
      await click(key(menu));
      final item = tester.widget<PopupMenuItem<int>>(
        find.ancestor(
          of: find.text(shrink),
          matching: find.byType(PopupMenuItem<int>),
        ),
      );
      expect(item.enabled, isFalse);
      await click(find.text(extend));
      expect(
        timeline().outPoint! - timeline().inPoint!,
        closeTo(2 / 24, .000001),
      );
      await click(key(menu));
      await click(find.text(shrink));
      expect(timeline().inPoint, 37.0);
      expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
    }

    await click(key('studioPreviewSelection'));
    expect(backend.seeks.last, start);
    await click(key('studioAddToEditor'));
    expect(find.textContaining('888'), findsWidgets);
    await click(key('clipSubmit'));
    expect(editor.project.firstVideo!.sourceStart, start);
    expect(editor.project.firstVideo!.sourceEnd.inMicroseconds, 37041667);
    await click(key('editorUndo'));
    expect(editor.project.tracks, isEmpty);
    await click(key('editorRedo'));
    expect(editor.project.firstVideo!.sourceEnd.inMicroseconds, 37041667);
    await click(key('editorUndo'));
    await click(key('multitrackBackButton'));
    expect(timeline().inPoint, 37.0);
    expect(timeline().outPoint, closeTo(37 + 1 / 24, .000001));
    expect(find.text('500 ms'), findsOneWidget);
    expect(backend.seeks.last, start);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('保存防连按，失败保留选区，迟到的成功结果不覆盖新入点', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('movie.mp4');
    final attempts = <Completer<bool>>[];
    final session = PlayerSessionController(
      playback: video,
      onSaveClip: (clip) {
        final completion = Completer<bool>();
        attempts.add(completion);
        return completion.future;
      },
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          session: session,
          initialMode: VimpoPlayerMode.studio,
        ),
      ),
    );
    await tester.pumpAndSettle();
    StudioTimeline timeline() => tester.widget(find.byType(StudioTimeline));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await video.seek(const Duration(seconds: 9));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump();
    final save = find.byKey(const Key('studioSaveClip'));
    await tester.tap(save);
    await tester.pump();
    await tester.tap(save);
    expect(attempts, hasLength(1));
    expect(timeline().savingClip, isTrue);
    attempts.single.complete(false);
    await tester.pump();
    expect(timeline().inPoint, 2);
    expect(timeline().outPoint, 9);
    expect(timeline().savingClip, isFalse);
    expect(backend.playOrPauseCalls, 0);
    await tester.tap(save);
    await video.seek(const Duration(seconds: 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    attempts.last.complete(true);
    await tester.pumpAndSettle();
    expect(attempts, hasLength(2));
    expect(timeline().inPoint, 5);
    expect(timeline().outPoint, 9);
    expect(backend.playOrPauseCalls, 0);
    // 替身不推送 seek 回执，等控制器的一秒确认窗口结束。
    await tester.pump(const Duration(milliseconds: 1200));
  });

  testWidgets('片尾先暂停再完成时选区循环回到入点，退出后恢复队列连播', (tester) async {
    final backend = _QueueBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    const a = MediaItemRecord(id: 'a', title: '一', mediaPath: '/a.mp4');
    const b = MediaItemRecord(id: 'b', title: '二', mediaPath: '/b.mp4');
    final selected = <MediaItemRecord>[];
    await video.open(a.mediaPath);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          playlist: const [a, b],
          queueAutoplay: true,
          onPlayItem: selected.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final start = video.position;
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await video.seek(video.duration);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(video.playing, isTrue);
    expect(video.seeking, isFalse);
    final previous = backend.seeks.length;
    await video.pause();
    await tester.pump();
    backend.events.add(true);
    await tester.pump();
    expect(backend.seeks.skip(previous), [start]);
    expect(video.playing, isTrue);
    expect(selected, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump(const Duration(milliseconds: 1100));
    await video.playOrPause();
    await tester.pump();
    await video.pause();
    await tester.pump();
    backend.events.add(true);
    expect(selected, [b]);
    await tester.pumpAndSettle();
  });

  testWidgets('影院 I/O 标记与工作室共用选区，B 开关循环，点击画面先关闭面板', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/segment.mp4');
    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(controller: video)),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await video.seek(const Duration(seconds: 15));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(backend.isPlaying, isTrue);
    expect(find.text('A–B 循环 ×'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(120, 260));
    await tester.pump();
    expect(find.byKey(const Key('cinemaPanel')), findsNothing);
    expect(backend.isPlaying, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.pump();
    expect(find.text('A–B 循环 ×'), findsNothing);
    await tester.tap(find.text('工作室'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('studioLoopSelection')), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Mac 查找组合键仅在文稿聚焦且组词结束后逐次定位', (tester) async {
    if (!Platform.isMacOS) return;
    const channel = MethodChannel('vsasr/player_window');
    final messenger = tester.binding.defaultBinaryMessenger;
    final active = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'transcriptSearchActive') {
        active.add(call.arguments as bool);
      }
      return call.method == 'isFullscreen' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> command(String name) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('command', name)),
        null,
      );
      await tester.pumpAndSettle();
    }

    final backend = _WindowBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/ferry.mp4');
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          result: const TranscriptionResult(
            segments: [
              Segment(text: '灯塔亮了', start: 8, end: 12),
              Segment(text: '灯塔在左边', start: 32, end: 36),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await command('findTranscript');
    expect(active, [true]);
    final field = find.byKey(const Key('transcriptSearchField'));
    await tester.enterText(field, '灯塔');
    await tester.pumpAndSettle();
    await command('nextMatch');
    await command('nextMatch');
    await command('previousMatch');
    expect(backend.seeks.map((t) => t.inSeconds), [8, 32, 8]);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '灯塔',
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pumpAndSettle();
    await command('previousMatch');
    expect(active, [true, false]);
    expect(backend.seeks, hasLength(3));
    await tester.enterText(field, '灯塔');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await command('nextMatch');
    await tester.pump(const Duration(seconds: 1)); // 替身不回传定位回执。
    expect(active, [true, false, true, false]);
    expect(backend.seeks, hasLength(3));
    expect(video.playing, isFalse);
  });

  testWidgets('⌘F 在窄窗口聚焦文稿，匹配可循环，输入法组词和无结果不定位', (tester) async {
    final backend = _OverlayVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/narrow.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 180);
    addTearDown(tester.view.reset);
    const result = TranscriptionResult(
      language: 'zh',
      translationLanguage: 'en',
      segments: [
        Segment(text: '第一句', translation: 'First [bus]', start: 0, end: 4),
        Segment(text: '第二句', translation: 'Later', start: 4, end: 8),
        Segment(text: '第三句', translation: 'FIRST [bus]', start: 8, end: 12),
      ],
    );
    Future<void> render(String language) async {
      await tester.pumpWidget(
        MaterialApp(
          home: VimpoPlayerView(
            controller: video,
            result: result,
            targetLanguage: language,
            onTranslate: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> command(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    await render('简体中文');
    final field = find.byKey(const Key('transcriptSearchField'));
    await command(LogicalKeyboardKey.keyF);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    final footer = find.byKey(const Key('readerFooter'));
    expect(
      find.descendant(of: footer, matching: find.text('当前字幕  中文 / 英语')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: footer, matching: find.text('3 句')),
      findsOneWidget,
    );
    expect(find.text('重译为简体中文'), findsOneWidget);
    await tester.enterText(field, 'nonsense');
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(field).controller!;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(input.selection.extentOffset, input.text.length - 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(input.selection.extentOffset, input.text.length);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    expect(backend.playOrPauseCalls, 0);
    expect(backend.seeks, isEmpty);
    expect(find.text('共 0 条'), findsOneWidget);
    expect(find.text('没有匹配的台词'), findsOneWidget);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'first [bus]',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      ),
    );
    await tester.pump();
    expect(
      tester.widget<TextField>(field).controller!.value.composing.isValid,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(backend.seeks, isEmpty);
    await tester.enterText(field, 'first [bus]');
    await tester.pumpAndSettle();
    expect(find.text('共 2 条'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(backend.seeks, isEmpty, reason: '编辑搜索词时方向键不能跳转播放位置');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(backend.seeks.last, const Duration(seconds: 8));
    expect(find.text('2 / 2'), findsOneWidget);
    await command(LogicalKeyboardKey.keyG);
    expect(backend.seeks.last, Duration.zero);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(backend.seeks.last, const Duration(seconds: 8));
    expect(backend.seeks, hasLength(3));
    await command(LogicalKeyboardKey.keyF);
    expect(input.selection.textInside(input.text), 'first [bus]');
    await tester.tap(find.byKey(const Key('readerTiming')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('subtitleOffset100')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(520, 924);
    await render('日文');
    expect(input.text, 'first [bus]');
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('当前字幕  中文 / 英语'), findsOneWidget);
    await tester.tap(find.byKey(const Key('readerActions')));
    await tester.pumpAndSettle();
    expect(find.text('重新翻译为日文…'), findsOneWidget);
    expect(backend.seeks, hasLength(3));
    expect(backend.currentPosition, const Duration(seconds: 8));
    expect(video.playing, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('文稿搜索后跳转使用实际句子，循环支持手动退出和外部跳转取消', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final controller = VideoPlaybackController(backend: backend);
    await controller.open('/tmp/offset.mp4');
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: VimpoPlayerView(
        controller: controller,
        videoTitle: '双语字幕',
        result: const TranscriptionResult(duration: 20, segments: [
          Segment(index: 4, text: 'One', start: 1, end: 3),
          Segment(index: 9, text: 'Two', translation: '第二句', start: 6, end: 8),
        ]),
      ),
    ));
    await _openTranscript(tester);
    await tester.enterText(find.byKey(const Key('transcriptSearchField')), '第二句');
    await tester.pump();
    expect(find.byKey(const ValueKey('subtitleOffset-100')), findsNothing);
    await tester.tap(find.byKey(const Key('readerTiming')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('subtitleOffset-100')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('transcriptRow1')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(backend.seeks.last, const Duration(milliseconds: 5900));
    expect(backend.isPlaying, isFalse);
    final loop = find.byKey(const ValueKey('sentenceLoop1'));
    expect(find.bySemanticsLabel('循环本句'), findsOneWidget);
    await tester.tap(loop);
    await tester.pump();
    expect(find.bySemanticsLabel('停止单句循环'), findsOneWidget);
    expect(backend.isPlaying, isTrue);
    expect(find.text('单句循环 ×'), findsOneWidget);
    await tester.tap(loop);
    await tester.pump();
    expect(find.text('单句循环 ×'), findsNothing);
    await tester.tap(loop);
    await tester.pump();
    await controller.seek(const Duration(seconds: 12));
    await tester.pump();
    expect(find.text('单句循环 ×'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('浮动文稿调整宽度不挤压画面，双击还原，紧凑窗口保留播放键', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/reader.mp4');
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 680);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          onTranslate: () {},
          targetLanguage: '简体中文',
          result: const TranscriptionResult(
            segments: [
              Segment(
                text: 'A long sentence that wraps in a narrow window.',
                translation: '一句需要自动换行的很长很长的字幕。',
                start: 0,
                end: 5,
              ),
              Segment(text: 'Look ahead.', start: 7, end: 12),
            ],
          ),
        ),
      ),
    );
    await _openTranscript(tester);
    final pane = find.byKey(const Key('cinemaPanelPosition'));
    final grip = find.byKey(const Key('readerResize'));
    final stage = find.byKey(const Key('cinemaStage'));
    final initial = tester.getRect(pane);
    expect(initial.top, greaterThan(0));
    expect(initial.right, lessThan(tester.getRect(stage).right));
    expect(find.byKey(const Key('inspectorSegments')), findsOneWidget);
    await tester.drag(grip, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(pane).width, greaterThan(initial.width + 50));
    expect(tester.getSize(stage), const Size(1100, 680));
    await tester.tap(grip);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(grip);
    await tester.pumpAndSettle();
    expect(tester.getRect(pane), initial);
    await tester.tap(find.byKey(const Key('readerTiming')));
    await tester.pumpAndSettle();
    for (final width in [320.0, 440.0, 600.0, 630.0, 780.0, 1100.0]) {
      tester.view.physicalSize = Size(width, 480);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '文稿宽度 $width');
      expect(
        find.byKey(const Key('cinemaPlayPause')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('transcriptRow0')).hitTestable(),
        findsOneWidget,
      );
      expect(
        tester
            .getRect(pane)
            .overlaps(tester.getRect(find.byKey(const Key('cinemaControls')))),
        isFalse,
      );
    }
    expect(video.playing, isFalse);
  });

  testWidgets('文稿按需显示精确时间和单句操作，搜索后的重新翻译保留段落索引', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    await video.open('/tmp/reader-actions.mp4');
    addTearDown(video.dispose);
    var translated = -1;
    var exports = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(
          controller: video,
          onRetranslateSegment: (index) => translated = index,
          onExport: () => exports++,
          onSaveProject: () {},
          result: const TranscriptionResult(
            segments: [
              Segment(text: 'Clouds', start: 0, end: 4),
              Segment(
                text: 'River',
                translation: '河流',
                language: 'en',
                start: 6,
                end: 9,
              ),
            ],
          ),
        ),
      ),
    );
    await _openTranscript(tester);
    expect(find.textContaining('00:00:06.000'), findsNothing);
    expect(
      find.byTooltip('00:00:06.000 → 00:00:09.000  ·  en'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('exportSubtitle')), findsNothing);
    await tester.tap(find.byKey(const Key('readerActions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('copyTranscript')), findsOneWidget);
    expect(find.byKey(const Key('saveProject')), findsOneWidget);
    await tester.tap(find.byKey(const Key('exportSubtitle')));
    await tester.pumpAndSettle();
    expect(exports, 1);
    final search = find.byKey(const Key('transcriptSearchField'));
    await tester.enterText(search, '海洋');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的台词'), findsOneWidget);
    await tester.enterText(search, '河流');
    await tester.pumpAndSettle();
    final sentence = find.byKey(const Key('transcriptRow1'));
    expect(sentence, findsOneWidget);
    final before = tester.getRect(sentence);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(sentence));
    await mouse.moveTo(tester.getCenter(sentence) + const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(tester.getRect(sentence), before);
    expect(
      find.byKey(const Key('sentenceLoop1')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('sentenceActions1')));
    await tester.pumpAndSettle();
    expect(find.text('复制本句'), findsOneWidget);
    await tester.tap(find.text('单句重新翻译'));
    await tester.pumpAndSettle();
    expect(translated, 1);
    await mouse.removePointer();
  });

  testWidgets('增量文稿只显示简洁进度，完成后恢复翻译和状态', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    await video.open('/tmp/reader-progress.mp4');
    addTearDown(video.dispose);
    Future<void> render(bool busy, {String label = '本地识别中'}) =>
        tester.pumpWidget(
          MaterialApp(
            home: VimpoPlayerView(
              controller: video,
              isTranscribing: busy,
              progressLabel: label,
              progress: busy ? .34 : null,
              statusText: busy ? '正在文件转写… 已解码 110 秒，已识别 100 秒' : '识别完成：1 句',
              onTranslate: () {},
              result: const TranscriptionResult(
                segments: [Segment(text: '山间的风', start: 0, end: 5)],
              ),
            ),
          ),
        );
    await render(true);
    await _openTranscript(tester);
    expect(find.text('本地识别中  34%'), findsOneWidget);
    expect(find.byKey(const Key('translateSubtitle')), findsNothing);
    expect(find.textContaining('已解码'), findsNothing);
    expect(
      find.byKey(const Key('transcriptRow0')).hitTestable(),
      findsOneWidget,
    );
    await render(true, label: '正在翻译');
    await tester.pumpAndSettle();
    expect(find.text('正在翻译  34%'), findsOneWidget);
    expect(find.textContaining('本地识别中'), findsNothing);
    await render(false);
    await tester.pumpAndSettle();
    expect(find.text('识别完成：1 句'), findsOneWidget);
    expect(
      find.byKey(const Key('translateSubtitle')).hitTestable(),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('长文稿中跨段定位后显示实际当前句，清空搜索后恢复跟随', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    await video.open('/tmp/long-reader.mp4');
    final result = TranscriptionResult(
      segments: [
        for (int i = 0; i < 380; i++)
          Segment(
            index: i,
            text: 'Line $i with text',
            translation: i.isEven ? '一段需要换行显示的台词示例。' : null,
            start: i * 5.0,
            end: i * 5.0 + 4,
          ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: VimpoPlayerView(controller: video, result: result),
      ),
    );
    await _openTranscript(tester);
    await video.seek(const Duration(seconds: 1601));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('transcriptRow320')).hitTestable(),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('transcriptSearchField')),
      'Line 15 with',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('transcriptRow15')).hitTestable(),
      findsOneWidget,
    );
    await video.seek(const Duration(seconds: 481));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('transcriptRow15')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('transcriptRow96')).hitTestable(),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const Key('transcriptRow96')),
      const Offset(0, -198),
    );
    await tester.pumpAndSettle();
    expect(find.text('已暂停跟随'), findsOneWidget);
    await video.seek(const Duration(seconds: 1241));
    await tester.pumpAndSettle();
    final current = find.byKey(const Key('transcriptRow248')).hitTestable();
    expect(current, findsNothing);
    await tester.tap(find.byKey(const Key('readerFollow')));
    await tester.pumpAndSettle();
    expect(current, findsOneWidget);
    expect(find.text('已暂停跟随'), findsNothing);
    expect(video.position, const Duration(seconds: 1241));

    // 跨越向前、向后布局的分界，两个方向都不能错行。首尾需要贴边。
    for (final index in [249, 247, 379, 0]) {
      await video.seek(Duration(seconds: index * 5 + 1));
      await tester.pumpAndSettle();
      final row = find.byKey(Key('transcriptRow$index'));
      expect(row.hitTestable(), findsOneWidget, reason: '第 ${index + 1} 句');
      final bounds = tester.getRect(find.byKey(const Key('readerLines')));
      final rect = tester.getRect(row);
      if (index == 379) expect(rect.bottom, closeTo(bounds.bottom, 12));
      if (index == 0) expect(rect.top, closeTo(bounds.top, 12));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    video.dispose();
  });

  testWidgets('影院默认隐藏检查器，打开文稿/片段/样式不改变画面尺寸',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
        Segment(
          text: 'ん遅いよー',
          start: 6.0,
          end: 9.0,
          translation: '嗯 好慢哦ー',
          index: 1,
        ),
      ],
    );
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: 'FC2-PPV-3470313 夏樹的极致情感色彩！-720p',
            sourceLanguage: '日本語',
            targetLanguage: '简体中文',
          ),
        ),
      ),
    );

    // 影院只显示工作室入口
    expect(find.text('FC2-PPV-3470313 夏樹的极致情感色彩！-720p'), findsOneWidget);
    expect(find.text('影院'), findsNothing);
    expect(find.text('工作室'), findsOneWidget);

    final stage = find.byKey(const Key('cinemaStage'));
    expect(tester.getSize(stage), const Size(1400, 900));
    await _openTranscript(tester);
    expect(tester.getSize(stage), const Size(1400, 900));
    // 检查右侧抽屉 3-Tab
    expect(find.text('文稿'), findsOneWidget);
    expect(find.text('精彩片段'), findsOneWidget);
    expect(find.text('字幕样式'), findsOneWidget);

    // 检查文稿内容 (双语行)
    expect(find.text('当前字幕  日语 / 未知语种'), findsOneWidget);
    expect(find.text('日本語 → 简体中文'), findsNothing);
    expect(find.text('嗯'), findsOneWidget);
    expect(find.text('ん'), findsOneWidget);
    expect(find.text('嗯 好慢哦ー'), findsOneWidget);
    expect(find.text('ん遅いよー'), findsOneWidget);

    // 点击切换到「精彩片段」Tab：未接入 AI 时按钮置灰并给出提示。
    await tester.tap(find.text('精彩片段'));
    await tester.pumpAndSettle();
    expect(find.text('AI 挑精彩片段'), findsOneWidget);
    expect(find.textContaining('未接入 AI 服务'), findsOneWidget);

    // 点击切换到「字幕样式」Tab
    await tester.tap(find.text('字幕样式'));
    await tester.pumpAndSettle();
    expect(find.text('字幕排版图层'), findsOneWidget);
    expect(find.text('原文在上'), findsOneWidget);
    expect(find.text('译文在上'), findsOneWidget);

    // 模式切换：点击「工作室」
    await tester.tap(find.text('工作室'));
    await tester.pumpAndSettle();

    controller.dispose();
  });

  testWidgets('点击粘贴才读取剪贴板，中文输入法的端口分隔符不会改动路径和参数', (tester) async {
    var reads = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      reads++;
      if (reads == 1) return null;
      return {'text': ' http：//127.0.0.1：8642/片：段.mp4?t=12：30&sig=a%2Bb '};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    final result = showDialog<String>(
      context: tester.element(find.byType(Scaffold)),
      builder: (_) => const NetworkStreamDialog(),
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    final paste = find.byKey(const Key('pasteStreamUrl'));
    await tester.tap(paste);
    await tester.pumpAndSettle();
    expect(find.text('剪贴板中没有网址文本'), findsOneWidget);
    await tester.tap(paste);
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('剪贴板中没有网址文本'), findsNothing);
    expect(find.byKey(const Key('clearStreamUrl')), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(await result, 'http://127.0.0.1:8642/片：段.mp4?t=12：30&sig=a%2Bb');
  });

  testWidgets('打开网址拦截错误协议、主机与端口，校验通过后交给播放器', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    await controller.open('/tmp/test.mp4');
    final List<String> opened = <String>[];
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '网络片子',
            controller: controller,
            onOpenNetworkStream: opened.add,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('playerMoreMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('videoOpenStream')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('videoStreamUrl')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('videoStreamUrl')),
      'ftp://example.com/a.mp4',
    );
    await tester.tap(find.text('播放'));
    await tester.pump();
    expect(find.text('暂不支持 ftp:// 地址'), findsOneWidget);
    expect(opened, isEmpty);

    final field = find.byKey(const Key('videoStreamUrl'));
    for (final invalid in [
      'https:///broken.mp4',
      'http://example.com:65536/live.m3u8',
      'https://example.com:bad/example',
      'https://not a host/video.mp4',
    ]) {
      await tester.enterText(field, invalid);
      await tester.pumpAndSettle();
      expect(find.text('暂不支持 ftp:// 地址'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();
      expect(find.text('请检查网址中的主机名和端口'), findsOneWidget);
      final input = tester.widget<TextField>(field).controller!;
      expect(input.selection.textInside(input.text), invalid);
      expect(opened, isEmpty);
    }
    await tester.tap(find.byKey(const Key('clearStreamUrl')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('请检查网址中的主机名和端口'), findsNothing);
    await tester.enterText(field, '  https://example.com/a.m3u8  ');
    await tester.tap(find.text('播放'));
    await tester.pumpAndSettle();
    expect(opened, <String>['https://example.com/a.m3u8']);
  });

  testWidgets('多轨剪辑入口：注入工程后只在工作室模式出现，点开推入编辑页', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Widget buildView(TimelineEditorController? editor) => MaterialApp(
          home: Scaffold(
            body: VimpoPlayerView(
              videoTitle: '剪辑片子',
              controller: controller,
              editor: editor,
            ),
          ),
        );

    // 注入空工程：任何模式都没有入口，也没有独立的「剪辑」胶囊。
    await tester.pumpWidget(buildView(null));
    expect(find.text('剪辑'), findsNothing);
    expect(find.byKey(const Key('playerOpenEditor')), findsNothing);

    final TimelineEditorController editor = TimelineEditorController(
      exporter: const NoopTimelineExporter(),
    );
    addTearDown(editor.dispose);
    await tester.pumpWidget(buildView(editor));
    await tester.pump();

    // 影院模式不显示入口；切到工作室才出现。
    expect(find.text('剪辑'), findsNothing);
    expect(find.byKey(const Key('playerOpenEditor')), findsNothing);
    await tester.tap(find.text('工作室'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('playerOpenEditor')), findsOneWidget);

    // 点开推入的编辑页自带返回栏，播放器本体还在路由栈里。
    await tester.tap(find.byKey(const Key('playerOpenEditor')));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPage), findsOneWidget);
    expect(find.text('多轨剪辑'), findsOneWidget);

    await tester.tap(find.byKey(const Key('multitrackBackButton')));
    await tester.pumpAndSettle();
    expect(find.byType(EditorPage), findsNothing);
  });

  testWidgets('键盘快捷键：空格播放暂停、方向键与 J/L 快进快退、音量倍速与静音', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '快捷键',
            controller: controller,
          ),
        ),
      ),
    );
    await tester.pump();
    // 先把播放位置推到 100 秒，后续按键断言基于它。
    await controller.seek(const Duration(seconds: 100));

    // 空格：播放 / 暂停。
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(backend.playOrPauseCalls, 1);

    // → +5 秒、← -5 秒。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 105));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 100));

    // L +10 秒、J -10 秒。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 110));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 100));

    // ] 逐帧前进：产生一次新的帧级 seek。
    final int beforeFrames = backend.seeks.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
    await tester.pump();
    expect(backend.seeks.length, greaterThan(beforeFrames));

    // < / > 调播放速度：> 升一档、< 降一档。
    // greater / less 是 Shift+period/comma 的组合逻辑键，模拟时要显式给物理键；
    // 默认模拟平台 android 的 keyCode 表里没有它们，还要按 macOS 语义模拟
    // （macOS 不做 keyCode 映射），否则 KeyEventSimulator 两处断言都会失败。
    await tester.sendKeyEvent(
      LogicalKeyboardKey.greater,
      physicalKey: PhysicalKeyboardKey.period,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 1.25);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.less,
      physicalKey: PhysicalKeyboardKey.comma,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 1.0);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.less,
      physicalKey: PhysicalKeyboardKey.comma,
      platform: 'macos',
    );
    await tester.pump();
    expect(controller.rate, 0.75);

    // M 静音、再按恢复；↑ 已到顶不出界。
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(controller.volume, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    expect(controller.volume, 100);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(controller.volume, 100);

    controller.dispose();
  });

  testWidgets('精彩片段面板：AI 挑片段按钮触发回调、渲染建议并可存为片段',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
        Segment(
          text: 'ん遅いよー',
          start: 6.0,
          end: 9.0,
          translation: '嗯 好慢哦ー',
          index: 1,
        ),
      ],
    );
    final List<Duration> askedDurations = <Duration>[];
    final List<LibraryClip> saved = <LibraryClip>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: '挑片段测试',
            onSaveClip: saved.add,
            onSuggestHighlights: (TranscriptionResult r, Duration d) async {
              askedDurations.add(d);
              expect(r.segments, hasLength(2));
              return const HighlightSuggestions(
                source: 'llm',
                items: <HighlightSuggestion>[
                  HighlightSuggestion(
                    start: Duration(seconds: 10),
                    end: Duration(seconds: 40),
                    score: 0.9,
                    reason: '信息密度最高的一段',
                    title: '高能开场',
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    await _openTranscript(tester);
    await tester.tap(find.text('精彩片段'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI 挑精彩片段'));
    await tester.pumpAndSettle();

    // 回调拿到的是播放器总时长（替身后端 44 分 23 秒），不是稿子时长。
    expect(askedDurations, <Duration>[
      const Duration(minutes: 44, seconds: 23),
    ]);
    expect(find.text('高能开场'), findsOneWidget);
    expect(find.textContaining('信息密度最高'), findsOneWidget);

    // 点建议卡跳到片段起点。
    await tester.tap(find.text('高能开场'));
    await tester.pump();
    expect(backend.currentPosition, const Duration(seconds: 10));

    // 书签按钮把建议存成片段。
    await tester.tap(find.byTooltip('存为片段'));
    await tester.pump();
    expect(saved, hasLength(1));
    expect(saved.single.label, '高能开场');
    expect(saved.single.start, const Duration(seconds: 10));
    expect(saved.single.end, const Duration(seconds: 40));

    // 点卡片触发过跳转，控制器里还挂着 1 秒的 seek 沉降计时器；
    // 收尾要 dispose 掉，否则测试框架会报「Timer still pending」。
    controller.dispose();
  });

  testWidgets('工作室窄窗口自动收起右侧抽屉，回宽自动恢复，也可手动开合', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller = VideoPlaybackController(
      backend: backend,
    );
    await controller.open('/tmp/test.mp4');

    const TranscriptionResult result = TranscriptionResult(
      language: 'ja',
      duration: 2663.0,
      segments: <Segment>[
        Segment(text: 'ん', start: 2.0, end: 4.0, translation: '嗯', index: 0),
      ],
    );
    tester.view.physicalSize = const Size(600, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            result: result,
            videoTitle: '窄窗电影',
            initialMode: VimpoPlayerMode.studio,
            sourceLanguage: '日本語',
            targetLanguage: '简体中文',
          ),
        ),
      ),
    );
    await tester.pump();

    // 窄窗：右侧抽屉自动收起，但开关还在，随时能手动展开。
    expect(find.text('文稿'), findsNothing);
    expect(find.byTooltip('展开侧栏'), findsOneWidget);

    // 回到宽窗口自动恢复抽屉。
    tester.view.physicalSize = const Size(1400, 800);
    await tester.pump();
    await tester.pump();
    expect(find.text('文稿'), findsOneWidget);
    expect(find.byTooltip('收起侧栏'), findsOneWidget);

    // 手动收起 / 展开。
    await tester.tap(find.byTooltip('收起侧栏'));
    await tester.pump();
    expect(find.text('文稿'), findsNothing);
    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pump();
    expect(find.text('文稿'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('键盘 I/O 划入出点、⌘B 存为片段', (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final List<LibraryClip> saved = <LibraryClip>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            videoTitle: '标记',
            controller: controller,
            onSaveClip: saved.add,
          ),
        ),
      ),
    );
    await tester.pump();

    // I / O 在当前位置打进点与出点，提示里带时间戳。
    await controller.seek(const Duration(seconds: 3));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();
    expect(find.textContaining('已设入点'), findsOneWidget);

    await controller.seek(const Duration(seconds: 9));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump();
    expect(find.textContaining('已设出点'), findsOneWidget);

    // ⌘B 把 3s-9s 的区间存成片段并清空标记。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(saved, hasLength(1));
    expect(saved.single.start, const Duration(seconds: 3));
    expect(saved.single.end, const Duration(seconds: 9));
    expect(find.text('已存为片段'), findsOneWidget);

    // 收尾：让 SnackBar 计时器走完，避免「Timer still pending」。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets('样式面板：译文单独样式开关、译文字号滑杆与恢复跟随',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/test.mp4');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final List<SubtitleStyle> captured = <SubtitleStyle>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VimpoPlayerView(
            controller: controller,
            videoTitle: '样式面板',
            onSubtitleStyleChanged: captured.add,
          ),
        ),
      ),
    );
    await tester.pump();

    await _openTranscript(tester);
    await tester.tap(find.text('字幕样式'));
    await tester.pumpAndSettle();

    // 默认没有译文覆盖：开关关闭、没有译文字号滑杆。
    await tester.scrollUntilVisible(
      find.text('译文单独样式'),
      120.0,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsNothing);
    final white = find.bySemanticsLabel('原文颜色，白色');
    expect(
      tester.getSemantics(white),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(find.bySemanticsLabel('译文颜色，白色'), findsNothing);

    // 打开开关：把当前值显式化成译文样式，出现译文字号滑杆。
    await tester.tap(find.text('译文单独样式'));
    await tester.pump();
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsOneWidget);
    expect(find.textContaining('译文字号'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 450));
    expect(captured, isNotEmpty);
    expect(captured.last.hasSecondaryOverride, isTrue);
    expect(captured.last.secondaryFontSize, captured.last.fontSize);
    expect(captured.last.secondaryTextColor, captured.last.textColor);

    // 拖动滑杆调整译文字号，保存值与滑杆一致且确实变了。
    final double before = captured.last.secondaryFontSize!;
    await tester.drag(
      find.byKey(const Key('subtitleSecondaryFontSize')),
      const Offset(-60, 0),
    );
    await tester.pump(const Duration(milliseconds: 450));
    final double dragged = tester
        .widget<Slider>(find.byKey(const Key('subtitleSecondaryFontSize')))
        .value;
    expect(dragged, isNot(before));
    expect(captured.last.secondaryFontSize, dragged);

    // 关闭开关：覆盖被清空，滑杆消失，恢复跟随原文。
    await tester.tap(find.text('译文单独样式'));
    await tester.pump();
    expect(find.byKey(const Key('subtitleSecondaryFontSize')), findsNothing);
    await tester.pump(const Duration(milliseconds: 450));
    expect(captured.last.hasSecondaryOverride, isFalse);

    controller.dispose();
  });

  testWidgets('VimpoPlayerView 支持通过 PlayerSessionController 单参数驱动',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/session_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: '会话驱动测试片',
      result: const TranscriptionResult(
        language: 'en',
        duration: 120.0,
        segments: <Segment>[
          Segment(text: 'Hello session', start: 0.0, end: 2.0, index: 0),
        ],
      ),
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('会话驱动测试片'), findsOneWidget);
    await _openTranscript(tester);
    expect(find.text('Hello session'), findsOneWidget);
  });

  testWidgets('增量字幕在小窗和竖屏保留取消入口与进度读数', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/recognizing.mp4');
    const lines = TranscriptionResult(
      duration: 60,
      segments: [Segment(text: '开场白', start: 0, end: 4)],
    );
    final task = PlayerRecognition(
      path: video.filePath!,
      original: null,
      duration: const Duration(minutes: 3),
    )..update(lines, const Duration(seconds: 60));
    var cancelled = false;
    final session =
        PlayerSessionController(
            playback: video,
            result: lines,
            isTranscribing: true,
            progress: task.progress,
          )
          ..recognition = task
          ..onCancelRecognition = () => cancelled = true;
    addTearDown(session.dispose);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(820, 460);
    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('查看识别进度'));
    await tester.pumpAndSettle();
    for (final size in const [Size(380, 680), Size(380, 214), Size(320, 180)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final bar = find.byKey(const Key('playerRecognitionProgress'));
      expect(
        tester.widget<LinearProgressIndicator>(bar).value,
        closeTo(1 / 3, .001),
      );
      expect(
        find.byKey(const Key('cancelPlayerRecognition')).hitTestable(),
        findsOneWidget,
      );
    }
    await tester.tap(find.byKey(const Key('cancelPlayerRecognition')));
    expect(cancelled, isTrue);
  });

  testWidgets('无字幕时顶栏提供直接识别，打开文稿后仅保留面板中的入口',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/empty_sub.mp4');

    bool transcribeCalled = false;
    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: '无字幕测试片',
      onTranscribe: () => transcribeCalled = true,
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前影片暂无字幕'), findsNothing);
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsOneWidget);
    await tester.tap(find.byKey(const Key('stageGenerateSubtitles')));
    expect(transcribeCalled, isTrue);
    await _openTranscript(tester);
    expect(find.text('开始识别字幕'), findsOneWidget);
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsNothing);
    await tester.tap(find.byTooltip('关闭面板 (Esc)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('stageGenerateSubtitles')), findsOneWidget);
  });

  testWidgets('无媒体加载时展示开播入口并响应快捷操作',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);

    bool openLocalCalled = false;
    bool backCalled = false;
    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      onOpenLocalFile: () => openLocalCalled = true,
      onBack: () => backCalled = true,
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(480, 380);
    await tester.pumpAndSettle();
    expect(find.text('准备播放'), findsOneWidget);
    expect(find.text('打开视频开始播放'), findsNothing);
    expect(find.byKey(const Key('playerOscOpacity')), findsNothing);
    expect(find.byTooltip('展开侧栏').hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('playerQuickOpenLocal')));
    expect(openLocalCalled, isTrue);

    await tester.tap(find.byKey(const Key('playerQuickOpenLibrary')));
    expect(backCalled, isTrue);
  });

  testWidgets('IINA 风格：文稿搜索过滤台词、按键触发 OSD 反馈胶囊',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/iina_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: 'IINA 交互测试',
      result: const TranscriptionResult(
        language: 'ja',
        duration: 60.0,
        segments: <Segment>[
          Segment(text: 'おはよう', start: 0.0, end: 2.0, translation: '早上好', index: 0),
          Segment(text: 'おやすみ', start: 3.0, end: 5.0, translation: '晚安', index: 1),
        ],
      ),
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    // 台词搜索过滤
    await _openTranscript(tester);
    await tester.enterText(find.byKey(const Key('transcriptSearchField')), '晚安');
    await tester.pumpAndSettle();
    expect(find.text('おやすみ'), findsOneWidget);
    expect(find.text('おはよう'), findsNothing);

    // 清空焦点后按方向键快进触发 OSD 胶囊
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('+5s'), findsOneWidget);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 1200));
  });

  testWidgets('影院淡出后 Tab 唤回控件，键盘浏览期间保留可操作的读屏节点', (tester) async {
    final backend = _FakeVimpoVideoBackend();
    final video = VideoPlaybackController(backend: backend);
    addTearDown(video.dispose);
    await video.open('/tmp/focus.mp4');
    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(controller: video)),
    );
    await tester.pumpAndSettle();
    final play = find.byKey(const Key('cinemaPlayPause'));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsOneWidget);
    expect(
      tester.getSemantics(play),
      isSemantics(label: '暂停 (空格)', isButton: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('播放进度')),
      isSemantics(
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsOneWidget);
    expect(video.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(play.hitTestable(), findsOneWidget);
    expect(video.playing, isFalse);
  });

  testWidgets('辅助导航开启时，播放中保留顶栏与播放按钮的可访问操作', (tester) async {
    final video = VideoPlaybackController(backend: _FakeVimpoVideoBackend());
    addTearDown(video.dispose);
    await video.open('/tmp/accessible.mp4');
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(accessibleNavigation: true),
          child: VimpoPlayerView(controller: video, onBack: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(video.playing, isTrue);
    expect(find.byKey(const Key('playerBackButton')), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const Key('cinemaPlayPause'))),
      isSemantics(label: '暂停 (空格)', isButton: true, hasTapAction: true),
    );
  });

  testWidgets('IINA 悬浮控制栏：开始播放 2.5s 后自动隐藏，暂停后恢复显示',
      (WidgetTester tester) async {
    final _FakeVimpoVideoBackend backend = _FakeVimpoVideoBackend();
    final VideoPlaybackController controller =
        VideoPlaybackController(backend: backend);
    await controller.open('/tmp/osc_test.mp4');

    final PlayerSessionController session = PlayerSessionController(
      playback: controller,
      videoTitle: 'OSC 自动隐藏测试',
      onBack: () => fail('空格不能同时触发返回'),
    );
    addTearDown(session.dispose);

    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: VimpoPlayerView(session: session)),
    );
    await tester.pumpAndSettle();

    final Finder hudOpacityFinder = find.byKey(const Key('playerOscOpacity'));
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 1.0);

    // 模拟顶栏返回按钮持有键盘焦点。
    final Finder backIcon = find.descendant(
      of: find.byKey(const Key('playerBackButton')),
      matching: find.byType(Icon),
    );
    Focus.of(tester.element(backIcon)).requestFocus();
    await tester.pump();

    // 按空格开始播放，2.5 秒后控制栏应自动隐藏。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 0.0);
    expect(find.byKey(const Key('playerModeSwitch')), findsNothing);

    // 再次按空格暂停，控制栏恢复显示。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(hudOpacityFinder).opacity, 1.0);
    expect(find.byKey(const Key('playerModeSwitch')), findsOneWidget);
  });
}
