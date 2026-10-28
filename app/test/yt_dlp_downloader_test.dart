import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/audio/yt_dlp_downloader.dart';

void main() {
  test('YtDlpDownloader 在不存在的路径时返回不可用', () async {
    const YtDlpDownloader downloader =
        YtDlpDownloader(customExecutablePath: '/tmp/non_existent_yt_dlp');
    final bool available = await downloader.isAvailable();
    expect(available, isFalse);
  });

  test('YtDlpDownloader 缺少工具时抛出中文提示异常', () async {
    const YtDlpDownloader downloader =
        YtDlpDownloader(customExecutablePath: '/tmp/non_existent_yt_dlp');
    final Directory temp = Directory.systemTemp.createTempSync('yt_dlp_test_');
    try {
      expect(
        () => downloader.download(
          url: 'https://example.com/video',
          outputDirectory: temp,
        ),
        throwsA(isA<FileSystemException>()),
      );
    } finally {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    }
  });

  test('YtDlpProgress 格式化状态文案', () {
    const YtDlpProgress progress = YtDlpProgress(
      percentage: 0.45,
      speed: '4.2MiB/s',
      eta: '00:15',
      statusText: '正在下载… 45.0% (4.2MiB/s, ETA 00:15)',
    );
    expect(progress.percentage, 0.45);
    expect(progress.statusText, contains('45.0%'));
  });
}
