import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/library/clip_exporter.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/video/watermark.dart';

/// 真机水印冒烟的前置条件。`reason` 为 null 表示可以跑，否则是要跳过的原因；
/// `fontFile` 是探测到的可用字体。
///
/// 注意：`markTestSkipped` 只是给用例打标，并不会中断用例体，调用方必须自己 `return`。
Future<({String? reason, String? fontFile})> _watermarkSmokePrereqs(
  String src,
) async {
  if (!await _makeTestVideo(src)) {
    return (reason: '本机没有可用的 ffmpeg', fontFile: null);
  }
  // homebrew 的 ffmpeg 未必编译 drawtext（依赖 freetype），没有就跳过。
  if (!await ffmpegHasDrawText()) {
    return (reason: '本机 ffmpeg 没有 drawtext 滤镜', fontFile: null);
  }
  final String? fontFile = defaultWatermarkFontFile();
  if (fontFile == null) {
    return (reason: '本机没有 drawtext 可用的字体文件', fontFile: null);
  }
  return (reason: null, fontFile: fontFile);
}

/// 造一个 ffmpeg 能读的纯色测试视频（默认 3 秒 320x240）。
Future<bool> _makeTestVideo(String path, {int seconds = 3}) async {
  try {
    final ProcessResult result = await Process.run('ffmpeg', <String>[
      '-f',
      'lavfi',
      '-i',
      'color=c=blue:s=320x240:d=$seconds',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-y',
      path,
    ]);
    return result.exitCode == 0 && File(path).existsSync();
  } on Object {
    return false;
  }
}

