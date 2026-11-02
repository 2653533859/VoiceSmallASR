/// 在线下载模块的数据模型：外部工具状态、下载选项与任务。
library;

import 'package:vsasr_app/src/download/browser_cookies.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';

/// 需要外部可执行文件的工具。
enum ExternalTool {
  ytDlp,
  ffmpeg,
  ffprobe;

  String get commandName => switch (this) {
    ExternalTool.ytDlp => 'yt-dlp',
    ExternalTool.ffmpeg => 'ffmpeg',
    ExternalTool.ffprobe => 'ffprobe',
  };

  /// 覆盖该工具路径的环境变量名。
  String get pathEnvironmentVariable => switch (this) {
    ExternalTool.ytDlp => 'VSASR_YTDLP_PATH',
    ExternalTool.ffmpeg => 'VSASR_FFMPEG_PATH',
    ExternalTool.ffprobe => 'VSASR_FFPROBE_PATH',
  };

  /// 探测版本用的参数。ffmpeg / ffprobe 只认单横线的 `-version`，
  /// 给 `--version` 会报「Unrecognized option」并以非 0 退出，等于永远探测不到。
  List<String> get versionArguments => switch (this) {
    ExternalTool.ytDlp => const <String>['--version'],
    ExternalTool.ffmpeg || ExternalTool.ffprobe => const <String>['-version'],
  };
}

/// 工具解析结果。[path] 为空表示没找到。
class ToolResolution {
  const ToolResolution({
    required this.tool,
    this.path,
    this.version,
    this.source,
    this.message,
  });

  final ExternalTool tool;
  final String? path;

  /// 版本命令（见 [ExternalTool.versionArguments]）输出的首行，失败时为空。
  final String? version;

  /// 来源说明，用于界面展示（配置 / 已部署 / PATH / Homebrew）。
  final String? source;

  /// 找不到时的中文指引。
  final String? message;

  bool get available => path != null && path!.isNotEmpty;

  static ToolResolution missing(
    ExternalTool tool, {
    String message = '未找到可执行文件',
  }) => ToolResolution(tool: tool, message: message);
}

/// 下载产物的形态。
enum DownloadFormat {
  /// 最佳画质（视频 + 音频合并）。
  bestVideo,

  /// 只要音频，省时间也省空间，转写够用。
  audioOnly;

  String get label => switch (this) {
    DownloadFormat.bestVideo => '最佳画质',
    DownloadFormat.audioOnly => '只要声音',
  };

  /// yt-dlp 的 `-f` 表达式。
  String get selector => switch (this) {
    DownloadFormat.bestVideo => 'bv*+ba/b',
    DownloadFormat.audioOnly => 'ba/b',
  };
}

/// cookies 来源。年龄限制或登录可见的视频需要它。
enum CookiesSource {
  none,
  browser,
  file;

  String get label => switch (this) {
    CookiesSource.none => '不登录',
    CookiesSource.browser => '浏览器',
    CookiesSource.file => 'cookies 文件',
  };
}

/// 会持久化的登录信息设置：只有这三项跨会话保留。
///
/// 画质、字幕语言、输出目录属于"这一批怎么下"，每次进页面重选，
/// 不写进偏好——否则上次的选择会在几天后莫名其妙地生效。
class DownloadCookieOptions {
  const DownloadCookieOptions({
    this.source = CookiesSource.none,
    this.browser,
    this.file,
  });

  final CookiesSource source;

  /// 选了浏览器时的浏览器。
  final BrowserKind? browser;

  /// 选了 cookies 文件时的路径。
  final String? file;

  DownloadCookieOptions copyWith({
    CookiesSource? source,
    BrowserKind? browser,
    bool clearBrowser = false,
    String? file,
    bool clearFile = false,
  }) => DownloadCookieOptions(
    source: source ?? this.source,
    browser: clearBrowser ? null : (browser ?? this.browser),
    file: clearFile ? null : (file ?? this.file),
  );

