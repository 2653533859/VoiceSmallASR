/// 模型下载与本地缓存管理。对应 Python 端 `voice_small_asr/models.py`。
///
/// 首次运行需联网下载，之后完全离线。三端的存放位置都取
/// [getApplicationSupportDirectory]，Android 上位于应用私有目录，
/// 卸载即清理，不需要存储权限。
library;

import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:vsasr_app/src/asr/asr_models.dart';

/// SenseVoice-Small int8：中/英/粤/日/韩，开启 ITN 时带标点。
///
/// 固定用 2024-07-17 版而非 2025-09-09：后者不支持标点，无法用于字幕。
const String kAsrModelName =
    'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17';

/// 识别模型压缩包（约 155 MB，解压后 240 MB）。
const String kAsrArchiveName = '$kAsrModelName.tar.bz2';

/// silero-vad 单文件模型（约 630 KB）。
const String kVadModelName = 'silero_vad.onnx';

/// 完整文件的保守下限（字节），与 Python 端 `ModelSpec.min_bytes` 同源。
///
/// 镜像源是流式代理，常用 chunked 编码而不给 `Content-Length`，那时按长度
/// 比对的校验形同虚设，只能靠这个下限拦住「下了一半断线」的文件。
const int kAsrArchiveMinBytes = 100 * 1024 * 1024; // 压缩包实测约 155 MB
const int kVadModelMinBytes = 512 * 1024; // 实测 643854 字节

/// 解压后的固定模型文件 SHA-256。下载源只负责传输，最终加载前仍要校验内容。
const String kAsrModelSha256 =
    'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51';
const String kTokensSha256 =
    'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc';
const String kVadModelSha256 =
    '9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6';

/// 连接或响应流连续无数据这么久就切换下一个下载源。
const Duration kModelDownloadTimeout = Duration(seconds: 60);

/// 下载源。国内直连 github.com 常超时（flutter doctor 已报错），
/// 因此按顺序尝试多个源，任一成功即可。
const List<String> kModelBaseUrls = <String>[
  'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models',
  'https://ghfast.top/https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models',
  'https://gh-proxy.com/https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models',
];

/// 下载/解压进度回调。[total] 为 0 表示总量未知。
typedef ModelProgress = void Function(String stage, int done, int total);

/// 已就绪的模型文件路径。
///
/// SenseVoice 只要 `asrModel` + `tokens`；whisper 还需要 `whisperDecoder`，
/// 所以 [exists] 按家族分别判断。
class ModelPaths {
  const ModelPaths({
    required this.root,
    required this.option,
    required this.asrModel,
    required this.tokens,
    required this.vadModel,
    this.whisperDecoder,
  });

  /// 模型根目录。
  final String root;

  /// 这组路径属于哪个模型。
  final AsrModelOption option;

  /// SenseVoice 为 `model.int8.onnx`；whisper 为 `<prefix>-encoder.onnx`。
  final String asrModel;

  /// tokens.txt。
  final String tokens;

  /// whisper 的 decoder；SenseVoice 为 null。
  final String? whisperDecoder;

  /// silero_vad.onnx。VAD 是两个家族共用的。
  final String vadModel;

  Map<ModelComponent, String> get files => {
    ModelComponent.weights: asrModel,
    ModelComponent.tokens: tokens,
    ModelComponent.decoder: ?whisperDecoder,
    ModelComponent.vad: vadModel,
  };

  bool get exists {
    if (!File(asrModel).existsSync() ||
        !File(tokens).existsSync() ||
        !File(vadModel).existsSync()) {
      return false;
    }
    final String? decoder = whisperDecoder;
    if (option.isWhisper && (decoder == null || !File(decoder).existsSync())) {
      return false;
    }
    return true;
  }
}

/// 同一份检测结果供设置、播放器和实际修复使用。检测文件在各模型间共享。
enum ModelComponent {
  weights('识别模型'),
  decoder('解码器'),
  tokens('词表'),
  vad('语音活动检测');

