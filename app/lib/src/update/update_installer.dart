/// 自动更新落地：下载新版本、解开包、替换正在运行的程序。
///
/// Vimpo 用 Sparkle：appcast + EdDSA 签名 + 自动替换 .app，这套东西只在
/// macOS 上成立，而且要求有 Developer ID 签名与发布流水线。这里是跨平台等价物，
/// 思路一样但更土：
///
/// 1. 把安装包下到临时目录；
/// 2. 解开（zip / tar.gz，纯 Dart 解压，不依赖系统有 unzip）；
/// 3. **写一个替换脚本并脱离本进程启动**，脚本等本进程退出后再换文件、再拉起新版本；
/// 4. 本进程主动退出，把舞台交给脚本。
///
/// 第 3 步是关键：进程不能替换正在运行的自己。Windows 上文件被占用直接拒绝访问，
/// macOS 上能删但换到一半崩溃就是打不开的应用。
///
/// Android 走不了这条路（没有替换自身 APK 的权限），退化为"下载好 + 尝试唤起安装界面"，
/// 由用户点确认。
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/update/update_checker.dart';

/// 安装进行的阶段。
enum UpdateInstallStage { downloading, extracting, replacing, finished }

/// 进度。下载阶段有比例，其余阶段只有状态。
class UpdateInstallProgress {
  const UpdateInstallProgress(this.stage, {this.ratio, this.message});

  final UpdateInstallStage stage;
  final double? ratio;
  final String? message;

  String get label {
    final String? text = message;
    if (text != null && text.isNotEmpty) return text;
    return switch (stage) {
      UpdateInstallStage.downloading => '下载中…',
      UpdateInstallStage.extracting => '解包中…',
      UpdateInstallStage.replacing => '准备替换…',
      UpdateInstallStage.finished => '完成',
    };
  }
}

/// 安装结果。
sealed class UpdateInstallResult {
  const UpdateInstallResult();

  bool get isSuccess => this is UpdateInstallScheduled || this is UpdateInstallDownloaded;
}

/// 替换脚本已排队，应用即将退出，新版本会自己拉起来。
class UpdateInstallScheduled extends UpdateInstallResult {
  const UpdateInstallScheduled({this.message});

  final String? message;
}

/// 只下载好了，需要用户自己点一下（Android / 不支持的平台）。
class UpdateInstallDownloaded extends UpdateInstallResult {
  const UpdateInstallDownloaded(this.path, {this.message});

  final String path;
  final String? message;
}

class UpdateInstallFailed extends UpdateInstallResult {
  const UpdateInstallFailed(this.message);

  final String message;
}

/// 下载器：把 url 存到 targetPath，回调 0~1 的比例。
typedef UpdateDownloader =
    Future<void> Function(
      String url,
      String targetPath,
      void Function(double ratio)? onProgress,
    );

/// 解包：把 archivePath 解到 targetDirectory，返回解出来的根目录。
typedef ArchiveExtractor =
    Future<String> Function(String archivePath, String targetDirectory);

/// 启动替换脚本。返回是否成功脱离本进程启动。
typedef ScriptLauncher = Future<bool> Function(String scriptPath);

/// 替换策略：给平台与路径，产出脚本内容与目标路径。
class UpdateSwapPlan {
  const UpdateSwapPlan({required this.script, required this.scriptName, required this.target});

  /// 脚本正文。
  final String script;

  /// 脚本文件名（含扩展名）。
  final String scriptName;

  /// 要被替换掉的目标（macOS 是 .app 目录，Windows 是 .exe）。
  final String target;
}

/// 更新安装器。所有跟系统打交道的动作都可注入，测试里换成替身。
class UpdateInstaller {
  UpdateInstaller({
    UpdateDownloader? downloader,
    ArchiveExtractor? extractor,
    ScriptLauncher? scriptLauncher,
    this.platform,
    this.resolvedExecutable,
    this.tempDirectory,
    this.downloadDirectory,
    this.onExit,
  }) : _downloader = downloader ?? downloadToFile,
       _extractor = extractor ?? extractArchiveFile,
       _scriptLauncher = scriptLauncher ?? launchScriptDetached;

  final UpdateDownloader _downloader;
  final ArchiveExtractor _extractor;
  final ScriptLauncher _scriptLauncher;

  /// 覆盖平台判断（测试用）。
  final String? platform;