  /// 套用到完整下载选项上。
  DownloadOptions applyTo(DownloadOptions options) => options.copyWith(
    cookiesSource: source,
    browserName: source == CookiesSource.browser
        ? (browser?.ytDlpName ?? options.browserName)
        : null,
    cookiesFile: source == CookiesSource.file ? file : null,
  );

  static DownloadCookieOptions fromOptions(DownloadOptions options) =>
      DownloadCookieOptions(
        source: options.cookiesSource,
        browser: BrowserKind.tryParse(options.browserName),
        file: options.cookiesFile,
      );
}

/// 一次下载的参数。
class DownloadOptions {
  const DownloadOptions({
    this.format = DownloadFormat.bestVideo,
    this.withSubtitles = true,
    this.subtitleLanguages = const <String>['all'],
    this.cookiesSource = CookiesSource.none,
    this.browserName,
    this.cookiesFile,
    this.outputDirectory,
    this.allowPlaylist = false,
  });

  final DownloadFormat format;
  final bool withSubtitles;

  /// `--sub-langs` 的值；默认 `'all'` 表示全拿。
  final List<String> subtitleLanguages;
  final CookiesSource cookiesSource;

  /// [CookiesSource.browser] 时的浏览器名。
  final String? browserName;

  /// [CookiesSource.file] 时的 Netscape cookies 文件路径。
  final String? cookiesFile;

  /// 输出目录；为空时用每个任务自己的临时目录。
  final String? outputDirectory;

  /// 链接指向播放列表时是否整列表都下载。默认只下当前一个，行为可预期。
  final bool allowPlaylist;

  DownloadOptions copyWith({
    DownloadFormat? format,
    bool? withSubtitles,
    List<String>? subtitleLanguages,
    CookiesSource? cookiesSource,
    String? browserName,
    bool clearBrowserName = false,
    String? cookiesFile,
    bool clearCookiesFile = false,
    String? outputDirectory,
    bool clearOutputDirectory = false,
    bool? allowPlaylist,
  }) {
    return DownloadOptions(
      format: format ?? this.format,
      withSubtitles: withSubtitles ?? this.withSubtitles,
      subtitleLanguages: subtitleLanguages ?? this.subtitleLanguages,
      cookiesSource: cookiesSource ?? this.cookiesSource,
      // 改回「不登录」时要把浏览器名和文件路径清掉，否则 yt-dlp 仍会带上。
      browserName: clearBrowserName
          ? null
          : (browserName ?? this.browserName),
      cookiesFile: clearCookiesFile ? null : (cookiesFile ?? this.cookiesFile),
      outputDirectory: clearOutputDirectory
          ? null
          : (outputDirectory ?? this.outputDirectory),
      allowPlaylist: allowPlaylist ?? this.allowPlaylist,
    );
  }
}

/// 下载完成后的产物。
class DownloadResult {
  const DownloadResult({
    required this.filePath,
    this.title,
    this.subtitlePaths = const <String>[],
  });

  final String filePath;
  final String? title;
  final List<String> subtitlePaths;
}

/// yt-dlp 一行输出解析出的进度。
class DownloadProgressState {
  const DownloadProgressState({
    required this.percent,
    this.speed,
    this.eta,
    this.phase,
  });

  /// 0 到 1。后处理阶段给出接近 1 的固定值。
  final double percent;
  final String? speed;
  final String? eta;

  /// 阶段名：下载 / 提取音频 / 合并音视频。
  final String? phase;
}

enum DownloadTaskStatus {
  queued,
  preparing,
  downloading,
  processing,
  done,
  failed,
  cancelled;

  String get label => switch (this) {
    DownloadTaskStatus.queued => '排队中',
    DownloadTaskStatus.preparing => '准备中',
    DownloadTaskStatus.downloading => '下载中',
    DownloadTaskStatus.processing => '后处理',
    DownloadTaskStatus.done => '已完成',
    DownloadTaskStatus.failed => '失败',
    DownloadTaskStatus.cancelled => '已取消',
  };

