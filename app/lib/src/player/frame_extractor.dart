/// 时间线缩略图帧的抽取与磁盘缓存。
///
/// Vimpo 用 AVFoundation 的 `AVAssetImageGenerator` 异步抽帧，再用
/// `CGImageDestination` 写成 JPEG 落盘到条目目录（见 `P0_TIMELINE_DESIGN.md`）。
/// Flutter 侧没有 AVFoundation，改用 ffmpeg 等价实现：按等间隔抽 N 帧，
/// 存进条目目录的 `frames/`，并在 `meta.json` 里记下抽帧参数用于缓存复用。
///
/// 抽帧参数（间隔、张数）与命令构造都是纯函数，便于不装 ffmpeg 也能测。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// `meta.json` 的结构版本。格式变更时递增，旧缓存会被判为失效。
const int kFrameCacheVersion = 1;

/// 条目目录下的缩略图帧子目录名。
const String kFramesDirectoryName = 'frames';

/// 帧目录里的元数据文件名。
const String kFrameMetaFileName = 'meta.json';

/// 默认抽帧张数。对标 Vimpo 时间线一屏可见的帧数量级。
const int kDefaultFrameCount = 16;

/// 抽帧张数上限，防止长视频或极端缩放把磁盘撑爆。
const int kMaxFrameCount = 64;

/// 单帧默认宽度（像素）。高度按源视频比例自适应。
const int kDefaultFrameWidth = 160;

/// 第 [index] 帧的文件名，形如 `f000.jpg`。
String frameFileName(int index) =>
    'f${index.toString().padLeft(3, '0')}.jpg';

/// 等间隔抽帧的时间间隔（秒）。
///
/// 时长未知（<= 0）时退化为 1 秒，避免出现 0 间隔让 ffmpeg 的 fps 过滤器失效。
double frameIntervalSeconds(Duration duration, int frameCount) {
  final double total = duration.inMicroseconds / Duration.microsecondsPerSecond;
  if (total <= 0) return 1;
  final int count = frameCount.clamp(1, kMaxFrameCount);
  final double interval = total / count;
  return interval <= 0 ? 1 : interval;
}

/// 按可见宽度推算该抽多少帧。
///
/// [viewportWidth] 为时间线可视宽度，[frameWidth] 为单帧渲染宽度；
/// 结果裁剪到 1..[max]，避免出现 0 帧。
int targetFrameCount({
  required double viewportWidth,
  required double frameWidth,
  int max = kMaxFrameCount,
}) {
  if (viewportWidth <= 0 || frameWidth <= 0) return kDefaultFrameCount.clamp(1, max);
  final int ceiling = max < 1 ? 1 : max;
  final int wanted = (viewportWidth / frameWidth).ceil();
  return wanted.clamp(1, ceiling);
}

/// 构造 ffmpeg 抽帧参数。
///
/// `fps=1/<interval>` 做等间隔采样，`scale=<width>:-2` 限制宽度并保证高度为偶数，
/// `-frames:v` 限制总张数，`-q:v` 控制 JPEG 质量。
///
/// `-start_number 0` 是必须的：image2 输出默认从 1 开始编号，不加的话文件名会
/// 与 [frameFileName] 的 0 基索引错开一位。
List<String> buildFrameExtractionArgs({
  required String videoPath,
  required String outputPattern,
  required double intervalSeconds,
  required int frameCount,
  required int width,
}) {
  final double interval = intervalSeconds <= 0 ? 1 : intervalSeconds;
  final int count = frameCount.clamp(1, kMaxFrameCount);
  final int targetWidth = width < 16 ? 16 : width;
  return <String>[
    '-i',
    videoPath,
    '-vf',
    'fps=1/${interval.toStringAsFixed(3)},scale=$targetWidth:-2',
    '-frames:v',
    '$count',
    '-q:v',
    '4',
    '-start_number',
    '0',
    '-y',
    outputPattern,
  ];
}

/// 源文件指纹：大小 + 修改时间。用于判断帧缓存是否仍对应同一个文件。
Future<String> sourceFingerprintOf(String videoPath) async {
  try {
    final FileStat stat = await File(videoPath).stat();
    if (stat.type == FileSystemEntityType.notFound) return '';
    return '${stat.size}-${stat.modified.millisecondsSinceEpoch}';
  } on Object {
    return '';
  }
}

