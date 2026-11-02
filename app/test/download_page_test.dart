import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_controller.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/external_tool_manager.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/download/download_page.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

Directory _tempRoot() =>
    Directory.systemTemp.createTempSync('vsasr_dl_page_test');

class _FakeToolRunner implements ToolProcessRunner {
  const _FakeToolRunner({this.knownPath});

  final String? knownPath;

  @override
  Future<String?> versionOf(
    String path, {
    List<String> arguments = const <String>['--version'],
  }) async => path == knownPath ? 'yt-dlp 2026.01.01' : null;
}

/// 轮询等任务进入目标状态。
///
/// 原来这里睡固定 50ms 再断言，全量跑测试时机器负载一高就不够用，
/// 变成"偶发失败"——那跟被测代码无关，纯粹是没等到状态变化。
/// 改成等到状态真的落定，等不到就超时让断言正常报出来。
Future<void> _waitForStatus(
  DownloadController controller,
  DownloadTaskStatus target, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (controller.tasks.isNotEmpty &&
        controller.tasks.first.status == target) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _FakeDownloader implements VideoDownloader {
  const _FakeDownloader({this.failWith});

  final String? failWith;

  @override
  Future<DownloadResult> download({
    required String url,
    required DownloadOptions options,
    required String outputDirectory,
    void Function(DownloadProgressState state)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (failWith != null) throw DownloadException(failWith!);
    onProgress?.call(const DownloadProgressState(percent: 0.4, phase: '下载'));
    final File media = File(p.join(outputDirectory, '演示 [abc123].mp4'));
    await media.writeAsBytes(List<int>.filled(256, 1));
    return DownloadResult(filePath: media.path, title: '演示 [abc123]');
  }
}

/// 页面里会做文件 IO，widget 测试的 FakeAsync 区域里必须走 runAsync。
Future<T> _io<T>(WidgetTester tester, Future<T> Function() body) async {
  final T? value = await tester.runAsync(body);
  return value as T;
}

/// 下载页要持久化的登录信息设置，测试用内存偏好即可。
class _FakePreferenceStore implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<bool?> readBool(String key) async => bools[key];

  @override
  Future<int?> readInt(String key) async => null;

  @override
  Future<double?> readDouble(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async => strings[key] =
      value;

  @override
  Future<void> writeBool(String key, bool value) async => bools[key] = value;

  @override
  Future<void> writeInt(String key, int value) async {}

  @override
  Future<void> writeDouble(String key, double value) async {}
}

/// 推进几帧让下拉菜单展开/收起走完。页面里有常驻动画，不能用 pumpAndSettle。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
}

/// 浏览器探测替身：默认"都没装"，避免测试去扫真实的用户目录。
class _FakeBrowserProbe implements BrowserCookieProbe {
  _FakeBrowserProbe(this.statuses);

  final List<BrowserCookieStatus> statuses;

  @override
  Future<List<BrowserCookieStatus>> probe(List<BrowserKind> kinds) async =>
      statuses;
}

List<BrowserCookieStatus> _missingBrowsers() => <BrowserCookieStatus>[
  for (final BrowserKind kind in BrowserKind.values)
    BrowserCookieStatus(kind: kind, access: BrowserAccess.missing),
];

Future<void> _pumpPage(
  WidgetTester tester,
  DownloadController controller, {
  BrowserCookieProbe? probe,
  AppSettingsRepository? settings,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: StudioTheme.lightTheme,
      home: Scaffold(
        body: DownloadPage(
          controller: controller,
          browserCookieProbe: probe ?? _FakeBrowserProbe(_missingBrowsers()),
          settingsRepository: settings,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  late Directory root;
  late Directory tools;
  late Directory outputRoot;

  setUp(() {
    root = _tempRoot();
    tools = Directory(p.join(root.path, 'bin'))..createSync(recursive: true);
    outputRoot = Directory(p.join(root.path, 'downloads'))
      ..createSync(recursive: true);
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  DownloadController buildController({VideoDownloader? downloader}) {
    final String path = p.join(
      tools.path,
      Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp',
    );
    File(path).writeAsStringSync('binary');
    return DownloadController(
      tools: ExternalToolManager(
        toolsDirectory: tools,
        runner: _FakeToolRunner(knownPath: path),
      ),
      downloaderBuilder: (String _) => downloader ?? const _FakeDownloader(),
      outputRoot: outputRoot,
    );
  }

  testWidgets('工具未就绪时显示中文指引与下载按钮', (WidgetTester tester) async {
    final DownloadController controller = DownloadController(
      tools: ExternalToolManager(
        toolsDirectory: tools,
        runner: const _FakeToolRunner(knownPath: 'never'),
      ),
      downloaderBuilder: (String _) => const _FakeDownloader(),
      outputRoot: outputRoot,
    );

    await _pumpPage(tester, controller);
    await _io(tester, () => controller.checkTools());
    await tester.pump();

    expect(find.text('yt-dlp 不可用'), findsOneWidget);
    expect(find.text('下载 yt-dlp'), findsOneWidget);
  });

  testWidgets('工具就绪时显示来源与版本', (WidgetTester tester) async {
    final DownloadController controller = buildController();

    await _pumpPage(tester, controller);
    await _io(tester, () => controller.checkTools());
    await tester.pump();

    expect(find.text('yt-dlp 已就绪'), findsOneWidget);
    expect(find.textContaining('yt-dlp 2026.01.01'), findsOneWidget);
  });

  testWidgets('空队列时显示引导', (WidgetTester tester) async {
    final DownloadController controller = buildController();

    await _pumpPage(tester, controller);

    expect(find.text('粘贴链接开始下载'), findsOneWidget);
  });

  testWidgets('队列中的已完成任务会显示标题与状态', (WidgetTester tester) async {
    final DownloadController controller = buildController();

    await _pumpPage(tester, controller);
    // 工具探测与任务执行都会碰 dart:io，必须在 runAsync 里跑完再回来渲染。
    await _io(tester, () async {
      await controller.checkTools();
      await controller.enqueue('https://example.com/watch?v=1');
      await _waitForStatus(controller, DownloadTaskStatus.done);
    });
    await tester.pump();

    expect(controller.tasks, hasLength(1));
    expect(find.text('演示 [abc123]'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });

  testWidgets('失败任务显示错误原因与重试入口', (WidgetTester tester) async {
    final DownloadController controller = buildController(
      downloader: const _FakeDownloader(failWith: 'Video unavailable'),
    );

    await _pumpPage(tester, controller);
    await _io(tester, () async {
      await controller.checkTools();
      await controller.enqueue('https://example.com/x');
      await _waitForStatus(controller, DownloadTaskStatus.failed);
    });
    await tester.pump();

    expect(controller.tasks.first.status, DownloadTaskStatus.failed);
    expect(find.text('失败'), findsOneWidget);
    expect(find.textContaining('Video unavailable'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('浏览器下拉只给能选的，并在条目上标出状态', (tester) async {
    final List<BrowserCookieStatus> statuses = <BrowserCookieStatus>[
      const BrowserCookieStatus(
        kind: BrowserKind.chrome,
        access: BrowserAccess.ready,
        installed: true,
      ),
      const BrowserCookieStatus(
        kind: BrowserKind.safari,
        access: BrowserAccess.needsPermission,
        installed: true,
      ),
      const BrowserCookieStatus(
        kind: BrowserKind.firefox,
        access: BrowserAccess.missing,
        installed: true,
      ),
      const BrowserCookieStatus(kind: BrowserKind.edge, access: BrowserAccess.missing),
      const BrowserCookieStatus(
        kind: BrowserKind.brave,
        access: BrowserAccess.unsupported,
      ),
    ];
    await _pumpPage(
      tester,
      buildController(),
      probe: _FakeBrowserProbe(statuses),
    );

    // 页面里有常驻动画，pumpAndSettle 不会停下来：只推进固定帧数。
    await tester.tap(find.byKey(const Key('downloadCookiesSource')));
    await _settle(tester);
    await tester.tap(find.text('浏览器').last);
    await _settle(tester);

    expect(find.byKey(const Key('downloadCookiesBrowser')), findsOneWidget);

    // 下拉菜单展开后才有条目文案。
    await tester.tap(find.byKey(const Key('downloadCookiesBrowser')));
    await _settle(tester);
    expect(find.text('Safari · 需要磁盘访问权限'), findsWidgets);
    expect(find.text('Firefox · 没找到登录数据'), findsWidgets);
    expect(find.text('Edge · 未安装'), findsWidgets);
    expect(find.text('Brave · 平台不支持'), findsWidgets);

    await tester.tap(find.text('Safari · 需要磁盘访问权限').last);
    await _settle(tester);

    expect(
      find.textContaining('完全磁盘访问权限'),
      findsWidgets,
      reason: '读不到 Safari 数据时必须告诉用户去哪儿授权',
    );
    if (Platform.isMacOS) {
      expect(
        find.byKey(const Key('downloadOpenFullDiskAccess')),
        findsOneWidget,
      );
    }
  });

  testWidgets('登录方式会持久化，下次打开时恢复', (tester) async {
    final AppSettingsRepository settings = AppSettingsRepository(
      preferences: _FakePreferenceStore(),
    );
    final List<BrowserCookieStatus> statuses = <BrowserCookieStatus>[
      const BrowserCookieStatus(
        kind: BrowserKind.chrome,
        access: BrowserAccess.ready,
        installed: true,
      ),
      for (final BrowserKind kind in BrowserKind.values)
        if (kind != BrowserKind.chrome)
          BrowserCookieStatus(kind: kind, access: BrowserAccess.missing),
    ];
    final DownloadController controller = buildController();
    await _pumpPage(
      tester,
      controller,
      probe: _FakeBrowserProbe(statuses),
      settings: settings,
    );

    await tester.tap(find.byKey(const Key('downloadCookiesSource')));
    await _settle(tester);
    await tester.tap(find.text('浏览器').last);
    await _settle(tester);
    // 保存是异步写偏好，等它落盘再断言。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();

    final DownloadCookieOptions saved = await settings
        .loadDownloadCookieOptions();
    expect(saved.source, CookiesSource.browser);
    expect(saved.browser, BrowserKind.chrome);

    // 重新打开页面：设置被读回来。
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpPage(
      tester,
      controller,
      probe: _FakeBrowserProbe(statuses),
      settings: settings,
    );
    expect(find.byKey(const Key('downloadCookiesBrowser')), findsOneWidget);
    expect(find.textContaining('可以使用 Chrome 的登录信息'), findsOneWidget);
  });

  testWidgets('提供画质、字幕与登录方式控件', (tester) async {
    await _pumpPage(tester, buildController());

    expect(find.text('最佳画质'), findsOneWidget);
    expect(find.text('只要声音'), findsOneWidget);
    expect(find.text('同时下载字幕'), findsOneWidget);
    expect(find.text('登录方式'), findsOneWidget);
    expect(find.text('不登录'), findsOneWidget);
  });
}