  const ModelComponent(this.label);
  final String label;
}

class ModelInspection {
  const ModelInspection({
    required this.paths,
    required this.missing,
    required this.damaged,
    required this.bytes,
  });

  final ModelPaths paths;
  final Set<ModelComponent> missing;
  final Set<ModelComponent> damaged;
  final int bytes;

  bool get ready => missing.isEmpty && damaged.isEmpty;
  bool needs(ModelComponent part) =>
      missing.contains(part) || damaged.contains(part);
  bool get needsArchive =>
      needs(ModelComponent.weights) ||
      needs(ModelComponent.tokens) ||
      needs(ModelComponent.decoder);
  bool get uninstalled => paths.files.keys
      .where((part) => part != ModelComponent.vad)
      .every(missing.contains);
  bool get repair => !ready && !uninstalled;
  String get status => ready
      ? '已就绪'
      : uninstalled
      ? '未安装'
      : damaged.isNotEmpty
      ? '文件损坏'
      : '缺少组件';
  String get detail {
    String names(Iterable<ModelComponent> parts) =>
        parts.map((part) => part.label).join('、');
    return [
      if (!uninstalled && missing.isNotEmpty) '缺少${names(missing)}',
      if (!uninstalled && damaged.isNotEmpty) '${names(damaged)}校验失败',
    ].join('，');
  }

  /// 仅词表或解码器缺失时也需要获取整包，但只替换缺失或损坏的文件。
  String get downloadLabel => needsArchive
      ? paths.option.sizeLabel
      : needs(ModelComponent.vad)
      ? '约 629 KB'
      : '0 B';
  int get requiredBytes =>
      (needsArchive ? paths.option.downloadMB * 3 * 1024 * 1024 : 0) +
      (needs(ModelComponent.vad) ? kVadDownloadBytes : 0);
}

const int kVadDownloadBytes = 643854;

/// 模型管理器：解析路径、检查就绪、按需下载。
class ModelManager {
  ModelManager({
    this.baseUrls = kModelBaseUrls,
    String? root,
    this.availableBytes,
  }) : _cachedRoot = root;

  final Future<int?> Function(String path)? availableBytes;
  final _checked =
      <String, ({int size, DateTime modified, DateTime changed, bool ok})>{};

  final List<String> baseUrls;

  String? _cachedRoot;

  /// 模型根目录，首次调用时解析并缓存。
  ///
  /// 构造时传了 `root` 就直接用它（测试与「设置页指定模型目录」都靠这个），
  /// 否则取应用私有目录下的 `models`。桌面端集成测试可用
  /// `VSASR_MODEL_DIR` 指向 CI 准备好的外部模型目录，避免把模型复制进应用沙盒。
  Future<String> resolveRoot() async {
    final String? cached = _cachedRoot;
    if (cached != null) return cached;
    final Directory support = await getApplicationSupportDirectory();
    final String? environmentRoot = Platform.environment['VSASR_MODEL_DIR']
        ?.trim();
    final String root = environmentRoot == null || environmentRoot.isEmpty
        ? p.join(support.path, 'models')
        : environmentRoot;
    _cachedRoot = root;
    return root;
  }

  /// 推导模型文件应在的路径，不检查是否存在。
  ///
  /// [option] 为空时用 SenseVoice，保持既有调用方（与测试）不变。
  Future<ModelPaths> resolvePaths({AsrModelOption? option}) async {
    final AsrModelOption model = option ?? kAsrModelOptions.first;
    final String root = await resolveRoot();
    final String asrDir = p.join(root, model.directoryName);
    final String? prefix = model.whisperPrefix;
    return ModelPaths(
      root: root,
      option: model,
      asrModel: model.isWhisper && prefix != null
          ? p.join(asrDir, '$prefix-encoder.onnx')
          : p.join(asrDir, 'model.int8.onnx'),
      tokens: model.isWhisper && prefix != null
          ? p.join(asrDir, '$prefix-tokens.txt')
          : p.join(asrDir, 'tokens.txt'),
      whisperDecoder: model.isWhisper && prefix != null
          ? p.join(asrDir, '$prefix-decoder.onnx')
          : null,
      vadModel: p.join(root, kVadModelName),
    );
  }