/// 一组已落盘的缩略图帧的描述（对应 `frames/meta.json`）。
class FrameSetMeta {
  const FrameSetMeta({
    required this.frameCount,
    required this.intervalSeconds,
    required this.width,
    required this.sourceFingerprint,
    required this.generatedAt,
    this.height,
    this.version = kFrameCacheVersion,
  });

  /// 实际落盘的帧数。可能少于请求值（片尾余量不足）。
  final int frameCount;

  /// 相邻两帧的时间间隔（秒）。
  final double intervalSeconds;

  /// 单帧宽度（像素）。
  final int width;

  /// 单帧高度（像素）。未知时为 null，由渲染侧按图片本身比例决定。
  final int? height;

  /// 抽帧时的源文件指纹。
  final String sourceFingerprint;

  /// 生成时间（UTC）。
  final DateTime generatedAt;

  /// 结构版本。与 [kFrameCacheVersion] 不一致时视为失效。
  final int version;

  /// 按顺序排列的帧文件名。
  List<String> get fileNames => List<String>.generate(
        frameCount < 0 ? 0 : frameCount,
        frameFileName,
        growable: false,
      );

  /// 缓存是否还能用：版本、源文件、张数、宽度都要对得上；
  /// 传了 [intervalSeconds] 时抽帧间隔也要一致——按未知时长（0）抽出来的缓存
  /// 间隔退化成 1 秒、只覆盖片头，知道真实时长后必须重抽。
  bool isUsableFor({
    required String fingerprint,
    required int frameCount,
    required int width,
    double? intervalSeconds,
  }) {
    if (version != kFrameCacheVersion) return false;
    if (fingerprint.isEmpty || fingerprint != sourceFingerprint) return false;
    if (frameCount != this.frameCount) return false;
    if (width != this.width) return false;
    if (intervalSeconds != null &&
        (intervalSeconds - this.intervalSeconds).abs() > 0.001) {
      return false;
    }
    return true;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'version': version,
        'frameCount': frameCount,
        'intervalSeconds': intervalSeconds,
        'width': width,
        'height': height,
        'sourceFingerprint': sourceFingerprint,
        'generatedAt': generatedAt.toUtc().toIso8601String(),
      };

  /// 解析失败（缺字段、类型不对、版本不符）返回 null，不抛异常。
  static FrameSetMeta? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Map<Object?, Object?> map = raw;
    final Object? count = map['frameCount'];
    final Object? width = map['width'];
    final Object? fingerprint = map['sourceFingerprint'];
    if (count is! int || width is! int || fingerprint is! String) return null;
    final Object? interval = map['intervalSeconds'];
    final double intervalSeconds = interval is num ? interval.toDouble() : 1;
    final Object? version = map['version'];
    if (version is int && version != kFrameCacheVersion) return null;
    final Object? stamp = map['generatedAt'];
    final DateTime generatedAt = stamp is String
        ? DateTime.tryParse(stamp) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
        : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return FrameSetMeta(
      frameCount: count < 0 ? 0 : count,
      intervalSeconds: intervalSeconds,
      width: width,
      height: map['height'] is int ? map['height'] as int : null,
      sourceFingerprint: fingerprint,
      generatedAt: generatedAt,
    );
  }
}

/// 读取条目目录里的帧元数据，不存在或损坏时返回 null。
Future<FrameSetMeta?> readFrameMeta(String outputDirectory) async {
  final File file = File(p.join(outputDirectory, kFramesDirectoryName, kFrameMetaFileName));
  try {
    if (!await file.exists()) return null;
    final String text = await file.readAsString();
    return FrameSetMeta.fromJson(jsonDecode(text));
  } on Object {
    return null;
  }
}

/// 写入帧元数据（先写临时文件再改名，避免半截 JSON）。
Future<void> writeFrameMeta(String outputDirectory, FrameSetMeta meta) async {
  final Directory dir = Directory(p.join(outputDirectory, kFramesDirectoryName));
  await dir.create(recursive: true);
  final File target = File(p.join(dir.path, kFrameMetaFileName));
  final File temp = File('${target.path}.tmp');
  await temp.writeAsString(jsonEncode(meta.toJson()));
  await temp.rename(target.path);
}

