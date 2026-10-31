/// 「联网补画面」与「过期续播」的核心逻辑。
///
/// 全流程是三步：
/// 1. 判断要不要补（本地只有声音 / 直链过期 / 服务器拒了直链）；
/// 2. 让 yt-dlp 用 `--get-url` 重新解析一条直链；
/// 3. 把新直链交给播放器，并跳回原来的位置。
///
/// 第 1、2 步都是纯逻辑（参数拼装、输出解析、过期判定），因此不依赖
/// 真实的 yt-dlp 也能单测；进程调用藏在 [DownloadProcessRunner] 后面。
library;

import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';
import 'package:vsasr_app/src/video/media_source.dart';
import 'package:vsasr_app/src/video/remote_source.dart';

/// 为什么要（重新）解析直链。
enum RefillNeed {
  /// 不需要动。
  none,

  /// 记了来源页面，但还没解析过直链。
  missingUrl,

  /// 直链按时间算已经过期，别等播放报错再续。
  expired,

  /// 播放时服务器拒绝了直链（403 / 404 / 410），通常就是签名过期。
  rejected,

  /// 本地文件只有声音，要补画面。
  needsPicture;

  String get label => switch (this) {
    RefillNeed.none => '无需处理',
    RefillNeed.missingUrl => '还没有直链',
    RefillNeed.expired => '直链已过期',
    RefillNeed.rejected => '直链被拒绝',
    RefillNeed.needsPicture => '只有声音',
  };
}

/// 现在需不需要重新解析直链。
///
/// [needPicture] 为真表示调用方是为了要画面而来；此时一条「只解析过音轨」的
/// 直链也算不够用。
RefillNeed refillNeedFor(
  RemoteSourceRef? ref, {
  required DateTime now,
  bool needPicture = true,
}) {
  if (ref == null || !ref.hasPageUrl) return RefillNeed.none;
  if (!ref.hasDirectUrl) return RefillNeed.missingUrl;
  if (needPicture && !ref.hasPicture) return RefillNeed.needsPicture;
  if (ref.expiredAt(now)) return RefillNeed.expired;
  return RefillNeed.none;
}

/// 播放报错能不能靠「重新解析一条直链」救回来。
///
/// 只认 4xx 里与授权/失效有关的那几个码，以及 ffmpeg 的英文说明。
/// 网络掉线、解码失败之类重解析也没用，返回 null 让界面直接报错。
RefillNeed? refillNeedForPlaybackError(Object? error) {
  final String text = '${error ?? ''}'.toLowerCase();
  if (text.isEmpty) return null;
  const List<String> markers = <String>[
    '403',
    '404',
    '410',
    'forbidden',
    'not found',
    'gone',
    'expired',
    'url signature',
    'signature expired',
    'http error',
  ];
  for (final String marker in markers) {
    if (text.contains(marker)) return RefillNeed.rejected;
  }
  return null;
}

/// 解析直链时 yt-dlp 的格式表达式。
///
/// 优先要「音画同体」的单条流：播放器一次只能吃一个地址，分开的
/// `bv+ba` 会解析出两条 URL，取第一条就只有画面没有声音。
/// 站点没有合流格式时才退回 `bv*+ba/b`，此时画面可能无声——日志里会写明。
const String kPictureFormatSelector =
    'b[acodec!=none][vcodec!=none]/bv*+ba/b';

/// 只要音轨时的格式表达式。
const String kAudioFormatSelector = 'ba/b';

/// 拼出 `yt-dlp --get-url` 的参数。暴露出来便于单测。
List<String> buildDirectUrlArgs({
  required String pageUrl,
  DownloadOptions options = const DownloadOptions(),
  bool withPicture = true,
}) {
  return <String>[
    '--no-color',
    '--no-playlist',
    '-f',
    withPicture ? kPictureFormatSelector : kAudioFormatSelector,
    '--get-url',
    if (options.cookiesSource == CookiesSource.browser &&
        options.browserName != null)
      ...<String>['--cookies-from-browser', options.browserName!],
    if (options.cookiesSource == CookiesSource.file &&
        options.cookiesFile != null)
      ...<String>['--cookies', options.cookiesFile!],
    pageUrl.trim(),
  ];
}

/// 从 `--get-url` 的输出里取第一条 http(s) 地址。
///
/// yt-dlp 把选中的每条流的地址各打一行；分开的音视频会得到两行，
/// 这里取第一行（视频），第二行（音频）由 [parseDirectUrlLines] 的调用方按需处理。
String? parseDirectUrlOutput(String output) {
  final List<String> urls = parseDirectUrlLines(output);
  return urls.isEmpty ? null : urls.first;
}

