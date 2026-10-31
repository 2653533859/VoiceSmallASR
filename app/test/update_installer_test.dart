import 'dart:convert';

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/update/update_checker.dart';
import 'package:vsasr_app/src/update/update_installer.dart';

class _Harness {
  _Harness({this.platform = 'macos', this.executable});

  final String platform;
  final String? executable;

  String? downloadedUrl;
  String? downloadedTo;
  String? extractedArchive;
  String? launchedScript;
  bool exitCalled = false;
  final List<UpdateInstallStage> stages = <UpdateInstallStage>[];
  bool emptyDownload = false;

  late final Directory root = Directory.systemTemp.createTempSync('updinst');

  Future<void> download(
    String url,
    String target,
    void Function(double)? onProgress,
  ) async {
    downloadedUrl = url;
    downloadedTo = target;
    onProgress?.call(0.5);
    final File file = File(target)..parent.createSync(recursive: true);
    file.writeAsStringSync(emptyDownload ? '' : 'fake archive bytes');
  }

  Future<String> extract(String archive, String targetDir) async {
    extractedArchive = archive;
    final Directory target = Directory(targetDir)..createSync(recursive: true);
    if (platform == 'windows') {
      File(p.join(target.path, 'VoiceSmallASR.exe')).writeAsStringSync('new exe');
    } else {
      Directory(
        p.join(target.path, 'VoiceSmallASR.app', 'Contents', 'MacOS'),
      ).createSync(recursive: true);
    }
    return target.path;
  }

  UpdateInstaller build() {
    return UpdateInstaller(
      platform: platform,
      resolvedExecutable:
          executable ?? '/Applications/VoiceSmallASR.app/Contents/MacOS/VoiceSmallASR',
      tempDirectory: root.path,
      downloadDirectory: p.join(root.path, 'Download'),
      downloader: download,
      extractor: extract,
      scriptLauncher: (String script) async {
        launchedScript = script;
        return true;
      },
      onExit: () => exitCalled = true,
    );
  }

  void dispose() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}

AppRelease _release(String url) => AppRelease(
  version: const AppVersion(9, 9, 9),
  downloadUrl: url,
);