/// 判定已有帧缓存能否直接复用：元数据对得上，且每一帧文件都真的在磁盘上。
///
/// 返回 null 表示需要重新抽帧（源文件换了、参数变了、或缓存被清过）。
Future<FrameSetMeta?> usableCachedFrames({
  required String outputDirectory,
  required String videoPath,
  required int frameCount,
  required int width,
  double? intervalSeconds,
}) async {
  final FrameSetMeta? meta = await readFrameMeta(outputDirectory);
  if (meta == null) return null;
  final String fingerprint = await sourceFingerprintOf(videoPath);
  if (!meta.isUsableFor(
    fingerprint: fingerprint,
    frameCount: frameCount,
    width: width,
    intervalSeconds: intervalSeconds,
  )) {
    return null;
  }
  final Directory dir = Directory(p.join(outputDirectory, kFramesDirectoryName));
  for (final String name in meta.fileNames) {
    if (!await File(p.join(dir.path, name)).exists()) return null;
  }
  return meta;
}

/// 取一帧集合的策略：先看磁盘缓存，未命中才真正抽帧。
///
/// 单独抽出来是为了让界面层可以注入替身——widget 测试跑在 FakeAsync 里，
/// 真实磁盘 IO 永远推不动，把 IO 关进这个接口后面就能干净地分开测。
abstract interface class FrameLoader {
  Future<FrameSetMeta?> load({
    required String itemDirectory,
    required String videoPath,
    required Duration duration,
  });
}

/// 默认实现：缓存优先，未命中再调 [FrameExtractor]。
class TimelineFrameLoader implements FrameLoader {
  const TimelineFrameLoader({
    this.extractor,
    this.frameCount = kDefaultFrameCount,
    this.width = kDefaultFrameWidth,
  });

  final FrameExtractor? extractor;
  final int frameCount;
  final int width;

  @override
  Future<FrameSetMeta?> load({
    required String itemDirectory,
    required String videoPath,
    required Duration duration,
  }) async {
    // 时长未知时抽不出有意义的等间隔帧（会退化成只覆盖片头的 1 秒间隔），
    // 也不能落缓存，否则这份错的帧集会被一直复用；等页面拿到时长再来。
    if (duration <= Duration.zero) return null;
    final double interval = frameIntervalSeconds(duration, frameCount);
    final FrameSetMeta? cached = await usableCachedFrames(
      outputDirectory: itemDirectory,
      videoPath: videoPath,
      frameCount: frameCount,
      width: width,
      intervalSeconds: interval,
    );
    if (cached != null) return cached;
    final FrameExtractor? source = extractor;
    if (source == null) return null;
    return source.extractFrames(
      videoPath: videoPath,
      outputDirectory: itemDirectory,
      duration: duration,
      frameCount: frameCount,
      width: width,
    );
  }
}

/// 抽帧进程抽象。测试注入替身，生产跑真实 ffmpeg。
abstract interface class FrameProcessRunner {
  /// 返回进程退出码；无法启动时返回 null。
  Future<int?> run(String executable, List<String> arguments);
}

/// 真实进程实现。
class SystemFrameProcessRunner implements FrameProcessRunner {
  const SystemFrameProcessRunner();

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    try {
      final ProcessResult result = await Process.run(executable, arguments);
      return result.exitCode;
    } on Object {
      return null;
    }
  }
}

/// 缩略图帧抽取器。
abstract interface class FrameExtractor {
  /// 抽帧并写入 [outputDirectory]/`frames/`，成功返回描述，失败返回 null。
  Future<FrameSetMeta?> extractFrames({
    required String videoPath,
    required String outputDirectory,
    required Duration duration,
    int frameCount,
    int width,
  });
}

/// 常见安装位置。打包后的 macOS 应用由 Finder 启动时 PATH 只有
/// `/usr/bin:/bin:/usr/sbin:/sbin`，Homebrew 的 `/opt/homebrew/bin` 不在里面，
/// 不主动查这些位置，抽帧会一直「命令找不到」而静默失败。
const List<String> kCommonFfmpegPaths = <String>[
  '/opt/homebrew/bin/ffmpeg',
  '/usr/local/bin/ffmpeg',
  '/opt/local/bin/ffmpeg',
  '/usr/bin/ffmpeg',
];

