import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/editor/timeline_recovery.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/ui/editor/timeline_dialogs.dart';

class _DelayedStore extends TimelineRecoveryStore {
  _DelayedStore(Directory root) : super(rootDirectory: root);

  final started = Completer<void>();
  final release = Completer<void>();
  bool fail = false;

  @override
  Future<void> save(TimelineDraft draft) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    if (fail) throw const FileSystemException('空间不足');
    await super.save(draft);
  }
}

void main() {
  late Directory root;
  late TimelineRecoveryStore store;
  late File output;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('timeline-recovery-');
    store = TimelineRecoveryStore(rootDirectory: root);
    output = File('${root.path}/剪辑.vtimeline');
  });
  tearDown(() => root.delete(recursive: true));

  TimelineEditorController create() {
    final editor = TimelineEditorController(recovery: store);
    addTearDown(() async {
      await editor.pendingRecovery;
      editor.dispose();
    });
    return editor;
  }

  test('新轨和片段一次撤销，存盘点、选中片段和恢复副本随历史同步', () async {
    final editor = create();
    void add(TimelineTrackKind kind) {
      expect(
        editor.addClip(
          newTrack: kind,
          trackId: '',
          sourcePath: '/source.mp4',
          sourceStart: const Duration(seconds: 37),
          sourceEnd: const Duration(microseconds: 37041667),
          frameRate: 24,
        ),
        isNull,
      );
    }

    add(TimelineTrackKind.video);
    final id = editor.project.firstVideo!.id;
    expect(editor.selectedClipId, id);
    await editor.pendingRecovery;
    expect(await store.drafts(), hasLength(1));
    editor.undo();
    expect(editor.project.tracks, isEmpty);
    expect(editor.canUndo, isFalse);
    expect(editor.selectedClipId, isNull);
    expect(editor.modified, isFalse);
    await editor.pendingRecovery;
    expect(await store.drafts(), isEmpty);
    editor.redo();
    expect(editor.selectedClipId, id);
    expect(await editor.saveTo(output.path), output.path);
    final saved = editor.lastSavedAt;
    expect(saved, isNotNull);
    add(TimelineTrackKind.overlay);
    final overlay = editor.selectedClipId;
    expect(overlay, isNot(id));
    expect(editor.lastSavedAt, saved);
    expect(editor.relinkSource('/source.mp4', '/moved.mp4'), isNull);
    expect(editor.project.sources.toSet(), {'/moved.mp4'});
    editor.undo();
    expect(editor.project.sources.toSet(), {'/source.mp4'});
    expect(editor.selectedClipId, overlay);
    editor.undo();
    expect(editor.modified, isFalse);
    expect(editor.selectedClipId, id);
    await editor.pendingRecovery;
    expect(await store.drafts(), isEmpty);
    editor.redo();
    expect(editor.modified, isTrue);
    await editor.pendingRecovery;
    final draft = (await store.drafts()).single;
    expect(
      draft.project.tracks.last.clips.single.duration.inMicroseconds,
      41667,
    );
    editor.setResolution('640x360');
    expect(editor.canRedo, isFalse);
    expect(await editor.loadFrom(output.path), isNull);
    expect(editor.lastSavedAt, isNotNull);
    expect(editor.canUndo || editor.canRedo, isFalse);
    expect(editor.selectedClipId, isNull);
    await editor.restoreDraft(draft);
    editor.setSubtitle('/字幕.srt');
    editor.undo();
    expect(editor.modified, isTrue);
    await editor.pendingRecovery;
    expect(
      (await store.drafts()).single.project.toJson(),
      draft.project.toJson(),
    );
  });

  test('未命名工程保留单帧、多轨、字幕和输出设置，恢复两次仍只保留同一份副本', () async {
    final first = create();
    expect(await store.drafts(), isEmpty);
    for (final track in TimelineTrackKind.values) {
      expect(
        first.addClip(
          newTrack: track,
          trackId: '',
          sourcePath: '${root.path}/${track.name}.mp4',
          sourceStart: const Duration(seconds: 37),
          sourceEnd: const Duration(microseconds: 37041667),
          frameRate: 24,
          label: '第 888 帧',
        ),
        isNull,
      );
    }
    first.setExportMode(TimelineExportMode.fast);
    first.setSubtitle('${root.path}/双语.srt');
    first.setResolution('1920x1080');
    await first.pendingRecovery;
    final draft = (await store.drafts()).single;
    expect(draft.project.toJson(), first.project.toJson());
    expect(draft.project.firstVideo!.duration.inMicroseconds, 41667);
    expect(draft.project.exportMode, TimelineExportMode.fast);
    final second = create();
    await second.restoreDraft(draft);
    expect(second.modified, isTrue);
    expect(second.projectPath, isNull);
    expect(second.project.sources, first.project.sources);
    second.setResolution('640x360');
    await second.pendingRecovery;
    final latest = (await store.drafts()).single;
    expect(latest.id, draft.id);
    expect(latest.project.outputSize, '640x360');
    final third = create();
    await third.restoreDraft(latest);
    expect(await third.saveTo(output.path), output.path);
    expect(await store.drafts(), isEmpty);
    final fresh = create();
    expect(await fresh.loadFrom(output.path), isNull);
    expect(fresh.modified, isFalse);
    expect(fresh.project.toJson(), latest.project.toJson());
    fresh.setSubtitle(fresh.project.subtitlePath);
    fresh.setResolution(fresh.project.outputSize);
    fresh.setExportMode(fresh.project.exportMode);
    expect(fresh.modified, isFalse);
    expect(await store.drafts(), isEmpty);
  });

  test('已存工程改动和其他工程、字幕草稿互不覆盖，损坏输入与保存失败保留原件', () async {
    final subtitles = FileProjectAutosaveStore(rootDirectory: root);
    await subtitles.save(
      VsasrProject(
        mediaPath: '影片.mp4',
        config: AsrConfig(),
        result: const TranscriptionResult(
          duration: 1,
          segments: [Segment(text: '字幕在这里', start: 0, end: 1)],
        ),
      ),
    );
    final a = create()..addTrack(TimelineTrackKind.video);
    await a.saveTo(output.path);
    final original = await output.readAsString();
    a.addTrack(TimelineTrackKind.audio);
    final b = create()..addTrack(TimelineTrackKind.overlay);
    await Future.wait([a.pendingRecovery, b.pendingRecovery]);
    expect(await store.drafts(), hasLength(2));
    final draft = (await store.drafts()).singleWhere(
      (d) => d.name == '剪辑.vtimeline',
    );
    final damaged = File('${root.path}/坏文件.vtimeline')..writeAsStringSync('{');
    expect(await a.loadFrom(damaged.path), contains('工程文件不完整'));
    expect(await a.saveTo('${damaged.path}/无效目录.vtimeline'), isNull);
    expect(a.modified, isTrue);
    expect(a.project.toJson(), draft.project.toJson());
    expect(await store.drafts(), hasLength(2));
    final recovered = create();
    await recovered.restoreDraft(draft);
    expect(recovered.projectName, '剪辑.vtimeline');
    expect(recovered.projectPath, isNull);
    expect(await output.readAsString(), original);
    expect(await recovered.saveTo('${root.path}/恢复.vtimeline'), isNotNull);
    expect((await store.drafts()).single.project.toJson(), b.project.toJson());
    expect((await subtitles.load())?.result.text, '字幕在这里');
    await subtitles.clear();
    expect(await store.drafts(), hasLength(1));
    await b.discardOnExit();
    expect(await store.drafts(), isEmpty);
    expect(await output.readAsString(), original);
  });

  test('磁盘上另有修改不可静默覆盖，载入成功后才移除旧快照', () async {
    final editor = create()..addTrack(TimelineTrackKind.video);
    await editor.saveTo(output.path);
    editor.setResolution('1920x1080');
    await editor.pendingRecovery;
    final external = jsonEncode({'version': 1, 'tracks': []});
    await output.writeAsString(external);
    expect(await editor.saveTo(output.path), isNull);
    expect(editor.status, contains('请另存工程'));
    expect(editor.status, isNot(contains('FormatException')));
    expect(await output.readAsString(), external);
    expect(editor.modified, isTrue);
    expect(await store.drafts(), hasLength(1));
    expect(await editor.loadFrom(output.path), isNull);
    expect(editor.project.tracks, isEmpty);
    expect(editor.project.exportMode, TimelineExportMode.accurate);
    expect(editor.modified, isFalse);
    expect(await store.drafts(), isEmpty);
  });

  test('写入较慢时保存、放弃与后续编辑按顺序执行，旧副本不会重新出现', () async {
    final delayed = _DelayedStore(root);
    store = delayed;
    final editor = create()..addTrack(TimelineTrackKind.video);
    await delayed.started.future;
    editor.addTrack(TimelineTrackKind.overlay);
    editor.reset();
    editor.addTrack(TimelineTrackKind.audio);
    delayed.release.complete();
    await editor.pendingRecovery;
    expect(
      (await store.drafts()).single.project.tracks.single.kind,
      TimelineTrackKind.audio,
    );
    delayed.fail = true;
    editor.addTrack(TimelineTrackKind.overlay);
    await editor.pendingRecovery;
    expect(editor.recoveryError, isNotNull);
    expect((await store.drafts()).single.project.tracks, hasLength(1));
    delayed.fail = false;
    editor.addTrack(TimelineTrackKind.video);
    await editor.pendingRecovery;
    expect(editor.recoveryError, isNull);
    expect((await store.drafts()).single.project.tracks, hasLength(3));
    final save = editor.saveTo(output.path);
    editor.setResolution('360x640');
    await save;
    await editor.pendingRecovery;
    expect(editor.modified, isTrue);
    expect((await store.drafts()).single.project.outputSize, '360x640');
    await editor.saveTo(output.path);
    expect(await store.drafts(), isEmpty);
  });

  test('错误副本和中断的临时文件不影响可恢复工程，不自动删除任何其他文件', () async {
    final editor = create()..addTrack(TimelineTrackKind.video);
    await editor.pendingRecovery;
    final folder = '${root.path}/recovery/timelines';
    final bad = File('$folder/123-0-1.json')..writeAsStringSync('{');
    final pending = File('$folder/output.json.tmp')..writeAsStringSync('{}');
    expect(await store.drafts(), hasLength(1));
    await editor.discardOnExit();
    expect(await store.drafts(), isEmpty);
    expect(await bad.exists(), isTrue);
    expect(await pending.exists(), isTrue);
    await expectLater(store.clear('../123'), throwsFormatException);
  });

  testWidgets('迷你窗口也能取消退出，另存期间不会叠加第二个退出或清空操作', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 132);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final editor = TimelineEditorController()
      ..addTrack(TimelineTrackKind.video);
    addTearDown(editor.dispose);
    const page = Scaffold(body: SizedBox());
    await tester.pumpWidget(const MaterialApp(home: page));
    final context = tester.element(find.byWidget(page));
    final picker = Completer<String?>();
    var proceeds = 0;
    Future<bool> leave() => protectTimeline(
      context,
      editor,
      title: '退出前保存剪辑工程？',
      pickPath: (_) => picker.future,
      proceed: () async {
        proceeds++;
        return true;
      },
    );

    final first = leave();
    await tester.pumpAndSettle();
    expect(find.text('保存').hitTestable(), findsOneWidget);
    expect(find.text('不保存').hitTestable(), findsOneWidget);
    expect(find.text('取消').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await first, isFalse);
    final second = leave();
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(await leave(), isFalse);
    expect(find.byKey(const Key('timelineUnsaved')), findsNothing);
    picker.complete(null);
    await tester.pumpAndSettle();
    expect(await second, isFalse);
    expect(proceeds, 0);
    expect(editor.modified, isTrue);
    expect(editor.project.tracks, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