void main() {
  test('macOS：下 zip → 解出 .app → 写脚本替换当前 bundle 并退出', () async {
    final _Harness harness = _Harness();
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/dl/VoiceSmallASR-9.9.9.zip'),
      onProgress: (UpdateInstallProgress progress) =>
          harness.stages.add(progress.stage),
    );

    expect(result, isA<UpdateInstallScheduled>());
    expect(harness.downloadedUrl, contains('9.9.9.zip'));
    expect(harness.extractedArchive, endsWith('.zip'));
    expect(harness.exitCalled, isTrue);
    expect(harness.stages, contains(UpdateInstallStage.downloading));
    expect(harness.stages, contains(UpdateInstallStage.extracting));
    expect(harness.stages, contains(UpdateInstallStage.replacing));

    final String script = File(harness.launchedScript!).readAsStringSync();
    expect(script, contains('kill -0'));
    expect(script, contains('ditto'));
    // 替换目标是当前运行的 .app，不是解包出来的临时目录。
    expect(script, contains('/Applications/VoiceSmallASR.app'));
    expect(script, contains('/bin/bash'));
    harness.dispose();
  });

  test('Windows：等进程退出后用 move 覆盖当前 exe', () async {
    final _Harness harness = _Harness(
      platform: 'windows',
      executable: r'C:\Program Files\VoiceSmallASR\VoiceSmallASR.exe',
    );
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/dl/VoiceSmallASR-9.9.9.zip'),
    );

    expect(result, isA<UpdateInstallScheduled>());
    expect(harness.launchedScript, endsWith('.bat'));
    final String script = File(harness.launchedScript!).readAsStringSync();
    expect(script, contains('tasklist'));
    expect(script, contains('move /Y'));
    expect(script, contains(r'C:\Program Files\VoiceSmallASR\VoiceSmallASR.exe'));
    expect(script, contains('start ""'));
    harness.dispose();
  });

  test('Android：只下载并尝试唤起安装界面', () async {
    final _Harness harness = _Harness(platform: 'android');
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/dl/app-9.9.9.apk'),
    );

    expect(result, isA<UpdateInstallDownloaded>());
    final UpdateInstallDownloaded downloaded = result as UpdateInstallDownloaded;
    expect(downloaded.path, endsWith('app-9.9.9.apk'));
    // 非 Android 上 /system/bin/am 必然不存在，不能因为唤起失败就报错。
    expect(downloaded.message, isNotNull);
    harness.dispose();
  });

  test('dmg 不支持自动替换，明确告诉用户', () async {
    final _Harness harness = _Harness();
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/dl/VoiceSmallASR.dmg'),
    );
    expect(result, isA<UpdateInstallFailed>());
    expect((result as UpdateInstallFailed).message, contains('dmg'));
    harness.dispose();
  });

  test('下载到空文件会失败，不会去解包', () async {
    final _Harness harness = _Harness()..emptyDownload = true;
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/dl/VoiceSmallASR-9.9.9.zip'),
    );
    expect(result, isA<UpdateInstallFailed>());
    expect((result as UpdateInstallFailed).message, contains('空的'));
    expect(harness.extractedArchive, isNull);
    harness.dispose();
  });

  test('地址不是 http/https 直接拒绝', () async {
    final _Harness harness = _Harness();
    final UpdateInstallResult result = await harness.build().install(
      _release('ftp://example.com/a.zip'),
    );
    expect(result, isA<UpdateInstallFailed>());
    expect((result as UpdateInstallFailed).message, contains('无效'));
    harness.dispose();
  });

  test('不支持的平台不硬来', () async {
    final _Harness harness = _Harness(platform: 'fuchsia');
    final UpdateInstallResult result = await harness.build().install(
      _release('https://example.com/a.zip'),
    );
    expect(result, isA<UpdateInstallFailed>());
    expect((result as UpdateInstallFailed).message, contains('不支持'));
    harness.dispose();
  });

  test('脚本启动失败时不退出应用', () async {
    final _Harness harness = _Harness();
    final UpdateInstaller installer = UpdateInstaller(
      platform: 'macos',
      resolvedExecutable:
          '/Applications/VoiceSmallASR.app/Contents/MacOS/VoiceSmallASR',
      tempDirectory: harness.root.path,
      downloader: harness.download,
      extractor: harness.extract,
      scriptLauncher: (_) async => false,
      onExit: () => harness.exitCalled = true,
    );
    // 直接单独构造一个会失败的：上面 downloader 复用了 harness 的实现。
    final UpdateInstallResult result = await installer.install(
      _release('https://example.com/a.zip'),
    );
    expect(result, isA<UpdateInstallFailed>());
    expect(harness.exitCalled, isFalse);
    harness.dispose();
  });

  test('真解包：zip 能解开，路径穿越被挡下', () async {
    final Directory dir = Directory.systemTemp.createTempSync('updzip');
    final Archive archive = Archive()
      ..addFile(
        ArchiveFile('VoiceSmallASR.app/Contents/MacOS/app', 4, <int>[1, 2, 3, 4]),
      )
      ..addFile(ArchiveFile('__MACOSX/._junk', 2, <int>[9, 9]))
      ..addFile(ArchiveFile('../../escaped.txt', 2, <int>[7, 7]));
    final File zip = File(p.join(dir.path, 'a.zip'))
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    final Directory out = Directory(p.join(dir.path, 'out'));

    final String root = await extractArchiveFile(zip.path, out.path);
    expect(
      File(
        p.join(root, 'VoiceSmallASR.app', 'Contents', 'MacOS', 'app'),
      ).existsSync(),
      isTrue,
    );
    // 穿越出去的文件被压平到解包目录里，不会写到外面。
    expect(File(p.join(root, 'escaped.txt')).existsSync(), isTrue);
    expect(File(p.join(dir.path, 'escaped.txt')).existsSync(), isFalse);
    expect(File(p.join(root, '__MACOSX', '._junk')).existsSync(), isFalse);
    dir.deleteSync(recursive: true);
  });

  test('服务器少发字节时算失败，且不留下半截文件', () async {
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      try {
        // 声明 64 字节却只给 4 个，模拟连接中途断掉。
        request.response.headers.contentLength = 64;
        request.response.add(utf8.encode('half'));
        await request.response.close();
      } on Object {
        // 服务端会为「实发少于声明」自己抛 HttpException——那正是本例要造的条件，
        // 不该让服务端回调里的异常算作用例失败。
      }
    });

    final Directory dir = Directory.systemTemp.createTempSync('updinst_half');
    addTearDown(() => dir.deleteSync(recursive: true));
    final String target = p.join(dir.path, 'a.zip');

    await expectLater(
      downloadToFile('http://127.0.0.1:${server.port}/a.zip', target, null),
      throwsA(anything),
    );
    expect(File(target).existsSync(), isFalse, reason: '半截文件必须删掉');
  });
}
