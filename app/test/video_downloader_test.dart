import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/download/download_models.dart';
import 'package:vsasr_app/src/download/video_downloader.dart';

void main() {
  group('parseYtDlpLine', () {
    test('解析带速度与剩余时间的下载行', () {
      final DownloadProgressState? state = parseYtDlpLine(
        '[download]  45.2% of ~ 123.45MiB at   1.20MiB/s ETA 00:12',
      );

      expect(state, isNotNull);
      expect(state!.percent, closeTo(0.452, 0.0001));
      expect(state.speed, '1.20MiB/s');
      expect(state.eta, '00:12');
      expect(state.phase, '下载');
    });

    test('解析 100% 完成行', () {
      final DownloadProgressState? state = parseYtDlpLine(
        '[download] 100% of 12.34MiB in 00:05',
      );

      expect(state, isNotNull);
      expect(state!.percent, 1.0);
    });

    test('百分比被限制在 0 到 1', () {
      expect(parseYtDlpLine('[download]   0.0% of 1.00MiB')!.percent, 0.0);
      expect(parseYtDlpLine('[download] 100.0% of 1.00MiB')!.percent, 1.0);
    });

    test('后处理阶段给出固定进度与阶段名', () {
      expect(parseYtDlpLine('[ExtractAudio] Destination: a.m4a')!.phase,
          '提取音频');
      expect(parseYtDlpLine('[Merger] Merging formats into a.mp4')!.phase,
          '合并音视频');
      expect(parseYtDlpLine('[EmbedSubtitle] Embedding')!.phase, '内嵌字幕');
    });

    test('无关行返回 null', () {
      expect(parseYtDlpLine('[download] Destination: /tmp/a.mp4'), isNull);
      expect(parseYtDlpLine('[info] Available formats'), isNull);
      expect(parseYtDlpLine(''), isNull);
      expect(parseYtDlpLine('随便一行文字'), isNull);
    });
  });

  group('parseYtDlpError', () {
    test('抽出 ERROR 行', () {
      expect(
        parseYtDlpError('ERROR: [youtube] abc: Video unavailable'),
        '[youtube] abc: Video unavailable',
      );
    });

    test('非错误行返回 null', () {
      expect(parseYtDlpError('[download] 100%'), isNull);
    });
  });

  group('YtDlpDownloader.buildArguments', () {
    test('默认参数含格式、模板与防播放列表', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'https://example.com/watch?v=1',
        options: const DownloadOptions(),
        outputTemplate: '/out/%(title)s.%(ext)s',
      );

      expect(args, contains('--newline'));
      expect(args, contains('--no-playlist'));
      expect(args[args.indexOf('-f') + 1], 'bv*+ba/b');
      expect(args[args.indexOf('-o') + 1], '/out/%(title)s.%(ext)s');
      expect(args[args.length - 2], '--');
      expect(args.last, 'https://example.com/watch?v=1');
    });

    test('只要声音时用音频选择器', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(format: DownloadFormat.audioOnly),
        outputTemplate: 't',
      );

      expect(args[args.indexOf('-f') + 1], 'ba/b');
    });

    test('开启字幕时写入下载并指定语种', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(
          withSubtitles: true,
          subtitleLanguages: <String>['ja', 'zh-Hans'],
        ),
        outputTemplate: 't',
      );

      expect(args, contains('--write-subs'));
      expect(args, contains('--write-auto-subs'));
      expect(args[args.indexOf('--sub-langs') + 1], 'ja,zh-Hans');
    });

    test('关闭字幕时不带字幕参数', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(withSubtitles: false),
        outputTemplate: 't',
      );

      expect(args, isNot(contains('--write-subs')));
      expect(args, isNot(contains('--sub-langs')));
    });

    test('浏览器登录态透传给 yt-dlp', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.browser,
          browserName: 'Safari',
        ),
        outputTemplate: 't',
      );

      expect(args[args.indexOf('--cookies-from-browser') + 1], 'Safari');
    });

    test('cookies 文件路径透传给 yt-dlp', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(
          cookiesSource: CookiesSource.file,
          cookiesFile: '/tmp/cookies.txt',
        ),
        outputTemplate: 't',
      );

      expect(args[args.indexOf('--cookies') + 1], '/tmp/cookies.txt');
    });

    test('不登录时没有任何 cookies 参数', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(),
        outputTemplate: 't',
      );

      expect(args, isNot(contains('--cookies')));
      expect(args, isNot(contains('--cookies-from-browser')));
    });

    test('允许播放列表时去掉 --no-playlist', () {
      final List<String> args = YtDlpDownloader.buildArguments(
        url: 'u',
        options: const DownloadOptions(allowPlaylist: true),
        outputTemplate: 't',
      );

      expect(args, isNot(contains('--no-playlist')));
    });
    test('拒绝非 http/https 协议的链接', () async {
      final YtDlpDownloader downloader = YtDlpDownloader(executable: 'yt-dlp');
      expect(
        () => downloader.download(
          url: '--exec=touch /tmp/pwned',
          options: const DownloadOptions(),
          outputDirectory: Directory.systemTemp.path,
        ),
        throwsA(isA<DownloadException>()),
      );
    });
  });

  group('文件名处理', () {
    test('从 Vimpo 风格的字幕名取语种', () {
      expect(languageCodeFromSubtitleFileName('video.ja.srt'), 'ja');
      expect(languageCodeFromSubtitleFileName('video.zh-Hans.srt'), 'zh-Hans');
      expect(languageCodeFromSubtitleFileName('video.srt'), isNull);
    });

    test('媒体与字幕扩展名分拣', () {
      expect(isMediaFileName('a.mp4'), isTrue);
      expect(isMediaFileName('a.m4a'), isTrue);
      expect(isMediaFileName('a.srt'), isFalse);
      expect(isSubtitleFileName('a.srt'), isTrue);
      expect(isSubtitleFileName('a.vtt'), isTrue);
      expect(isSubtitleFileName('a.mp4'), isFalse);
    });

    test('生成资料库字幕文件名沿用 video.<lang>.srt', () {
      expect(librarySubtitleFileName('ja'), 'video.ja.srt');
    });
  });

  group('YtDlpDownloader.collectResult', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('vsasr_dl_result');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('挑出最大的媒体文件并收齐字幕', () async {
      await File(p.join(root.path, '视频 [abc].mp4'))
          .writeAsBytes(List<int>.filled(2048, 1));
      await File(p.join(root.path, '视频 [abc].ja.srt')).writeAsString('字幕');
      await File(p.join(root.path, '视频 [abc].zh-Hans.srt'))
          .writeAsString('字幕');

      final DownloadResult result = await YtDlpDownloader.collectResult(
        root.path,
      );

      expect(p.basename(result.filePath), '视频 [abc].mp4');
      expect(result.title, '视频 [abc]');
      expect(result.subtitlePaths, hasLength(2));
    });

    test('忽略 .part 与 .json 残留', () async {
      await File(p.join(root.path, 'a.mp4.part')).writeAsString('x');
      await File(p.join(root.path, 'a.info.json')).writeAsString('{}');
      await File(p.join(root.path, 'a.mp4'))
          .writeAsBytes(List<int>.filled(64, 1));

      final DownloadResult result = await YtDlpDownloader.collectResult(
        root.path,
      );

      expect(p.basename(result.filePath), 'a.mp4');
      expect(result.subtitlePaths, isEmpty);
    });

    test('没有媒体文件时报错', () async {
      await File(p.join(root.path, 'a.srt')).writeAsString('x');

      await expectLater(
        YtDlpDownloader.collectResult(root.path),
        throwsA(isA<DownloadException>()),
      );
    });

    test('输出目录不存在时报错', () async {
      await expectLater(
        YtDlpDownloader.collectResult(p.join(root.path, '不存在')),
        throwsA(isA<DownloadException>()),
      );
    });
  });
}
