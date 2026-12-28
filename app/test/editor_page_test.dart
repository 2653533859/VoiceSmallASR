import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/ui/editor/editor_page.dart';

/// 记录导出请求，不真跑 ffmpeg。
class _RecordingExporter implements TimelineExporter {
  TimelineExportRequest? last;

  @override
  Future<TimelineExportResult> export(TimelineExportRequest request) async {
    last = request;
    return TimelineExportResult(
      success: true,
      outputPath: request.outputPath,
    );
  }
}

void main() {
  testWidgets('空工程时给出提示，导出按钮不可用', (WidgetTester tester) async {
    final TimelineEditorController controller = TimelineEditorController();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: EditorPage(controller: controller))),
    );

    expect(find.byKey(const Key('editorEmptyHint')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editorExport'))).onPressed,
      isNull,
    );
    // 工程问题会被列出来：既没轨道，也没有主视频轨。
    expect(find.byKey(const Key('editorProblems')), findsOneWidget);
  });

  testWidgets('加轨道 → 加片段 → 可以导出', (WidgetTester tester) async {
    final TimelineEditorController controller = TimelineEditorController();
    final _RecordingExporter exporter = _RecordingExporter();
    final TimelineEditorController wired = TimelineEditorController(
      exporter: exporter,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorPage(
            controller: wired,
            pickExportPath: (_) async => null,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('editorAddVideoTrack')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editorEmptyHint')), findsNothing);
    // 只有一个空轨道，仍然不能导出。
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editorExport'))).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('editorAddClip-t1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clipSource')), '/media/a.mp4');
    await tester.enterText(find.byKey(const Key('clipStart')), '2');
    await tester.enterText(find.byKey(const Key('clipEnd')), '8');
    await tester.tap(find.byKey(const Key('clipSubmit')));
    await tester.pumpAndSettle();

    expect(wired.project.videoTrack!.clips, hasLength(1));
    expect(find.bySemanticsLabel('片段操作 a.mp4'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^删除轨道 .+')), findsOneWidget);
    expect(find.byKey(const Key('editorProblems')), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('editorExport'))).onPressed,
      isNotNull,
    );
    expect(controller.project.isEmpty, isTrue);
  });

  testWidgets('出点早于入点时留在对话框里并报错', (WidgetTester tester) async {
    final TimelineEditorController controller = TimelineEditorController();
    controller.addTrack(TimelineTrackKind.video);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: EditorPage(controller: controller))),
    );

    await tester.tap(find.byKey(const Key('editorAddClip-t1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clipSource')), '/media/a.mp4');
    await tester.enterText(find.byKey(const Key('clipStart')), '9');
    await tester.enterText(find.byKey(const Key('clipEnd')), '3');
    await tester.tap(find.byKey(const Key('clipSubmit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('clipError')), findsOneWidget);
    expect(find.text('出点必须晚于入点'), findsOneWidget);
    expect(controller.project.videoTrack!.clips, isEmpty);
  });

  testWidgets('叠加轨重叠会被拒绝并提示', (WidgetTester tester) async {
    final TimelineEditorController controller = TimelineEditorController();
    controller.addTrack(TimelineTrackKind.video);
    final String video = controller.project.videoTrack!.id;
    controller.addClip(
      trackId: video,
      sourcePath: '/media/a.mp4',
      sourceStart: Duration.zero,
      sourceEnd: const Duration(seconds: 60),
    );
    final String overlay = controller.addTrack(TimelineTrackKind.overlay);
    expect(
      controller.addClip(
        trackId: overlay,
        sourcePath: '/media/pip.mp4',
        sourceStart: Duration.zero,
        sourceEnd: const Duration(seconds: 5),
        position: Duration.zero,
      ),
      isNull,
    );
    expect(
      controller.addClip(
        trackId: overlay,
        sourcePath: '/media/pip.mp4',
        sourceStart: Duration.zero,
        sourceEnd: const Duration(seconds: 5),
        position: const Duration(seconds: 2),
      ),
      contains('重叠'),
    );
  });

  testWidgets('导出会把分辨率与字幕一起带出去', (WidgetTester tester) async {
    final _RecordingExporter exporter = _RecordingExporter();
    final TimelineEditorController controller = TimelineEditorController(
      exporter: exporter,
    );
    final String video = controller.addTrack(TimelineTrackKind.video);
    controller.addClip(
      trackId: video,
      sourcePath: '/media/a.mp4',
      sourceEnd: const Duration(seconds: 4),
    );
    String? pickedName;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorPage(
            controller: controller,
            pickSubtitleFile: () async => '/media/a.srt',
            pickExportPath: (String name) async {
              pickedName = name;
              return '/out/成片.mp4';
            },
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('editorPickSubtitle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('editorClearSubtitle')), findsOneWidget);
    expect(find.bySemanticsLabel('不烧字幕'), findsOneWidget);

    await tester.tap(find.byKey(const Key('editorExport')));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(pickedName, '成片.mp4');
    expect(exporter.last, isNotNull);
    expect(exporter.last!.outputPath, '/out/成片.mp4');
    expect(exporter.last!.width, 1280);
    expect(exporter.last!.burnSubtitles, '/media/a.srt');
    expect(find.byKey(const Key('editorStatus')), findsOneWidget);
    expect(find.textContaining('导出完成'), findsOneWidget);
  });

  testWidgets('窄窗口从多个素材选择已存片段，新建音频轨只保留声音', (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final editor = TimelineEditorController();
    addTearDown(editor.dispose);
    editor.addClip(
      trackId: '',
      newTrack: TimelineTrackKind.video,
      sourcePath: '/media/视频.mp4',
      sourceEnd: const Duration(seconds: 6),
    );
    const source = '/media/一段名称很长的原始录音，用于测试竖窗中的音频轨道显示.wav';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EditorPage(
            controller: editor,
            currentMedia: source,
            pickSourceFile: () async => null,
            sourceClips: const [
              TimelineClip(
                id: 'selection',
                sourcePath: source,
                sourceStart: Duration(seconds: 2),
                sourceEnd: Duration(seconds: 5),
                label: '录音选区',
              ),
              TimelineClip(
                id: 'saved-0',
                sourcePath: source,
                sourceStart: Duration(seconds: 5),
                sourceEnd: Duration(seconds: 7),
                label: '画外音',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('editorClipSource')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('画外音').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editorInsertSelection')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('clipSourceRange'))).data,
      '00:05.000 – 00:07.000',
    );
    expect(find.byKey(const Key('clipStart')), findsNothing);
    await tester.tap(find.byKey(const Key('clipPrecision')));
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
    expect(find.byKey(const Key('clipTrack')), findsNothing);
    await tester.tap(find.byKey(const Key('clipSubmit')));
    await tester.pumpAndSettle();
    final audio = editor.project.tracksOfKind(TimelineTrackKind.audio).single;
    expect(audio.clips.single.label, '画外音');
    expect(audio.clips.single.sourceStart, const Duration(seconds: 5));
    expect(editor.project.tracks, hasLength(2));
    expect(editor.canExport, isTrue);
  });

  test('主轨调序会重排位置', () {
    final TimelineEditorController controller = TimelineEditorController();
    final String video = controller.addTrack(TimelineTrackKind.video);
    controller.addClip(
      trackId: video,
      sourcePath: '/media/a.mp4',
      sourceEnd: const Duration(seconds: 4),
    );
    controller.addClip(
      trackId: video,
      sourcePath: '/media/b.mp4',
      sourceEnd: const Duration(seconds: 6),
    );
    expect(controller.project.totalDuration, const Duration(seconds: 10));
    // id 由控制器自己发，不要写死。
    final String lastId = controller.project.videoTrack!.clips.last.id;
    controller.moveClip(video, lastId, -1);
    expect(controller.project.videoTrack!.clips.first.sourcePath, '/media/b.mp4');
    expect(controller.project.videoTrack!.clips.first.position, Duration.zero);
    expect(
      controller.project.videoTrack!.clips.last.position,
      const Duration(seconds: 6),
    );
  });

  test('工程能存成 JSON 再读回来', () async {
    final TimelineEditorController controller = TimelineEditorController();
    final String video = controller.addTrack(TimelineTrackKind.video);
    controller.addClip(
      trackId: video,
      sourcePath: '/media/a.mp4',
      sourceEnd: const Duration(seconds: 4),
    );
    final Directory dir = Directory.systemTemp.createTempSync('editorjson');
    final String path =
        '${dir.path}/p.${TimelineEditorController.fileExtension}';
    expect(await controller.saveTo(path), path);
    final TimelineEditorController other = TimelineEditorController();
    expect(await other.loadFrom(path), isNull);
    expect(other.project.totalDuration, const Duration(seconds: 4));
    expect(other.project.videoTrack!.clips.single.sourcePath, '/media/a.mp4');
    dir.deleteSync(recursive: true);
  });

  testWidgets('剪辑页在英文界面下全是英文', (WidgetTester tester) async {
    final TimelineEditorController controller = TimelineEditorController();
    await tester.pumpWidget(
      AppStringsScope(
        strings: const AppStrings(UiLanguage.english),
        child: MaterialApp(
          home: Scaffold(body: EditorPage(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Untitled project'), findsOneWidget);
    expect(find.text('Open project'), findsOneWidget);
    expect(find.text('Save project'), findsOneWidget);
    expect(find.text('Add main video track'), findsOneWidget);
    expect(find.text('Add overlay track'), findsOneWidget);
    expect(find.text('Add audio track'), findsOneWidget);
    expect(find.text('Resolution'), findsOneWidget);
    expect(find.text('Export mode'), findsOneWidget);
    expect(find.text('Export video'), findsOneWidget);
    expect(find.text('Export FCPXML'), findsOneWidget);
    expect(find.text('Add a track first, then put clips in it'), findsOneWidget);
    // 工程校验文案由 TimelineProject 产出，语言是从控制器同步过去的
    expect(
      find.text('There are no clips on the timeline yet'),
      findsOneWidget,
    );

    for (final String zh in <String>[
      '剪辑',
      '打开工程',
      '保存工程',
      '加主视频轨',
      '先加一条轨道，再往里放片段',
      '分辨率',
      '导出方式',
      '导出成片',
      '时间线上还没有片段',
    ]) {
      expect(find.text(zh), findsNothing, reason: '$zh 还在英文界面里');
    }

    // 加一条叠加轨：轨道标题按语言现算，对话框标题也跟着走。
    await tester.tap(find.byKey(const Key('editorAddOverlayTrack')));
    await tester.pumpAndSettle();
    expect(find.text('Overlay 1'), findsWidgets);
    await tester.tap(find.byKey(const Key('editorAddClip-t1')));
    await tester.pumpAndSettle();
    expect(find.text('Add a clip to "Overlay 1"'), findsOneWidget);
    expect(find.text('Source media path'), findsOneWidget);
    expect(find.text('In point (s)'), findsOneWidget);
    expect(find.text('Out point (s)'), findsOneWidget);
    expect(find.text('Add to track'), findsOneWidget);
    expect(find.text('往「叠加 1」加片段'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