  /// 快速扫描不读取大文件，完整校验也记住损坏结果，直到对应文件发生变化。
  final _inspections = <String, ModelInspection>{};

  ModelInspection? inspectionFor(AsrModelOption option) =>
      _inspections[option.id];

  Future<bool> isReady({AsrModelOption? option}) async =>
      (await inspect(option: option)).ready;

  Future<ModelInspection> inspect({
    AsrModelOption? option,
    bool verify = false,
  }) async {
    final paths = await resolvePaths(option: option);
    final missing = <ModelComponent>{};
    final damaged = <ModelComponent>{};
    int bytes = 0;
    for (final entry in paths.files.entries) {
      final path = entry.value;
      // 只同步读取本地文件的元数据，耗时的内容校验交给后台线程或独立 isolate。
      final stat = FileStat.statSync(path);
      if (stat.type != FileSystemEntityType.file) {
        missing.add(entry.key);
        _checked.remove(path);
        continue;
      }
      if (entry.key != ModelComponent.vad || bytes > 0) bytes += stat.size;
      final last = _checked[path];
      final unchanged =
          last != null &&
          last.size == stat.size &&
          last.modified == stat.modified &&
          last.changed == stat.changed;
      if (verify || (!unchanged && last?.ok == false)) {
        bool ok = true;
        try {
          await _verifyComponent(paths.option, entry.key, path);
        } on StateError {
          ok = false;
        }
        _checked[path] = (
          size: stat.size,
          modified: stat.modified,
          changed: stat.changed,
          ok: ok,
        );
        if (!ok) damaged.add(entry.key);
      } else if (stat.size == 0 || (unchanged && !last.ok)) {
        damaged.add(entry.key);
      }
    }
    final result = ModelInspection(
      paths: paths,
      missing: missing,
      damaged: damaged,
      bytes: bytes,
    );
    _inspections[paths.option.id] = result;
    return result;
  }

  /// SenseVoice 和共享 VAD 有固定摘要。Whisper 暂无官方摘要，先检查文件非空。
  Future<void> verifyIntegrity(ModelPaths paths) async {
    for (final entry in paths.files.entries) {
      await _verifyComponent(paths.option, entry.key, entry.value);
    }
  }

  Future<void> _verifyComponent(
    AsrModelOption option,
    ModelComponent part,
    String path,
  ) => switch (part) {
    ModelComponent.vad => _verifyFile(path, kVadModelSha256),
    ModelComponent.weights when !option.isWhisper => _verifyFile(
      path,
      kAsrModelSha256,
    ),
    ModelComponent.tokens when !option.isWhisper => _verifyFile(
      path,
      kTokensSha256,
    ),
    _ => _verifyNonEmpty(path),
  };

