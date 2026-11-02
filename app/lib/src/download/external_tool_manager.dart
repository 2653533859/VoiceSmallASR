/// 外部可执行工具的解析与部署。
///
/// yt-dlp 优先用已有的一份（配置路径 → 已部署 → PATH → Homebrew 常见位置），
/// 都没有时才按平台从 GitHub Release 下载一份到应用支持目录的 `bin/`，
/// 与 Vimpo 把工具放在自己文件夹里的做法一致，不改动系统环境。
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:vsasr_app/src/download/download_models.dart';

/// 下载进度回调。[total] 为 0 表示服务端没给长度。
typedef ToolDownloadProgress = void Function(int done, int total);

/// yt-dlp 下载源：GitHub 直连 + 两个公共镜像，顺序与模型下载保持同构。
const List<String> kYtDlpBaseUrls = <String>[
  'https://github.com/yt-dlp/yt-dlp/releases/latest/download',
  'https://ghfast.top/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
  'https://gh-proxy.com/https://github.com/yt-dlp/yt-dlp/releases/latest/download',
];

/// 桌面端 Homebrew / 常见安装位置，作为 PATH 之外的兜底。
const List<String> kHomebrewBinDirectories = <String>[
  '/opt/homebrew/bin',
  '/usr/local/bin',
  '/opt/local/bin',
];

/// 探测可执行文件版本的抽象。测试注入替身，生产跑真实进程。
abstract interface class ToolProcessRunner {
  /// 运行 `<path> <arguments>` 并返回输出首行；无法执行或退出码非 0 时返回 null。
  ///
  /// [arguments] 默认 `--version`；ffmpeg 一族要传 `-version`
  /// （见 [ExternalTool.versionArguments]），否则永远探测不到。
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  });
}

/// 真实进程实现。
class SystemToolProcessRunner implements ToolProcessRunner {
  const SystemToolProcessRunner();

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async {
    try {
      final ProcessResult result = await Process.run(path, arguments);
      if (result.exitCode != 0) return null;
      final Object? stdout = result.stdout;
      final String text = stdout is String
          ? stdout
          : utf8.decode(
              (stdout as List<int>?) ?? const <int>[],
              allowMalformed: true,
            );
      final String first = text.trim().split('\n').first.trim();
      return first.isEmpty ? null : first;
    } on Object {
      return null;
    }
  }
}