  /// 覆盖当前程序路径（测试用）。
  final String? resolvedExecutable;

  /// 工作目录（下载与解包都放这下面）。
  final String? tempDirectory;

  /// Android 的落盘目录（一般是 Download）。
  final String? downloadDirectory;

  /// 退出本进程。默认真的退出——脚本在等我们死。
  final void Function()? onExit;

  String get _platform => platform ?? Platform.operatingSystem;

  String get _executable => resolvedExecutable ?? Platform.resolvedExecutable;

  Directory get _workRoot =>
      Directory(tempDirectory ?? Directory.systemTemp.path);

  Future<UpdateInstallResult> install(
    AppRelease release, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    final String url = release.downloadUrl.trim();
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const UpdateInstallFailed('下载地址无效');
    }
    final String stage = p.basename(uri.path);
    if (stage.isEmpty) {
      return const UpdateInstallFailed('下载地址里没有文件名');
    }
    final Directory work = Directory(
      p.join(_workRoot.path, 'vsasr-update-${release.version.label}'),
    );
    try {
      if (work.existsSync()) work.deleteSync(recursive: true);
      work.createSync(recursive: true);
    } on Object catch (error) {
      return UpdateInstallFailed('没法建工作目录：$error');
    }

    if (_platform == 'android') {
      return _installOnAndroid(uri, stage, onProgress);
    }
    if (_platform != 'macos' && _platform != 'windows' && _platform != 'linux') {
      return const UpdateInstallFailed('这个平台不支持自动替换，请手动下载安装');
    }

    final String archivePath = p.join(work.path, stage);
    try {
      await _downloader(url, archivePath, (double ratio) {
        onProgress?.call(
          UpdateInstallProgress(
            UpdateInstallStage.downloading,
            ratio: ratio,
          ),
        );
      });
    } on Object catch (error) {
      return UpdateInstallFailed('下载失败：$error');
    }
    final File downloaded = File(archivePath);
    if (!downloaded.existsSync() || downloaded.lengthSync() <= 0) {
      return const UpdateInstallFailed('下载到的文件是空的');
    }

    // dmg 要先挂载再拖拽，脚本里做不了，早一点说清楚。
    if (_isDmg(archivePath)) {
      return const UpdateInstallFailed(
        'dmg 需要挂载后手工拖拽，暂不支持自动替换；请手动下载安装',
      );
    }

    onProgress?.call(const UpdateInstallProgress(UpdateInstallStage.extracting));
    final String extracted;
    if (_needsExtraction(archivePath)) {
      try {
        extracted = await _extractor(archivePath, p.join(work.path, 'unpacked'));
      } on Object catch (error) {
        return UpdateInstallFailed('解包失败：$error');
      }
    } else {
      extracted = work.path;
    }

    final UpdateSwapPlan? plan = _planSwap(extracted, archivePath);
    if (plan == null) {
      return const UpdateInstallFailed(
        '包里没找到可替换的程序（macOS 需要 .app，Windows 需要 .exe）',
      );
    }

