import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final source = Platform.environment['VSASR_LONG_VIDEO'];
  // 使用同一台机器、已加载的条目和至少两小时的横屏视频。每轮用独立进程。
  testWidgets('片库筛选与长文稿首次可操作时间', (tester) async {
    const window = MethodChannel('vsasr/player_window');
    await window.invokeMethod<bool>('setPinned', true);
    addTearDown(() => window.invokeMethod<bool>('setPinned', false));
    await tester.binding.setSurfaceSize(const Size(1080, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // Release 只接收当前输入连接的事件，显式登记测试键盘。
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    final theme = StudioTheme.getThemeData(accent: AppThemeAccent.graphite);

    Future<void> until(bool Function() ready, String name) async {
      final timeout = Stopwatch()..start();
      while (!ready()) {
        if (timeout.elapsed.inSeconds >= 45) fail('等待$name超时');
        await tester.pump(const Duration(milliseconds: 8));
      }
    }

    final items = [
      for (int i = 0; i < 5000; i++)
        MediaItemRecord(
          id: '$i',
          title: '海湾放映室 · 第 ${i + 1} 集',
          mediaPath: '/test/harbor-${i + 1}.mp4',
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: WallView(
            items: items,
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );
    final search = find.byKey(const Key('wallSearchField'));
    final only = find.text(items.last.title).hitTestable();
    await tester.showKeyboard(search);
    await tester.pump();
    expect(only, findsNothing);
    final timer = Stopwatch()..start();
    tester.testTextInput.enterText('harbor-5000.mp4');
    await tester.pump();
    await until(() => only.evaluate().isNotEmpty, '唯一筛选结果');
    debugPrint('5000 条按文件名筛选至可点击 · ${timer.elapsedMilliseconds} ms');
    expect(only, findsOneWidget);
    expect(find.text(items.first.title), findsNothing);

    final video = VideoPlaybackController();
    addTearDown(video.dispose);
    final result = TranscriptionResult(
      language: 'zh',
      translationLanguage: 'en',
      segments: [
        for (int i = 0; i < 3600; i++)
          Segment(
            index: i,
            start: i * 2.0,
            end: i * 2.0 + 2,
            text: '海湾的清晨，第 ${i + 1} 句。',
            translation: 'At the harbor, line ${i + 1}.',
          ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: VimpoPlayerView(controller: video, result: result),
      ),
    );
    await video.open(source!);
    await until(() => video.duration.inHours >= 2, '打开长片');
    await video.pause();
    const target = Duration(milliseconds: 5592500);
    await video.seek(target);
    await until(
      () =>
          !video.seeking &&
          (video.actualPosition - target).abs().inMilliseconds < 100,
      '暂停在第 2797 句',
    );
    await tester.pump(const Duration(milliseconds: 350));
    final row = find.byKey(const ValueKey('transcriptRow2796')).hitTestable();
    expect(row, findsNothing);
    timer.reset();
    await tester.sendKeyEvent(
      LogicalKeyboardKey.keyT,
      physicalKey: PhysicalKeyboardKey.keyT,
    );
    await tester.pump();
    await until(() => row.evaluate().isNotEmpty, '文稿当前句');
    debugPrint('3600 句按 T 至当前句可点击 · ${timer.elapsedMilliseconds} ms');
    expect(video.playing, isFalse);
    expect((video.actualPosition - target).abs().inMilliseconds, lessThan(100));
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isMacOS || source == null);
}
