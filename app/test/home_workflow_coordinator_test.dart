import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/model_manager.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/diagnostics/performance_log_store.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/ui/batch_queue_store.dart';
import 'package:vsasr_app/src/ui/home_workflow_coordinator.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

import 'support/fake_asr.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory workspace;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('vsasr_workflow_test');
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  late FileProjectAutosaveStore store;
  late BatchQueueStore queue;
  setUp(() {
    store = FileProjectAutosaveStore(rootDirectory: workspace);
    queue = BatchQueueStore(rootDirectory: workspace);
  });

  VsasrProject project(String path, [String? text]) => VsasrProject(
    mediaPath: path,
    config: AsrConfig(),
    result: TranscriptionResult(
      duration: 83,
      segments: [if (text != null) Segment(text: text, start: 0, end: 1)],
    ),
  );

  Future<HomeWorkflowCoordinator> start({
    Future<void> Function()? onSavePlayback,
    Future<bool> Function()? onConfirmExit,
    HomeProjectRecoveryCallback? review,
    HomeBatchRecoveryCallback? batchReview,
    bool inline = false,
  }) async {
    final controller = TranscribeController(
      models: ModelManager(root: workspace.path),
      offlineMode: true,
    );
    final workflow = HomeWorkflowCoordinator(
      controller: controller,
      live: null,
      settings: null,
      autosave: store,
      batchQueue: queue,
      performanceLog: PerformanceLogStore(rootDirectory: workspace),
      onSavePlayback: onSavePlayback,
      onConfirmExit: onConfirmExit,
      onError: (message) {
        if (!message.startsWith('已恢复')) fail(message);
      },
    )..init();
    addTearDown(() async {
      await workflow.endSession();
      workflow.dispose();
      await controller.shutdown();
      controller.dispose();
    });
    await workflow.loadRecovery(
      inlineRecovery: inline,
      onProjectRecovery: review ?? (_) async => fail('不应重复提示恢复'),
      onBatchRecovery: batchReview ?? (_, _) async => fail('不应有批量任务'),
    );
    return workflow;
  }

  test('旧版播放产生的零句快照不提示，载入、切轨和缓存不会创建编辑', () async {
    await store.beginSession();
    final file = '${workspace.path}/recovery/autosave.vsasr.json';
    await const ProjectFileStore().save(file, project('audio.wav'));
    for (var i = 0; i < 3; i++) {
      final workflow = await start();
      final controller = workflow.controller;
      await controller.loadProject(project('audio.wav'));
      await controller.loadProject(project('movie.mp4', '原轨'));
      controller.applyImportedResult(
        project('movie.mp4', '缓存').result,
        mediaPath: 'movie.mp4',
        markProjectChange: false,
      );
      expect(workflow.draftCount, 0);
      expect(controller.projectRevision, 0);
      await workflow.endSession();
      expect(await store.wasPreviousSessionUnclean(), isFalse);
      expect(await store.load(), isNull);
    }
  });

  test('退出确认只弹一次，取消不结束会话，重试才提交进度与新编辑', () async {
    final gate = Completer<bool>();
    var requests = 0;
    var writes = 0;
    final workflow = await start(
      onConfirmExit: () async => ++requests == 1 ? await gate.future : true,
      onSavePlayback: () async {
        writes++;
      },
    );
    final first = workflow.didRequestAppExit();
    final duplicate = workflow.didRequestAppExit();
    expect(duplicate, same(first));
    expect(requests, 1);
    expect(writes, 0);
    gate.complete(false);
    expect(await first, AppExitResponse.cancel);
    expect(await duplicate, AppExitResponse.cancel);
    expect(workflow.endingSession, isFalse);
    expect(await store.wasPreviousSessionUnclean(), isTrue);
    await workflow.controller.loadProject(project('after.mp4', '原稿'));
    workflow.controller.applyEditedResult(project('after.mp4', '取消后修改').result);
    expect(await workflow.didRequestAppExit(), AppExitResponse.exit);
    expect(requests, 2);
    expect(writes, 1);
    expect((await store.load())?.result.text, '取消后修改');
    expect(await store.wasPreviousSessionUnclean(), isFalse);
  });

  test('退出等待播放记录，合并重复退出并写完防抖中的编辑和批量队列', () async {
    final gate = Completer<void>();
    int writes = 0;
    final workflow = await start(
      onSavePlayback: () {
        writes++;
        return gate.future;
      },
    );
    await workflow.controller.loadProject(project('a.mp4', '原稿'));
    workflow.controller.applyEditedResult(project('a.mp4', '最后的编辑').result);
    workflow.batch.enqueue(['queue.wav']);
    await workflow.controller.loadProject(project('b.wav'));
    final exit = workflow.didRequestAppExit();
    final second = workflow.endSession();
    expect(await store.wasPreviousSessionUnclean(), isTrue);
    expect(writes, 1);
    gate.complete();
    expect(await exit, AppExitResponse.exit);
    await second;
    final saved = await store.load();
    expect(saved?.mediaPath, 'a.mp4');
    expect(saved?.result.text, '最后的编辑');
    expect((await queue.load())?.items.single.path, 'queue.wav');
    expect(await store.wasPreviousSessionUnclean(), isFalse);
    final restarted = await start(
      batchReview: (_, count) async {
        expect(count, 1);
        return true;
      },
    );
    expect(restarted.batch.items.single.path, 'queue.wav');
    expect(restarted.batch.running, isFalse);
    expect(restarted.draftCount, 1);
    expect(restarted.recoveryPreview, isNull);
  });

  test('异常退出后能找回主动清空的字幕，未修改再退出不会重问', () async {
    final first = await start();
    await first.controller.loadProject(project('clip.mp4', '原文'));
    first.controller.applyEditedResult(project('clip.mp4').result);
    await first.endSession();
    // 按发生中断时的磁盘状态启动，保留 session.lock。
    await store.beginSession();
    final restored = await start(inline: true);
    expect(restored.recoveryPreview?.result.isEmpty, isTrue);
    await restored.reviewDraft((snapshot) async {
      await restored.controller.loadProject(snapshot);
      return true;
    });
    expect(restored.controller.filePath, 'clip.mp4');
    expect(restored.controller.projectRevision, 0);
    expect(restored.recoveryPreview, isNull);
    await restored.endSession();
    expect(await store.load(), isNull);
    // 甚至下一次纯播放异常退出，也不能把已经处理的稿子再次弹出。
    await store.beginSession();
    final next = await start();
    expect(next.draftCount, 1);
    expect(next.recoveryPreview, isNull);
    await next.endSession();
    expect((await start()).recoveryPreview, isNull);
  });

  test('稍后保留旧稿，新片编辑和显式丢弃只影响各自的副本', () async {
    await store.beginSession();
    await store.save(project('old.mp4', '未完成的字幕'));
    final first = await start(inline: true);
    first.postponeDraft();
    expect(first.recoveryPreview, isNull);
    expect(first.draftCount, 1);
    await first.controller.loadProject(project('new.wav'));
    first.controller.applyEditedResult(project('new.wav', '新片编辑').result);
    await first.endSession();
    final second = await start();
    expect(second.draftCount, 2);
    await second.reviewDraft((draft) async {
      expect(draft.result.text, '新片编辑');
      return false;
    });
    expect(second.draftCount, 1);
    await second.reviewDraft((draft) async {
      expect(draft.result.text, '未完成的字幕');
      await second.controller.loadProject(draft);
      return true;
    });
    await second.projectSaved(second.controller.projectSnapshot);
    await second.endSession();
    expect(await store.drafts(), isEmpty);
    expect(await store.load(), isNull);
  });

  test('保存对话框期间更新的字幕不会被上个版本的完成回调清空', () async {
    final workflow = await start();
    final c = workflow.controller;
    c.applyImportedResult(project('a.mp4', '第一版').result, mediaPath: 'a.mp4');
    final saved = c.projectSnapshot;
    c.applyEditedResult(project('a.mp4', '第二版').result);
    await workflow.projectSaved(saved);
    await workflow.endSession();
    expect((await store.load())?.result.text, '第二版');
  });

  test('手动保存最新稿，即使早一版正在落盘也不会留下旧的恢复快照', () async {
    final workflow = await start();
    final c = workflow.controller;
    c.applyImportedResult(project('a.mp4', '第一版').result, mediaPath: 'a.mp4');
    c.applyEditedResult(project('a.mp4', '第二版').result);
    await workflow.projectSaved(c.projectSnapshot);
    await workflow.endSession();
    expect(await store.load(), isNull);
    expect(await store.drafts(), isEmpty);
  });

  test('批量状态变化由首页协调器统一通知', () async {
    final TranscribeController controller = TranscribeController(
      decoder: FakeDecoder(),
      models: ModelManager(root: workspace.path),
      launch: ({
        required AsrConfig config,
        required bool allowDownload,
        required ModelProgress onModelProgress,
      }) async => FakeTranscriber(language: config.language),
    );
    final HomeWorkflowCoordinator coordinator = HomeWorkflowCoordinator(
      controller: controller,
      live: null,
      settings: null,
      autosave: FileProjectAutosaveStore(rootDirectory: workspace),
      batchQueue: BatchQueueStore(rootDirectory: workspace),
      performanceLog: PerformanceLogStore(rootDirectory: workspace),
      onError: (_) {},
    )..init();
    addTearDown(() async {
      coordinator.dispose();
      await controller.shutdown();
    });

    int notifications = 0;
    coordinator.addListener(() => notifications++);
    coordinator.batch.enqueue(<String>['/tmp/one.wav', '/tmp/two.wav']);

    expect(coordinator.batch.items, hasLength(2));
    expect(notifications, greaterThanOrEqualTo(1));
    expect(coordinator.batchBusy, isFalse);
  });
}