    onProgress?.call(const UpdateInstallProgress(UpdateInstallStage.replacing));
    final String scriptPath = p.join(work.path, plan.scriptName);
    try {
      File(scriptPath).writeAsStringSync(plan.script);
      if (_platform != 'windows') {
        // 没有执行位脚本跑不起来。
        await Process.run('chmod', <String>['755', scriptPath]);
      }
    } on Object catch (error) {
      return UpdateInstallFailed('写替换脚本失败：$error');
    }
    final bool launched = await _scriptLauncher(scriptPath);
    if (!launched) {
      return const UpdateInstallFailed('启动替换脚本失败，更新没有生效');
    }
    // 让脚本接手：它等本进程退出后才会动文件。
    final void Function() exit = onExit ?? _exitApp;
    onProgress?.call(
      const UpdateInstallProgress(
        UpdateInstallStage.finished,
        message: '已安排替换，应用即将重启',
      ),
    );
    exit();
    return const UpdateInstallScheduled(message: '已安排替换，应用即将重启');
  }

  /// Android：装不了自己，下载到 Download 目录并尝试唤起安装界面。
  Future<UpdateInstallResult> _installOnAndroid(
    Uri uri,
    String fileName,
    void Function(UpdateInstallProgress progress)? onProgress,
  ) async {
    final String? targetDirectory = downloadDirectory;
    if (targetDirectory == null) {
      return const UpdateInstallFailed('拿不到下载目录，无法保存安装包');
    }
    final String path = p.join(targetDirectory, fileName);
    try {
      await _downloader(uri.toString(), path, (double ratio) {
        onProgress?.call(
          UpdateInstallProgress(UpdateInstallStage.downloading, ratio: ratio),
        );
      });
    } on Object catch (error) {
      return UpdateInstallFailed('下载失败：$error');
    }
    String? note;
    if (fileName.toLowerCase().endsWith('.apk')) {
      // 能不能唤起取决于系统与文件权限，失败也不算安装失败——文件已经在那儿了。
      try {
        final ProcessResult result = await Process.run('/system/bin/am', <String>[
          'start',
          '-a',
          'android.intent.action.VIEW',
          '-d',
          'file://$path',
          '-t',
          'application/vnd.android.package-archive',
        ]);
        if (result.exitCode != 0) {
          note = '已下载到 $path，系统没允许自动唤起安装，请手动点开';
        }
      } on Object {
        note = '已下载到 $path，请手动点开安装';
      }
    }
    return UpdateInstallDownloaded(
      path,
      message: note ?? '已下载到 $path，请在系统安装界面确认',
    );
  }

  /// 生成替换计划。找不到目标返回 null。
  UpdateSwapPlan? _planSwap(String extracted, String archivePath) {
    if (_platform == 'windows') {
      final File? exe = _findExecutable(extracted);
      if (exe == null && !archivePath.toLowerCase().endsWith('.exe')) {
        return null;
      }
      final String source = exe?.path ?? archivePath;
      final String target = _executable;
      return UpdateSwapPlan(
        scriptName: 'vsasr-update.bat',
        target: target,
        script: _windowsScript(pid, source, target),
      );
    }
    // 找不到 .app 就不要硬换——拿一个目录去覆盖 .app 只会得到一个打不开的应用。
    final Directory? app = _findAppBundle(extracted);
    if (app == null) return null;
    return UpdateSwapPlan(
      scriptName: 'vsasr-update.sh',
      target: _currentBundlePath(),
      script: _posixScript(pid, app.path, _currentBundlePath()),
    );
  }

  /// macOS：当前 .app 的路径 = 可执行文件往上三层。
  String _currentBundlePath() {
    final String exe = _executable;
    String path = p.dirname(exe); // Contents/MacOS
    path = p.dirname(path); // Contents
    path = p.dirname(path); // <App>.app
    return path;
  }

  Directory? _findAppBundle(String root) {
    final Directory base = Directory(root);
    if (!base.existsSync()) return null;
    // 很多打包会把整个 .app 放在子目录里，也可能是解开后直接就是 .app 内容。
    if (root.endsWith('.app')) return base;
    final List<Directory> found = <Directory>[];
    for (final FileSystemEntity entity in base.listSync(recursive: true)) {
      if (entity is Directory && entity.path.endsWith('.app')) {
        found.add(entity);
      }
    }
    if (found.isEmpty) return null;
    found.sort((Directory a, Directory b) => a.path.length.compareTo(b.path.length));
    return found.first;
  }

  File? _findExecutable(String root) {
    final String currentName = p.basename(_executable).toLowerCase();
    final Directory base = Directory(root);
    if (!base.existsSync()) return null;
    File? fallback;
    for (final FileSystemEntity entity in base.listSync(recursive: true)) {
      if (entity is! File) continue;
      final String name = p.basename(entity.path).toLowerCase();
      if (!name.endsWith('.exe')) continue;
      if (name == currentName) return entity;
      // 跳过卸载程序之类。
      if (name.contains('uninstall') || name.contains('setup')) continue;
      fallback ??= entity;
    }
    return fallback;
  }

  bool _needsExtraction(String path) {
    final String lower = path.toLowerCase();
    return lower.endsWith('.zip') ||
        lower.endsWith('.tar.gz') ||
        lower.endsWith('.tgz');
  }

  bool _isDmg(String path) => path.toLowerCase().endsWith('.dmg');
}