/// 工具部署失败。
class ToolDeployException implements Exception {
  const ToolDeployException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ExternalToolManager {
  ExternalToolManager({
    this.baseUrls = kYtDlpBaseUrls,
    this.runner = const SystemToolProcessRunner(),
    this.configuredPaths,
    this._toolsDirectory,
    this._client,
  });

  final List<String> baseUrls;
  final ToolProcessRunner runner;

  /// 用户在设置页「组件」里指定的路径，优先级最高（高于环境变量）。
  final Map<ExternalTool, String>? configuredPaths;
  /// 测试注入的工具目录；为空时用应用支持目录下的 `bin`。
  final Directory? _toolsDirectory;
  final http.Client? _client;

  Directory? _resolvedToolsDirectory;

  /// 工具目录：应用支持目录下的 `bin`。
  Future<Directory> toolsDirectory() async {
    final Directory? injected = _toolsDirectory;
    if (injected != null) return injected;
    final Directory? cached = _resolvedToolsDirectory;
    if (cached != null) return cached;
    final Directory support = await getApplicationSupportDirectory();
    final Directory directory = Directory(p.join(support.path, 'bin'));
    await directory.create(recursive: true);
    _resolvedToolsDirectory = directory;
    return directory;
  }

  /// 解析一个工具：自定义路径 → 环境变量 → 已部署 → PATH → 常见安装位置。
  Future<ToolResolution> resolve(ExternalTool tool) async {
    final String? configured = configuredPaths?[tool];
    if (configured != null && configured.isNotEmpty) {
      final String? version = await _versionOf(configured, tool);
      if (version != null) {
        return ToolResolution(
          tool: tool,
          path: configured,
          version: version,
          source: '自定义',
        );
      }
    }

    final String? fromEnvironment =
        Platform.environment[tool.pathEnvironmentVariable];
    if (fromEnvironment != null && fromEnvironment.isNotEmpty) {
      final String? version = await _versionOf(fromEnvironment, tool);
      if (version != null) {
        return ToolResolution(
          tool: tool,
          path: fromEnvironment,
          version: version,
          source: '配置',
        );
      }
    }

    final Directory directory = await toolsDirectory();
    final String deployed = p.join(directory.path, _deployedFileName(tool));
    if (await File(deployed).exists()) {
      final String? version = await _versionOf(deployed, tool);
      if (version != null) {
        return ToolResolution(
          tool: tool,
          path: deployed,
          version: version,
          source: '已部署',
        );
      }
    }

    final String? fromPath = await _versionOf(tool.commandName, tool);
    if (fromPath != null) {
      return ToolResolution(
        tool: tool,
        path: tool.commandName,
        version: fromPath,
        source: 'PATH',
      );
    }

    for (final String bin in kHomebrewBinDirectories) {
      final String candidate = p.join(bin, tool.commandName);
      if (!await File(candidate).exists()) continue;
      final String? version = await _versionOf(candidate, tool);
      if (version != null) {
        return ToolResolution(
          tool: tool,
          path: candidate,
          version: version,
          source: 'Homebrew',
        );
      }
    }

    return ToolResolution.missing(tool, message: _missingMessage(tool));
  }

  /// 确保 yt-dlp 可用：已有就直接返回，没有就下载一份。
  Future<ToolResolution> ensureYtDlp({
    ToolDownloadProgress? onProgress,
    bool allowDownload = true,
  }) async {
    final ToolResolution existing = await resolve(ExternalTool.ytDlp);
    if (existing.available) return existing;
    if (!allowDownload) {
      return ToolResolution.missing(
        ExternalTool.ytDlp,
        message: '未找到 yt-dlp，且当前设置为不自动下载',
      );
    }
    return deployYtDlp(onProgress: onProgress);
  }

  /// 下载并部署 yt-dlp。成功返回可用解析，失败返回带中文原因的 missing。
  Future<ToolResolution> deployYtDlp({ToolDownloadProgress? onProgress}) async {
    final String asset = _releaseAssetName();
    if (asset.isEmpty) {
      return ToolResolution.missing(
        ExternalTool.ytDlp,
        message: '当前平台不支持自动部署 yt-dlp，请手动安装后配置路径',
      );
    }
    final Directory directory = await toolsDirectory();
    final String target = p.join(directory.path, _deployedFileName(ExternalTool.ytDlp));
    final File temporary = File('$target.download');

    String lastError = '所有下载源都失败了';
    for (final String base in baseUrls) {
      final Uri uri = Uri.parse('$base/$asset');
      try {
        await temporary.parent.create(recursive: true);
        await _downloadToFile(uri, temporary, onProgress);
        if (!await _looksLikeExecutable(temporary)) {
          lastError = '下载内容不是有效的 yt-dlp（可能是镜像返回了网页）';
          await _deleteQuietly(temporary);
          continue;
        }
        await temporary.rename(target);
        await _makeExecutable(target);
        final String? version = await _versionOf(target, ExternalTool.ytDlp);
        if (version == null) {
          lastError = '下载的 yt-dlp 无法运行，可能未通过系统安全策略（macOS 需在「隐私与安全性」中允许）';
          await _deleteQuietly(File(target));
          continue;
        }
        return ToolResolution(
          tool: ExternalTool.ytDlp,
          path: target,
          version: version,
          source: '已部署',
        );
      } on Object catch (error) {
        lastError = _describeError(error);
        await _deleteQuietly(temporary);
      }
    }
    return ToolResolution.missing(ExternalTool.ytDlp, message: lastError);
  }

  /// 已部署文件的路径（不管是否已经存在）。
  Future<String> deployedPath(ExternalTool tool) async {
    final Directory directory = await toolsDirectory();
    return p.join(directory.path, _deployedFileName(tool));
  }

  Future<void> _downloadToFile(
    Uri uri,
    File target,
    ToolDownloadProgress? onProgress,
  ) async {
    final http.Client client = _client ?? http.Client();
    final bool ownsClient = _client == null;
    try {
      final http.Request request = http.Request('GET', uri);
      final http.StreamedResponse response = await client.send(request);
      if (response.statusCode != 200) {
        throw ToolDeployException('下载失败：HTTP ${response.statusCode}');
      }
      final int expected = response.contentLength ?? 0;
      final IOSink sink = target.openWrite();
      int done = 0;
      try {
        await for (final List<int> chunk in response.stream) {
          sink.add(chunk);
          done += chunk.length;
          onProgress?.call(done, expected);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      // 服务端给了长度却没下够，视为该源失败（项目里模型下载踩过同样的坑）。
      if (expected > 0 && done < expected) {
        throw ToolDeployException(
          '下载被截断：只拿到 $done 字节，预期 $expected 字节',
        );
      }
      if (done < kYtDlpMinBytes) {
        throw ToolDeployException(
          '下载内容过小（$done 字节），可能不是 yt-dlp 本体',
        );
      }
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// 粗略判断下载物是可执行文件而不是 HTML 错误页。
  Future<bool> _looksLikeExecutable(File file) async {
    if (!await file.exists()) return false;
    if (await file.length() < kYtDlpMinBytes) return false;
    if (Platform.isWindows) return true;
    final RandomAccessFile handle = await file.open(mode: FileMode.read);
    try {
      final List<int> head = await handle.read(4);
      if (head.length < 4) return false;
      // Mach-O (0xCF FA ED FE) / 通用二进制 (0xCA FE BA BE) / ELF (0x7F 45 4C 46)
      final bool macho = head[0] == 0xCF && head[1] == 0xFA;
      final bool fat = head[0] == 0xCA && head[1] == 0xFE;
      final bool elf = head[0] == 0x7F && head[1] == 0x45;
      return macho || fat || elf;
    } finally {
      await handle.close();
    }
  }

  Future<void> _makeExecutable(String path) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', <String>['+x', path]);
    } on Object {
      // 权限设置失败不阻断，后续 --version 检查会兜住。
    }
  }

  /// 按工具选版本参数：ffmpeg / ffprobe 是 `-version`，其余 `--version`。
  Future<String?> _versionOf(String path, ExternalTool tool) =>
      runner.versionOf(path, arguments: tool.versionArguments);

  static String _deployedFileName(ExternalTool tool) => Platform.isWindows
      ? '${tool.commandName}.exe'
      : tool.commandName;

  /// GitHub Release 上对应平台的资产名。移动平台返回空串表示不支持。
  static String _releaseAssetName() {
    if (Platform.isMacOS) return 'yt-dlp_macos';
    if (Platform.isWindows) return 'yt-dlp.exe';
    if (Platform.isLinux) return 'yt-dlp';
    return '';
  }

  static String _missingMessage(ExternalTool tool) => switch (tool) {
    ExternalTool.ytDlp =>
      '未找到 yt-dlp。点击「下载 yt-dlp」自动部署，或用 ${tool.pathEnvironmentVariable} 指定路径',
    ExternalTool.ffmpeg =>
      '未找到 ffmpeg。请安装 ffmpeg，或用 ${tool.pathEnvironmentVariable} 指定路径',
    ExternalTool.ffprobe =>
      '未找到 ffprobe。请安装 ffmpeg，或用 ${tool.pathEnvironmentVariable} 指定路径',
  };

  static String _describeError(Object error) {
    if (error is ToolDeployException) return error.message;
    if (error is SocketException) return '网络不可达：${error.message}';
    return '下载失败：$error';
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // 清理失败不影响主流程。
    }
  }
}

/// yt-dlp 本体最小字节数，用于识别镜像返回的错误页。
const int kYtDlpMinBytes = 1024 * 1024;
