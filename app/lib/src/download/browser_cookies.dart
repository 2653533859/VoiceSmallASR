/// 浏览器登录信息（cookie）来源。
///
/// 会员、年龄限制、仅关注者可见的视频，不带上登录信息 yt-dlp 就下不下来。
/// 这一层解决三件事：
/// 1. **只把装了的浏览器给用户选** —— 列一堆没装的浏览器只会让人白试；
/// 2. **macOS 的「完全磁盘访问权限」** —— Safari / Chrome 的 cookie 库在受保护
///    目录里，没授权时读不了，要明确告诉用户去哪儿开，而不是让它静默失败；
/// 3. **失败后降级** —— 读不到登录信息（权限/被占用/加密）时改为不登录重试；
///    站点要求登录时不重试，直接告诉用户去浏览器里登录。
///
/// cookie 数据库本身**不由本应用解密**：跨平台没有可靠做法，交给 yt-dlp 的
/// `--cookies-from-browser`。这里只负责"选哪个、能不能读、失败了怎么办"。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// 支持的浏览器。
enum BrowserKind {
  safari,
  chrome,
  edge,
  firefox,
  brave;

  String get label => switch (this) {
    BrowserKind.safari => 'Safari',
    BrowserKind.chrome => 'Chrome',
    BrowserKind.edge => 'Edge',
    BrowserKind.firefox => 'Firefox',
    BrowserKind.brave => 'Brave',
  };

  /// 传给 yt-dlp `--cookies-from-browser` 的名字。
  String get ytDlpName => label;

  /// 从存储的浏览器名反查；认不出返回 null（让调用方退回默认值）。
  static BrowserKind? tryParse(String? value) {
    final String name = (value ?? '').trim().toLowerCase();
    if (name.isEmpty) return null;
    for (final BrowserKind kind in BrowserKind.values) {
      if (name == kind.label.toLowerCase() || name == kind.name) return kind;
    }
    return null;
  }
}

/// 浏览器登录信息的可用状态。
enum BrowserAccess {
  /// 找到 cookie 数据且能打开。
  ready,

  /// 找到了，但被系统拒绝读取（macOS 完全磁盘访问 / 钥匙串）。
  needsPermission,

  /// 没装，或装了但没有可用的登录数据。
  missing,

  /// 当前平台不支持这个浏览器。
  unsupported,
}

/// 一个浏览器的探测结果。
class BrowserCookieStatus {
  const BrowserCookieStatus({
    required this.kind,
    required this.access,
    this.installed = false,
  });

  final BrowserKind kind;
  final BrowserAccess access;

  /// 配置目录存在（哪怕还没有登录数据）。
  final bool installed;

  bool get usable => access == BrowserAccess.ready;

  /// 状态说明。平台不同措辞不同：macOS 要指向「完全磁盘访问权限」。
  String hint({String platform = 'macos'}) => switch (access) {
    BrowserAccess.ready => '可以使用 ${kind.label} 的登录信息',
    BrowserAccess.needsPermission => platform == 'macos'
        ? 'macOS 不允许读取 ${kind.label} 的数据。'
            '在「系统设置 › 隐私与安全性 › 完全磁盘访问权限」中打开本应用的开关。'
        : '无法读取 ${kind.label} 的登录数据：可能被浏览器占用，或权限不足。'
            '关闭 ${kind.label} 后重试。',
    BrowserAccess.missing => installed
        ? '${kind.label} 已安装，但没找到登录数据：先在浏览器里登录该网站再回来'
        : '未安装 ${kind.label}',
    BrowserAccess.unsupported => '当前平台不支持读取 ${kind.label} 的登录信息',
  };
}

/// 探测接口。测试注入替身，生产走文件系统。
abstract interface class BrowserCookieProbe {
  Future<List<BrowserCookieStatus>> probe(List<BrowserKind> kinds);
}

/// 按文件系统的真实情况探测：看浏览器配置目录在不在、cookie 库能不能打开。
///
/// 不解密、不复制、不上传任何数据——只是"能不能读"的一次性判断。
class FileSystemBrowserCookieProbe implements BrowserCookieProbe {
  const FileSystemBrowserCookieProbe({
    required this.homeDirectory,
    required this.platform,
  });

  /// 用户主目录。桌面端由调用方给出（Linux 还要看 `HOME`）。
  final Directory homeDirectory;

