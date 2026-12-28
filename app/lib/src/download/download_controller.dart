/// 下载页的状态机：工具就绪检查、链接排队、进度推进与入库。
///
/// 界面只跟这一个控制器打交道。下载器与工具管理器都可注入，
/// 因此整条链路能在没有 yt-dlp、没有网络的机器上跑 widget 测试。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/video/remote_source.dart';

/// 按 yt-dlp 路径构造下载器。测试注入替身。
typedef DownloaderBuilder = VideoDownloader Function(String executable);

/// `_retryWithoutCookies` 的结果：null 表示不需要（也不该）重试。
typedef _CookieRetry = ({DownloadResult result, String? note});

/// 下载页状态机。
class DownloadController extends ChangeNotifier {
  DownloadController({
    required this._tools,
    DownloaderBuilder? downloaderBuilder,
    this._library,
    this._outputRoot,
  }) : _downloaderBuilder =
           downloaderBuilder ??
           ((String executable) => YtDlpDownloader(executable: executable));

  final ExternalToolManager _tools;
  final DownloaderBuilder _downloaderBuilder;
  final LibraryController? _library;
  final Directory? _outputRoot;

  final List<DownloadTask> _tasks = <DownloadTask>[];
  final Set<String> _cancelled = <String>{};

  ToolResolution? _ytDlp;
  bool _checkingTools = false;
  bool _deploying = false;
  String? _toolError;
  bool _running = false;

  List<DownloadTask> get tasks => List<DownloadTask>.unmodifiable(_tasks);

  ToolResolution? get ytDlp => _ytDlp;
  bool get checkingTools => _checkingTools;
  bool get deploying => _deploying;
  String? get toolError => _toolError;

  bool get toolsReady => _ytDlp?.available ?? false;

  /// 工具没就绪时给界面的中文说明。
  String? get toolsMessage => _toolError ?? _ytDlp?.message;

  /// 检查 yt-dlp 是否可用，不触发下载。
  Future<ToolResolution> checkTools() async {
    _checkingTools = true;
    _toolError = null;
    notifyListeners();
    try {
      _ytDlp = await _tools.resolve(ExternalTool.ytDlp);
      return _ytDlp!;
    } on Object catch (error) {
      _toolError = '检查 yt-dlp 失败：$error';
      return ToolResolution.missing(
        ExternalTool.ytDlp,
        message: _toolError ?? '检查 yt-dlp 失败',
      );
    } finally {
      _checkingTools = false;
      // 工具探测可能晚于页面和控制器的销毁。
      if (hasListeners) notifyListeners();
    }
  }

  /// 自动部署 yt-dlp。
  Future<ToolResolution> deployTools({
    void Function(int done, int total)? onProgress,
  }) async {
    _deploying = true;
    _toolError = null;
    notifyListeners();
    try {
      _ytDlp = await _tools.deployYtDlp(onProgress: onProgress);
      if (!_ytDlp!.available) _toolError = _ytDlp!.message;
      return _ytDlp!;
    } on Object catch (error) {
      _toolError = '部署 yt-dlp 失败：$error';
      return ToolResolution.missing(
        ExternalTool.ytDlp,
        message: _toolError ?? '部署 yt-dlp 失败',
      );
    } finally {
      _deploying = false;
      notifyListeners();
    }
  }

  /// 加入一个下载任务。工具没就绪会先尝试自动部署。
  Future<void> enqueue(String url, {DownloadOptions? options}) async {
    final String trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final DownloadTask task = DownloadTask(
      id: newDownloadId('$trimmed@${DateTime.now().microsecondsSinceEpoch}'),
      url: trimmed,
      options: options ?? const DownloadOptions(),
    );
    _tasks.add(task);
    notifyListeners();
    _pumpQueue();
  }

  void cancel(String id) {
    _cancelled.add(id);
    final int index = _index(id);
    if (index >= 0) {
      _tasks[index] = _tasks[index].copyWith(
        status: DownloadTaskStatus.cancelled,
      );
    }
    notifyListeners();
  }

