import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/ui/home_page.dart';
import 'package:vsasr_app/src/ui/navigation/vimpo_sidebar.dart';
import 'package:vsasr_app/src/ui/player/vimpo_player_view.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

import 'support/fake_asr.dart';

class _BlockingDecoder implements AudioDecoder {
  _BlockingDecoder(this.waiter);
  final Future<Float32List> waiter;

  @override
  Future<Float32List> decodeFile(String path) => waiter;
}

void main() {
  testWidgets('打开媒体后进入 VimpoPlayerView，识别期间保持在放映室不跳回旧界面', (WidgetTester tester) async {
    writeFakeModel('/tmp/test_models');
    final Completer<Float32List> decoderWait = Completer<Float32List>();
    final _BlockingDecoder decoder = _BlockingDecoder(decoderWait.future);
    final TranscribeController controller = TranscribeController(
      decoder: decoder,
      models: ModelManager(root: '/tmp/test_models'),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async {
        return FakeTranscriber(text: '识别字幕文本');
      },
    );
    addTearDown(controller.shutdown);

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          pickFile: () async => '/tmp/sample_movie.mp4',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // 初始状态下应该显示全部影片（WallView）与边栏
    expect(find.text('全部影片'), findsOneWidget);
    expect(find.byType(VimpoSidebar), findsOneWidget);
    expect(find.byType(VimpoPlayerView), findsNothing);
    // 不应有旧款 AppBar
    expect(find.text('文件转写'), findsNothing);

    // 点「本地文件」触发 _openFile
    await tester.tap(find.text('本地文件'));
    await tester.pump();

    // 正在转写中
    expect(controller.busy, isTrue);

    // 此时应当立刻进入现代 VimpoPlayerView，并且显示转写提示，而不是跳回旧款 _Tabs
    expect(find.byType(VimpoPlayerView), findsOneWidget);
    expect(find.text('sample_movie.mp4'), findsWidgets);
    expect(find.textContaining('正在进行离线语音识别'), findsOneWidget);
    expect(find.text('文件转写'), findsNothing);
    expect(find.text('实时字幕'), findsNothing);

    // 侧边栏应当出现「当前播放」并且标记为转写中
    expect(find.text('当前播放'), findsOneWidget);
    expect(find.text('转写中'), findsOneWidget);

    // 用户在转写期间点击侧栏「全部影片」，可以无缝切回影视库浏览
    await tester.tap(find.text('全部影片'));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
    expect(controller.busy, isTrue);

    // 用户点击侧栏「当前播放」，再次无缝切回放映室
    await tester.tap(find.text('当前播放'));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsOneWidget);

    // 完成解码与识别
    decoderWait.complete(Float32List(16000));
    await tester.pumpAndSettle();

    expect(controller.busy, isFalse);
    expect(find.text('识别字幕文本'), findsOneWidget);

    // 点击播放器返回按钮回到影视库
    await tester.tap(find.byTooltip('返回影视库'));
    await tester.pump();
    expect(find.byType(VimpoPlayerView), findsNothing);
    expect(find.text('全部影片'), findsWidgets);
  });
}