void main() {
  const String font = '/System/Library/Fonts/Helvetica.ttc';

  test('默认关闭，且文字为空时也不生效', () {
    expect(const WatermarkSettings().active, isFalse);
    expect(
      const WatermarkSettings(enabled: true).active,
      isFalse,
      reason: '没写文字就不该往画面上写东西',
    );
    expect(
      const WatermarkSettings(enabled: true, text: '  ').active,
      isFalse,
    );
    expect(
      const WatermarkSettings(enabled: true, text: '@me').active,
      isTrue,
    );
  });

  test('drawtext 的特殊字符会被转义', () {
    // 冒号是滤镜的选项分隔符，单引号用来包住值，反斜杠是转义符本身。
    expect(escapeDrawText('a:b'), r'a\:b');
    expect(escapeDrawText("it's"), r"it\'s");
    expect(escapeDrawText('50%'), r'50\%');
    // 反斜杠和冒号各自都要转义：`C:\tmp` → `C\:\\tmp`。
    expect(escapeDrawText('C:\\tmp'), 'C\\:\\\\tmp');
    // 中文不受影响。
    expect(escapeDrawText('张三'), '张三');
  });

  test('位置表达式用 W-tw / H-th 贴边，与分辨率无关', () {
    expect(
      watermarkPositionExpression(WatermarkPosition.topLeft),
      'x=20:y=20',
    );
    expect(
      watermarkPositionExpression(WatermarkPosition.bottomRight),
      'x=W-tw-20:y=H-th-20',
    );
    expect(
      watermarkPositionExpression(WatermarkPosition.topRight),
      'x=W-tw-20:y=20',
    );
    expect(
      watermarkPositionExpression(WatermarkPosition.bottomCenter),
      'x=(W-tw)/2:y=H-th-20',
    );
    expect(
      watermarkPositionExpression(WatermarkPosition.bottomLeft, margin: 40),
      'x=40:y=H-th-40',
    );
  });

  test('滤镜串包含字体、文字、位置；没字体时不生成滤镜', () {
    final String filter = buildWatermarkFilter(
      const WatermarkSettings(enabled: true, text: '@张三', fontSize: 30),
      fontFile: font,
    )!;
    expect(filter, startsWith('drawtext='));
    expect(filter, contains("fontfile='$font'"));
    expect(filter, contains("text='@张三'"));
    expect(filter, contains('fontsize=30'));
    expect(filter, contains('x=W-tw-20:y=H-th-20'));

    // 没找到字体时返回 null，由调用方给中文说明，不让 ffmpeg 甩解析错误。
    expect(
      buildWatermarkFilter(
        const WatermarkSettings(enabled: true, text: '@me'),
        fontFile: '',
      ),
      isNull,
    );
  });

  test('字号、透明度、边距都会被收拢到可用范围', () {
    const WatermarkSettings settings = WatermarkSettings(
      enabled: true,
      text: 'x',
      fontSize: 500,
      opacity: 5,
      margin: -30,
    );
    expect(settings.clampedFontSize, 96);
    expect(settings.clampedOpacity, 1.0);
    expect(settings.clampedMargin, 0);
  });

  test('设置可以往返 JSON，坏数据退回默认', () {
    const WatermarkSettings settings = WatermarkSettings(
      enabled: true,
      text: '@me',
      position: WatermarkPosition.topCenter,
      fontSize: 42,
      opacity: 0.5,
      margin: 33,
    );
    final WatermarkSettings restored = WatermarkSettings.fromJson(
      settings.toJson(),
    );
    expect(restored.enabled, isTrue);
    expect(restored.text, '@me');
    expect(restored.position, WatermarkPosition.topCenter);
    expect(restored.fontSize, 42);
    expect(restored.opacity, 0.5);
    expect(restored.margin, 33);

    expect(WatermarkSettings.fromJson(null), isA<WatermarkSettings>());
    expect(WatermarkSettings.fromJson('坏了'), isA<WatermarkSettings>());
    expect(
      WatermarkSettings.fromJson(<String, Object>{'enabled': 'yes'}).enabled,
      isFalse,
    );
    expect(
      WatermarkSettings.fromJson(<String, Object>{'position': 'nope'}).position,
      WatermarkPosition.bottomRight,
    );
  });

  test('片段导出：开了水印就从流复制退回重编码并带上 drawtext', () {
    const LibraryClip clip = LibraryClip(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
    );
    final List<String> copyArgs = buildClipExportArgs(
      const ClipExportRequest(
        videoPath: '/in.mp4',
        outputPath: '/out.mp4',
        clip: clip,
        mode: ClipExportMode.fast,
      ),
    );
    expect(copyArgs, contains('-c'));
    expect(copyArgs, contains('copy'));

    final List<String> watermarkArgs = buildClipExportArgs(
      const ClipExportRequest(
        videoPath: '/in.mp4',
        outputPath: '/out.mp4',
        clip: clip,
        mode: ClipExportMode.fast,
        watermark: WatermarkSettings(enabled: true, text: '@me'),
        watermarkFontFile: font,
      ),
    );
    // 流复制模式下开了水印 → 必须重编码。
    expect(watermarkArgs, isNot(contains('copy')));
    expect(watermarkArgs, contains('libx264'));
    final int vf = watermarkArgs.indexOf('-vf');
    expect(vf, greaterThan(-1));
    expect(watermarkArgs[vf + 1], contains('drawtext='));

    // 没字体时不加 -vf，也不该因此失败。
    final List<String> noFont = buildClipExportArgs(
      const ClipExportRequest(
        videoPath: '/in.mp4',
        outputPath: '/out.mp4',
        clip: clip,
        mode: ClipExportMode.accurate,
        watermark: WatermarkSettings(enabled: true, text: '@me'),
        watermarkFontFile: '',
      ),
    );
    expect(noFont, isNot(contains('-vf')));
    expect(noFont, contains('libx264'));
  });

  test('多轨导出：水印接在视频链末尾，且同样会让快速模式退回重编码', () {
    final TimelineProject project = const TimelineProject().addTrack(
      const TimelineTrack(
        id: 'v',
        kind: TimelineTrackKind.video,
        clips: <TimelineClip>[
          TimelineClip(
            id: 'c1',
            sourcePath: '/a.mp4',
            sourceStart: Duration.zero,
            sourceEnd: Duration(seconds: 4),
          ),
        ],
      ),
    );
    final TimelineExportPlan plain = buildTimelineExportPlan(
      TimelineExportRequest(
        project: project,
        outputPath: '/out.mp4',
        mode: TimelineExportMode.fast,
      ),
    );
    expect(plain.mode, TimelineExportMode.fast);
    expect(plain.filterGraph, isEmpty);

    final TimelineExportPlan marked = buildTimelineExportPlan(
      TimelineExportRequest(
        project: project,
        outputPath: '/out.mp4',
        mode: TimelineExportMode.fast,
        watermark: const WatermarkSettings(enabled: true, text: '@me'),
        // 单片段时主轨标签是 vc0 而不是 concat 出来的 vcat。
        watermarkFontFile: font,
      ),
    );
    expect(marked.mode, TimelineExportMode.accurate);
    expect(marked.notes.join('；'), contains('水印'));
    expect(marked.filterGraph, contains('drawtext='));
    expect(marked.filterGraph, contains('[vc0]drawtext='));

    // 这个环境叠不了水印时：不加滤镜，但要把原因写进说明。
    final TimelineExportPlan unsupported = buildTimelineExportPlan(
      TimelineExportRequest(
        project: project,
        outputPath: '/out.mp4',
        mode: TimelineExportMode.fast,
        watermark: const WatermarkSettings(enabled: true, text: '@me'),
        watermarkFontFile: '',
      ),
    );
    expect(unsupported.filterGraph, isNot(contains('drawtext=')));
    expect(unsupported.notes.join('；'), contains('没找到可用字体'));
  });

  test('没编译 drawtext 的 ffmpeg 会被识别出来', () async {
    // 真机探测：本机 ffmpeg 是否带 drawtext 都有可能，两种情况都要走得通。
    final bool has = await ffmpegHasDrawText(
      runner: (List<String> arguments) async => ProcessResult(
        0,
        0,
        ' .. drawtext        A .. Draw text on top of video.',
        '',
      ),
    );
    expect(has, isTrue);

    final bool missing = await ffmpegHasDrawText(
      runner: (List<String> arguments) async => ProcessResult(0, 0, ' .. scale  A', ''),
    );
    expect(missing, isFalse);

    // ffmpeg 不存在 / 报错也不能抛。
    final bool broken = await ffmpegHasDrawText(
      runner: (List<String> arguments) async => throw StateError('no ffmpeg'),
    );
    expect(broken, isFalse);
  });

  test(
    '真 ffmpeg：叠加文字后能正常出片',
    () async {
      final Directory root = Directory.systemTemp.createTempSync('wm_smoke');
      addTearDown(() => root.deleteSync(recursive: true));
      final String src = '${root.path}/src.mp4';
      final ({String? reason, String? fontFile}) prereq =
          await _watermarkSmokePrereqs(src);
      final String? skipReason = prereq.reason;
      if (skipReason != null) {
        markTestSkipped(skipReason);
        return;
      }

      final String out = '${root.path}/out.mp4';
      final List<String> args = buildClipExportArgs(
        ClipExportRequest(
          videoPath: src,
          outputPath: out,
          clip: const LibraryClip(
            start: Duration.zero,
            end: Duration(seconds: 2),
          ),
          watermark: const WatermarkSettings(enabled: true, text: '@张三'),
          watermarkFontFile: prereq.fontFile!,
        ),
      );
      final ProcessResult result = await Process.run('ffmpeg', args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(File(out).existsSync(), isTrue);
      expect(File(out).lengthSync(), greaterThan(0));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
