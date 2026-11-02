import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';

void main() {
  group('parseFfmpegDuration', () {
    test('解析 ffmpeg 容器信息里的 Duration 行', () {
      const String output = '''
Input #0, mov,mp4,m4a,3gp,3g2,mj2, from '/tmp/a.mp4':
  Metadata:
    major_brand     : isom
  Duration: 01:23:45.67, start: 0.000000, bitrate: 2500 kb/s
  Stream #0:0[0x1](und): Video: h264 (High)
At least one output file must be specified
''';
      expect(
        parseFfmpegDuration(output),
        const Duration(hours: 1, minutes: 23, seconds: 45, milliseconds: 670),
      );
    });

    test('没有小数、小时超过两位也能解析', () {
      expect(
        parseFfmpegDuration('  Duration: 100:02:03, start: 0.0'),
        const Duration(hours: 100, minutes: 2, seconds: 3),
      );
    });

    test('N/A、缺少该行与零时长都返回 null', () {
      expect(parseFfmpegDuration('  Duration: N/A, bitrate: N/A'), isNull);
      expect(parseFfmpegDuration('/tmp/a.mp4: No such file or directory'), isNull);
      expect(parseFfmpegDuration('  Duration: 00:00:00.00, start: 0.0'), isNull);
    });
  });

  group('FfmpegDurationProbe', () {
    test('只读容器头：ffmpeg 非零退出也从 stderr 取到时长', () async {
      String? executable;
      List<String> seen = const <String>[];
      final FfmpegDurationProbe probe = FfmpegDurationProbe(
        ffmpegPath: '/opt/tools/ffmpeg',
        runner: (String exe, List<String> args) async {
          executable = exe;
          seen = args;
          return ProcessResult(1, 1, '', '  Duration: 00:47:30.12, start: 0.0');
        },
      );

      expect(
        await probe.probe('/tmp/片.mp4'),
        const Duration(minutes: 47, seconds: 30, milliseconds: 120),
      );
      expect(executable, '/opt/tools/ffmpeg');
      expect(seen, <String>['-hide_banner', '-i', '/tmp/片.mp4']);
    });

    test('进程起不来时返回 null 而不是抛出', () async {
      final FfmpegDurationProbe probe = FfmpegDurationProbe(
        runner: (String exe, List<String> args) async =>
            throw const ProcessException('ffmpeg', <String>[], 'not found'),
      );

      expect(await probe.probe('/tmp/a.mp4'), isNull);
    });
  });

  test('NoopDurationProbe 原样返回注入的时长', () async {
    expect(await const NoopDurationProbe().probe('/tmp/a.mp4'), isNull);
    expect(
      await const NoopDurationProbe(duration: Duration(seconds: 9))
          .probe('/tmp/a.mp4'),
      const Duration(seconds: 9),
    );
  });
}
