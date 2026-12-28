import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

import 'support/fake_asr.dart';

void main() {
  test('主动检查能识别损坏文件，切换模型后不会又把损坏文件标为已就绪', () async {
    final root = await Directory.systemTemp.createTemp('invalid-model-');
    addTearDown(() => root.delete(recursive: true));
    writeFakeModel(root.path);
    final manager = ModelManager(root: root.path);
    final controller = TranscribeController(models: manager, offlineMode: true);
    addTearDown(controller.shutdown);
    await controller.refreshModel();
    expect(controller.modelReady, isTrue);
    await controller.refreshModel(verify: true);
    expect(controller.modelReady, isFalse);
    expect(controller.errorText, contains('检查模型失败'));
    expect(await controller.isModelReady(controller.currentModel), isFalse);
    expect((await manager.resolvePaths()).exists, isTrue);
    await controller.selectModel(asrModelById('whisper-tiny'));
    await controller.selectModel(asrModelById(kSenseVoiceModelId));
    expect(controller.modelReady, isFalse);
  });

  test('未知模型 id 回落到默认，whisper 的粤语退化成自动检测', () {
    expect(asrModelById('not-a-model').id, kSenseVoiceModelId);
    expect(asrModelById(null).id, kSenseVoiceModelId);
    expect(asrModelById('whisper-base').isWhisper, isTrue);
    expect(whisperLanguageFor('yue'), '');
    expect(whisperLanguageFor('auto'), '');
    expect(whisperLanguageFor('en'), 'en');
  });

  test('模型 id 进配置 JSON，来回一趟不丢', () {
    final AsrConfig config = AsrConfig(modelId: 'whisper-small');
    final AsrConfig restored = AsrConfig.fromJson(config.toJson());
    expect(restored.modelId, 'whisper-small');
    expect(AsrConfig.fromJson(const <String, Object?>{}).modelId,
        kSenseVoiceModelId);
  });

  test('whisper 的路径要带 decoder，缺 decoder 就不算就绪', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'vsasr_whisper_paths_test',
    );
    addTearDown(() => root.delete(recursive: true));
    final ModelManager models = ModelManager(root: root.path);
    final AsrModelOption tiny = asrModelById('whisper-tiny');

    final ModelPaths paths = await models.resolvePaths(option: tiny);
    expect(paths.asrModel, endsWith('tiny-encoder.onnx'));
    expect(paths.whisperDecoder, endsWith('tiny-decoder.onnx'));
    expect(paths.tokens, endsWith('tiny-tokens.txt'));
    expect(paths.exists, isFalse);

    // 只有 encoder + tokens，没有 decoder：仍不可用。
    Directory(p.dirname(paths.asrModel)).createSync(recursive: true);
    File(paths.asrModel).writeAsStringSync('x');
    File(paths.tokens).writeAsStringSync('x');
    File(paths.vadModel).writeAsStringSync('x');
    expect(await models.isReady(option: tiny), isFalse);

    File(paths.whisperDecoder!).writeAsStringSync('x');
    expect(await models.isReady(option: tiny), isTrue);
    // 不同模型互不干扰。
    expect(await models.isReady(option: asrModelById('whisper-base')), isFalse);
  });

  test('切换模型写进配置；删除单个模型只清它自己的目录', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'vsasr_model_switch_test',
    );
    addTearDown(() => root.delete(recursive: true));
    final ModelManager models = ModelManager(root: root.path);
    final TranscribeController controller = TranscribeController(
      models: models,
    );
    addTearDown(controller.shutdown);

    expect(controller.currentModel.id, kSenseVoiceModelId);

    final AsrModelOption tiny = asrModelById('whisper-tiny');
    await controller.selectModel(tiny);
    expect(controller.config.modelId, 'whisper-tiny');
    expect(controller.currentModel.id, 'whisper-tiny');

    // 放两份假模型文件，删一个不应带走另一个，也不应带走共用的 VAD。
    final ModelPaths tinyPaths = await models.resolvePaths(option: tiny);
    Directory(p.dirname(tinyPaths.asrModel)).createSync(recursive: true);
    File(tinyPaths.asrModel).writeAsStringSync('x');
    File(tinyPaths.tokens).writeAsStringSync('x');
    File(tinyPaths.whisperDecoder!).writeAsStringSync('x');

    final AsrModelOption base = asrModelById('whisper-base');
    final ModelPaths basePaths = await models.resolvePaths(option: base);
    Directory(p.dirname(basePaths.asrModel)).createSync(recursive: true);
    File(basePaths.asrModel).writeAsStringSync('x');
    File(basePaths.tokens).writeAsStringSync('x');
    File(basePaths.whisperDecoder!).writeAsStringSync('x');
    File(tinyPaths.vadModel).writeAsStringSync('x');

    expect(await controller.isModelReady(tiny), isTrue);
    expect(await controller.isModelReady(base), isTrue);

    await controller.deleteModel(option: tiny);
    expect(await controller.isModelReady(tiny), isFalse);
    expect(await controller.isModelReady(base), isTrue);
    expect(File(tinyPaths.vadModel).existsSync(), isTrue);
    // 删的是当前在用模型，就绪标记要跟着掉下来。
    expect(controller.modelReady, isFalse);
  });

  test('下载非当前模型只落盘，不加载识别器', () async {
    // 用记录型 ModelManager：这条路径一旦走偏（比如改成真的去下模型），
    // 测试就会卡在联网上，而不是静悄悄通过。
    final _RecordingModelManager models = _RecordingModelManager();
    final TranscribeController controller = TranscribeController(
      models: models,
    );
    addTearDown(controller.shutdown);

    await controller.downloadModel(option: asrModelById('whisper-tiny'));
    expect(controller.errorText, isNull);
    expect(controller.statusText, contains('已下载'));
    expect(models.ensured, <String>['whisper-tiny']);
    expect(await controller.isModelReady(asrModelById('whisper-tiny')), isTrue);
    // 当前配置仍是 SenseVoice —— 下载别的模型不该改选择。
    expect(controller.currentModel.id, kSenseVoiceModelId);
  });
}

/// 只记录 `ensure` 调用、不碰磁盘也不联网的模型管理器。
class _RecordingModelManager extends ModelManager {
  _RecordingModelManager() : super(root: '/nonexistent-vsasr-model-root');

  /// 每次 `ensure` 的模型 id。
  final List<String> ensured = <String>[];

  @override
  Future<bool> isReady({AsrModelOption? option}) async =>
      ensured.contains((option ?? kAsrModelOptions.first).id);

  @override
  Future<ModelPaths> ensure({
    bool allowDownload = true,
    ModelProgress? progress,
    AsrModelOption? option,
  }) async {
    final AsrModelOption target = option ?? kAsrModelOptions.first;
    progress?.call('下载 ${target.label}…', 1, 1);
    ensured.add(target.id);
    return resolvePaths(option: target);
  }

  @override
  Future<void> deleteModel(AsrModelOption option) async {
    ensured.remove(option.id);
  }
}
