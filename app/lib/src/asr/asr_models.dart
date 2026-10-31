/// 可选的识别模型清单。
///
/// Vimpo 的做法是让用户在设置里自己选模型并下载；这里照做，模型格式跟着
/// sherpa-onnx 走（ONNX），而不是 whisper.cpp 的 ggml。
library;

/// 模型家族。决定引擎怎么建配置。
enum AsrModelFamily { senseVoice, whisper }

/// 一个可下载、可切换的识别模型。
class AsrModelOption {
  const AsrModelOption({
    required this.id,
    required this.label,
    required this.family,
    required this.archiveName,
    required this.directoryName,
    required this.minArchiveBytes,
    required this.sizeLabel,
    required this.note,
    this.whisperPrefix,
  });

  /// 稳定标识，写进配置。
  final String id;

  /// 界面显示名。
  final String label;

  final AsrModelFamily family;

  /// Releases 里的压缩包名。
  final String archiveName;

  /// 解压后得到的目录名。
  final String directoryName;

  /// 压缩包大小下限，用来拦住"下了一半"的文件（镜像源常给 chunked 编码，没有长度）。
  final int minArchiveBytes;

  /// 界面上显示的体积，例如「约 208 MB」。
  final String sizeLabel;

  /// 能力与代价说明。
  final String note;

  /// whisper 家族的文件前缀（`turbo` / `tiny` / `base` / `small`）。
  final String? whisperPrefix;

  bool get isWhisper => family == AsrModelFamily.whisper;
}

/// SenseVoice-Small int8 的固定标识。
const String kSenseVoiceModelId = 'sense-voice-small';

/// 默认放第一个：粤语只有它支持，而这是项目的硬需求。
const List<AsrModelOption> kAsrModelOptions = <AsrModelOption>[
  AsrModelOption(
    id: kSenseVoiceModelId,
    label: 'SenseVoice Small（粤语/中文首选）',
    family: AsrModelFamily.senseVoice,
    archiveName:
        'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17.tar.bz2',
    directoryName:
        'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17',
    minArchiveBytes: 100 * 1024 * 1024,
    sizeLabel: '约 155 MB',
    note: '中/英/粤/日/韩，CPU 极快、内存小、带标点。粤语首选。',
  ),
  AsrModelOption(
    id: 'whisper-turbo',
    label: 'Whisper Large-v3 Turbo（高精度）',
    family: AsrModelFamily.whisper,
    archiveName: 'sherpa-onnx-whisper-turbo.tar.bz2',
    directoryName: 'sherpa-onnx-whisper-turbo',
    minArchiveBytes: 400 * 1024 * 1024,
    sizeLabel: '约 538 MB',
    note: 'OpenAI 官方 Turbo 蒸馏版，多语种超高精度，耗时大幅缩减。不支持粤语。',
    whisperPrefix: 'turbo',
  ),
  AsrModelOption(
    id: 'whisper-small',
    label: 'Whisper Small',
    family: AsrModelFamily.whisper,
    archiveName: 'sherpa-onnx-whisper-small.tar.bz2',
    directoryName: 'sherpa-onnx-whisper-small',
    minArchiveBytes: 500 * 1024 * 1024,
    sizeLabel: '约 639 MB',
    note: '标准小模型，精度良好但纯 CPU 推理耗时较长。不支持粤语。',
    whisperPrefix: 'small',
  ),
  AsrModelOption(
    id: 'whisper-base',
    label: 'Whisper Base',
    family: AsrModelFamily.whisper,
    archiveName: 'sherpa-onnx-whisper-base.tar.bz2',
    directoryName: 'sherpa-onnx-whisper-base',
    minArchiveBytes: 180 * 1024 * 1024,
    sizeLabel: '约 208 MB',
    note: '轻量多语种模型，资源消耗适中。不支持粤语。',
    whisperPrefix: 'base',
  ),
  AsrModelOption(
    id: 'whisper-tiny',
    label: 'Whisper Tiny',
    family: AsrModelFamily.whisper,
    archiveName: 'sherpa-onnx-whisper-tiny.tar.bz2',
    directoryName: 'sherpa-onnx-whisper-tiny',
    minArchiveBytes: 100 * 1024 * 1024,
    sizeLabel: '约 116 MB',
    note: '超轻量模型，推理快但词错率较高。不支持粤语。',
    whisperPrefix: 'tiny',
  ),
];

/// 按 id 取模型；未知 id 回落到默认（SenseVoice）。
AsrModelOption asrModelById(String? id) {
  final String key = (id ?? '').trim();
  for (final AsrModelOption option in kAsrModelOptions) {
    if (option.id == key) return option;
  }
  return kAsrModelOptions.first;
}

/// whisper 需要的语言码。
///
/// whisper 只认 ISO 码或空串（自动检测）；粤语 `yue` 不在它的语言表里，
/// 退化成自动检测，避免把不支持的值传下去导致加载或识别异常。
String whisperLanguageFor(String configLanguage) {
  final String code = configLanguage.trim().toLowerCase();
  if (code.isEmpty || code == 'auto' || code == 'yue') {
    return '';
  }
  return code;
}
