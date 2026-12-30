import 'package:vsasr_app/src/asr/asr_config.dart';

/// 由创建识别器的 isolate 返回，避免把设置页的偏好当成实际推理后端。
abstract interface class AsrRuntimeSource {
  AsrRuntime? get runtimeInfo;
}

class AsrRuntime {
  const AsrRuntime._({
    required this.requested,
    required this.provider,
    required this.threads,
    required this.modelId,
    required this.engineVersion,
    required this.ortVersion,
    required this.coreMlUnavailable,
  });

  factory AsrRuntime.resolve(
    AsrConfig config, {
    required String platform,
    required String engineVersion,
    required String revision,
    required String ortVersion,
  }) {
    final requested = config.provider;
    final selected = requested != 'auto'
        ? requested
        : switch (platform) {
            'android' => 'nnapi',
            'macos' => 'coreml',
            _ => 'cpu',
          };
    // 当前 macOS 官方包对 Core ML 请求只记录警告并静默改用 CPU。
    // 只对实测过的原生构建生效，替换引擎后不沿用旧构建的判断。
    final unavailable =
        platform == 'macos' &&
        selected == 'coreml' &&
        engineVersion == '1.13.5' &&
        revision.startsWith('a0b3ed53') &&
        ortVersion == '1.27.1';
    return AsrRuntime._(
      requested: requested,
      provider: unavailable ? 'cpu' : selected,
      threads: config.numThreads,
      modelId: config.modelId,
      engineVersion: engineVersion,
      ortVersion: ortVersion,
      coreMlUnavailable: unavailable,
    );
  }

  final String requested;
  final String provider;
  final int threads;
  final String modelId;
  final String engineVersion;
  final String ortVersion;
  final bool coreMlUnavailable;

  // sherpa 的 Dart 接口不返回图节点分配。请求加速并不能证明使用了 GPU 或 ANE。
  String? get confirmedProvider => provider == 'cpu' ? 'cpu' : null;

  Map<String, Object?> toJson() => {
    'requested_provider': requested,
    'configured_provider': provider,
    'confirmed_provider': confirmedProvider,
    'coreml_unavailable': coreMlUnavailable,
    'num_threads': threads,
    'model_id': modelId,
    'sherpa_version': engineVersion,
    'onnxruntime_version': ortVersion,
  };
}