  /// `Platform.operatingSystem` 的值，测试可注入。
  final String platform;

  @override
  Future<List<BrowserCookieStatus>> probe(List<BrowserKind> kinds) async =>
      <BrowserCookieStatus>[
        for (final BrowserKind kind in kinds) _statusOf(kind),
      ];

  BrowserCookieStatus _statusOf(BrowserKind kind) {
    final List<String> roots = profileRoots(kind);
    if (roots.isEmpty) {
      return BrowserCookieStatus(
        kind: kind,
        access: BrowserAccess.unsupported,
      );
    }
    bool installed = false;
    for (final String root in roots) {
      final Directory directory = Directory(p.join(homeDirectory.path, root));
      if (!directory.existsSync()) continue;
      installed = true;
      for (final String file in cookieFilesUnder(kind, directory.path)) {
        final File cookieFile = File(file);
        if (!cookieFile.existsSync()) continue;
        try {
          // 只试探能不能读：打开后立刻关闭，不读内容。
          cookieFile.openSync(mode: FileMode.read).closeSync();
          return BrowserCookieStatus(
            kind: kind,
            access: BrowserAccess.ready,
            installed: true,
          );
        } on FileSystemException {
          return BrowserCookieStatus(
            kind: kind,
            access: BrowserAccess.needsPermission,
            installed: true,
          );
        } on OSError {
          return BrowserCookieStatus(
            kind: kind,
            access: BrowserAccess.needsPermission,
            installed: true,
          );
        }
      }
    }
    return BrowserCookieStatus(
      kind: kind,
      access: BrowserAccess.missing,
      installed: installed,
    );
  }

  /// 浏览器配置目录（相对主目录）。空列表表示该平台不支持。
  List<String> profileRoots(BrowserKind kind) => switch (platform) {
    'macos' => switch (kind) {
      BrowserKind.safari => <String>['Library/Cookies'],
      BrowserKind.chrome => <String>[
        'Library/Application Support/Google/Chrome',
      ],
      BrowserKind.edge => <String>[
        'Library/Application Support/Microsoft Edge',
      ],
      BrowserKind.firefox => <String>['Library/Application Support/Firefox'],
      BrowserKind.brave => <String>[
        'Library/Application Support/BraveSoftware/Brave-Browser',
      ],
    },
    'linux' => switch (kind) {
      BrowserKind.safari => const <String>[],
      BrowserKind.chrome => <String>['.config/google-chrome'],
      BrowserKind.edge => <String>['.config/microsoft-edge'],
      BrowserKind.firefox => <String>[
        '.mozilla/firefox',
        '.var/app/org.mozilla.firefox/.mozilla/firefox',
      ],
      BrowserKind.brave => <String>['.config/BraveSoftware/Brave-Browser'],
    },
    'windows' => switch (kind) {
      BrowserKind.safari => const <String>[],
      BrowserKind.chrome => <String>['AppData/Local/Google/Chrome/User Data'],
      BrowserKind.edge => <String>['AppData/Local/Microsoft/Edge/User Data'],
      BrowserKind.firefox => <String>['AppData/Roaming/Mozilla/Firefox'],
      BrowserKind.brave => <String>[
        'AppData/Local/BraveSoftware/Brave-Browser/User Data',
      ],
    },
    // 移动端浏览器是沙盒化的，读不到别的 App 的 cookie。
    _ => const <String>[],
  };

  /// 配置目录下可能的 cookie 库路径。
  ///
  /// Chromium 系的 profile 名不固定（Default / Profile 1 / …），Firefox 也把
  /// `cookies.sqlite` 放在随机名的 profile 目录里，所以额外扫一层子目录。
  List<String> cookieFilesUnder(BrowserKind kind, String root) {
    final List<String> direct = switch (kind) {
      BrowserKind.safari => <String>[p.join(root, 'Cookies.binarycookies')],
      BrowserKind.firefox => <String>[p.join(root, 'cookies.sqlite')],
      _ => <String>[p.join(root, 'Default', 'Cookies'), p.join(root, 'Cookies')],
    };
    final List<String> scanned = <String>[];
    try {
      final List<FileSystemEntity> entries = Directory(root).listSync();
      final String fileName = switch (kind) {
        BrowserKind.firefox => 'cookies.sqlite',
        BrowserKind.safari => 'Cookies.binarycookies',
        _ => 'Cookies',
      };
      for (final FileSystemEntity entry in entries) {
        if (entry is! Directory) continue;
        scanned.add(p.join(entry.path, fileName));
        if (scanned.length >= 8) break;
      }
    } on FileSystemException {
      // 列目录被拒（完全磁盘访问未授权）时，交给下面的候选路径判断。
    } on OSError {
      // 同上。
    }
    return <String>[...direct, ...scanned];
  }
}