/// 等本进程退出 → 换目录 → 拉起新版本。
String _posixScript(int pid, String source, String target) {
  return '''
#!/bin/bash
# 自动更新替换脚本。等旧进程退出后换上新版，再拉起来。
while kill -0 $pid 2>/dev/null; do sleep 0.4; done
rm -rf "$target"
if command -v ditto >/dev/null 2>&1; then
  ditto "$source" "$target"
else
  cp -R "$source" "$target"
fi
if command -v open >/dev/null 2>&1; then
  open "$target"
fi
rm -f "\$0"
''';
}

/// Windows 版：等进程消失 → move 覆盖 → start 拉起。
String _windowsScript(int pid, String source, String target) {
  return '''
@echo off
:wait
tasklist /FI "PID eq $pid" 2>NUL | find /I "$pid" >NUL
if not errorlevel 1 (
  timeout /t 1 >NUL
  goto wait
)
move /Y "$source" "$target"
start "" "$target"
del "%~f0"
''';
}

void _exitApp() {
  // 更新脚本在等这个进程结束。睡一下让脚本有机会先启动起来。
  sleep(const Duration(milliseconds: 300));
  exit(0);
}

/// 真实下载：边下边写，按字节数报进度。
Future<void> downloadToFile(
  String url,
  String targetPath,
  void Function(double ratio)? onProgress,
) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    final HttpClientResponse response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final int total = response.contentLength;
    final File file = File(targetPath);
    final IOSink sink = file.openWrite();
    int received = 0;
    try {
      try {
        await for (final List<int> chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            onProgress?.call((received / total).clamp(0.0, 1.0));
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      // 连接中途断掉时流只是正常结束、不抛异常，必须自己比对总长度，
      // 否则半截文件会被当成完整安装包。
      if (total > 0 && received != total) {
        throw StateError('下载不完整：$received/$total 字节');
      }
    } on Object {
      // 失败一律不把半截文件留在磁盘上（sink 已关闭，Windows 上才删得掉）。
      try {
        await file.delete();
      } on Object {
        // 删不掉就算了；错误本身已经说明这次下载不可用。
      }
      rethrow;
    }
  } finally {
    client.close(force: true);
  }
}

/// 真实解包：zip 与 tar.gz。
///
/// 入口名里的 `..` 一律丢弃——安装包来自网络，不能让它写工作目录之外的地方。
Future<String> extractArchiveFile(String archivePath, String targetDirectory) async {
  final Directory target = Directory(targetDirectory);
  if (target.existsSync()) target.deleteSync(recursive: true);
  target.createSync(recursive: true);
  final List<int> bytes = File(archivePath).readAsBytesSync();
  final String lower = archivePath.toLowerCase();
  final Archive archive = lower.endsWith('.zip')
      ? ZipDecoder().decodeBytes(bytes)
      : TarDecoder().decodeBytes(const GZipDecoder().decodeBytes(bytes));
  for (final ArchiveFile file in archive) {
    final String safe = _safeName(file.name);
    if (safe.isEmpty) continue;
    final String out = p.joinAll(<String>[targetDirectory, ...p.split(safe)]);
    if (file.isFile) {
      final File output = File(out);
      output.parent.createSync(recursive: true);
      output.writeAsBytesSync(file.content as List<int>);
    } else {
      Directory(out).createSync(recursive: true);
    }
  }
  return targetDirectory;
}

String _safeName(String name) {
  final List<String> parts = p
      .split(name)
      .where((String part) => part.isNotEmpty && part != '.' && part != '..')
      .toList();
  if (parts.isEmpty) return '';
  // 去掉 macOS 包里常见的顶层 `__MACOSX` 与 `._` 元数据文件。
  if (parts.first == '__MACOSX') return '';
  if (p.basename(parts.join('/')).startsWith('._')) return '';
  return parts.join('/');
}

/// 脱离本进程启动脚本。
Future<bool> launchScriptDetached(String scriptPath) async {
  try {
    if (Platform.isWindows) {
      await Process.start(
        'cmd',
        <String>['/c', scriptPath],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    await Process.start(
      '/bin/bash',
      <String>[scriptPath],
      mode: ProcessStartMode.detached,
    );
    return true;
  } on Object {
    return false;
  }
}

/// 把脚本内容编码成 UTF-8 写出（Windows 上中文路径要 UTF-8）。
void writeScript(String path, String content) {
  File(path).writeAsBytesSync(
    utf8.encode(content),
    mode: FileMode.write,
    flush: true,
  );
}