  /// 已占用的磁盘空间（字节），用于设置页展示。
  Future<int> usedBytes({AsrModelOption? option}) async {
    final root = await resolveRoot();
    final dir = Directory(
      option == null ? root : p.join(root, option.directoryName),
    );
    if (!dir.existsSync()) return 0;
    int total = 0;
    await for (final FileSystemEntity entity in dir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  /// 删除本地模型，供设置页「清理模型」使用。
  Future<void> deleteAll() async {
    final Directory dir = Directory(await resolveRoot());
    if (dir.existsSync()) await dir.delete(recursive: true);
  }

  /// 只删掉某个模型的目录（VAD 保留，两个家族共用）。
  Future<void> deleteModel(AsrModelOption option) async {
    final String root = await resolveRoot();
    final Directory dir = Directory(p.join(root, option.directoryName));
    if (dir.existsSync()) await dir.delete(recursive: true);
    final File archive = File(p.join(root, '_archives', option.archiveName));
    if (archive.existsSync()) await archive.delete();
  }

  /// 依次尝试各下载源，任一成功即返回；全部失败则抛出最后一个错误。
  Future<void> _downloadWithFallback(
    String fileName,
    File dest,
    ModelProgress? progress, {
    required int minBytes,
  }) async {
    Object? lastError;
    for (int i = 0; i < baseUrls.length; i++) {
      final String url = '${baseUrls[i]}/$fileName';
      try {
        await _download(
          url,
          dest,
          fileName,
          i + 1,
          baseUrls.length,
          progress,
          minBytes,
        );
        return;
      } catch (error) {
        lastError = error;
        progress?.call('源 ${i + 1} 失败，换下一个镜像…', 0, 0);
      }
    }
    throw Exception('$fileName 下载失败（已尝试 ${baseUrls.length} 个源）：$lastError');
  }

  Future<void> _download(
    String url,
    File dest,
    String label,
    int sourceIndex,
    int sourceCount,
    ModelProgress? progress,
    int minBytes,
  ) async {
    await dest.parent.create(recursive: true);
    final File tmp = File('${dest.path}.part');
    if (tmp.existsSync()) await tmp.delete();

    final http.Client client = http.Client();
    try {
      final http.StreamedResponse response = await client
          .send(http.Request('GET', Uri.parse(url)))
          .timeout(kModelDownloadTimeout);
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }
      final int total = response.contentLength ?? 0;
      int done = 0;
      final IOSink sink = tmp.openWrite();
      final String stage = '下载 $label（源 $sourceIndex/$sourceCount）';
      try {
        await response.stream.timeout(kModelDownloadTimeout).forEach((
          List<int> chunk,
        ) {
          sink.add(chunk);
          done += chunk.length;
          progress?.call(stage, done, total);
        });
      } finally {
        await sink.close();
      }
      // 连接中途断开时 stream 会正常结束而不报错，必须比对长度，
      // 否则截断的文件会被当成有效缓存，之后永远不再重新下载。
      if (total > 0 && done != total) {
        throw Exception('$label 下载不完整：收到 $done 字节，应为 $total 字节');
      }
      // 镜像走 chunked 编码时没有 Content-Length，上面那条校验形同虚设，
      // 退回保守下限。VAD 模型尤其要紧：它没有解压环节兜底，
      // 一旦半截文件被装成缓存，之后每次运行都加载失败。
      if (total <= 0 && minBytes > 0 && done < minBytes) {
        throw Exception(
          '$label 下载不完整：只收到 $done 字节（服务端未给出总长度，至少应有 $minBytes 字节）',
        );
      }
      if (label == kVadModelName) await _verifyFile(tmp.path, kVadModelSha256);
      await tmp.rename(dest.path);
    } catch (_) {
      if (tmp.existsSync()) await tmp.delete();
      rethrow;
    } finally {
      client.close();
    }
  }

  /// 确保模型就绪并返回路径；缺失时按需下载。
  ///
  /// [allowDownload] 为 false 时缺模型直接抛错，用于「离线部署」场景。
  /// [option] 为空时用 SenseVoice，保持既有调用方不变。
  Future<ModelPaths> ensure({
    bool allowDownload = true,
    ModelProgress? progress,
    AsrModelOption? option,
  }) async {
    final scan = await inspect(option: option, verify: true);
    final paths = scan.paths;
    if (scan.ready) return paths;
    if (!allowDownload) {
      if (scan.damaged.isNotEmpty) {
        throw StateError('模型完整性校验失败：${scan.detail}');
      }
      throw StateError('模型不完整且已禁止下载。请把模型放到 ${paths.root}');
    }

    final root = await Directory(paths.root).create(recursive: true);
    final free = await (availableBytes ?? _diskSpace)(paths.root);
    if (free != null && free < scan.requiredBytes) {
      final mb = (scan.requiredBytes / (1024 * 1024)).ceil();
      throw FileSystemException('磁盘空间不足，准备模型预计需预留 $mb MB');
    }
    if (scan.needsArchive) {
      await _repairFromArchive(root, scan, progress);
    }
    if (scan.needs(ModelComponent.vad)) {
      await _downloadWithFallback(
        kVadModelName,
        File(paths.vadModel),
        progress,
        minBytes: kVadModelMinBytes,
      );
      _checked.remove(paths.vadModel);
    }
    // 已有文件在扫描时校验，新文件在替换前校验。
    if (!(await inspect(option: option)).ready) {
      throw StateError('模型准备失败，请检查 ${paths.root} 的内容与磁盘空间');
    }
    progress?.call('模型就绪', 1, 1);
    return paths;
  }

  Future<void> _repairFromArchive(
    Directory root,
    ModelInspection scan,
    ModelProgress? progress,
  ) async {
    final paths = scan.paths;
    final model = paths.option;
    final archive = File(p.join(paths.root, '_archives', model.archiveName));
    if (!archive.existsSync()) {
      await _downloadWithFallback(
        model.archiveName,
        archive,
        progress,
        minBytes: model.minArchiveBytes,
      );
    }
    progress?.call('解压并校验识别模型…', 0, 0);
    // 在同一卷的临时目录校验全部待修复文件，失败时不动原有模型和共享 VAD。
    final staging = await root.createTemp('.repair-');
    try {
      final archivePath = archive.path;
      final target = staging.path;
      await Isolate.run<void>(() => extractFileToDisk(archivePath, target));
      final replacements = <String, File>{};
      for (final entry in paths.files.entries) {
        if (entry.key == ModelComponent.vad || !scan.needs(entry.key)) continue;
        final file = File(
          p.join(target, model.directoryName, p.basename(entry.value)),
        );
        await _verifyComponent(model, entry.key, file.path);
        replacements[entry.value] = file;
      }
      for (final item in replacements.entries) {
        await File(item.key).parent.create(recursive: true);
        await item.value.rename(item.key);
        _checked.remove(item.key);
      }
    } on FileSystemException {
      rethrow;
    } on StateError catch (error) {
      throw Exception('模型完整性校验失败：$error');
    } catch (error) {
      throw Exception('解压识别模型失败：$error');
    } finally {
      await staging.delete(recursive: true);
      if (archive.existsSync()) await archive.delete();
      if (archive.parent.existsSync() && archive.parent.listSync().isEmpty) {
        await archive.parent.delete();
      }
    }
  }
}

/// 磁盘预检不可用时仍由实际文件写入错误兜底。
Future<int?> _diskSpace(String path) async {
  if (!Platform.isMacOS && !Platform.isLinux) return null;
  try {
    final result = await Process.run('/bin/df', ['-kP', path]);
    if (result.exitCode != 0) return null;
    final cols = result.stdout
        .toString()
        .trim()
        .split('\n')
        .last
        .split(RegExp(r'\s+'));
    final kb = cols.length > 3 ? int.tryParse(cols[3]) : null;
    return kb == null ? null : kb * 1024;
  } on ProcessException {
    return null;
  }
}

/// whisper 没有官方摘要，只能确认文件存在且非空。
Future<void> _verifyNonEmpty(String path) async {
  final File file = File(path);
  if (!await file.exists()) {
    throw StateError('缺少模型文件：$path');
  }
  if (await file.length() <= 0) {
    throw StateError('模型文件为空：$path');
  }
}

Future<void> _verifyFile(String path, String expected) async {
  final File file = File(path);
  if (!await file.exists()) {
    throw StateError('缺少模型文件：$path');
  }
  String? actual;
  if (Platform.isMacOS && await file.length() >= 1024 * 1024) {
    try {
      actual = await const MethodChannel('vsasr/model_integrity')
          .invokeMethod<String>('sha256', path);
    } on Object {
      // 旧版宿主或独立 isolate 没有此通道时，仍逐字节执行原来的完整校验。
    }
  }
  actual ??= await Isolate.run(
    () async =>
        (await crypto.sha256.bind(File(path).openRead()).first).toString(),
  );
  if (actual != expected) {
    throw StateError('模型文件校验失败：$path');
  }
}