  Future<void> retry(String id) async {
    final int index = _index(id);
    if (index < 0) return;
    _cancelled.remove(id);
    _tasks[index] = _tasks[index].copyWith(
      status: DownloadTaskStatus.queued,
      percent: 0,
      error: null,
      phase: null,
    );
    notifyListeners();
    _pumpQueue();
  }

  void remove(String id) {
    _cancelled.add(id);
    _tasks.removeWhere((DownloadTask task) => task.id == id);
    notifyListeners();
  }

  void clearFinished() {
    _tasks.removeWhere(
      (DownloadTask task) => task.status.isFinished,
    );
    notifyListeners();
  }

  DownloadTask? taskById(String id) {
    for (final DownloadTask task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  /// 串行消费队列：一次只跑一个，避免把目标站点打爆。
  Future<void> _pumpQueue() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final DownloadTask? next = _firstQueued();
        if (next == null) return;
        await _runTask(next.id);
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  DownloadTask? _firstQueued() {
    for (final DownloadTask task in _tasks) {
      if (task.status == DownloadTaskStatus.queued) return task;
    }
    return null;
  }

  Future<void> _runTask(String id) async {
    void update(DownloadTask task) {
      final int index = _index(id);
      if (index < 0) return;
      _tasks[index] = task;
      notifyListeners();
    }

    DownloadTask task = taskById(id)!;
    update(task.copyWith(status: DownloadTaskStatus.preparing));

    // 任务路径只做解析、不做自动部署：部署是用户点了按钮才做的联网动作，
    // 隐式触发会让任务卡在「准备中」而不是明确失败。
    ToolResolution tool = _ytDlp ?? await _tools.resolve(ExternalTool.ytDlp);
    _ytDlp = tool;
    if (!tool.available) {
      update(
        task.copyWith(
          status: DownloadTaskStatus.failed,
          error: tool.message ?? 'yt-dlp 不可用',
        ),
      );
      return;
    }

    final Directory outputDirectory = await _outputDirectoryFor(id);
    try {
      task = task.copyWith(status: DownloadTaskStatus.downloading);
      update(task);

      final VideoDownloader downloader = _downloaderBuilder(tool.path!);
      Future<DownloadResult> attempt(DownloadOptions options) =>
          downloader.download(
            url: task.url,
            options: options,
            outputDirectory: outputDirectory.path,
            isCancelled: () => _cancelled.contains(id),
            onProgress: (DownloadProgressState state) {
              update(
                task.copyWith(
                  status: state.percent >= 0.95
                      ? DownloadTaskStatus.processing
                      : DownloadTaskStatus.downloading,
                  percent: state.percent,
                  phase: state.phase,
                  speed: state.speed,
                  eta: state.eta,
                ),
              );
            },
          );

      DownloadResult result;
      String? degradedNote;
      try {
        result = await attempt(task.options);
      } on DownloadException catch (error) {
        if (_cancelled.contains(id)) {
          update(task.copyWith(status: DownloadTaskStatus.cancelled));
          return;
        }
        final _CookieRetry? retried = await _retryWithoutCookies(
          error: error,
          task: task,
          attempt: attempt,
        );
        if (retried == null) {
          update(
            task.copyWith(
              status: DownloadTaskStatus.failed,
              error: error.message,
            ),
          );
          return;
        }
        result = retried.result;
        degradedNote = retried.note;
      }

      if (_cancelled.contains(id)) {
        update(task.copyWith(status: DownloadTaskStatus.cancelled));
        return;
      }

      final String? libraryItemId = await _registerIntoLibrary(
        result,
        url: task.url,
      );
      update(
        task.copyWith(
          status: DownloadTaskStatus.done,
          percent: 1,
          phase: '完成',
          title: result.title,
          outputPath: result.filePath,
          subtitlePaths: result.subtitlePaths,
          libraryItemId: libraryItemId,
          note: degradedNote,
        ),
      );
    } on DownloadException catch (error) {
      if (_cancelled.contains(id)) {
        update(task.copyWith(status: DownloadTaskStatus.cancelled));
        return;
      }
      update(
        task.copyWith(status: DownloadTaskStatus.failed, error: error.message),
      );
    } on Object catch (error) {
      update(
        task.copyWith(
          status: DownloadTaskStatus.failed,
          error: '下载出错：$error',
        ),
      );
    }
  }

  /// 读不到浏览器登录信息时，去掉 cookie 参数再试一次。
  ///
  /// 站点真的要求登录（会员/年龄限制）时不重试——那不是换参数能解决的，
  /// 重试只会多花一轮时间再给同一个错误。返回 [_noRetryResult] 表示不该重试。
  Future<_CookieRetry?> _retryWithoutCookies({
    required DownloadException error,
    required DownloadTask task,
    required Future<DownloadResult> Function(DownloadOptions options) attempt,
  }) async {
    final bool usedCookies = task.options.cookiesSource != CookiesSource.none;
    final CookieFailureKind kind = classifyCookieFailure(
      error.message,
      usedCookies: usedCookies,
    );
    final String? browser =
        task.options.cookiesSource == CookiesSource.browser
        ? BrowserKind.tryParse(task.options.browserName)?.label ??
              task.options.browserName
        : null;
    if (usedCookies && kind == CookieFailureKind.cookieReadFailed) {
      return (
        result: await attempt(
          task.options.copyWith(
            cookiesSource: CookiesSource.none,
            clearBrowserName: true,
            clearCookiesFile: true,
          ),
        ),
        note: cookieFailureHint(
          CookieFailureKind.cookieReadFailed,
          browserLabel: browser,
        ),
      );
    }
    if (kind == CookieFailureKind.needsSignIn) {
      // 需要登录就别重试了：把原因写清楚，让用户去浏览器里登录或换浏览器。
      throw DownloadException(
        '${error.message}（${cookieFailureHint(CookieFailureKind.needsSignIn, browserLabel: browser)}）',
      );
    }
    return null;
  }

  /// 把下载产物登记进资料库：媒体只引用不搬动，字幕搬进条目目录。
  ///
  /// 同时记下原始链接——「只要声音」的条目以后要靠它联网补画面。
  /// 返回资料库条目 ID；没有注入资料库控制器时返回 null。
  Future<String?> _registerIntoLibrary(
    DownloadResult result, {
    required String url,
  }) async {
    final LibraryController? library = _library;
    if (library == null) return null;
    if (library.status != LibraryStatus.ready) return null;

    final LibraryItem? item = await library.addVideo(
      result.filePath,
      title: result.title,
      remoteSource: RemoteSourceRef(pageUrl: url),
    );
    if (item == null) return null;

    await _attachSubtitles(library, item, result.subtitlePaths);
    return item.id;
  }

  /// 字幕搬成 `video.<lang>.srt` 并登记为「平台自带字幕」。
  Future<void> _attachSubtitles(
    LibraryController library,
    LibraryItem item,
    List<String> subtitlePaths,
  ) async {
    final MediaLibrary? current = library.library;
    if (current == null) return;
    final Directory itemDirectory = Directory(
      p.join(current.path, item.resolvedFolderName),
    );
    await itemDirectory.create(recursive: true);

    for (final String subtitlePath in subtitlePaths) {
      final String? languageCode = languageCodeFromSubtitleFileName(
        subtitlePath,
      );
      if (languageCode == null) continue;
      final String fileName = librarySubtitleFileName(languageCode);
      final File target = File(p.join(itemDirectory.path, fileName));
      try {
        await File(subtitlePath).copy(target.path);
      } on Object {
        continue;
      }
      await library.upsertSubtitleTrack(
        item.id,
        LibrarySubtitleTrack(
          fileName: fileName,
          languageCode: languageCode,
          isOriginal: true,
          origin: LibrarySubtitleOrigin.platform,
        ),
      );
    }
  }

  Future<Directory> _outputDirectoryFor(String id) async {
    final Directory? injected = _outputRoot;
    final Directory root = injected ?? await _defaultOutputRoot();
    final Directory directory = Directory(p.join(root.path, id));
    await directory.create(recursive: true);
    return directory;
  }

  Future<Directory> _defaultOutputRoot() async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory directory = Directory(p.join(support.path, 'downloads'));
    await directory.create(recursive: true);
    return directory;
  }

  int _index(String id) =>
      _tasks.indexWhere((DownloadTask task) => task.id == id);
}
