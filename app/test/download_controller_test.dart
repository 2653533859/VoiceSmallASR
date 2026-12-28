import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';

/// 轮询等条件成立。
///
/// 这里**不能**用"睡固定 50ms 再断言"的写法：下载是真实的 dart:io 异步，
/// 机器负载一高（尤其全量跑测试时）固定时长就不够，测试会偶发失败——
/// 那种失败跟被测代码无关，纯粹没等到。等不到就超时报错，让问题显式暴露。
Future<void> _waitUntil(
  bool Function() condition, {
  String what = '条件',
  Duration timeout = const Duration(seconds: 10),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw TimeoutException(
    '等不到$what（${timeout.inMilliseconds}ms 超时）',
    const Duration(seconds: 1),
  );
}

/// 等队列里第一个任务进入 [status]。
Future<void> _waitForStatus(
  DownloadController controller,
  DownloadTaskStatus status,
) =>
    _waitUntil(
      () =>
          controller.tasks.isNotEmpty && controller.tasks.first.status == status,
      what: '任务状态 ${status.name}',
    );

Directory _tempRoot() => Directory.systemTemp.createTempSync('vsasr_dlc_test');

/// 只认指定路径的探测替身，让「已部署 / 找不到」两种结果完全确定。
class _FakeToolRunner implements ToolProcessRunner {
  const _FakeToolRunner({this.knownPath});

  final String? knownPath;

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async => path == knownPath ? 'yt-dlp 2026.01.01' : null;
}

/// 假下载器：把媒体与字幕写进输出目录，并推进几段进度。
class _FakeDownloader implements VideoDownloader {
  _FakeDownloader({
    this.failWith,
    this.onDownload,
    this.subtitleNames = const <String>['video.ja.srt', 'video.zh-Hans.srt'],
  });

  final String? failWith;
  final void Function(String url, DownloadOptions options, String outputDirectory)?
      onDownload;
  final List<String> subtitleNames;

  @override
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  }) async {
    onDownload?.call(url, options, outputDirectory);
    if (failWith != null) throw DownloadException(failWith!);
    for (final double step in <double>[0.1, 0.5, 0.9]) {
      if (isCancelled?.call() ?? false) throw const DownloadException('已取消');
      onProgress?.call(
        DownloadProgressState(percent: step, phase: '下载', speed: '1.0MiB/s'),
      );
    }
    final File media = File(p.join(outputDirectory, '演示 [abc123].mp4'));
    await media.writeAsBytes(List<int>.filled(512, 1));
    final List<String> subtitles = <String>[];
    for (final String name in subtitleNames) {
      final File file = File(p.join(outputDirectory, name));
      await file.writeAsString('1\n00:00:00,000 --> 00:00:01,000\n字幕\n');
      subtitles.add(file.path);
    }
    return DownloadResult(
      filePath: media.path,
      title: '演示 [abc123]',
      subtitlePaths: subtitles,
    );
  }
}

/// 只在带了 cookie 时失败的下载器：用来验证降级重试与"需要登录不重试"。
class _CookieSensitiveDownloader implements VideoDownloader {
  _CookieSensitiveDownloader({required this.cookieError, this.onAttempt});

  final String cookieError;
  final void Function(DownloadOptions options)? onAttempt;

  @override
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  }) async {
    onAttempt?.call(options);
    // 只有在带了登录信息时才失败——降级为不登录之后应该能成功。
    if (options.cookiesSource != CookiesSource.none) {
      throw DownloadException(cookieError);
    }
    for (final double step in <double>[0.1, 0.9]) {
      onProgress?.call(
        DownloadProgressState(percent: step, phase: '下载'),
      );
    }
    final File media = File(p.join(outputDirectory, '演示 [abc123].mp4'));
    await media.writeAsBytes(List<int>.filled(512, 1));
    return DownloadResult(filePath: media.path, title: '演示 [abc123]');
  }
}