/// 下载失败与登录信息的关系。
enum CookieFailureKind {
  /// 与登录信息无关（网络、格式、站点错误等）。
  none,

  /// 站点要求登录：会员、年龄限制、仅关注者可见、私有视频。
  needsSignIn,

  /// 读不到浏览器的登录信息：权限被拒、数据库被占用、加密解不开。
  cookieReadFailed,
}

/// 从 yt-dlp 的报错判断该走哪条分支。
///
/// 只在真的用了 cookie 时才可能返回 [CookieFailureKind.cookieReadFailed]——
/// 不登录下载时不会因为 cookie 出问题。
CookieFailureKind classifyCookieFailure(String? message, {bool usedCookies = true}) {
  final String text = (message ?? '').trim().toLowerCase();
  if (text.isEmpty) return CookieFailureKind.none;

  const List<String> readFailures = <String>[
    'cookies-from-browser',
    'could not copy',
    'couldn\'t copy',
    'error extracting cookies',
    'failed to decrypt',
    'permission denied',
    'operation not permitted',
    'database is locked',
    'no cookies',
    'couldn\'t find',
    'could not find',
    'unsupported browser',
    '读取登录信息',
  ];
  if (usedCookies) {
    for (final String marker in readFailures) {
      if (text.contains(marker)) return CookieFailureKind.cookieReadFailed;
    }
  }

  const List<String> signInMarkers = <String>[
    'sign in',
    'signin',
    'log in',
    'login',
    'registered users',
    'members-only',
    'members only',
    'member-only',
    'subscribers',
    'confirm your age',
    'age verification',
    'private video',
    'join this channel',
    'authentication',
    '需要登录',
    '会员',
  ];
  for (final String marker in signInMarkers) {
    if (text.contains(marker)) return CookieFailureKind.needsSignIn;
  }
  return CookieFailureKind.none;
}

/// 失败时给用户的一句话说明；为 null 表示不需要额外说明。
String? cookieFailureHint(
  CookieFailureKind kind, {
  String? browserLabel,
  String platform = 'macos',
}) {
  final String? browser = browserLabel?.trim().isNotEmpty == true
      ? browserLabel!.trim()
      : null;
  return switch (kind) {
    CookieFailureKind.none => null,
    CookieFailureKind.needsSignIn => browser == null
        ? '这个视频需要登录才能下载：先在浏览器里登录该网站，再重试或换一个浏览器。'
        : '这个视频需要登录才能下载：在 $browser 中登录该网站后重试，或换一个浏览器。',
    CookieFailureKind.cookieReadFailed => platform == 'macos'
        ? '未能读取 ${browser ?? '浏览器'} 的登录信息，已改为不登录下载。'
            '如需带登录下载，在「系统设置 › 隐私与安全性 › 完全磁盘访问权限」中允许本应用后重试。'
        : '未能读取 ${browser ?? '浏览器'} 的登录信息，已改为不登录下载。'
            '如需带登录下载，关闭 ${browser ?? '该浏览器'} 后重试。',
  };
}

/// macOS「完全磁盘访问权限」设置页的系统 URL。
const String kMacOSFullDiskAccessUrl =
    'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles';

/// 打开系统设置的「完全磁盘访问权限」页。
///
/// macOS 只允许在系统设置里授权，应用内没有 API 可开关，只能把用户送过去
/// （Vimpo 也是这么做的）。其它平台没有这一项，返回 false。
Future<bool> openFullDiskAccessSettings({
  String platform = 'macos',
  Future<bool> Function(String url)? launcher,
}) async {
  if (platform != 'macos') return false;
  final Future<bool> Function(String url) open =
      launcher ??
      (String url) async {
        try {
          final ProcessResult result = await Process.run('open', <String>[url]);
          return result.exitCode == 0;
        } on Object {
          return false;
        }
      };
  return open(kMacOSFullDiskAccessUrl);
}
