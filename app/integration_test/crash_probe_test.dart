/// 崩溃复现探针（临时工具）：循环开关播放同一个视频，验证 libmpv 稳定性。
///
/// 背景：打包应用在视频播放中出现 `*/mpv core` 线程 EXC_BAD_ACCESS
/// （mp_client_send_property_changes，疑为 mpv 0.36 的属性通知 UAF）。
/// 跑法：
/// ```bash
/// flutter test integration_test/crash_probe_test.dart -d macos \
///   --dart-define=PROBE_VIDEO="/path/to/video.mp4" --dart-define=PROBE_LOOPS=12
/// ```
library;


import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  testWidgets('循环开关播放探针', (WidgetTester tester) async {
    const String path = String.fromEnvironment('PROBE_VIDEO');
    const int loops = int.fromEnvironment('PROBE_LOOPS', defaultValue: 12);
    expect(path, isNotEmpty, reason: '用 --dart-define=PROBE_VIDEO=... 指定视频');

    final VideoPlaybackController player = VideoPlaybackController();
    addTearDown(player.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: player.buildVideo())),
    );
    await tester.pump();

    for (int i = 0; i < loops; i++) {
      await tester.runAsync(() async {
        await player.open(path);
        await player.playOrPause();
        final DateTime deadline =
            DateTime.now().add(const Duration(seconds: 90));
        while (DateTime.now().isBefore(deadline)) {
          final Duration d = player.duration;
          if (d > Duration.zero &&
              player.position >= d - const Duration(milliseconds: 400)) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      });
      // ignore: avoid_print
      print('probe: 第 ${i + 1}/$loops 轮结束，位置 ${player.position}');
      await tester.pump();
    }
    // ignore: avoid_print
    print('probe: 全部 $loops 轮完成，未崩溃');
  }, timeout: const Timeout(Duration(minutes: 40)));
}
