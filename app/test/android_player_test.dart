import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Alignment;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show VideoParams;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/video/android_software_output.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const output = MethodChannel('vsasr/software_output');
  const documents = MethodChannel('vsasr/media_documents');

  tearDown(() async {
    messenger.setMockMethodCallHandler(output, null);
    messenger.setMockMethodCallHandler(documents, null);
    await AndroidSoftwareOutput.prepare();
  });

  test('仅在 EGL 探测明确不兼容时改用软件画面，探测失败保留默认输出', () async {
    bool? fallback = true;
    messenger.setMockMethodCallHandler(output, (call) async {
      expect(call.method, 'needsFallback');
      if (fallback == null) throw PlatformException(code: 'probe');
      return fallback;
    });
    await AndroidSoftwareOutput.prepare();
    expect(AndroidSoftwareOutput.enabled, isTrue);
    expect(AndroidSoftwareOutput.configuration.vo, 'libmpv');
    expect(AndroidSoftwareOutput.configuration.hwdec, 'no');
    for (final response in <bool?>[false, null]) {
      fallback = response;
      await AndroidSoftwareOutput.prepare();
      expect(AndroidSoftwareOutput.enabled, isFalse);
      expect(
        AndroidSoftwareOutput.configuration,
        const VideoControllerConfiguration(),
      );
    }
  });

  test('软件输出按编码尺寸取帧，四种片源方向分别还原画面位置和比例', () {
    for (final (angle, turns, edge) in [
      (0, 0, Alignment.topCenter),
      (90, 1, Alignment.centerLeft),
      (180, 2, Alignment.bottomCenter),
      (270, 3, Alignment.centerRight),
      (-90, 3, Alignment.centerRight),
    ]) {
      final params = VideoParams(dw: 960, dh: 540, rotate: angle);
      final source = AndroidSoftwareOutput.geometry(
        params,
        null,
        Alignment.topCenter,
      );
      expect(source.turns, turns);
      expect(source.ratio, 16 / 9);
      expect(source.alignment, edge);
      final adjusted = AndroidSoftwareOutput.geometry(
        params,
        4 / 3,
        Alignment.center,
      );
      expect(adjusted.ratio, turns.isOdd ? 3 / 4 : 4 / 3);
    }
    final empty = AndroidSoftwareOutput.geometry(
      const VideoParams(),
      null,
      Alignment.center,
    );
    expect(empty.turns, 0);
    expect(empty.ratio, isNull);
  });

  test('系统封面与进度条使用同一时间单位，读取失败可退回占位图', () async {
    const metadata = AndroidMediaMetadata();
    messenger.setMockMethodCallHandler(documents, (call) async {
      final args = call.arguments as Map;
      if (args['path'] == '/missing') throw PlatformException(code: 'media');
      if (call.method == 'duration') return 45971;
      expect(call.method, args['path'] == '/seek' ? 'preview' : 'cover');
      expect(args['timeUs'], 1525000);
      return Uint8List.fromList([255, 216]);
    });
    expect(await metadata.probe('/video'), const Duration(milliseconds: 45971));
    expect(
      await metadata.thumbnail('/video', const Duration(milliseconds: 1525)),
      [255, 216],
    );
    expect(
      await metadata.thumbnail(
        '/seek',
        const Duration(milliseconds: 1525),
        preview: true,
      ),
      [255, 216],
    );
    expect(await metadata.probe('/missing'), isNull);
    expect(await metadata.thumbnail('/missing', Duration.zero), isNull);
  });

  test('选择入库与直接播放使用不同的确认时机，取消不导入文件', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(documents, (call) async {
      calls.add(call);
      return calls.length == 1 ? null : ['电影.mp4', '语音.m4a'];
    });
    const types = ['mp4', 'm4a'];
    expect(
      await AndroidMediaDocuments.pick(
        types,
        multiple: true,
        deferAccess: true,
      ),
      isEmpty,
    );
    expect(calls.single.method, 'pick');
    expect(calls.single.arguments, {
      'extensions': types,
      'multiple': true,
      'deferAccess': true,
    });
    expect(await AndroidMediaDocuments.pick(types, multiple: true), [
      '电影.mp4',
      '语音.m4a',
    ]);
    expect(calls.last.arguments['deferAccess'], isFalse);
  });

  test('文件授权错误保留原生提示，普通本地路径不走平台选择器', () async {
    messenger.setMockMethodCallHandler(documents, (call) async {
      expect(call.method, 'pick');
      throw PlatformException(code: 'media', message: '文件读取授权已失效');
    });
    await expectLater(
      AndroidMediaDocuments.pick(['mp4']),
      throwsA(
        isA<FormatException>().having((e) => e.message, 'message', '文件读取授权已失效'),
      ),
    );
    expect(await AndroidMediaDocuments.accept('/storage/影片.mp4'), isFalse);
  });
}
