import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/trash.dart';
import 'package:vsasr_app/src/project/vimpo_library_loader.dart';

Directory _tempRoot() => Directory.systemTemp.createTempSync('vsasr_libc_test');

void main() {
  late Directory root;

  setUp(() {
    root = _tempRoot();
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  group('LibraryController', () {
    test('并发写入不会丢掉后来的那次', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      await controller.create(p.join(root.path, '库.vlib'));

      final List<LibraryItem?> added = await Future.wait(<Future<LibraryItem?>>[
        controller.addVideo('/tmp/甲.mp4'),
        controller.addVideo('/tmp/乙.mp4'),
      ]);

      // 修之前第二次调用会被「忙」直接丢掉，条目只剩一个。
      expect(added.whereType<LibraryItem>(), hasLength(2));
      expect(controller.items, hasLength(2));
    });

    test('初始为空闲态且没有条目', () {
      final LibraryController controller = LibraryController();

      expect(controller.status, LibraryStatus.idle);
      expect(controller.items, isEmpty);
      expect(controller.library, isNull);
    });

    test('新建资料库后进入就绪态', () async {
      final LibraryController controller = LibraryController();
      final String path = p.join(root.path, '库.vlib');

      await controller.create(path, title: '库');

      expect(controller.status, LibraryStatus.ready);
      expect(controller.libraryTitle, '库');
      expect(controller.items, isEmpty);
    });

    test('打开不存在的资料库进入错误态并给出中文原因', () async {
      final LibraryController controller = LibraryController();

      await controller.open(p.join(root.path, '不存在.vlib'));

      expect(controller.status, LibraryStatus.error);
      expect(controller.error, contains('不存在'));
    });

    test('加入视频会写条目并抽封面', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      await controller.create(p.join(root.path, '库.vlib'));

      final LibraryItem? item = await controller.addVideo('/tmp/演示视频.mp4');

      expect(item, isNotNull);
      expect(item!.title, '演示视频');
      expect(item.coverFile, 'cover.jpg');
      expect(item.linkedVideo, '/tmp/演示视频.mp4');
      expect(controller.items, hasLength(1));
    });

    test('抽封面失败时条目仍然建立', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
      );
      await controller.create(p.join(root.path, '库.vlib'));

      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');

      expect(item, isNotNull);
      expect(item!.coverFile, isNull);
    });

    test('未打开资料库时加入视频返回 null 并报错', () async {
      final LibraryController controller = LibraryController();

      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');

      expect(item, isNull);
      expect(controller.error, isNotNull);
    });

    test('加入的视频会真正落盘并能被重新扫描出来', () async {
      final LibraryController controller = LibraryController();
      final String path = p.join(root.path, '库.vlib');
      await controller.create(path);
      await controller.addVideo('/tmp/持久化.mp4', title: '持久化');

      final MediaLibrary reopened = await const MediaLibraryStore().open(path);

      expect(reopened.items, hasLength(1));
      expect(reopened.items.first.title, '持久化');
    });

    test('删除条目会同时移出内存与磁盘', () async {
      // 注入临时 HOME，避免测试真的往用户废纸篓里丢目录。
      final LibraryController controller = LibraryController(
        store: MediaLibraryStore(
          trash: TrashService(environment: <String, String>{'HOME': root.path}),
        ),
      );
      final String path = p.join(root.path, '库.vlib');
      await controller.create(path);
      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');
      final String id = item!.id;
      final Directory onDisk = Directory(
        p.join(path, item.resolvedFolderName),
      );
      expect(onDisk.existsSync(), isTrue);

      final TrashResult? result = await controller.removeItem(id);

      expect(result?.outcome, TrashOutcome.moved);
      expect(controller.items, isEmpty);
      expect(onDisk.existsSync(), isFalse);
      // 进的是注入的临时废纸篓，不是真的删了。
      expect(result?.trashPath, isNotNull);
    });

    test('批量清理只移动确实失效的条目，保留找回、改链和有内置视频的条目', () async {
      final store = MediaLibraryStore(
        trash: TrashService(environment: {'HOME': root.path}),
      );
      if (!store.trash.supported) return;
      final controller = LibraryController(store: store);
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final entries = <({String id, String directory, String path})>[];
      for (final name in ['失效甲', '恢复', '改链', '含视频', '失效乙']) {
        final path = p.join(root.path, '$name.mp4');
        final item = (await controller.addVideo(path))!;
        final directory = controller.itemDirectoryFor(item.id)!;
        entries.add((id: item.id, directory: directory, path: path));
        if (name == '恢复') await File(path).writeAsString('找回');
        if (name == '改链') {
          await store.saveItemAt(
            directory,
            item.copyWith(linkedVideo: '$path.new'),
          );
        }
        if (name == '含视频') {
          await File(p.join(directory, '视频.mp4')).writeAsString('原片');
        }
      }
      final removed = await controller.removeMissingItems([
        ...entries,
        entries.first,
      ], fileExists: (path) => File(path).exists());
      expect(removed, {entries.first.directory, entries.last.directory});
      expect(controller.items, hasLength(3));
      expect((await store.open(controller.libraryPath!)).items, hasLength(3));
      expect(await File(entries[1].path).readAsString(), '找回');
      expect(
        await File(p.join(entries[3].directory, '视频.mp4')).readAsString(),
        '原片',
      );
    });

    test('更新字幕轨按文件名去重', () async {
      final LibraryController controller = LibraryController();
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');
      final String id = item!.id;

      await controller.upsertSubtitleTrack(
        id,
        const LibrarySubtitleTrack(
          fileName: 'video.ja.srt',
          languageCode: 'ja',
          isOriginal: true,
          origin: LibrarySubtitleOrigin.recognized,
          lineCount: 10,
        ),
      );
      await controller.upsertSubtitleTrack(
        id,
        const LibrarySubtitleTrack(
          fileName: 'video.zh-Hans.srt',
          languageCode: 'zh-Hans',
          isOriginal: false,
          origin: LibrarySubtitleOrigin.translated,
        ),
      );
      await controller.upsertSubtitleTrack(
        id,
        const LibrarySubtitleTrack(
          fileName: 'video.ja.srt',
          languageCode: 'ja',
          isOriginal: true,
          origin: LibrarySubtitleOrigin.recognized,
          lineCount: 99,
        ),
      );

      final LibraryItem? updated = controller.itemById(id);
      expect(updated!.subtitles, hasLength(2));
      expect(
        updated.subtitles
            .firstWhere((LibrarySubtitleTrack t) => t.fileName == 'video.ja.srt')
            .lineCount,
        99,
      );
    });

    test('字幕轨更新会持久化到磁盘', () async {
      final LibraryController controller = LibraryController();
      final String path = p.join(root.path, '库.vlib');
      await controller.create(path);
      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');
      await controller.upsertSubtitleTrack(
        item!.id,
        const LibrarySubtitleTrack(
          fileName: 'video.ko.srt',
          languageCode: 'ko',
          isOriginal: true,
          origin: LibrarySubtitleOrigin.recognized,
          lineCount: 42,
        ),
      );

      final MediaLibrary reopened = await const MediaLibraryStore().open(path);

      expect(reopened.items.first.subtitles.single.languageCode, 'ko');
      expect(reopened.items.first.subtitles.single.lineCount, 42);
    });

    test('重新定位合并最新条目，保留外部字段和片段，旧书签不跟随路径', () async {
      final controller = LibraryController();
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final source = await File(p.join(root.path, '片.mp4'))
          .writeAsString('content');
      final item = (await controller.addVideo(source.path, title: '片名'))!;
      final dir = controller.itemDirectoryFor(item.id)!;
      final json = File(p.join(dir, 'item.json'));
      final latest =
          jsonDecode(await json.readAsString()) as Map<String, dynamic>;
      latest['linkedVideoBookmark'] = 'old-file';
      latest['external'] = {'保留': true};
      latest['clips'] = [
        {'start': 0.2, 'end': 1.3, 'label': '刚刚保存'},
      ];
      latest['playbackPosition'] = 3.5;
      await json.writeAsString(jsonEncode(latest));
      final moved = await source.rename(p.join(root.path, '新名字.mp4'));
      await controller.relinkMedia(
        item.id,
        moved.path,
        expectedDirectory: dir,
        expectedPath: source.path,
      );
      expect(controller.error, isNull);
      expect(controller.itemById(item.id)?.clips.single.label, '刚刚保存');
      latest['linkedVideo'] = moved.path;
      latest.remove('linkedVideoBookmark');
      expect(jsonDecode(await json.readAsString()), latest);
    });

    test('内容不同的同名文件和过期的定位确认都不能改写条目', () async {
      final controller = LibraryController();
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final original = await File(p.join(root.path, '影片.mp4'))
          .writeAsBytes(List.filled(80000, 7));
      final item = (await controller.addVideo(original.path))!;
      final target = await original.rename(p.join(root.path, '已移动.mp4'));
      final dir = controller.itemDirectoryFor(item.id)!;
      final info = File(p.join(dir, 'item.json'));
      final before = await info.readAsString();
      expect(item.mediaSignature, isNotNull);
      for (final offset in [0, 40000, 79999]) {
        final bytes = await target.readAsBytes();
        bytes[offset] = 1;
        await original.writeAsBytes(bytes);
        await controller.relinkMedia(
          item.id,
          original.path,
          expectedPath: original.path,
        );
        expect(controller.error, contains('内容与原片不符'));
        expect(await info.readAsString(), before);
      }
      final checked = await scanVimpoLibrary(
        controller.libraryPath!,
        previouslyMissing: {original.path},
      );
      expect(checked.single.missing, isTrue);
      await controller.relinkMedia(
        item.id,
        target.path,
        expectedSignature: await LibraryItem.sampleMedia(original.path),
      );
      expect(controller.error, contains('已被移动或更改'));
      expect(await info.readAsString(), before);
      await controller.relinkMedia(
        item.id,
        target.path,
        expectedDirectory: '其他目录',
      );
      expect(controller.error, contains('已发生变化'));
      await controller.relinkMedia(item.id, target.path, expectedPath: '其他引用');
      expect(controller.error, contains('已发生变化'));
      expect(await info.readAsString(), before);
      await controller.relinkMedia(
        item.id,
        target.path,
        expectedPath: original.path,
      );
      expect(controller.itemById(item.id)?.linkedVideo, target.path);
    });

    test('重新定位媒体会更新引用，但保留用户改过的标题', () async {
      final LibraryController controller = LibraryController();
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo('/tmp/旧路径.mp4');

      await controller.relinkMedia(item!.id, '/tmp/新路径.mp4');

      final LibraryItem? updated = controller.itemById(item.id);
      expect(updated!.linkedVideo, '/tmp/新路径.mp4');
      expect(updated.title, '旧路径');
    });

    test('重新定位缺失媒体时，默认标题会跟着新路径更新', () async {
      final LibraryController controller = LibraryController();
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo(
        '/tmp/old.mp4',
        title: '未命名',
      );

      await controller.relinkMedia(item!.id, '/tmp/新发现.mp4');

      expect(controller.itemById(item.id)!.title, '新发现');
    });

    test('播放位置按秒去重，秒内重复写入不落盘', () async {
      final LibraryController controller = LibraryController();
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');

      await controller.setPlaybackPosition(item!.id, const Duration(seconds: 5));
      await controller.setPlaybackPosition(item.id,
          const Duration(seconds: 5, milliseconds: 400));

      expect(controller.itemById(item.id)!.playbackPosition.inSeconds, 5);
    });

    test('close 回到空闲态', () async {
      final LibraryController controller = LibraryController();
      await controller.create(p.join(root.path, '库.vlib'));
      expect(controller.status, LibraryStatus.ready);

      controller.close();

      expect(controller.status, LibraryStatus.idle);
      expect(controller.items, isEmpty);
    });

    test('refresh 能反映外部新增的条目', () async {
      final LibraryController controller = LibraryController();
      final String path = p.join(root.path, '库.vlib');
      await controller.create(path);

      // 模拟另一个进程（例如 Vimpo）往库里写入条目。
      final Directory foreign = Directory(p.join(path, '外部 [AAAAAAAA]'));
      await foreign.create(recursive: true);
      await File(p.join(foreign.path, 'item.json')).writeAsString(
        '{"id":"AAAAAAAA-0000-0000-0000-000000000000","title":"外部","duration":10}',
      );

      await controller.refresh();

      expect(controller.items, hasLength(1));
      expect(controller.items.first.title, '外部');
    });

    test('coverPathFor 在封面文件存在时返回绝对路径', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo('/tmp/a.mp4');

      final String? cover = await controller.coverPathFor(item!);

      expect(cover, isNotNull);
      expect(File(cover!).existsSync(), isTrue);
    });
  });

  group('backfillCovers', () {
    test('给缺封面的条目补抽，已有封面的不动', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));

      // 第一条：加入时就会抽到封面
      final LibraryItem? withCover = await controller.addVideo(
        '/tmp/有封面.mp4',
        title: '有封面',
      );
      expect(withCover?.coverFile, 'cover.jpg');

      // 第二条：模拟"导入进来的条目"，明确不带封面
      final MediaLibrary library = controller.library!;
      const MediaLibraryStore store = MediaLibraryStore();
      final LibraryItem bare = LibraryItem(
        id: LibraryItem.newId('bare'),
        title: '缺封面',
        linkedVideo: '/tmp/缺封面.mp4',
      );
      await store.saveItem(library, bare);
      await controller.refresh();
      expect(controller.itemById(bare.id)?.coverFile, isNull);

      final int filled = await controller.backfillCovers();

      expect(filled, 1);
      expect(controller.itemById(bare.id)?.coverFile, 'cover.jpg');
      expect(controller.itemById(withCover!.id)?.coverFile, 'cover.jpg');
    });

    test('没有媒体路径的条目跳过；未打开资料库返回 0', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      addTearDown(controller.dispose);

      expect(await controller.backfillCovers(), 0);

      await controller.create(p.join(root.path, '库.vlib'));
      final MediaLibrary library = controller.library!;
      const MediaLibraryStore store = MediaLibraryStore();
      final LibraryItem orphan = LibraryItem(
        id: LibraryItem.newId('orphan'),
        title: '没有媒体',
      );
      await store.saveItem(library, orphan);
      await controller.refresh();

      expect(await controller.backfillCovers(), 0);
      expect(controller.itemById(orphan.id)?.coverFile, isNull);
    });

    test('抽不出来时不计入数量也不写坏数据', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo(
        '/tmp/抽不出.mp4',
        title: '抽不出',
      );

      expect(item?.coverFile, isNull);
      expect(await controller.backfillCovers(), 0);
      expect(controller.itemById(item!.id)?.coverFile, isNull);
    });
  });

  group('时长探测与回填', () {
    LibraryItem readFromDisk(LibraryController controller, String id) {
      final String dir = controller.itemDirectoryFor(id)!;
      return LibraryItem.fromJson(
        jsonDecode(File(p.join(dir, 'item.json')).readAsStringSync()),
      );
    }

    LibrarySubtitleTrack track() => LibrarySubtitleTrack(
      fileName: 'video.ja.srt',
      languageCode: 'ja',
      isOriginal: true,
      origin: LibrarySubtitleOrigin.recognized,
      lineCount: 3,
      updatedAt: DateTime.utc(2026, 11, 1),
    );

    test('addVideo 没给时长时用探针结果，并写进 item.json', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
        durationProbe: const NoopDurationProbe(
          duration: Duration(minutes: 47, seconds: 30),
        ),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));

      final LibraryItem? item = await controller.addVideo('/tmp/片.mp4');

      expect(item?.duration, const Duration(minutes: 47, seconds: 30));
      expect(
        readFromDisk(controller, item!.id).duration,
        const Duration(minutes: 47, seconds: 30),
      );
      // 调用方明确给了时长就不再探测。
      final LibraryItem? given = await controller.addVideo(
        '/tmp/另一部.mp4',
        duration: const Duration(seconds: 9),
      );
      expect(given?.duration, const Duration(seconds: 9));
    });

    test('backfillDurations 只补 0 时长的条目，且不盖掉磁盘上后写入的字幕轨', () async {
      final LibraryController controller = LibraryController(
        durationProbe: const NoopDurationProbe(duration: Duration(minutes: 3)),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final MediaLibrary library = controller.library!;
      const MediaLibraryStore store = MediaLibraryStore();

      // 早期导入的条目：没有时长；另一条已有时长，不该被改。
      final LibraryItem legacy = LibraryItem(
        id: LibraryItem.newId('legacy'),
        title: '早期导入',
        linkedVideo: '/tmp/早期.mp4',
      );
      final LibraryItem timed = LibraryItem(
        id: LibraryItem.newId('timed'),
        title: '已有时长',
        duration: const Duration(seconds: 42),
        linkedVideo: '/tmp/已有.mp4',
      );
      await store.saveItem(library, legacy);
      await store.saveItem(library, timed);
      await controller.refresh();

      // 后台识别绕过控制器，直接往磁盘并进一条字幕轨（内存副本不知道）。
      final String legacyDir = controller.itemDirectoryFor(legacy.id)!;
      await store.saveItemAt(
        legacyDir,
        legacy.copyWith(subtitles: <LibrarySubtitleTrack>[track()]),
      );

      final int filled = await controller.backfillDurations();

      expect(filled, 1);
      expect(controller.itemById(legacy.id)?.duration, const Duration(minutes: 3));
      expect(controller.itemById(timed.id)?.duration, const Duration(seconds: 42));
      final LibraryItem onDisk = readFromDisk(controller, legacy.id);
      expect(onDisk.duration, const Duration(minutes: 3));
      expect(onDisk.subtitles.map((LibrarySubtitleTrack t) => t.fileName), <String>['video.ja.srt']);
      // 第二次什么都不缺，不再写。
      expect(await controller.backfillDurations(), 0);
    });

    test('探测不到时长的条目保持 0，不计入数量', () async {
      final LibraryController controller = LibraryController();
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final LibraryItem? item = await controller.addVideo('/tmp/未知.mp4');

      expect(item?.duration, Duration.zero);
      expect(await controller.backfillDurations(), 0);
    });

    test('backfillCovers 同样先读回磁盘最新副本，不盖掉后写入的字幕轨', () async {
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(resultFileName: 'cover.jpg'),
      );
      addTearDown(controller.dispose);
      await controller.create(p.join(root.path, '库.vlib'));
      final MediaLibrary library = controller.library!;
      const MediaLibraryStore store = MediaLibraryStore();
      final LibraryItem bare = LibraryItem(
        id: LibraryItem.newId('bare'),
        title: '缺封面',
        linkedVideo: '/tmp/缺封面.mp4',
      );
      await store.saveItem(library, bare);
      await controller.refresh();
      await store.saveItemAt(
        controller.itemDirectoryFor(bare.id)!,
        bare.copyWith(subtitles: <LibrarySubtitleTrack>[track()]),
      );

      expect(await controller.backfillCovers(), 1);

      final LibraryItem onDisk = readFromDisk(controller, bare.id);
      expect(onDisk.coverFile, 'cover.jpg');
      expect(onDisk.subtitles, hasLength(1));
    });
  });
}
