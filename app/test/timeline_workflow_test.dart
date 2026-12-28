import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';

class _Interrupted implements TimelineProcessRunner {
  int attempts = 0;
  String? streams;
  int exitCode = 1;
  String? outputSeconds;
  List<String> lastArguments = [];

  @override
  Future<String?> runForOutput(
    String executable,
    List<String> arguments,
  ) async => arguments.contains('stream=duration') ? outputSeconds : streams;

  @override
  Future<int?> run(String executable, List<String> arguments) async {
    attempts++;
    lastArguments = arguments;
    await File(arguments.last).writeAsString('部分视频');
    return exitCode;
  }
}

void main() {
  late Directory root;
  late File video;
  late File subtitle;
  late File file;
  late TimelineEditorController editor;
  late _Interrupted runner;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('timeline-workflow-');
    video = File('${root.path}/原片.mp4')..writeAsStringSync('原片');
    subtitle = File('${root.path}/原文.srt')..writeAsStringSync('原文');
    file = File('${root.path}/工程.vtimeline');
    runner = _Interrupted();
    editor = TimelineEditorController(
      exporter: FfmpegTimelineExporter(runner: runner),
    );
    expect(
      editor.addClip(
        trackId: '',
        newTrack: TimelineTrackKind.video,
        sourcePath: video.path,
        sourceStart: const Duration(microseconds: 28916667),
        sourceEnd: const Duration(microseconds: 28958333),
        label: '单帧',
        frameRate: 24,
        aspectRatio: 9 / 16,
      ),
      isNull,
    );
  });
  tearDown(() async {
    editor.dispose();
    await root.delete(recursive: true);
  });

  test('取消或校验失败不创建空轨道，单帧和工程配置跨进程往返', () async {
    expect(
      editor.addClip(
        trackId: '',
        newTrack: TimelineTrackKind.overlay,
        sourcePath: video.path,
        sourceStart: const Duration(seconds: 2),
        sourceEnd: const Duration(seconds: 1),
      ),
      isNotNull,
    );
    expect(editor.project.tracks.length, 1);
    expect(editor.project.outputSize, '720x1280');
    editor.setSubtitle(subtitle.path);
    editor.setResolution('360x640');
    expect(await editor.saveTo(file.path), file.path);
    expect(editor.modified, isFalse);
    final next = TimelineEditorController();
    addTearDown(next.dispose);
    expect(await next.loadFrom(file.path), isNull);
    expect(next.project.toJson(), editor.project.toJson());
    expect(next.project.firstVideo!.sourceStart.inMicroseconds, 28916667);
    expect(next.project.firstVideo!.sourceEnd.inMicroseconds, 28958333);
    final first = next.project.videoTrack!;
    expect(next.addClip(trackId: first.id, sourcePath: video.path), isNull);
    expect(next.project.videoTrack!.clips.last.position, first.end);
    expect(
      next.project.videoTrack!.clips.last.id,
      isNot(first.clips.single.id),
    );
    final track = next.addTrack(TimelineTrackKind.audio);
    expect(track, isNot(first.id));
    expect(next.project.subtitlePath, subtitle.path);
    expect(next.project.outputSize, '360x640');
    expect(next.modified, isTrue);
  });

  test('老工程可读，损坏的工程和未知版本不替换当前工程', () async {
    final json = editor.project.toJson();
    final raw = jsonDecode(jsonEncode(json)) as Map;
    final first = raw['tracks'][0]['clips'][0] as Map;
    first
      ..remove('frame_rate')
      ..remove('aspect_ratio');
    file.writeAsStringSync(jsonEncode(raw));
    expect(await editor.loadFrom(file.path), isNull);
    expect(editor.project.firstVideo!.frameRate, isNull);
    editor.setSubtitle(subtitle.path);
    final snapshot = editor.project;
    final broken = File('${root.path}/错误.vtimeline');
    for (final bad in [
      {},
      {'version': 999, 'tracks': []},
      {
        'tracks': [null],
      },
      {...json, 'resolution': '0x0'},
      {
        'tracks': [...raw['tracks'], ...raw['tracks']],
      },
    ]) {
      broken.writeAsStringSync(jsonEncode(bad));
      expect(await editor.loadFrom(broken.path), isNotNull);
      expect(editor.project, same(snapshot));
      expect(editor.projectPath, file.path);
      expect(editor.modified, isTrue);
    }
    expect(await editor.saveTo(subtitle.path), isNull);
    expect(editor.modified, isTrue);
    expect(subtitle.readAsStringSync(), '原文');
  });

  test('仅缩短导出副本中的片尾编码边距，真正越界时不启动编码', () async {
    runner.streams = '{"streams":[{"codec_type":"video","duration":"68.000"}]}';
    final first = editor.project.firstVideo!;
    final track = editor.project.videoTrack!;
    final target = '${root.path}/片尾.mp4';
    editor.updateClip(
      track.id,
      first.id,
      sourceStart: const Duration(microseconds: 67958333),
      sourceEnd: const Duration(milliseconds: 68021),
    );
    await editor.export(outputPath: target);
    expect(runner.attempts, 1);
    expect(
      runner.lastArguments.join(' '),
      contains('trim=start=67.958333:end=68.000'),
    );
    expect(runner.lastArguments.join(' '), contains('trim=end_frame=1'));
    expect(editor.project.firstVideo!.sourceEnd.inMilliseconds, 68021);
    editor.updateClip(
      track.id,
      first.id,
      sourceEnd: const Duration(seconds: 69),
    );
    await editor.export(outputPath: target);
    expect(runner.attempts, 1);
    expect(editor.status, contains('超出素材时长'));
    expect(File(target).existsSync(), isFalse);
  });

  test('编码返回成功仍需有效画面，回放使用成片视频流时间', () async {
    runner.streams = '{"streams":[{"codec_type":"video","duration":"68.000"}]}';
    runner.exitCode = 0;
    final target = File('${root.path}/回放.mp4')..writeAsStringSync('旧版本');
    runner.outputSeconds = '';
    await editor.export(outputPath: target.path);
    expect(editor.lastOutputPath, isNull);
    expect(target.readAsStringSync(), '旧版本');
    runner.outputSeconds = '0.041667\n';
    await editor.export(outputPath: target.path);
    expect(editor.lastOutputPath, target.path);
    expect(editor.lastOutputDuration, const Duration(microseconds: 41667));
    editor.reset();
    expect(editor.lastOutputDuration, isNull);
  });

  test('不覆盖源文件、字幕和工程的别名，编码中断不替换旧成片', () async {
    editor.setSubtitle(subtitle.path);
    await editor.saveTo(file.path);
    final original = file.readAsStringSync();
    final previous = File('${root.path}/已存在.mp4')..writeAsStringSync('旧版本');
    for (final source in [video, subtitle, file]) {
      final alias = Link('${source.path}.alias.mp4')..createSync(source.path);
      await editor.export(outputPath: alias.path, burnSubtitles: subtitle.path);
      expect(editor.lastOutputPath, isNull);
      expect(alias.existsSync(), isTrue);
    }
    await editor.export(outputPath: video.path);
    expect(runner.attempts, 0);
    await editor.export(outputPath: previous.path);
    expect(runner.attempts, 1);
    expect(editor.lastOutputPath, isNull);
    expect(editor.exporting, isFalse);
    expect(previous.readAsStringSync(), '旧版本');
    expect(file.readAsStringSync(), original);
    expect(video.readAsStringSync(), '原片');
    expect(subtitle.readAsStringSync(), '原文');
    expect(root.listSync().whereType<Directory>(), isEmpty);
  });
}