/// 解析 ffmpeg 可执行文件：显式路径 → 环境变量 → 常见安装位置 → PATH 里的 `ffmpeg`。
///
/// [exists] 判断候选路径是否真实存在；测试注入替身，不必真的装 ffmpeg。
String resolveFfmpegExecutable({
  String? explicit,
  String? environment,
  required bool Function(String path) exists,
}) {
  if (explicit != null && explicit.isNotEmpty) return explicit;
  if (environment != null && environment.isNotEmpty) return environment;
  for (final String candidate in kCommonFfmpegPaths) {
    if (exists(candidate)) return candidate;
  }
  return 'ffmpeg';
}

/// 用本机 ffmpeg 抽帧。
class FfmpegFrameExtractor implements FrameExtractor {
  const FfmpegFrameExtractor({
    this.ffmpegPath,
    this.runner = const SystemFrameProcessRunner(),
  });

  /// 显式指定 ffmpeg 路径；为空时依次用环境变量 `VSASR_FFMPEG_PATH` 与 `ffmpeg`。
  final String? ffmpegPath;

  final FrameProcessRunner runner;

  @override
  Future<FrameSetMeta?> extractFrames({
    required String videoPath,
    required String outputDirectory,
    required Duration duration,
    int frameCount = kDefaultFrameCount,
    int width = kDefaultFrameWidth,
  }) async {
    final int count = frameCount.clamp(1, kMaxFrameCount);
    final int targetWidth = width < 16 ? 16 : width;
    final String fingerprint = await sourceFingerprintOf(videoPath);
    if (fingerprint.isEmpty) return null;

    final Directory framesDir =
        Directory(p.join(outputDirectory, kFramesDirectoryName));
    try {
      await framesDir.create(recursive: true);
    } on Object {
      return null;
    }

    final double interval = frameIntervalSeconds(duration, count);
    final String pattern = p.join(framesDir.path, frameFileName(0).replaceAll('000', '%03d'));
    final int? exitCode = await runner.run(
      _executable,
      buildFrameExtractionArgs(
        videoPath: videoPath,
        outputPattern: pattern,
        intervalSeconds: interval,
        frameCount: count,
        width: targetWidth,
      ),
    );
    if (exitCode != 0) return null;

    final int produced = await _countExistingFrames(framesDir, count);
    if (produced == 0) return null;

    final FrameSetMeta meta = FrameSetMeta(
      frameCount: produced,
      intervalSeconds: interval,
      width: targetWidth,
      sourceFingerprint: fingerprint,
      generatedAt: DateTime.now().toUtc(),
    );
    await writeFrameMeta(outputDirectory, meta);
    return meta;
  }

  String get _executable => resolveFfmpegExecutable(
        explicit: ffmpegPath,
        environment: Platform.environment['VSASR_FFMPEG_PATH'],
        exists: (String path) => File(path).existsSync(),
      );

  /// ffmpeg 在片尾余量不足时可能少输出几帧，以实际存在的文件数为准。
  Future<int> _countExistingFrames(Directory dir, int requested) async {
    int found = 0;
    for (int i = 0; i < requested; i++) {
      if (await File(p.join(dir.path, frameFileName(i))).exists()) {
        found++;
      } else {
        break;
      }
    }
    return found;
  }
}

/// 不抽帧的占位实现。移动端与测试用。
class NoopFrameExtractor implements FrameExtractor {
  const NoopFrameExtractor({this.result});

  /// 测试里可直接指定返回值。
  final FrameSetMeta? result;

  @override
  Future<FrameSetMeta?> extractFrames({
    required String videoPath,
    required String outputDirectory,
    required Duration duration,
    int frameCount = kDefaultFrameCount,
    int width = kDefaultFrameWidth,
  }) async {
    final FrameSetMeta? meta = result;
    if (meta == null) return null;
    await writeFrameMeta(outputDirectory, meta);
    return meta;
  }
}
