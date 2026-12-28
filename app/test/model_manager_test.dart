import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';

void main() {
  test('仅缺共享检测文件时按 629 KB 预检，离线和空间不足都不联网', () async {
    final root = await Directory.systemTemp.createTemp('model-space-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.statusCode = 503;
      await request.response.close();
    });
    var available = kVadDownloadBytes - 1;
    final manager = ModelManager(
      root: root.path,
      baseUrls: ['http://127.0.0.1:${server.port}'],
      availableBytes: (_) async => available,
    );
    final tiny = asrModelById('whisper-tiny');
    final model = await manager.resolvePaths(option: tiny);
    expect((await manager.inspect(option: tiny)).status, '未安装');
    await File(model.asrModel).parent.create(recursive: true);
    for (final path in [model.asrModel, model.whisperDecoder!, model.tokens]) {
      await File(path).writeAsString('kept');
    }
    final check = await manager.inspect(option: tiny, verify: true);
    expect(check.status, '缺少组件');
    expect(check.missing, {ModelComponent.vad});
    expect(check.needsArchive, isFalse);
    expect(check.downloadLabel, '约 629 KB');
    expect(check.requiredBytes, kVadDownloadBytes);
    expect(check.bytes, 12);
    await expectLater(
      manager.ensure(option: tiny, allowDownload: false),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('禁止下载')),
      ),
    );
    await expectLater(
      manager.ensure(option: tiny),
      throwsA(
        isA<FileSystemException>().having(
          (e) => e.message,
          'message',
          contains('空间不足'),
        ),
      ),
    );
    expect(requests, 0);
    available++;
    await expectLater(manager.ensure(option: tiny), throwsException);
    expect(requests, 1);
    expect(await File(model.asrModel).readAsString(), 'kept');
    expect(await File(model.vadModel).exists(), isFalse);
  });

  test('检测文件损坏只请求该组件，错误内容不会覆盖原文件或移除其它组件', () async {
    final root = await Directory.systemTemp.createTemp('model-repair-');
    addTearDown(() => root.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((request) async {
      requests.add(request.uri.path);
      request.response.contentLength = kVadDownloadBytes;
      request.response.add(List<int>.filled(kVadDownloadBytes, 0));
      await request.response.close();
    });
    final manager = ModelManager(
      root: root.path,
      baseUrls: ['http://127.0.0.1:${server.port}'],
    );
    final tiny = asrModelById('whisper-tiny');
    final model = await manager.resolvePaths(option: tiny);
    await File(model.asrModel).parent.create(recursive: true);
    for (final path in model.files.values) {
      await File(path).writeAsString('before');
    }
    final report = await manager.inspect(option: tiny, verify: true);
    expect(report.damaged, {ModelComponent.vad});
    expect(report.status, '文件损坏');
    expect(await manager.isReady(option: tiny), isFalse);
    await expectLater(manager.ensure(option: tiny), throwsException);
    expect(requests, ['/$kVadModelName']);
    for (final path in model.files.values) {
      expect(await File(path).readAsString(), 'before');
    }
    expect(await File('${model.vadModel}.part').exists(), isFalse);
    await File(model.tokens).delete();
    final missing = await manager.inspect(option: tiny);
    expect(missing.needsArchive, isTrue);
    expect(missing.downloadLabel, tiny.sizeLabel);
    expect(missing.detail, contains('词表'));
  });

  test('整包补词表只替换缺件，后续下载失败保留已修好的文件', () async {
    final root = await Directory.systemTemp.createTemp('model-parts-');
    addTearDown(() => root.delete(recursive: true));
    final manager = ModelManager(root: root.path, baseUrls: const []);
    final tiny = asrModelById('whisper-tiny');
    final paths = await manager.resolvePaths(option: tiny);
    await File(paths.asrModel).parent.create(recursive: true);
    for (final path in [
      paths.asrModel,
      paths.whisperDecoder!,
      paths.vadModel,
    ]) {
      await File(path).writeAsString('original');
    }
    final contents = Archive();
    for (final path in [paths.asrModel, paths.whisperDecoder!, paths.tokens]) {
      final name = '${tiny.directoryName}/${p.basename(path)}';
      contents.addFile(ArchiveFile.string(name, 'from-archive'));
    }
    final bundle = File(p.join(root.path, '_archives', tiny.archiveName));
    await bundle.parent.create();
    await bundle.writeAsBytes(
      BZip2Encoder().encode(TarEncoder().encode(contents)),
    );
    // 模拟共享 VAD 下载失败。即使压缩包中包含权重，也只补缺失的词表。
    await expectLater(
      manager.ensure(option: tiny),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains(kVadModelName),
        ),
      ),
    );
    expect(await File(paths.tokens).readAsString(), 'from-archive');
    for (final path in [
      paths.asrModel,
      paths.whisperDecoder!,
      paths.vadModel,
    ]) {
      expect(await File(path).readAsString(), 'original');
    }
    expect(await bundle.exists(), isFalse);
    expect(
      root.listSync().any((f) => p.basename(f.path).startsWith('.repair-')),
      isFalse,
    );
  });

  test('离线模式拒绝内容校验失败的模型缓存', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'vsasr_model_test',
    );
    addTearDown(() => root.delete(recursive: true));

    final Directory asr = Directory(p.join(root.path, kAsrModelName))
      ..createSync(recursive: true);
    File(p.join(asr.path, 'model.int8.onnx')).writeAsStringSync('tampered');
    File(p.join(asr.path, 'tokens.txt')).writeAsStringSync('tampered');
    File(p.join(root.path, kVadModelName)).writeAsStringSync('tampered');

    await expectLater(
      ModelManager(root: root.path).ensure(allowDownload: false),
      throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          contains('完整性校验失败'),
        ),
      ),
    );
  });

  test('完整性失败时清理旧压缩包，避免重试复用坏缓存', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'vsasr_model_archive_test',
    );
    addTearDown(() => root.delete(recursive: true));

    final Directory asr = Directory(p.join(root.path, kAsrModelName))
      ..createSync(recursive: true);
    File(p.join(asr.path, 'model.int8.onnx')).writeAsStringSync('tampered');
    File(p.join(asr.path, 'tokens.txt')).writeAsStringSync('tampered');
    File(p.join(root.path, kVadModelName)).writeAsStringSync('tampered');
    final File archive = File(p.join(root.path, '_archives', kAsrArchiveName))
      ..createSync(recursive: true)
      ..writeAsStringSync('stale archive');

    await expectLater(
      ModelManager(root: root.path, baseUrls: const <String>[]).ensure(),
      throwsA(isA<Exception>()),
    );
    expect(archive.existsSync(), isFalse);
  });
}
