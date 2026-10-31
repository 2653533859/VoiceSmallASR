/// 页面级文案：资料库页、下载页，以及这两页上出现的枚举展示名。
///
/// 单独成文件，让 [AppStrings] 本体保持"外壳那一圈"的小体积；页面越铺越开时
/// 只改这里。
///
/// 原则：中文一律与迁移前的字面量**逐字一致**。既有测试断言的正是这些字，
/// 加语言功能不该顺手改中文——那会让"翻译"变成"重写"。
library;

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';

/// 资料库页。
extension AppStringsLibrary on AppStrings {
  /// 没打开资料库、或路径推不出名字时的标题。
  String get libraryTitle => pick(zh: '媒体资料库', en: 'Media library');

  String libraryCount(int count) => pick(
    zh: '$count 个媒体',
    en: count == 1 ? '1 item' : '$count items',
  );

  String get libraryRefresh => pick(zh: '刷新', en: 'Refresh');
  String get libraryAddVideo => pick(zh: '加入视频', en: 'Add video');
  String get librarySwitchMenu => pick(zh: '切换资料库', en: 'Switch library');
  String get libraryRecents => pick(zh: '最近打开', en: 'Recently opened');
  String get libraryOpenOther =>
      pick(zh: '打开其他资料库…', en: 'Open another library…');
  String get libraryCreateNew =>
      pick(zh: '新建资料库…', en: 'New library…');

  String libraryOpenFailedReason(String reason) =>
      pick(zh: '打不开这个资料库：$reason', en: 'Could not open this library: $reason');
  String get libraryRemoveFromList =>
      pick(zh: '从列表移除', en: 'Remove from list');

  String get libraryOpenFailed =>
      pick(zh: '资料库打开失败', en: 'The library could not be opened');
  String get libraryChooseAnother =>
      pick(zh: '换一个资料库', en: 'Choose another library');
  String get libraryCreate => pick(zh: '新建资料库', en: 'New library');
  String get libraryOpen => pick(zh: '打开资料库', en: 'Open library');

  String get libraryEmptyFirstRun => pick(
    zh: '打开一个资料库，或直接新建一个',
    en: 'Open a library, or create a new one',
  );
  String get libraryEmptyReady =>
      pick(zh: '这个资料库还是空的', en: 'This library is empty yet');

  String get libraryIntro => pick(
    zh: '资料库是一个普通文件夹，媒体只保存引用，不会复制大视频。'
        '也支持直接打开 Vimpo 的 .vimpo 资料库。',
    en: 'A library is just a folder. Media is referenced, not copied, so large '
        'videos stay where they are. Vimpo .vimpo libraries open directly, too.',
  );

  /// 删除失败（废纸篓不可用或系统拒绝）时的说明。
  String libraryKeptAfterFailure(String description) =>
      pick(zh: '$description。条目还在，没有删除。', en: '$description. The item is still here; nothing was deleted.');
}

/// 下载页。
extension AppStringsDownload on AppStrings {
  String get downloadEnqueue => pick(zh: '下载', en: 'Download');

  String get downloadYtDlpReady => pick(zh: 'yt-dlp 已就绪', en: 'yt-dlp is ready');
  String get downloadYtDlpUnavailable =>
      pick(zh: 'yt-dlp 不可用', en: 'yt-dlp is unavailable');
  String get downloadChecking => pick(zh: '正在检查…', en: 'Checking…');
  String get downloadDeployYtDlp =>
      pick(zh: '下载 yt-dlp', en: 'Download yt-dlp');
  String get downloadRecheck => pick(zh: '重新检查', en: 'Check again');

  String get downloadUrlHint => pick(
    zh: '粘贴视频链接，回车加入下载队列',
    en: 'Paste a video link, then press Return to queue it',
  );
  String get downloadWithSubtitles =>
      pick(zh: '同时下载字幕', en: 'Also download subtitles');
  String get downloadLoginMethod => pick(zh: '登录方式', en: 'Sign-in');
  String get downloadPickCookiesFile =>
      pick(zh: '选择 cookies 文件', en: 'Choose a cookies file');

  String downloadDetectingCookies(String browser) => pick(
    zh: '正在检测 $browser 的登录信息…',
    en: 'Checking sign-in data for $browser…',
  );

  String get downloadOpenFullDiskAccess => pick(
    zh: '打开系统设置的「完全磁盘访问权限」',
    en: 'Open Full Disk Access in System Settings',
  );
  String get downloadLoginReminder => pick(
    zh: '下载前先在浏览器里登录该网站。',
    en: 'Sign in to that site in your browser before downloading.',
  );

  String get downloadEmptyTitle =>
      pick(zh: '粘贴链接开始下载', en: 'Paste a link to start downloading');
  String get downloadEmptyBody => pick(
    zh: '下载后的视频会登记进资料库，只在库中保存引用，不会复制一份。',
    en: 'Finished downloads are added to the library as references; '
        'no second copy is made.',
  );