/// 抽出输出里所有 http(s) 地址，顺序与 yt-dlp 打印顺序一致。
List<String> parseDirectUrlLines(String output) {
  final List<String> urls = <String>[];
  for (final String line in output.split(RegExp(r'[\r\n]+'))) {
    final String text = line.trim();
    if (text.isEmpty) continue;
    if (!isNetworkMediaSource(text)) continue;
    urls.add(text);
  }
  return urls;
}

/// 解析直链失败。
class RemoteRefillException implements Exception {
  const RemoteRefillException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 用 yt-dlp 把「网页地址」换成「可以直接喂给播放器的直链」。
class DirectUrlResolver {
  const DirectUrlResolver({
    required this.executable,
    this.runner = const SystemDownloadProcessRunner(),
  });

  final String executable;
  final DownloadProcessRunner runner;

  /// 解析并返回更新后的来源记录。失败抛 [RemoteRefillException]。
  Future<RemoteSourceRef> resolve(
    RemoteSourceRef ref, {
    DownloadOptions options = const DownloadOptions(),
    bool withPicture = true,
    DateTime Function() clock = DateTime.now,
  }) async {
    if (!ref.hasPageUrl) {
      throw const RemoteRefillException('没有记录来源页面，无法联网补画面');
    }
    if (!isNetworkMediaSource(ref.pageUrl)) {
      throw const RemoteRefillException('来源页面不是网页地址，无法联网补画面');
    }

    final List<String> stdout = <String>[];
    final List<String> errors = <String>[];
    int exitCode;
    try {
      exitCode = await runner.run(
        executable,
        buildDirectUrlArgs(
          pageUrl: ref.pageUrl,
          options: options,
          withPicture: withPicture,
        ),
        onStdoutLine: stdout.add,
        onStderrLine: (String line) {
          final String? error = parseYtDlpError(line);
          if (error != null) errors.add(error);
        },
      );
    } on DownloadException catch (error) {
      throw RemoteRefillException(error.message);
    } on Object catch (error) {
      throw RemoteRefillException('无法运行 yt-dlp：$error');
    }

    if (exitCode != 0) {
      throw RemoteRefillException(
        errors.isEmpty
            ? '解析直链失败（yt-dlp 退出码 $exitCode）'
            : '解析直链失败：${errors.join('；')}',
      );
    }

    final List<String> urls = parseDirectUrlLines(stdout.join('\n'));
    if (urls.isEmpty) {
      throw const RemoteRefillException('解析直链失败：yt-dlp 没有返回可用地址');
    }
    final String url = urls.first;
    final DateTime now = clock();
    return ref.copyWith(
      directUrl: url,
      hasPicture: withPicture,
      resolvedAt: now,
      expiresAt: directUrlExpiryFromUri(url),
    );
  }
}

/// 自动续播的闸门：限制次数、留冷却，避免播放器一直失败一直重解析。
///
/// 用户手动点「联网补画面」不受这个闸门限制——那是有意为之，不该被限流。
class RefillGuard {
  RefillGuard({
    this.maxAutoAttempts = 2,
    this.cooldown = const Duration(seconds: 30),
  });

  /// 一段播放里最多自动重解析几次。
  final int maxAutoAttempts;

  /// 两次自动重解析之间的最小间隔。
  final Duration cooldown;

  int _attempts = 0;
  DateTime? _lastAttemptAt;

  int get attempts => _attempts;

  bool canAutoRefill(DateTime now) {
    if (_attempts >= maxAutoAttempts) return false;
    final DateTime? last = _lastAttemptAt;
    if (last == null) return true;
    return now.difference(last) >= cooldown;
  }

  void recordAttempt(DateTime now) {
    _attempts++;
    _lastAttemptAt = now;
  }

  /// 换了一条媒体就重新开始计数。
  void reset() {
    _attempts = 0;
    _lastAttemptAt = null;
  }
}

/// 界面上一句话说明「联网补画面」当前处于什么状态。
String describeRefillNeed(RefillNeed need) {
  return switch (need) {
    RefillNeed.none => '画面已就绪',
    RefillNeed.missingUrl => '还没有联网解析过直链',
    RefillNeed.expired => '直链已过期，需要重新解析',
    RefillNeed.rejected => '服务器拒绝了直链（多半是签名过期），需要重新解析',
    RefillNeed.needsPicture => '上次只解析了声音，需要重新解析画面',
  };
}