void main() {
  late Directory root;
  late Directory tools;
  late Directory outputRoot;
  late Directory libraryRoot;

  setUp(() {
    root = _tempRoot();
    tools = Directory(p.join(root.path, 'bin'))
      ..createSync(recursive: true);
    outputRoot = Directory(p.join(root.path, 'downloads'))
      ..createSync(recursive: true);
    libraryRoot = Directory(p.join(root.path, '库.vlib'));
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  ExternalToolManager toolsWithDeployedYtDlp() {
    final String path = p.join(tools.path, Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp');
    File(path).writeAsStringSync('binary');
    return ExternalToolManager(
      toolsDirectory: tools,
      runner: _FakeToolRunner(knownPath: path),
    );
  }

  DownloadController buildController({
    required ExternalToolManager toolManager,
    VideoDownloader? downloader,
    LibraryController? library,
  }) {
    return DownloadController(
      tools: toolManager,
      downloaderBuilder: (String _) => downloader ?? _FakeDownloader(),
      library: library,
      outputRoot: outputRoot,
    );
  }

  group('工具解析', () {
    test('探测工具期间退出页面，完成后不再通知已销毁的控制器', () async {
      final controller = buildController(toolManager: toolsWithDeployedYtDlp());
      final pending = controller.checkTools();
      controller.dispose();
      expect((await pending).available, isTrue);
    });

    test('已部署的 yt-dlp 被识别为可用', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
      );

      final ToolResolution resolution = await controller.checkTools();

      expect(resolution.available, isTrue);
      expect(resolution.source, '已部署');
      expect(resolution.version, 'yt-dlp 2026.01.01');
      expect(controller.toolsReady, isTrue);
    });

    test('找不到 yt-dlp 时给出中文指引', () async {
      final DownloadController controller = buildController(
        toolManager: ExternalToolManager(
          toolsDirectory: tools,
          runner: const _FakeToolRunner(knownPath: 'never'),
        ),
      );

      await controller.checkTools();

      expect(controller.toolsReady, isFalse);
      expect(controller.toolsMessage, contains('yt-dlp'));
    });
  });

  group('下载队列', () {
    test('加入任务后推进到完成', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.done);

      expect(controller.tasks, hasLength(1));
      final DownloadTask task = controller.tasks.first;
      expect(task.status, DownloadTaskStatus.done);
      expect(task.percent, 1);
      expect(task.title, '演示 [abc123]');
      expect(task.outputPath, isNotNull);
    });

    test('下载参数被原样传给下载器', () async {
      String? seenUrl;
      DownloadOptions? seenOptions;
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        downloader: _FakeDownloader(
          onDownload: (String url, DownloadOptions options, String _) {
            seenUrl = url;
            seenOptions = options;
          },
        ),
      );

      await controller.enqueue(
        'https://example.com/watch?v=1',
        options: const DownloadOptions(
          format: DownloadFormat.audioOnly,
          cookiesSource: CookiesSource.browser,
          browserName: 'Safari',
        ),
      );
      await _waitUntil(() => seenUrl != null, what: '下载器被调用');

      expect(seenUrl, 'https://example.com/watch?v=1');
      expect(seenOptions?.format, DownloadFormat.audioOnly);
      expect(seenOptions?.browserName, 'Safari');
    });

    test('空链接不会入队', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
      );

      await controller.enqueue('   ');

      expect(controller.tasks, isEmpty);
    });

    test('读不到浏览器登录信息时自动改为不登录重试，并说明原因', () async {
      final List<DownloadOptions> attempts = <DownloadOptions>[];
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        downloader: _CookieSensitiveDownloader(
          cookieError: 'Error extracting cookies from Safari: Permission denied',
          onAttempt: attempts.add,
        ),
      );

      await controller.enqueue(
        'https://example.com/watch?v=1',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.browser,
          browserName: 'Safari',
        ),
      );
      await _waitForStatus(controller, DownloadTaskStatus.done);

      expect(attempts, hasLength(2));
      expect(attempts.first.cookiesSource, CookiesSource.browser);
      expect(attempts.first.browserName, 'Safari');
      // 重试必须真的把 cookie 参数去掉，否则第二次还是同样的失败。
      expect(attempts.last.cookiesSource, CookiesSource.none);
      expect(attempts.last.browserName, isNull);
      expect(controller.tasks.first.status, DownloadTaskStatus.done);
      expect(controller.tasks.first.note, contains('已改为不登录下载'));
    });

    test('站点要求登录时不重试，把原因说清楚', () async {
      final List<DownloadOptions> attempts = <DownloadOptions>[];
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        downloader: _CookieSensitiveDownloader(
          cookieError: 'Sign in to confirm your age',
          onAttempt: attempts.add,
        ),
      );

      await controller.enqueue(
        'https://example.com/watch?v=1',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.browser,
          browserName: 'Safari',
        ),
      );
      await _waitForStatus(controller, DownloadTaskStatus.failed);

      // 需要登录不是换参数能解决的，重试只是多花一轮时间。
      expect(attempts, hasLength(1));
      expect(controller.tasks.first.error, contains('Sign in to confirm your age'));
      expect(controller.tasks.first.error, contains('在 Safari 中登录该网站后重试'));
    });

    test('与登录信息无关的失败不会触发降级重试', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        downloader: _FakeDownloader(failWith: 'Video unavailable'),
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.failed);

      expect(controller.tasks.first.status, DownloadTaskStatus.failed);
      expect(controller.tasks.first.error, contains('Video unavailable'));
      expect(controller.tasks.first.note, isNull);
    });

    test('下载失败时任务进入失败态并带上原因', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        downloader: _FakeDownloader(failWith: 'Video unavailable'),
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.failed);

      expect(controller.tasks.first.status, DownloadTaskStatus.failed);
      expect(controller.tasks.first.error, contains('Video unavailable'));
    });

    test('工具不可用时任务直接失败而不是空转', () async {
      final DownloadController controller = buildController(
        toolManager: ExternalToolManager(
          toolsDirectory: tools,
          runner: const _FakeToolRunner(knownPath: 'never'),
        ),
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.failed);

      final DownloadTask task = controller.tasks.first;
      expect(task.status, DownloadTaskStatus.failed);
      expect(task.error, contains('yt-dlp'));
    });

    test('失败任务可以重试成功', () async {
      bool fail = true;
      final DownloadController controller = DownloadController(
        tools: toolsWithDeployedYtDlp(),
        downloaderBuilder: (String _) =>
            _FakeDownloader(failWith: fail ? '第一次失败' : null),
        outputRoot: outputRoot,
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.failed);
      expect(controller.tasks.first.status, DownloadTaskStatus.failed);

      fail = false;
      await controller.retry(controller.tasks.first.id);
      await _waitForStatus(controller, DownloadTaskStatus.done);

      expect(controller.tasks.first.status, DownloadTaskStatus.done);
    });

    test('多个任务串行消费', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
      );

      await controller.enqueue('https://example.com/a');
      await controller.enqueue('https://example.com/b');
      await _waitUntil(
              () => controller.tasks.length == 2 &&
                  controller.tasks.every((DownloadTask t) => t.status == DownloadTaskStatus.done),
              what: '两个任务都完成',
            );

      expect(controller.tasks, hasLength(2));
      expect(
        controller.tasks.every(
          (DownloadTask t) => t.status == DownloadTaskStatus.done,
        ),
        isTrue,
      );
    });

    test('移除与清空已完成任务', () async {
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
      );
      await controller.enqueue('https://example.com/a');
      await _waitForStatus(controller, DownloadTaskStatus.done);
      expect(controller.tasks, hasLength(1));

      controller.clearFinished();

      expect(controller.tasks, isEmpty);
    });
  });

  group('入库联动', () {
    test('下载完成后登记进资料库并只保存媒体引用', () async {
      final LibraryController library = LibraryController();
      await library.create(libraryRoot.path, title: '库');
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        library: library,
      );

      await controller.enqueue('https://example.com/watch?v=1');
      // 入库分两趟：先建条目，再把条目 id 回填到任务上。只等 items 非空会早一步。
      await _waitUntil(
        () =>
            library.items.isNotEmpty &&
            controller.tasks.first.libraryItemId != null,
        what: '资料库入库并回填条目 id',
      );

      expect(library.items, hasLength(1));
      final LibraryItem item = library.items.first;
      expect(item.title, '演示 [abc123]');
      expect(item.linkedVideo, endsWith('演示 [abc123].mp4'));
      expect(File(item.linkedVideo!).existsSync(), isTrue);
      expect(controller.tasks.first.libraryItemId, item.id);
    });

    test('平台字幕搬进条目目录并标记为自带字幕', () async {
      final LibraryController library = LibraryController();
      await library.create(libraryRoot.path, title: '库');
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        library: library,
      );

      await controller.enqueue('https://example.com/watch?v=1');
      // 入库之后还有一趟"搬字幕"，只等 items 非空会读到还没登记完的条目。
      await _waitUntil(
        () =>
            library.items.isNotEmpty &&
            library.items.first.subtitles.length == 2,
        what: '两条字幕登记进条目',
      );

      final LibraryItem item = library.items.first;
      expect(item.subtitles, hasLength(2));
      expect(
        item.subtitles.map((LibrarySubtitleTrack t) => t.languageCode),
        containsAll(<String>['ja', 'zh-Hans']),
      );
      expect(
        item.subtitles.every(
          (LibrarySubtitleTrack t) =>
              t.origin == LibrarySubtitleOrigin.platform,
        ),
        isTrue,
      );

      final Directory itemDirectory = Directory(
        p.join(libraryRoot.path, item.resolvedFolderName),
      );
      expect(
        File(p.join(itemDirectory.path, 'video.ja.srt')).existsSync(),
        isTrue,
      );
    });

    test('不下载字幕时不登记字幕轨', () async {
      final LibraryController library = LibraryController();
      await library.create(libraryRoot.path, title: '库');
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        library: library,
        downloader: _FakeDownloader(subtitleNames: const <String>[]),
      );

      await controller.enqueue('https://example.com/watch?v=1');
      // 断言"没有字幕"必须等整个流程走完——否则分不清"不登记"和"还没登记"。
      await _waitUntil(
        () =>
            library.items.isNotEmpty &&
            controller.tasks.first.libraryItemId != null &&
            controller.tasks.first.status == DownloadTaskStatus.done,
        what: '入库完成',
      );

      expect(library.items, hasLength(1));
      expect(library.items.first.subtitles, isEmpty);
    });

    test('没有打开资料库时下载仍成功但不入库', () async {
      final LibraryController library = LibraryController();
      final DownloadController controller = buildController(
        toolManager: toolsWithDeployedYtDlp(),
        library: library,
      );

      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.done);

      expect(controller.tasks.first.status, DownloadTaskStatus.done);
      expect(controller.tasks.first.libraryItemId, isNull);
      expect(library.items, isEmpty);
    });
  });
}
