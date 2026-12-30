import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/library_auto_transcribe_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/project/batch_translation_cache.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

TranscriptionResult _result({
  required String language,
  required List<String> texts,
}) {
  return TranscriptionResult(
    language: language,
    duration: texts.length * 2.0,
    segments: <Segment>[
      for (int index = 0; index < texts.length; index++)
        Segment(
          text: texts[index],
          start: index * 2.0,
          end: index * 2.0 + 2.0,
          language: language,
          index: index,
        ),
    ],
  );
}

class _FakeProvider implements TranslationProvider {
  _FakeProvider({this.fail = false});

  final bool fail;
  int calls = 0;
  int _nextId = 0;
  String? lastTarget;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async {
    calls++;
    lastTarget = to;
    if (fail) throw StateError('服务不可用');
    return <String>[
      for (final String _ in texts) '译${++_nextId}',
    ];
  }
}

class _ClosableFakeProvider extends _FakeProvider
    implements ClosableTranslationProvider {
  _ClosableFakeProvider({super.fail});

  bool closed = false;

  @override
  void close() => closed = true;
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('vsasr_auto_transcribe');
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// 造一个带 item.json 的条目目录（与导入流程写出的结构一致）。
  Future<Directory> seedItem(String name) async {
    final Directory dir = Directory(p.join(tempDir.path, name));
    await dir.create(recursive: true);
    await const MediaLibraryStore().saveItemAt(
      dir.path,
      LibraryItem(id: 'id-$name', title: name, linkedVideo: '/tmp/$name.mp4'),
    );
    return dir;
  }

  LibraryItem readItem(Directory dir) => LibraryItem.fromJson(
    jsonDecode(File(p.join(dir.path, 'item.json')).readAsStringSync()),
  );

  Future<void> waitIdle(LibraryAutoTranscribeController controller) async {
    while (!controller.idle) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('detectSpokenLanguage 按段落语言多数决，auto 与空串都视为未知', () {
    final TranscriptionResult result = TranscriptionResult(
      language: 'auto',
      duration: 6.0,
      segments: <Segment>[
        const Segment(text: 'a', start: 0.0, end: 2.0, language: 'ja', index: 0),
        const Segment(text: 'b', start: 2.0, end: 4.0, language: 'ja', index: 1),
        const Segment(text: 'c', start: 4.0, end: 6.0, language: 'en', index: 2),
      ],
    );
    expect(detectSpokenLanguage(result), 'ja');
    expect(
      detectSpokenLanguage(
        const TranscriptionResult(
          language: 'auto',
          duration: 0,
          segments: <Segment>[],
        ),
      ),
      '',
    );
  });

  test('中文与粤语识别结果只写原文轨，不装配翻译服务', () async {
    final Directory zhDir = await seedItem('中文片');
    final Directory yueDir = await seedItem('粤语片');
    int prepareCalls = 0;
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => path.contains('yue')
                  ? _result(language: 'yue', texts: <String>['唔该', '早唞'])
                  : _result(language: 'zh', texts: <String>['你好', '世界']),
          prepareTranslation: () async {
            prepareCalls++;
            return null;
          },
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'zh-1',
      itemDirectory: zhDir.path,
      videoPath: '/tmp/zh.mp4',
      title: '中文片',
      translate: true,
    );
    controller.enqueue(
      itemId: 'yue-1',
      itemDirectory: yueDir.path,
      videoPath: '/tmp/yue.mp4',
      title: '粤语片',
      translate: true,
    );
    await waitIdle(controller);

    expect(prepareCalls, 0, reason: '中文（含粤语）不必装配翻译服务');
    expect(controller.tasks, hasLength(2));
    for (final LibraryAutoTask task in controller.tasks) {
      expect(task.phase, LibraryAutoPhase.completed);
      expect(task.translated, isFalse);
      expect(task.note, isNull);
      expect(task.progress, 1);
    }

    final String zhSrt = File(p.join(zhDir.path, 'video.zh.srt')).readAsStringSync();
    expect(zhSrt, contains('你好'));
    expect(zhSrt, contains('世界'));
    final String yueSrt =
        File(p.join(yueDir.path, 'video.yue.srt')).readAsStringSync();
    expect(yueSrt, contains('唔该'));

    final LibrarySubtitleTrack zhTrack = readItem(zhDir).subtitles.single;
    expect(zhTrack.fileName, 'video.zh.srt');
    expect(zhTrack.languageCode, 'zh');
    expect(zhTrack.isOriginal, isTrue);
    expect(zhTrack.origin, LibrarySubtitleOrigin.recognized);
    expect(zhTrack.lineCount, 2);
  });

  test('日文识别结果自动翻译为中文：原文轨 + 纯译文轨，provider 关闭', () async {
    final Directory dir = await seedItem('日语片');
    final _ClosableFakeProvider provider = _ClosableFakeProvider();
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async =>
                  _result(language: 'ja', texts: <String>['こんにちは', 'さようなら']),
          prepareTranslation: () async => LibraryAutoTranslationConfig(
            provider: provider,
            targetLanguage: 'zh-CN',
            providerScope: 'scope',
          ),
          // 默认缓存会走 path_provider；纯 test() 环境没有 binding，注入临时目录。
          cache: BatchTranslationCache(rootDirectory: tempDir),
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'ja-1',
      itemDirectory: dir.path,
      videoPath: '/tmp/ja.mp4',
      title: '日语片',
      translate: true,
    );
    await waitIdle(controller);

    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.completed);
    expect(task.translated, isTrue);
    expect(task.note, isNull);
    expect(task.languageCode, 'ja');
    expect(provider.calls, greaterThanOrEqualTo(1));
    expect(provider.lastTarget, 'zh-CN');
    expect(provider.closed, isTrue);

    expect(
      File(p.join(dir.path, 'video.ja.srt')).readAsStringSync(),
      contains('こんにちは'),
    );
    // 译文轨必须是纯译文：不能把原文当成译文写进去。
    final String translatedSrt =
        File(p.join(dir.path, 'video.zh-CN.srt')).readAsStringSync();
    expect(translatedSrt, contains('译1'));
    expect(translatedSrt, contains('译2'));
    expect(translatedSrt, isNot(contains('こんにちは')));

    final LibraryItem item = readItem(dir);
    expect(item.subtitles, hasLength(2));
    final LibrarySubtitleTrack translated = item.subtitles.firstWhere(
      (LibrarySubtitleTrack track) => !track.isOriginal,
    );
    expect(translated.fileName, 'video.zh-CN.srt');
    expect(translated.languageCode, 'zh-CN');
    expect(translated.origin, LibrarySubtitleOrigin.translated);
    expect(translated.lineCount, 2);
  });

  test('未配置翻译服务：原文轨照常写入并给出提示', () async {
    final Directory dir = await seedItem('日语片二');
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async =>
                  _result(language: 'ja', texts: <String>['ありがとう']),
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'ja-2',
      itemDirectory: dir.path,
      videoPath: '/tmp/ja2.mp4',
      title: '日语片二',
      translate: true,
    );
    await waitIdle(controller);

    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.completed);
    expect(task.translated, isFalse);
    expect(task.note, contains('未配置翻译服务'));
    expect(File(p.join(dir.path, 'video.ja.srt')).existsSync(), isTrue);
    expect(File(p.join(dir.path, 'video.zh-CN.srt')).existsSync(), isFalse);
    expect(readItem(dir).subtitles, hasLength(1));
  });

  test('翻译失败不影响原文轨，note 记录失败原因', () async {
    final Directory dir = await seedItem('日语片三');
    final _ClosableFakeProvider provider = _ClosableFakeProvider(fail: true);
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async =>
                  _result(language: 'ja', texts: <String>['すみません']),
          prepareTranslation: () async => LibraryAutoTranslationConfig(
            provider: provider,
            targetLanguage: 'zh-CN',
            providerScope: 'scope',
          ),
          // 默认缓存会走 path_provider；纯 test() 环境没有 binding，注入临时目录。
          cache: BatchTranslationCache(rootDirectory: tempDir),
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'ja-3',
      itemDirectory: dir.path,
      videoPath: '/tmp/ja3.mp4',
      title: '日语片三',
      translate: true,
    );
    await waitIdle(controller);

    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.completed);
    expect(task.translated, isFalse);
    expect(task.note, contains('自动翻译失败'));
    expect(provider.closed, isTrue);
    expect(File(p.join(dir.path, 'video.ja.srt')).existsSync(), isTrue);
    expect(File(p.join(dir.path, 'video.zh-CN.srt')).existsSync(), isFalse);
    expect(readItem(dir).subtitles, hasLength(1));
  });

  test('识别失败的任务标记 failed，后续条目继续处理', () async {
    final Directory badDir = await seedItem('坏片');
    final Directory goodDir = await seedItem('好片');
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                if (path.contains('bad')) throw StateError('解码失败 $path');
                return _result(language: 'zh', texts: <String>['继续']);
              },
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'bad-1',
      itemDirectory: badDir.path,
      videoPath: '/tmp/bad.mp4',
      title: '坏片',
    );
    controller.enqueue(
      itemId: 'good-1',
      itemDirectory: goodDir.path,
      videoPath: '/tmp/good.mp4',
      title: '好片',
    );
    await waitIdle(controller);

    final LibraryAutoTask failed = controller.tasks[0];
    expect(failed.phase, LibraryAutoPhase.failed);
    expect(failed.isTerminal, isTrue);
    expect(failed.errorText, contains('解码失败'));
    expect(failed.errorText, isNot(contains('/tmp/bad.mp4')));
    final LibraryAutoTask done = controller.tasks[1];
    expect(done.phase, LibraryAutoPhase.completed);
    expect(File(p.join(goodDir.path, 'video.zh.srt')).existsSync(), isTrue);
    expect(File(p.join(badDir.path, 'video.zh.srt')).existsSync(), isFalse);
  });

  test('翻译授权只复用同次导入、相同服务与范围的选择', () async {
    var calls = 0;
    final first = LibraryTranslationBatch(3);
    Future<bool> accept() async {
      calls++;
      return true;
    }
    expect(await first.confirm('first/zh/2', accept), isTrue);
    expect(await first.confirm('first/zh/2', () async => false), isTrue);
    expect(await first.confirm('first/zh/0', accept), isTrue);
    expect(await first.confirm('other/zh/2', () async => false), isFalse);
    // “只保留原文”对本批剩余文件有效，换服务、切回已同意的设置也不能再问或发送。
    expect(await first.confirm('other/zh/2', accept), isFalse);
    expect(await first.confirm('third/zh/2', accept), isFalse);
    expect(await first.confirm('first/zh/2', accept), isFalse);
    expect(await LibraryTranslationBatch(1).confirm('first/zh/2', accept), isTrue);
    expect(calls, 3);
  });

  test('前台与排队任务默认不装配翻译，拒绝外发后写入原文并释放服务', () async {
    final provider = _ClosableFakeProvider();
    var prepares = 0;
    final source = _result(language: 'en', texts: ['Sunset']);
    final controller = LibraryAutoTranscribeController(
      transcribe: (path, {onUpdate, isCancelled}) async => source,
      prepareTranslation: () async {
        prepares++;
        return LibraryAutoTranslationConfig(
          provider: provider,
          targetLanguage: 'zh-CN',
          providerScope: 'offline',
          confirmSend: (task, count) async => false,
        );
      },
      cache: BatchTranslationCache(rootDirectory: tempDir),
    );
    addTearDown(controller.dispose);
    final foreground = await seedItem('单片');
    final background = await seedItem('排队');
    await controller.saveRecognized(
      itemId: '单片', itemDirectory: foreground.path,
      videoPath: '/tmp/foreground.mp4', title: '单片', result: source,
    );
    controller.enqueue(
      itemId: '排队', itemDirectory: background.path,
      videoPath: '/tmp/background.mp4', title: '排队',
    );
    await waitIdle(controller);
    expect(prepares, 0);
    final report = await controller.saveRecognized(
      itemId: '单片', itemDirectory: foreground.path,
      videoPath: '/tmp/foreground.mp4', title: '单片', result: source,
      translate: true,
    );
    expect(report.message, contains('已跳过翻译'));
    expect(prepares, 1);
    expect(provider.calls, 0);
    expect(provider.closed, isTrue);
    expect(readItem(foreground).subtitles.single.isOriginal, isTrue);
    expect(readItem(background).subtitles.single.isOriginal, isTrue);
  });

  test('批量翻译缓存命中时不调用第三方服务', () async {
    final Directory dir = await seedItem('缓存片');
    final BatchTranslationCache cache = BatchTranslationCache(
      rootDirectory: tempDir,
    );
    final TranscriptionResult source = _result(
      language: 'ja',
      texts: <String>['一', '二'],
    );
    final TranscriptionResult seeded = await translateResult(
      source,
      _FakeProvider(),
      to: 'zh-CN',
    );
    await cache.write(
      mediaPath: '/tmp/cache.mp4',
      translated: seeded,
      targetLanguage: 'zh-CN',
      providerScope: 'scope',
    );

    final _FakeProvider provider = _FakeProvider();
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => source,
          prepareTranslation: () async => LibraryAutoTranslationConfig(
            provider: provider,
            targetLanguage: 'zh-CN',
            providerScope: 'scope',
            confirmSend: (_, _) async => fail('命中缓存不应询问外发'),
          ),
          cache: cache,
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'cache-1',
      itemDirectory: dir.path,
      videoPath: '/tmp/cache.mp4',
      title: '缓存片',
      translate: true,
    );
    await waitIdle(controller);

    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.completed);
    expect(task.translated, isTrue);
    expect(provider.calls, 0);
    expect(
      File(p.join(dir.path, 'video.zh-CN.srt')).readAsStringSync(),
      contains('译1'),
    );
  });

  test('saveRecognized 前台路径：写轨并翻译，返回结果自洽', () async {
    final Directory dir = await seedItem('前台片');
    final _ClosableFakeProvider provider = _ClosableFakeProvider();
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async =>
                  throw UnimplementedError(),
          prepareTranslation: () async => LibraryAutoTranslationConfig(
            provider: provider,
            targetLanguage: 'zh-CN',
            providerScope: 'scope',
          ),
          // 默认缓存会走 path_provider；纯 test() 环境没有 binding，注入临时目录。
          cache: BatchTranslationCache(rootDirectory: tempDir),
        );
    addTearDown(controller.dispose);

    final ({bool ok, bool translated, String? message}) saved =
        await controller.saveRecognized(
          itemId: 'fg-1',
          itemDirectory: dir.path,
          videoPath: '/tmp/fg.mp4',
          title: '前台片',
          translate: true,
          result: _result(language: 'ja', texts: <String>['こんばんは']),
        );

    expect(saved.ok, isTrue);
    expect(saved.translated, isTrue);
    expect(saved.message, isNull);
    expect(
      File(p.join(dir.path, 'video.ja.srt')).readAsStringSync(),
      contains('こんばんは'),
    );
    expect(File(p.join(dir.path, 'video.zh-CN.srt')).existsSync(), isTrue);
    expect(readItem(dir).subtitles, hasLength(2));
    expect(controller.tasks.single.phase, LibraryAutoPhase.completed);
  });

  test('saveRecognized 条目已不在影视库：ok 但提示未写入', () async {
    final Directory dir = Directory(p.join(tempDir.path, '空目录'));
    await dir.create(recursive: true);
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async =>
                  throw UnimplementedError(),
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    final ({bool ok, bool translated, String? message}) saved =
        await controller.saveRecognized(
          itemId: 'gone-1',
          itemDirectory: dir.path,
          videoPath: '/tmp/gone.mp4',
          title: '已删除',
          result: _result(language: 'zh', texts: <String>['没了']),
        );

    expect(saved.ok, isTrue);
    expect(saved.translated, isFalse);
    expect(saved.message, contains('未写入'));
    expect(File(p.join(dir.path, 'video.zh.srt')).existsSync(), isFalse);
  });

  test('识别末尾取消或字幕文件已存在，不写入迟到结果', () async {
    final dir = await seedItem('保护');
    var cancelled = false;
    final controller = LibraryAutoTranscribeController(
      transcribe: (path, {onUpdate, isCancelled}) async =>
          _result(language: 'zh', texts: ['新内容']),
      prepareTranslation: () async => null,
    );
    addTearDown(controller.dispose);
    Future<({TranscriptionResult result, String? note})?> run({
      bool cancel = false,
    }) => controller.transcribeNow(
      itemId: 'id-保护',
      itemDirectory: dir.path,
      videoPath: '/tmp/保护.mp4',
      title: '保护',
      isCancelled: () => cancelled,
      beforeSave: (_) async {
        cancelled = cancel;
        return true;
      },
    );
    expect(await run(cancel: true), isNull);
    expect(controller.tasks, isEmpty);
    expect(readItem(dir).subtitles, isEmpty);
    cancelled = false;
    final track = File(p.join(dir.path, 'video.zh.srt'));
    await track.writeAsString('人工校对');
    final output = await run();
    expect(output?.note, contains('保留'));
    expect(await track.readAsString(), '人工校对');
    expect(readItem(dir).subtitles, isEmpty);
  });

  test('transcribeNow 手动识别：走手动通道立刻跑，默认不翻译，结果写轨并返回', () async {
    final Directory dir = await seedItem('手动');
    int pipelineCalls = 0;
    int manualCalls = 0;
    final _FakeProvider provider = _FakeProvider();
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                pipelineCalls++;
                return _result(language: 'ja', texts: <String>['流水线']);
              },
          manualTranscribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                manualCalls++;
                onUpdate?.call(_result(language: 'ja', texts: <String>['こんにちは']));
                return _result(
                  language: 'ja',
                  texts: <String>['こんにちは', 'さようなら'],
                );
              },
          prepareTranslation: () async => LibraryAutoTranslationConfig(
            provider: provider,
            targetLanguage: 'zh-CN',
            providerScope: 'fake',
          ),
        );
    addTearDown(controller.dispose);

    final List<int> updates = <int>[];
    final ({TranscriptionResult result, String? note})? output =
        await controller.transcribeNow(
          itemId: 'id-手动',
          itemDirectory: dir.path,
          videoPath: '/tmp/手动.mp4',
          title: '手动',
          onUpdate: (TranscriptionResult partial) => updates.add(partial.length),
        );

    expect(output, isNotNull);
    expect(output!.result.length, 2);
    expect(output.note, isNull);
    expect(updates, <int>[1]);
    expect(manualCalls, 1);
    expect(pipelineCalls, 0, reason: '手动识别不该走流水线通道');
    expect(provider.calls, 0, reason: '手动识别默认不自动翻译');
    expect(File(p.join(dir.path, 'video.ja.srt')).existsSync(), isTrue);
    expect(File(p.join(dir.path, 'video.zh-CN.srt')).existsSync(), isFalse);
    final LibraryItem item = readItem(dir);
    expect(item.subtitles.single.origin, LibrarySubtitleOrigin.recognized);
    expect(item.subtitles.single.languageCode, 'ja');
    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.completed);
    expect(task.translate, isFalse);
    expect(task.languageCode, 'ja');
    expect(controller.idle, isTrue);
  });

  test('transcribeNow 条目还在队列里：拿出来现在跑，流水线不再重复识别，沿用排队任务的翻译标记', () async {
    final Directory firstDir = await seedItem('第一集');
    final Directory secondDir = await seedItem('第二集');
    final Completer<void> releaseFirst = Completer<void>();
    final List<String> pipelinePaths = <String>[];
    final List<String> manualPaths = <String>[];
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                pipelinePaths.add(path);
                await releaseFirst.future;
                return _result(language: 'zh', texts: <String>['第一集']);
              },
          manualTranscribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                manualPaths.add(path);
                return _result(language: 'ja', texts: <String>['第二集']);
              },
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    controller.enqueue(
      itemId: 'id-第一集',
      itemDirectory: firstDir.path,
      videoPath: '/tmp/第一集.mp4',
      title: '第一集',
    );
    controller.enqueue(
      itemId: 'id-第二集',
      itemDirectory: secondDir.path,
      videoPath: '/tmp/第二集.mp4',
      title: '第二集',
      translate: true,
    );
    // 泵正卡在第一集的识别上，第二集此时还在排队。
    expect(pipelinePaths, <String>['/tmp/第一集.mp4']);
    expect(controller.taskFor('id-第二集')!.phase, LibraryAutoPhase.queued);

    final ({TranscriptionResult result, String? note})? output =
        await controller.transcribeNow(
          itemId: 'id-第二集',
          itemDirectory: secondDir.path,
          videoPath: '/tmp/第二集.mp4',
          title: '第二集',
        );
    expect(output, isNotNull);
    // 排队任务已显式勾选翻译；日文又没配翻译服务 → 提示跳过，证明沿用了排队时的标记。
    expect(output!.note, contains('未配置翻译服务'));
    expect(manualPaths, <String>['/tmp/第二集.mp4']);
    expect(controller.tasks.length, 2, reason: '复用排队任务，不另建一条');
    expect(controller.taskFor('id-第二集')!.phase, LibraryAutoPhase.completed);
    expect(File(p.join(secondDir.path, 'video.ja.srt')).existsSync(), isTrue);

    releaseFirst.complete();
    await waitIdle(controller);
    expect(
      pipelinePaths,
      <String>['/tmp/第一集.mp4'],
      reason: '第二集已手动识别，流水线不该再跑一遍',
    );
    expect(controller.taskFor('id-第一集')!.phase, LibraryAutoPhase.completed);
  });

  test('transcribeNow 同一条目正在后台识别：不重复启动，返回 null', () async {
    final Directory dir = await seedItem('重复');
    final Completer<void> release = Completer<void>();
    int manualCalls = 0;
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => _result(language: 'zh', texts: <String>['不该走到这里']),
          manualTranscribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async {
                manualCalls++;
                await release.future;
                return _result(language: 'zh', texts: <String>['完成']);
              },
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    final Future<({TranscriptionResult result, String? note})?> first =
        controller.transcribeNow(
          itemId: 'id-重复',
          itemDirectory: dir.path,
          videoPath: '/tmp/重复.mp4',
          title: '重复',
        );
    expect(controller.idle, isFalse);
    expect(controller.taskFor('id-重复')!.phase, LibraryAutoPhase.transcribing);
    final ({TranscriptionResult result, String? note})? second =
        await controller.transcribeNow(
          itemId: 'id-重复',
          itemDirectory: dir.path,
          videoPath: '/tmp/重复.mp4',
          title: '重复',
        );
    expect(second, isNull);
    expect(manualCalls, 1);

    release.complete();
    final ({TranscriptionResult result, String? note})? output = await first;
    expect(output!.result.length, 1);
    expect(controller.tasks.length, 1);
    expect(controller.idle, isTrue);
  });

  test('transcribeNow 识别失败：任务标记 failed 并把异常抛给调用方', () async {
    final Directory dir = await seedItem('坏手动');
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => _result(language: 'zh', texts: <String>['不该走到这里']),
          manualTranscribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => throw StateError('解码失败'),
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    await expectLater(
      controller.transcribeNow(
        itemId: 'id-坏手动',
        itemDirectory: dir.path,
        videoPath: '/tmp/坏手动.mp4',
        title: '坏手动',
      ),
      throwsA(isA<StateError>()),
    );
    final LibraryAutoTask task = controller.tasks.single;
    expect(task.phase, LibraryAutoPhase.failed);
    expect(task.errorText, contains('解码失败'));
    expect(File(p.join(dir.path, 'video.zh.srt')).existsSync(), isFalse);
    expect(controller.idle, isTrue);
  });

  test('saveTranslated 只写译文轨：原文轨保留、没有译文时不落盘、同语言重写不重复登记', () async {
    final Directory dir = await seedItem('手动翻译片');
    final LibraryAutoTranscribeController controller =
        LibraryAutoTranscribeController(
          transcribe:
              (
                String path, {
                void Function(TranscriptionResult result)? onUpdate,
                bool Function()? isCancelled,
              }) async => throw StateError('手动翻译路径不该再识别'),
          prepareTranslation: () async => null,
        );
    addTearDown(controller.dispose);

    // 一句译文都没有：拒绝写入，目录里不该多出文件。
    final ({bool ok, String? message}) empty = await controller.saveTranslated(
      itemId: 'id-手动翻译片',
      itemDirectory: dir.path,
      videoPath: '/tmp/手动翻译片.mp4',
      title: '手动翻译片',
      result: _result(language: 'ja', texts: <String>['こんにちは', 'さようなら']),
      targetLanguage: 'zh-CN',
    );
    expect(empty.ok, isFalse);
    expect(File(p.join(dir.path, 'video.zh-CN.srt')).existsSync(), isFalse);

    // 先有一条原文轨（此前识别已落库），再写译文：原文轨必须原样保留。
    await const MediaLibraryStore().saveItemAt(
      dir.path,
      readItem(dir).copyWith(
        subtitles: <LibrarySubtitleTrack>[
          LibrarySubtitleTrack(
            fileName: 'video.ja.srt',
            languageCode: 'ja',
            isOriginal: true,
            origin: LibrarySubtitleOrigin.recognized,
            lineCount: 2,
            updatedAt: DateTime.utc(2026, 11, 1),
          ),
        ],
      ),
    );
    final TranscriptionResult translated = TranscriptionResult(
      language: 'ja',
      duration: 4.0,
      segments: <Segment>[
        const Segment(
          text: 'こんにちは',
          start: 0.0,
          end: 2.0,
          language: 'ja',
          index: 0,
          translation: '你好',
        ),
        const Segment(
          text: 'さようなら',
          start: 2.0,
          end: 4.0,
          language: 'ja',
          index: 1,
          translation: '再见',
        ),
      ],
    );
    Future<({bool ok, String? message})> save([String target = 'zh-CN']) => controller.saveTranslated(
      itemId: 'id-手动翻译片',
      itemDirectory: dir.path,
      videoPath: '/tmp/手动翻译片.mp4',
      title: '手动翻译片',
      result: translated,
      targetLanguage: target,
    );

    final ({bool ok, String? message}) saved = await save();

    expect(saved.ok, isTrue, reason: saved.message);
    final String srt = File(p.join(dir.path, 'video.zh-CN.srt')).readAsStringSync();
    expect(srt, contains('你好'));
    expect(srt, contains('再见'));
    expect(srt, isNot(contains('こんにちは')));
    final LibraryItem item = readItem(dir);
    expect(
      item.subtitles.map((LibrarySubtitleTrack t) => t.fileName),
      <String>['video.ja.srt', 'video.zh-CN.srt'],
    );
    final LibrarySubtitleTrack track = item.subtitles.last;
    expect(track.isOriginal, isFalse);
    expect(track.origin, LibrarySubtitleOrigin.translated);
    expect(track.languageCode, 'zh-CN');
    expect(track.lineCount, 2);

    // 再翻一次同目标语言：同文件名替换，不会越写越多。
    expect((await save()).ok, isTrue);
    expect(readItem(dir).subtitles, hasLength(2));
    final original = File(p.join(dir.path, 'video.ja.srt'));
    await original.writeAsString('原轨内容');
    expect((await save('ja')).ok, isTrue);
    expect(await original.readAsString(), '原轨内容');
    expect(readItem(dir).subtitles.last.fileName, 'video.ja.translated.srt');
  });
}
