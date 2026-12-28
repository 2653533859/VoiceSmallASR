import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';

TimelineClip _clip(
  String id, {
  String source = '/media/a.mp4',
  double from = 0,
  double to = 10,
  double at = 0,
}) {
  return TimelineClip(
    id: id,
    sourcePath: source,
    sourceStart: Duration(milliseconds: (from * 1000).round()),
    sourceEnd: Duration(milliseconds: (to * 1000).round()),
    position: Duration(milliseconds: (at * 1000).round()),
  );
}

TimelineProject _twoClipProject() {
  TimelineTrack main = const TimelineTrack(
    id: 'v',
    kind: TimelineTrackKind.video,
  );
  main = main.addClip(_clip('c1', from: 0, to: 10));
  main = main.addClip(_clip('c2', source: '/media/b.mp4', from: 30, to: 40));
  return TimelineProject(tracks: <TimelineTrack>[main]);
}

void main() {
  group('工程模型', () {
    test('主视频轨按累加顺序排，位置自动算出来', () {
      final TimelineProject project = _twoClipProject();
      final TimelineTrack main = project.videoTrack!;
      expect(main.clips.first.position, Duration.zero);
      expect(main.clips.last.position, const Duration(seconds: 10));
      expect(project.totalDuration, const Duration(seconds: 20));
      expect(project.sources, <String>['/media/a.mp4', '/media/b.mp4']);
    });

    test('叠加轨上重叠的片段会被拒绝', () {
      TimelineTrack overlay = const TimelineTrack(
        id: 'o',
        kind: TimelineTrackKind.overlay,
      );
      overlay = overlay.addClip(_clip('o1', from: 0, to: 5, at: 0));
      final TimelineTrack after = overlay.addClip(
        _clip('o2', from: 0, to: 5, at: 2),
      );
      expect(after.clips, hasLength(1));
      final TimelineTrack ok = overlay.addClip(
        _clip('o3', from: 0, to: 5, at: 6),
      );
      expect(ok.clips, hasLength(2));
    });

    test('空工程与坏片段都会被 validate 抓出来', () {
      expect(
        const TimelineProject().validate(),
        contains('时间线上还没有片段'),
      );
      final TimelineProject broken = TimelineProject(
        tracks: <TimelineTrack>[
          TimelineTrack(
            id: 'v',
            kind: TimelineTrackKind.video,
            clips: <TimelineClip>[_clip('bad', from: 20, to: 10)],
          ),
        ],
      );
      expect(
        broken.validate().any((String it) => it.contains('出点不晚于入点')),
        isTrue,
      );
    });

    test('轨道元素超出成片会被提示', () {
      TimelineTrack audio = const TimelineTrack(
        id: 'a',
        kind: TimelineTrackKind.audio,
      );
      audio = audio.addClip(_clip('a1', at: 95));
      final TimelineProject project = TimelineProject(
        tracks: <TimelineTrack>[_twoClipProject().videoTrack!, audio],
      );
      expect(project.totalDuration, const Duration(seconds: 20));
      expect(
        project.validate().any((String it) => it.contains('晚于成片结尾')),
        isTrue,
      );
    });

    test('工程可以存成 JSON 再读回来', () {
      final TimelineProject project = _twoClipProject();
      final TimelineProject restored = TimelineProject.fromJson(
        project.toJson(),
      );
      expect(restored.totalDuration, project.totalDuration);
      expect(restored.videoTrack!.clips.last.sourcePath, '/media/b.mp4');
      expect(
        restored.videoTrack!.clips.last.position,
        const Duration(seconds: 10),
      );
    });

    test('从资料库片段转换过来', () {
      final TimelineClip clip = _clip('x').copyWith(
        sourceStart: const Duration(seconds: 3),
        sourceEnd: const Duration(seconds: 8),
      );
      expect(clip.duration, const Duration(seconds: 5));
      expect(clip.toLibraryClip().start, const Duration(seconds: 3));
    });
  });

  group('导出计划', () {
    test('多段主轨会 concat，输入按源去重', () {
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(
          project: _twoClipProject(),
          outputPath: '/out.mp4',
        ),
      );
      expect(plan.inputs, <String>['/media/a.mp4', '/media/b.mp4']);
      expect(plan.filterGraph, contains('trim=start=0.000:end=10.000'));
      expect(plan.filterGraph, contains('trim=start=30.000:end=40.000'));
      expect(plan.filterGraph, contains('concat=n=2:v=1:a=0[vcat]'));
      expect(plan.arguments, contains('-filter_complex'));
      expect(plan.arguments.last, '/out.mp4');
      // 主轨有声音，成片必须带上。
      expect(plan.filterGraph, contains('adelay=0:all=1[au0]'));
      expect(plan.filterGraph, contains('adelay=10000:all=1[au1]'));
      expect(plan.filterGraph, contains('amix=inputs=2'));
    });

    test('叠加片段按时间窗挂 overlay', () {
      TimelineTrack overlay = const TimelineTrack(
        id: 'o',
        kind: TimelineTrackKind.overlay,
      );
      overlay = overlay.addClip(
        _clip('o1', source: '/media/pip.mp4', from: 1, to: 6, at: 2),
      );
      final TimelineProject project = TimelineProject(
        tracks: <TimelineTrack>[_twoClipProject().videoTrack!, overlay],
      );
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(project: project, outputPath: '/out.mp4'),
      );
      expect(plan.inputs, contains('/media/pip.mp4'));
      expect(plan.filterGraph, contains('scale=384:-1[ov0]'));
      expect(
        plan.filterGraph,
        contains(
          "overlay=x=W-w-40:y=H-h-40:eof_action=pass:repeatlast=0:enable='gte(n,60)*lt(n,210)'",
        ),
      );
    });

    test('单帧拼接保留亚毫秒的音频起点与 MP4 末尾', () {
      final track = const TimelineTrack(id: 'v', kind: TimelineTrackKind.video)
          .addClip(
            _clip('one')
                .copyWith(sourceEnd: const Duration(microseconds: 41667)),
          )
          .addClip(_clip('next', to: 2));
      final project = TimelineProject(tracks: [track]);
      TimelineExportPlan plan(String path) => buildTimelineExportPlan(
        TimelineExportRequest(project: project, outputPath: path, fps: 24),
      );
      final mp4 = plan('/out.mp4');
      expect(
        mp4.filterGraph,
        contains(
          'asetpts=PTS-STARTPTS+round(0.041667/TB),'
          'aresample=first_pts=0:min_comp=0:min_hard_comp=0,adelay=0:all=1[au1]',
        ),
      );
      expect(
        mp4.arguments,
        containsAllInOrder(['-movie_timescale', '1000000']),
      );
      expect(plan('/out.mkv').arguments, isNot(contains('-movie_timescale')));
    });

    test('跨小时选区按各轨最早入点预定位，主轨与叠加仍使用原片时间', () {
      final video = const TimelineTrack(
        id: 'v',
        kind: TimelineTrackKind.video,
      ).addClip(_clip('late', from: 3602, to: 3604));
      final overlay = const TimelineTrack(
        id: 'o',
        kind: TimelineTrackKind.overlay,
      ).addClip(_clip('early', from: 3599.5, to: 3600.5));
      final plan = buildTimelineExportPlan(
        TimelineExportRequest(
          project: TimelineProject(tracks: [video, overlay]),
          outputPath: '/out.mp4',
        ),
      );
      expect(
        plan.arguments,
        containsAllInOrder([
          '-copyts',
          '-start_at_zero',
          '-ss',
          '3597',
          '-i',
          '/media/a.mp4',
        ]),
      );
      expect(plan.inputs, hasLength(1));
      expect(plan.filterGraph, contains('trim=start=3602.000:end=3604.000'));
      expect(plan.filterGraph, contains('trim=start=3599.500:end=3600.500'));
    });

    test('有配音轨时用它，adelay 对齐位置', () {
      TimelineTrack audio = const TimelineTrack(
        id: 'a',
        kind: TimelineTrackKind.audio,
      );
      audio = audio.addClip(_clip('a1', source: '/media/voice.m4a', at: 5));
      final TimelineProject project = TimelineProject(
        tracks: <TimelineTrack>[_twoClipProject().videoTrack!, audio],
      );
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(project: project, outputPath: '/out.mp4'),
      );
      expect(plan.filterGraph, contains('adelay=5000:all=1[au0]'));
      // 只有一个音源时不走 amix，改 anull 直通。
      expect(plan.filterGraph, contains('anull[aout]'));
      expect(plan.filterGraph.contains('amix'), isFalse);
    });

    test('烧字幕时路径会转义，Windows 盘符也不例外', () {
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(
          project: _twoClipProject(),
          outputPath: '/out.mp4',
          burnSubtitles: r'C:\subs\中文.srt',
        ),
      );
      expect(
        plan.filterGraph,
        contains(r"subtitles='C\:\\subs\\中文.srt'"),
      );
      expect(
        plan.notes.any((String it) => it.contains('字幕已烧进画面')),
        isTrue,
      );
    });

    test('单段无叠加可以走流复制', () {
      TimelineTrack main = const TimelineTrack(
        id: 'v',
        kind: TimelineTrackKind.video,
      );
      main = main.addClip(_clip('only', from: 4, to: 9));
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(
          project: TimelineProject(tracks: <TimelineTrack>[main]),
          outputPath: '/out.mp4',
          mode: TimelineExportMode.fast,
        ),
      );
      expect(plan.mode, TimelineExportMode.fast);
      expect(plan.filterGraph, isEmpty);
      expect(plan.arguments, contains('-c'));
      expect(plan.arguments, contains('copy'));
      expect(plan.arguments, contains('4.000'));
    });

    test('多段时快速模式自动退回重编码并说明原因', () {
      final TimelineExportPlan plan = buildTimelineExportPlan(
        TimelineExportRequest(
          project: _twoClipProject(),
          outputPath: '/out.mp4',
          mode: TimelineExportMode.fast,
        ),
      );
      expect(plan.mode, TimelineExportMode.accurate);
      expect(
        plan.notes.any((String it) => it.contains('流复制不可用')),
        isTrue,
      );
    });

    test('工程有问题时编译直接报错', () {
      expect(
        () => buildTimelineExportPlan(
          const TimelineExportRequest(
            project: TimelineProject(),
            outputPath: '/out.mp4',
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('导出器', () {
    test('导出失败时给出原因，不抛异常', () async {
      const FfmpegTimelineExporter exporter = FfmpegTimelineExporter(
        ffmpegPath: '/definitely/not/ffmpeg',
      );
      final TimelineExportResult result = await exporter.export(
        TimelineExportRequest(
          project: _twoClipProject(),
          outputPath: '/out.mp4',
        ),
      );
      expect(result.success, isFalse);
      expect(result.message, isNotNull);
    });

    test('空工程直接被拒绝，不启动进程', () async {
      const FfmpegTimelineExporter exporter = FfmpegTimelineExporter();
      final TimelineExportResult result = await exporter.export(
        const TimelineExportRequest(
          project: TimelineProject(),
          outputPath: '/out.mp4',
        ),
      );
      expect(result.success, isFalse);
      expect(result.message, contains('还没有片段'));
    });
  });

  // 真机冒烟：造两段测试视频 + 一段配音，真的跑 ffmpeg 出片。
  // 默认跳过，用 VSASR_TIMELINE_SMOKE=1 打开（同时可用 VSASR_FFMPEG_PATH 指定 ffmpeg）。
  test(
    '真机冒烟：多轨导出出片（需 ffmpeg）',
    () async {
      final String? flag = Platform.environment['VSASR_TIMELINE_SMOKE'];
      if (flag != '1') {
        markTestSkipped('设置 VSASR_TIMELINE_SMOKE=1 才会跑真机导出');
        return;
      }
      final String ffmpeg =
          Platform.environment['VSASR_FFMPEG_PATH'] ?? 'ffmpeg';
      final Directory dir = Directory.systemTemp.createTempSync('tlsmoke');
      final String a = '${dir.path}/a.mp4';
      final String b = '${dir.path}/b.mp4';
      final String voice = '${dir.path}/voice.m4a';
      final String out = '${dir.path}/out.mp4';

      Future<void> run(List<String> args) async {
        final ProcessResult result = await Process.run(ffmpeg, args);
        expect(result.exitCode, 0, reason: '${args.join(' ')} → ${result.stderr}');
      }

      await run(<String>[
        '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=10:duration=6',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=6',
        '-shortest', '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-y', a,
      ]);
      await run(<String>[
        '-f', 'lavfi', '-i', 'testsrc=size=640x360:rate=10:duration=6',
        '-f', 'lavfi', '-i', 'sine=frequency=660:duration=6',
        '-shortest', '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-y', b,
      ]);
      await run(<String>[
        '-f', 'lavfi', '-i', 'sine=frequency=220:duration=4',
        '-c:a', 'aac', '-y', voice,
      ]);

      TimelineTrack main = const TimelineTrack(
        id: 'v',
        kind: TimelineTrackKind.video,
      );
      main = main.addClip(
        _clip('c1', source: a, from: 0, to: 4),
      );
      main = main.addClip(_clip('c2', source: b, from: 1, to: 5));
      TimelineTrack audio = const TimelineTrack(
        id: 'a',
        kind: TimelineTrackKind.audio,
      );
      audio = audio.addClip(_clip('a1', source: voice, from: 0, to: 4, at: 1));
      final TimelineProject project = TimelineProject(
        tracks: <TimelineTrack>[main, audio],
      );
      expect(project.validate(), isEmpty);

      final TimelineExportResult result = await FfmpegTimelineExporter(
        ffmpegPath: ffmpeg,
      ).export(
        TimelineExportRequest(
          project: project,
          outputPath: out,
          width: 640,
          height: 360,
          fps: 10,
        ),
      );
      expect(result.success, isTrue, reason: result.message ?? '');

      final ProcessResult probe = await Process.run(ffmpeg == 'ffmpeg'
              ? 'ffprobe'
              : ffmpeg.replaceAll(RegExp(r'ffmpeg$'), 'ffprobe'), <String>[
        '-v', 'error', '-show_entries', 'format=duration', '-of',
        'default=nw=1:nk=1', out,
      ]);
      final double seconds = double.tryParse(
            (probe.stdout as String).trim(),
          ) ??
          0;
      // 主轨 4+4=8 秒，配音从 1 秒起，成片应约 8 秒。
      expect(seconds, greaterThan(7.0));
      expect(seconds, lessThan(9.0));

      // 同一套工程再烧一次字幕：验证滤镜路径转义在真 ffmpeg 上也成立。
      final String srt = '${dir.path}/中文 字幕.srt';
      File(
        srt,
      ).writeAsStringSync('1\n00:00:00,000 --> 00:00:02,000\nhello subs\n\n');
      final TimelineExportResult burned = await FfmpegTimelineExporter(
        ffmpegPath: ffmpeg,
      ).export(
        TimelineExportRequest(
          project: TimelineProject(tracks: <TimelineTrack>[main]),
          outputPath: '${dir.path}/burned.mp4',
          width: 640,
          height: 360,
          fps: 10,
          burnSubtitles: srt,
        ),
      );
      if (burned.success) {
        expect(File('${dir.path}/burned.mp4').lengthSync(), greaterThan(0));
      } else {
        // homebrew 的 ffmpeg 默认不带 libass，这时必须给的是这句人话，
        // 而不是让 ffmpeg 自己吐一个 234 退出码。
        expect(burned.message, contains('libass'));
      }

      dir.deleteSync(recursive: true);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