  bool get isFinished => switch (this) {
    DownloadTaskStatus.done ||
    DownloadTaskStatus.failed ||
    DownloadTaskStatus.cancelled =>
      true,
    _ => false,
  };
}

/// 一个下载任务。加入资料库后 [libraryItemId] 才有值。
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.url,
    required this.options,
    this.status = DownloadTaskStatus.queued,
    this.percent = 0,
    this.phase,
    this.speed,
    this.eta,
    this.title,
    this.outputPath,
    this.subtitlePaths = const <String>[],
    this.error,
    this.note,
    this.libraryItemId,
  });

  final String id;
  final String url;
  final DownloadOptions options;
  final DownloadTaskStatus status;
  final double percent;
  final String? phase;
  final String? speed;
  final String? eta;
  final String? title;
  final String? outputPath;
  final List<String> subtitlePaths;
  final String? error;

  /// 不影响成败的补充说明，例如"读不到登录信息，已改为不登录下载"。
  final String? note;

  /// 入库后的资料库条目 ID。
  final String? libraryItemId;

  DownloadTask copyWith({
    DownloadTaskStatus? status,
    double? percent,
    String? phase,
    String? speed,
    String? eta,
    String? title,
    String? outputPath,
    List<String>? subtitlePaths,
    String? error,
    bool clearError = false,
    String? note,
    String? libraryItemId,
  }) {
    return DownloadTask(
      id: id,
      url: url,
      options: options,
      status: status ?? this.status,
      percent: percent ?? this.percent,
      phase: phase ?? this.phase,
      speed: speed ?? this.speed,
      eta: eta ?? this.eta,
      title: title ?? this.title,
      outputPath: outputPath ?? this.outputPath,
      subtitlePaths: subtitlePaths ?? this.subtitlePaths,
      error: clearError ? null : (error ?? this.error),
      note: note ?? this.note,
      libraryItemId: libraryItemId ?? this.libraryItemId,
    );
  }
}

/// 把下载产物登记成资料库字幕轨时用得到的小工具：按扩展名猜语种。
///
/// Vimpo 的命名是 `video.<lang>.srt`，本应用沿用，因此 `video.ja.srt` → ja。
String? languageCodeFromSubtitleFileName(String fileName) {
  final String base = fileName.split('/').last.split('\\').last;
  final List<String> parts = base.split('.');
  if (parts.length < 3) return null;
  final String code = parts[parts.length - 2];
  return code.isEmpty ? null : code;
}

/// 判断是否是媒体文件（与字幕/元数据区分开）。
bool isMediaFileName(String fileName) {
  const Set<String> extensions = <String>{
    'mp4',
    'mkv',
    'webm',
    'mov',
    'm4v',
    'avi',
    'flv',
    'ts',
    'mpg',
    'mpeg',
    'm4a',
    'mp3',
    'aac',
    'opus',
    'ogg',
    'flac',
    'wav',
  };
  final String lower = fileName.toLowerCase();
  final int dot = lower.lastIndexOf('.');
  if (dot < 0) return false;
  return extensions.contains(lower.substring(dot + 1));
}

/// 字幕文件扩展名。
bool isSubtitleFileName(String fileName) {
  final String lower = fileName.toLowerCase();
  return lower.endsWith('.srt') ||
      lower.endsWith('.vtt') ||
      lower.endsWith('.ass');
}

/// 生成资料库字幕文件名，沿用 Vimpo 的 `video.<lang>.srt` 约定。
String librarySubtitleFileName(String languageCode) => 'video.$languageCode.srt';

/// 资料库字幕轨的语种标签展示用。
String subtitleLanguageLabel(String languageCode) =>
    languageCode.isEmpty ? '未知' : languageCode;

/// 复用的 ID 生成：与资料库条目保持同一种形状。
String newDownloadId(String seed) => LibraryItem.newId(seed);
