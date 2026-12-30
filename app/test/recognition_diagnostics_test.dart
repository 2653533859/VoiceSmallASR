import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_runtime.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/diagnostics/recognition_failure.dart';
import 'package:vsasr_app/src/diagnostics/video_transcription_report.dart';
import 'package:vsasr_app/src/ui/player/player_recognition_dialog.dart';

void main() {
  AsrRuntime resolve(
    String provider, {
    String platform = 'macos',
    String revision = 'a0b3ed53',
  }) => AsrRuntime.resolve(
    AsrConfig(provider: provider, numThreads: 4),
    platform: platform,
    revision: revision,
    engineVersion: '1.13.5',
    ortVersion: '1.27.1',
  );

  test('Mac 随附构建跳过无效的 Core ML 请求，手动选择 CPU 不显示回退', () {
    for (final preference in ['auto', 'coreml', 'cpu']) {
      final runtime = resolve(preference);
      expect(runtime.requested, preference);
      expect(runtime.provider, 'cpu');
      expect(runtime.confirmedProvider, 'cpu');
      expect(runtime.coreMlUnavailable, preference != 'cpu');
      expect(runtime.threads, 4);
    }
  });

  test('其他版本和平台保留原先的提供程序，不把请求当成硬件加速证据', () {
    final updated = resolve('auto', revision: 'new');
    expect(updated.provider, 'coreml');
    expect(updated.coreMlUnavailable, isFalse);
    expect(updated.confirmedProvider, isNull);
    expect(resolve('auto', platform: 'android').provider, 'nnapi');
    expect(resolve('auto', platform: 'windows').provider, 'cpu');
    expect(resolve('cpu', platform: 'android').provider, 'cpu');
  });

  test('解码、静音、文件访问、超时和模型错误只显示可操作的固定文案', () {
    const path = '/Users/example/private/movie.mp4';
    final cases = <Object, RecognitionFailure>{
      const AudioDecodeException('FFmpeg 解码失败（退出码 1）：$path'):
          RecognitionFailure.decode,
      const AudioDecodeException('这部影片没有可识别的音轨'): RecognitionFailure.noAudio,
      const AudioDecodeException('无法读取音轨 2，请切换音轨后重试'): RecognitionFailure.track,
      const AudioDecodeException('音频文件不存在', path: path):
          RecognitionFailure.missing,
      const AudioDecodeException('未找到 FFmpeg 兜底解码器：$path'):
          RecognitionFailure.decoder,
      const FileSystemException('EACCES', path, OSError('denied', 13)):
          RecognitionFailure.denied,
      const FileSystemException('ENOSPC', path, OSError('full', 28)):
          RecognitionFailure.disk,
      StateError('模型完整性校验失败：$path'): RecognitionFailure.model,
      StateError('没有检测到语音'): RecognitionFailure.noSpeech,
      StateError('媒体文件已更改，请重新打开后识别'): RecognitionFailure.changed,
      TimeoutException(path): RecognitionFailure.stalled,
      const VideoTranscriptionStalledException(
        path: path,
        phase: '音频解码',
        timeout: Duration(seconds: 30),
      ): RecognitionFailure.stalled,
      Exception('https://invalid.test/?token=sensitive $path'):
          RecognitionFailure.unknown,
    };
    for (final entry in cases.entries) {
      final failure = RecognitionFailure.from(entry.key);
      expect(failure, entry.value);
      expect(failure.message, isNot(contains(path)));
      expect(failure.message, isNot(contains('sensitive')));
      expect(failure.message, isNot(contains('退出码')));
    }
  });

  test('Mac 大模型校验检查原生摘要，通道不可用时仍拒绝损坏文件', () async {
    final root = await Directory.systemTemp.createTemp('model-integrity-');
    addTearDown(() => root.delete(recursive: true));
    final manager = ModelManager(root: root.path);
    final model = await manager.resolvePaths();
    final weights = File(model.asrModel);
    await weights.parent.create(recursive: true);
    await weights.writeAsBytes(Uint8List(1024 * 1024 + 7));
    const channel = MethodChannel('vsasr/model_integrity');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (calls.length == 1) return kAsrModelSha256;
      if (calls.length == 2) return 'invalid';
      throw PlatformException(code: 'read_failed');
    });
    for (final damaged in [false, true, true]) {
      final scan = await manager.inspect(verify: true);
      expect(scan.damaged.contains(ModelComponent.weights), damaged);
    }
    expect(calls, hasLength(3));
    for (final call in calls) {
      expect(call.method, 'sha256');
      expect(call.arguments, weights.path);
    }
  }, skip: !Platform.isMacOS);

  testWidgets('窄窗诊断可滚动并按需展开，不显示路径，零进度不伪造速度或首句', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 270));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final report = VideoTranscriptionReport(
      path: '/private/hidden.mp4',
      startedAt: DateTime.utc(2026),
      queueWait: Duration.zero,
      elapsed: Duration.zero,
      decodeElapsed: Duration.zero,
      transcriptionElapsed: Duration.zero,
      decodedSamples: 0,
      processedSamples: 0,
      chunkCount: 0,
      peakRssBytes: 1024 * 1024,
      lastProgressAt: DateTime.utc(2026),
      completed: false,
      audioTrackIndex: 1,
      runtimeInfo: resolve('auto'),
    );
    expect((report.toJson()['runtime'] as Map)['confirmed_provider'], 'cpu');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerRecognitionDetails(
            report: report,
            failure: RecognitionFailure.decode.message,
          ),
        ),
      ),
    );
    expect(find.textContaining('音轨 2'), findsOneWidget);
    expect(find.text('CPU · 4 线程'), findsOneWidget);
    expect(find.text('未生成'), findsOneWidget);
    expect(find.text('处理速度'), findsNothing);
    expect(find.text('ONNX Runtime'), findsNothing);
    await tester.ensureVisible(find.text('技术信息'));
    await tester.tap(find.text('技术信息'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ONNX Runtime'));
    await tester.pumpAndSettle();
    expect(find.text('1.27.1'), findsOneWidget);
    expect(find.textContaining('hidden.mp4'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