  String get downloadCancel => pick(zh: '取消', en: 'Cancel');
  String get downloadRemove => pick(zh: '移除', en: 'Remove');
  String get downloadRetry => pick(zh: '重试', en: 'Retry');
  String get downloadShowInLibrary =>
      pick(zh: '在资料库中显示', en: 'Show in library');

  String downloadEta(String eta) => pick(zh: '剩余 $eta', en: '$eta left');
  String downloadSubtitleCount(int count) => pick(
    zh: '$count 条字幕',
    en: count == 1 ? '1 subtitle' : '$count subtitles',
  );

  /// 浏览器下拉项后面的状态后缀。就绪时不加后缀——那是噪音。
  String browserStatusSuffix(BrowserAccess access, {bool installed = false}) =>
      switch (access) {
        BrowserAccess.ready => '',
        BrowserAccess.needsPermission => pick(
          zh: ' · 需要磁盘访问权限',
          en: ' · needs disk access',
        ),
        BrowserAccess.missing => installed
            ? pick(zh: ' · 没找到登录数据', en: ' · no sign-in data')
            : pick(zh: ' · 未安装', en: ' · not installed'),
        BrowserAccess.unsupported => pick(
          zh: ' · 平台不支持',
          en: ' · unsupported platform',
        ),
      };
}

/// 画质选项的展示名。中文取枚举自带的 [DownloadFormat.label]，两边不会漂。
extension DownloadFormatStrings on DownloadFormat {
  String labelIn(AppStrings strings) => switch (this) {
    DownloadFormat.bestVideo => strings.pick(
      zh: DownloadFormat.bestVideo.label,
      en: 'Best quality',
    ),
    DownloadFormat.audioOnly => strings.pick(
      zh: DownloadFormat.audioOnly.label,
      en: 'Audio only',
    ),
  };
}

/// 登录来源的展示名。
extension CookiesSourceStrings on CookiesSource {
  String labelIn(AppStrings strings) => switch (this) {
    CookiesSource.none => strings.pick(zh: CookiesSource.none.label, en: 'No sign-in'),
    CookiesSource.browser => strings.pick(
      zh: CookiesSource.browser.label,
      en: 'Browser',
    ),
    CookiesSource.file => strings.pick(
      zh: CookiesSource.file.label,
      en: 'Cookies file',
    ),
  };
}

/// 任务状态标签。
extension DownloadTaskStatusStrings on DownloadTaskStatus {
  String labelIn(AppStrings strings) => switch (this) {
    DownloadTaskStatus.queued => strings.pick(
      zh: DownloadTaskStatus.queued.label,
      en: 'Queued',
    ),
    DownloadTaskStatus.preparing => strings.pick(
      zh: DownloadTaskStatus.preparing.label,
      en: 'Preparing',
    ),
    DownloadTaskStatus.downloading => strings.pick(
      zh: DownloadTaskStatus.downloading.label,
      en: 'Downloading',
    ),
    DownloadTaskStatus.processing => strings.pick(
      zh: DownloadTaskStatus.processing.label,
      en: 'Post-processing',
    ),
    DownloadTaskStatus.done => strings.pick(
      zh: DownloadTaskStatus.done.label,
      en: 'Done',
    ),
    DownloadTaskStatus.failed => strings.pick(
      zh: DownloadTaskStatus.failed.label,
      en: 'Failed',
    ),
    DownloadTaskStatus.cancelled => strings.pick(
      zh: DownloadTaskStatus.cancelled.label,
      en: 'Cancelled',
    ),
  };
}

/// 浏览器登录信息的说明文字。中文直接复用 [BrowserCookieStatus.hint]，
/// 免得同一句话写两遍、改一处忘一处。
extension BrowserCookieStatusStrings on BrowserCookieStatus {
  String hintIn(AppStrings strings, {String platform = 'macos'}) =>
      strings.pick(zh: hint(platform: platform), en: _hintEn(platform));

  String _hintEn(String platform) => switch (access) {
    BrowserAccess.ready => 'Can use the sign-in data from ${kind.label}',
    BrowserAccess.needsPermission => platform == 'macos'
        ? 'macOS does not let this app read ${kind.label} data. '
            'Turn this app on under System Settings › Privacy & Security › '
            'Full Disk Access.'
        : 'Cannot read ${kind.label} sign-in data: the browser may be holding '
            'the file, or permission is missing. Quit ${kind.label} and retry.',
    BrowserAccess.missing => installed
        ? '${kind.label} is installed, but no sign-in data was found: sign in '
            'to that site in the browser first'
        : '${kind.label} is not installed',
    BrowserAccess.unsupported =>
      'Reading ${kind.label} sign-in data is not supported on this platform',
  };
}
