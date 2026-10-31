import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/download/browser_cookies.dart';

void main() {
  group('浏览器登录信息探测', () {
    test('找到 cookie 库且能打开时可用', () async {
      final Directory home = Directory.systemTemp.createTempSync(
        'browser_cookies_home',
      );
      addTearDown(() => home.deleteSync(recursive: true));
      _seedChromium(home, 'Google/Chrome', readable: true);

      final FileSystemBrowserCookieProbe probe = FileSystemBrowserCookieProbe(
        homeDirectory: home,
        platform: 'macos',
      );
      final List<BrowserCookieStatus> statuses = await probe.probe(
        BrowserKind.values,
      );
      final BrowserCookieStatus chrome = _of(statuses, BrowserKind.chrome);
      expect(chrome.access, BrowserAccess.ready);
      expect(chrome.usable, isTrue);
      expect(chrome.installed, isTrue);
      // Safari 目录没造出来 → 未安装。
      expect(_of(statuses, BrowserKind.safari).access, BrowserAccess.missing);
    });

    test('装了但没登录数据时不算可用，会和"未安装"区分开', () async {
      final Directory home = Directory.systemTemp.createTempSync(
        'browser_cookies_empty',
      );
      addTearDown(() => home.deleteSync(recursive: true));
      Directory(
        '${home.path}/Library/Application Support/Google/Chrome',
      ).createSync(recursive: true);

      final List<BrowserCookieStatus> statuses =
          await FileSystemBrowserCookieProbe(
            homeDirectory: home,
            platform: 'macos',
          ).probe(<BrowserKind>[BrowserKind.chrome]);
      final BrowserCookieStatus chrome = _of(statuses, BrowserKind.chrome);
      expect(chrome.access, BrowserAccess.missing);
      expect(chrome.installed, isTrue);
      expect(chrome.hint(), contains('没找到登录数据'));
    });

    test('平台不支持的浏览器直接标为不支持', () async {
      final Directory home = Directory.systemTemp.createTempSync(
        'browser_cookies_linux',
      );
      addTearDown(() => home.deleteSync(recursive: true));
      final List<BrowserCookieStatus> statuses =
          await FileSystemBrowserCookieProbe(
            homeDirectory: home,
            platform: 'linux',
          ).probe(<BrowserKind>[BrowserKind.safari, BrowserKind.chrome]);
      expect(_of(statuses, BrowserKind.safari).access, BrowserAccess.unsupported);
      expect(_of(statuses, BrowserKind.safari).usable, isFalse);
      // Linux 上 Chrome 走 ~/.config 而不是 ~/Library。
      expect(_of(statuses, BrowserKind.chrome).access, BrowserAccess.missing);
    });

    test('移动端读不到别的 App 的 cookie', () async {
      final Directory home = Directory.systemTemp.createTempSync(
        'browser_cookies_mobile',
      );
      addTearDown(() => home.deleteSync(recursive: true));
      final List<BrowserCookieStatus> statuses =
          await FileSystemBrowserCookieProbe(
            homeDirectory: home,
            platform: 'android',
          ).probe(BrowserKind.values);
      expect(
        statuses.every(
          (BrowserCookieStatus status) =>
              status.access == BrowserAccess.unsupported,
        ),
        isTrue,
      );
    });

    test('cookie 库存在但打不开时判定为需要权限（macOS 完全磁盘访问）', () async {
      final Directory home = Directory.systemTemp.createTempSync(
        'browser_cookies_denied',
      );
      addTearDown(() => home.deleteSync(recursive: true));
      // 把 cookie 库设为不可读，模拟 macOS 未授权「完全磁盘访问权限」。
      final Directory profile = Directory(
        '${home.path}/Library/Application Support/Google/Chrome/Default',
      )..createSync(recursive: true);
      final File cookies = File('${profile.path}/Cookies')
        ..writeAsStringSync('cookie-db');
      Process.runSync('chmod', <String>['000', cookies.path]);
      // 以 root 运行时 chmod 拦不住读取，这条断言没有意义，直接跳过。
      try {
        cookies.openSync(mode: FileMode.read).closeSync();
        markTestSkipped('当前用户能读任意文件，无法模拟权限被拒');
      } on FileSystemException {
        // 预期的：读不了。
      }

      final List<BrowserCookieStatus> statuses =
          await FileSystemBrowserCookieProbe(
            homeDirectory: home,
            platform: 'macos',
          ).probe(<BrowserKind>[BrowserKind.chrome]);
      final BrowserCookieStatus chrome = _of(statuses, BrowserKind.chrome);
      expect(chrome.access, BrowserAccess.needsPermission);
      expect(chrome.usable, isFalse);
      expect(chrome.hint(), contains('完全磁盘访问权限'));
      expect(
        chrome.hint(platform: 'linux'),
        isNot(contains('完全磁盘访问权限')),
      );
    });

    test('浏览器名与 yt-dlp 参数名可以对得上，认不出时返回 null', () {
      expect(BrowserKind.chrome.ytDlpName, 'Chrome');
      expect(BrowserKind.tryParse('Safari'), BrowserKind.safari);
      expect(BrowserKind.tryParse('chrome'), BrowserKind.chrome);
      expect(BrowserKind.tryParse('vivaldi'), isNull);
      expect(BrowserKind.tryParse(''), isNull);
    });
  });

  group('下载失败的登录信息归类', () {
    test('读不到 cookie 时归为读取失败', () {
      expect(
        classifyCookieFailure(
          'yt-dlp 下载失败：Error extracting cookies from Safari: Permission denied',
        ),
        CookieFailureKind.cookieReadFailed,
      );
      expect(
        classifyCookieFailure('Could not copy Chrome cookie database'),
        CookieFailureKind.cookieReadFailed,
      );
      expect(
        classifyCookieFailure('database is locked'),
        CookieFailureKind.cookieReadFailed,
      );
    });

    test('没带 cookie 下载时不把权限类错误算成 cookie 问题', () {
      expect(
        classifyCookieFailure(
          'Permission denied',
          usedCookies: false,
        ),
        CookieFailureKind.none,
      );
    });

    test('站点要求登录时归为需要登录', () {
      expect(
        classifyCookieFailure('Sign in to confirm your age'),
        CookieFailureKind.needsSignIn,
      );
      expect(
        classifyCookieFailure('Private video. Sign in if you have access'),
        CookieFailureKind.needsSignIn,
      );
      expect(
        classifyCookieFailure('This video is only available for registered users'),
        CookieFailureKind.needsSignIn,
      );
      expect(
        classifyCookieFailure('Join this channel to get access to members-only content'),
        CookieFailureKind.needsSignIn,
      );
    });

    test('与登录无关的失败不归类', () {
      expect(classifyCookieFailure(null), CookieFailureKind.none);
      expect(classifyCookieFailure(''), CookieFailureKind.none);
      expect(
        classifyCookieFailure('yt-dlp 下载失败（退出码 1）'),
        CookieFailureKind.none,
      );
      expect(
        classifyCookieFailure('Video unavailable'),
        CookieFailureKind.none,
      );
    });

    test('提示文案区分"去浏览器登录"与"已改为不登录下载"', () {
      final String? needsSignIn = cookieFailureHint(
        CookieFailureKind.needsSignIn,
        browserLabel: 'Safari',
      );
      expect(needsSignIn, contains('在 Safari 中登录该网站后重试'));

      final String? readFailed = cookieFailureHint(
        CookieFailureKind.cookieReadFailed,
        browserLabel: 'Safari',
      );
      expect(readFailed, contains('已改为不登录下载'));
      expect(readFailed, contains('完全磁盘访问权限'));

      // 非 macOS 不说"完全磁盘访问权限"，改说关掉浏览器重试。
      final String? linuxHint = cookieFailureHint(
        CookieFailureKind.cookieReadFailed,
        browserLabel: 'Chrome',
        platform: 'linux',
      );
      expect(linuxHint, isNot(contains('完全磁盘访问权限')));
      expect(linuxHint, contains('关闭 Chrome 后重试'));

      expect(cookieFailureHint(CookieFailureKind.none), isNull);
    });
  });

  test('打开系统设置只在 macOS 有动作，其它平台直接返回 false', () async {
    final List<String> opened = <String>[];
    final bool onMac = await openFullDiskAccessSettings(
      launcher: (String url) async {
        opened.add(url);
        return true;
      },
    );
    expect(onMac, isTrue);
    expect(opened.single, kMacOSFullDiskAccessUrl);

    final bool onLinux = await openFullDiskAccessSettings(
      platform: 'linux',
      launcher: (String url) async => true,
    );
    expect(onLinux, isFalse);
  });
}

BrowserCookieStatus _of(
  List<BrowserCookieStatus> statuses,
  BrowserKind kind,
) => statuses.firstWhere((BrowserCookieStatus status) => status.kind == kind);

/// 造一个 Chromium 系浏览器的 profile 目录与 cookie 库。
void _seedChromium(
  Directory home,
  String root, {
  required bool readable,
}) {
  final Directory profile = Directory(
    '${home.path}/Library/Application Support/$root/Default',
  )..createSync(recursive: true);
  final File cookies = File('${profile.path}/Cookies')
    ..writeAsStringSync('cookie-db');
  if (!readable) {
    // 权限位只是模拟手段：真正被系统拒绝时是 openSync 抛异常，
    // 这条路径用"文件可读"验证 ready 分支即可。
    cookies.writeAsStringSync('cookie-db');
  }
}
