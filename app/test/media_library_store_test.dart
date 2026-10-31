import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/media_library_store.dart';
import 'package:vsasr_app/src/library/trash.dart';

Directory _tempRoot() => Directory.systemTemp.createTempSync('vsasr_lib_test');

/// 一份真实的 Vimpo 1.7.5 item.json，用于验证兼容读取。
const String _vimpoItemJson = '''
{
  "clips" : [],
  "cover" : "cover.jpg",
  "createdAt" : "2026-10-25T16:54:51Z",
  "duration" : 3021.821677777778,
  "id" : "F6DF1D39-284D-46FF-AE28-B69EFAAE0362",
  "linkedVideo" : "/Volumes/EAGET/VV/vv/PPV-2712358-720p.ts",
  "linkedVideoBookmark" : "Ym9vaxwFAAAAAAUQQAAAAAA",
  "playbackPosition" : 0,
  "subtitles" : [
    {
      "fileName" : "video.ja.srt",
      "isOriginal" : true,
      "languageCode" : "ja",
      "lineCount" : 1384,
      "origin" : "recognized",
      "source" : {
        "smartLineBreaks" : true,
        "spokenLanguage" : "auto",
        "whisperModel" : "large-v3-turbo-q5_0"
      },
      "updatedAt" : "2026-10-25T19:39:33Z"
    },
    {
      "fileName" : "video.zh-Hans.srt",
      "isOriginal" : false,
      "languageCode" : "zh-Hans",
      "lineCount" : 1384,
      "origin" : "translated",
      "source" : {
        "fullContext" : true,
        "model" : "gemini-3.5-flash-lite",
        "provider" : "custom"
      },
      "updatedAt" : "2026-10-25T19:40:24Z"
    }
  ],
  "title" : "PPV-2712358-720p"
}
''';

const String _vimpoManifestJson = '''
{
  "createdAt" : "2026-10-25T16:35:40Z",
  "format" : 1,
  "id" : "AABDD51E-890B-45DF-86C7-F4EC3702BCCE"
}
''';

void main() {
  group('MediaLibraryStore.saveItemAt', () {
    test('按目录路径原子写入 item.json 并回填目录名', () async {
      final Directory root = _tempRoot();
      addTearDown(() => root.deleteSync(recursive: true));
      final String itemDir = p.join(root.path, '示例 [ABCD1234]');
      const MediaLibraryStore store = MediaLibraryStore();
      const LibraryItem item = LibraryItem(
        id: 'abcd1234-0000-0000-0000-000000000000',
        title: '示例',
        linkedVideo: '/tmp/示例.mp4',
        clips: <LibraryClip>[
          LibraryClip(start: Duration(seconds: 1), end: Duration(seconds: 3)),
        ],
      );

      final LibraryItem saved = await store.saveItemAt(itemDir, item);

      expect(saved.folderName, '示例 [ABCD1234]');
      final File file = File(p.join(itemDir, 'item.json'));
      expect(file.existsSync(), isTrue);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      final LibraryItem back =
          LibraryItem.fromJson(jsonDecode(file.readAsStringSync()));
      expect(back.id, item.id);
      expect(back.linkedVideo, '/tmp/示例.mp4');
      expect(back.clips, hasLength(1));
      expect(back.clips.single.end, const Duration(seconds: 3));
    });
  });

  group('LibraryItem', () {
    test('解析 Vimpo 的 item.json', () {
      final LibraryItem item = LibraryItem.fromJson(jsonDecode(_vimpoItemJson));

      expect(item.id, 'F6DF1D39-284D-46FF-AE28-B69EFAAE0362');
      expect(item.title, 'PPV-2712358-720p');
      expect(item.coverFile, 'cover.jpg');
      expect(item.linkedVideo, '/Volumes/EAGET/VV/vv/PPV-2712358-720p.ts');
      expect(item.linkedVideoBookmark, 'Ym9vaxwFAAAAAAUQQAAAAAA');
      expect(item.duration.inMilliseconds, closeTo(3021821, 2));
      expect(item.subtitles, hasLength(2));
    });

    test('识别与翻译字幕的 origin 正确映射', () {
      final LibraryItem item = LibraryItem.fromJson(jsonDecode(_vimpoItemJson));

      expect(item.subtitles.first.origin, LibrarySubtitleOrigin.recognized);
      expect(item.subtitles.first.isOriginal, isTrue);
      expect(item.originalTrack?.fileName, 'video.ja.srt');
      expect(item.subtitles.last.origin, LibrarySubtitleOrigin.translated);
      expect(item.translatedTracks.single.fileName, 'video.zh-Hans.srt');
    });

    test('source 元数据按不透明 Map 透传', () {
      final LibraryItem item = LibraryItem.fromJson(jsonDecode(_vimpoItemJson));

      expect(
        item.originalTrack?.source['whisperModel'],
        'large-v3-turbo-q5_0',
      );
      expect(item.translatedTracks.single.source['model'],
          'gemini-3.5-flash-lite');
    });

    test('未知 origin 保留为 unknown 而不是丢掉整条', () {
      final LibraryItem item = LibraryItem.fromJson(<String, Object?>{
        'id': 'x',
        'title': 't',
        'subtitles': <Object?>[
          <String, Object?>{'fileName': 'a.srt', 'origin': 'whatever'},
        ],
      });

      expect(item.subtitles.single.origin, LibrarySubtitleOrigin.unknown);
    });

    test('往返写入后仍保留 Vimpo 认识的字段', () {
      final LibraryItem source = LibraryItem.fromJson(
        jsonDecode(_vimpoItemJson),
      );
      final Map<String, Object?> json = source.toJson();

      expect(json['id'], source.id);
      expect(json['title'], 'PPV-2712358-720p');
      expect(json['cover'], 'cover.jpg');
      expect(json['linkedVideo'], source.linkedVideo);
      expect(json['linkedVideoBookmark'], 'Ym9vaxwFAAAAAAUQQAAAAAA');
      expect(json['subtitles'], hasLength(2));
      expect(json['schema'], kLibraryItemSchema);
    });

    test('缺少 id 时报中文格式错误', () {
      expect(
        () => LibraryItem.fromJson(<String, Object?>{'title': 'x'}),
        throwsA(isA<FormatException>()),
      );
    });

    test('目录名清洗掉非法字符', () {
      final LibraryItem item = LibraryItem(
        id: LibraryItem.newId('seed'),
        title: 'a/b:c*d?e',
      );

      expect(item.resolvedFolderName, isNot(contains('/')));
      expect(item.resolvedFolderName, isNot(contains(':')));
    });

    test('newId 生成稳定且呈 UUID 形状', () {
      final String first = LibraryItem.newId('same');
      final String second = LibraryItem.newId('same');

      expect(first, second);
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
          .hasMatch(first), isTrue);
    });
  });

  group('LibraryManifest', () {
    test('解析 Vimpo 的 library.json', () {
      final LibraryManifest manifest =
          LibraryManifest.fromJson(jsonDecode(_vimpoManifestJson));

      expect(manifest.id, 'AABDD51E-890B-45DF-86C7-F4EC3702BCCE');
      expect(manifest.format, 1);
      expect(manifest.createdAt?.year, 2026);
    });

    test('写入时带上本应用 schema 但保留 format 与 id', () {
      final Map<String, Object?> manifest = LibraryManifest(
        id: 'abc',
        title: '我的库',
        createdAt: DateTime.utc(2026, 1, 1),
      ).toJson();

      expect(manifest['schema'], kLibraryManifestSchema);
      expect(manifest['format'], 1);
      expect(manifest['id'], 'abc');
      expect(manifest['title'], '我的库');
    });
  });

  group('MediaLibraryStore', () {
    late Directory root;

    setUp(() {
      root = _tempRoot();
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('looksLikeLibrary 同时接受 .vlib 与 .vimpo', () {
      expect(MediaLibraryStore.looksLikeLibrary('a/b.vlib'), isTrue);
      expect(MediaLibraryStore.looksLikeLibrary('a/b.vimpo'), isTrue);
      expect(MediaLibraryStore.looksLikeLibrary('a/b'), isFalse);
    });

    test('新建资料库会写出 library.json', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final String path = p.join(root.path, '我的库.vlib');

      final MediaLibrary library = await store.create(path, title: '我的库');

      expect(File(p.join(path, 'library.json')).existsSync(), isTrue);
      expect(library.items, isEmpty);
      expect(library.title, '我的库');
    });

    test('已存在且非空的目标不能建库', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final String path = p.join(root.path, '占用.vlib');
      await Directory(path).create(recursive: true);
      await File(p.join(path, 'junk.txt')).writeAsString('x');

      await expectLater(
        store.create(path),
        throwsA(isA<FormatException>()),
      );
    });

    test('打开 Vimpo 资料库并读出全部条目', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final String libraryPath = p.join(root.path, '影视库.vimpo');
      final Directory itemDirectory =
          Directory(p.join(libraryPath, 'PPV-2712358-720p [F6DF1D39]'));
      await itemDirectory.create(recursive: true);
      await File(p.join(itemDirectory.path, 'library.json')).writeAsString('{}');
      await File(p.join(libraryPath, 'library.json'))
          .writeAsString(_vimpoManifestJson);
      await File(p.join(itemDirectory.path, 'item.json'))
          .writeAsString(_vimpoItemJson);

      final MediaLibrary library = await store.open(libraryPath);

      expect(library.items, hasLength(1));
      expect(library.items.first.title, 'PPV-2712358-720p');
      expect(library.items.first.folderName, 'PPV-2712358-720p [F6DF1D39]');
      expect(library.items.first.subtitles.first.languageCode, 'ja');
    });

    test('损坏的 item.json 被跳过而不是让整库打不开', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final String libraryPath = p.join(root.path, '库.vlib');
      final MediaLibrary created = await store.create(libraryPath);

      final Directory broken =
          Directory(p.join(libraryPath, '坏条目 [AAAAAAAA]'));
      await broken.create(recursive: true);
      await File(p.join(broken.path, 'item.json')).writeAsString('{ 不是 json');

      final List<LibraryItem> items = await store.scanItems(created.directory);

      expect(items, isEmpty);
    });

    test('保存条目会建目录并回填 folderName', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      final LibraryItem draft = LibraryItem(
        id: LibraryItem.newId('video'),
        title: '测试视频',
        linkedVideo: '/tmp/a.mp4',
      );

      final LibraryItem saved = await store.saveItem(library, draft);

      expect(saved.folderName, isNotNull);
      expect(
        File(p.join(library.path, saved.folderName!, 'item.json'))
            .existsSync(),
        isTrue,
      );
    });

    test('条目写入是原子的：不留 .tmp 残留', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      await store.saveItem(
        library,
        LibraryItem(id: LibraryItem.newId('x'), title: 't'),
      );

      final List<FileSystemEntity> entries =
          library.directory.listSync(recursive: true);
      expect(
        entries.where((FileSystemEntity e) => e.path.endsWith('.tmp')),
        isEmpty,
      );
    });

    test('删除条目只删资料库内部的目录', () async {
      // 注入临时 HOME：默认走真实废纸篓会把测试垃圾丢进用户家目录。
      final MediaLibraryStore store = MediaLibraryStore(
        trash: TrashService(environment: <String, String>{'HOME': root.path}),
      );
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      final LibraryItem saved = await store.saveItem(
        library,
        LibraryItem(id: LibraryItem.newId('y'), title: '待删'),
      );
      final Directory target = store.itemDirectory(library, saved);
      expect(target.existsSync(), isTrue);

      final TrashResult result = await store.removeItem(library, saved);

      expect(result.outcome, TrashOutcome.moved);
      expect(target.existsSync(), isFalse);
    });

    test('永久删除不走废纸篓', () async {
      final MediaLibraryStore store = MediaLibraryStore(
        trash: TrashService(environment: <String, String>{'HOME': root.path}),
      );
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      final LibraryItem saved = await store.saveItem(
        library,
        LibraryItem(id: LibraryItem.newId('z'), title: '待删'),
      );

      final TrashResult result = await store.removeItem(
        library,
        saved,
        permanent: true,
      );

      expect(result.outcome, TrashOutcome.deleted);
      expect(result.trashPath, isNull);
      expect(
        Directory(p.join(root.path, '.Trash')).existsSync(),
        isFalse,
      );
    });

    test('itemHoldsVideoFile 区分拷贝入库与链接入库', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      final LibraryItem linked = await store.saveItem(
        library,
        LibraryItem(id: LibraryItem.newId('l'), title: '链接'),
      );
      expect(await store.itemHoldsVideoFile(library, linked), isFalse);

      final Directory directory = store.itemDirectory(library, linked);
      await File(p.join(directory.path, 'video.mp4')).writeAsString('x');
      expect(await store.itemHoldsVideoFile(library, linked), isTrue);
    });

    test('coverPath 在文件不存在时返回 null', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final MediaLibrary library =
          await store.create(p.join(root.path, '库.vlib'));
      final LibraryItem saved = await store.saveItem(
        library,
        LibraryItem(
          id: LibraryItem.newId('z'),
          title: '封面缺失',
          coverFile: 'cover.jpg',
        ),
      );

      expect(await store.coverPath(library, saved), isNull);
    });

    test('缺少 library.json 的目录不能作为资料库打开', () async {
      const MediaLibraryStore store = MediaLibraryStore();
      final Directory plain = Directory(p.join(root.path, '普通文件夹'));
      await plain.create(recursive: true);

      await expectLater(store.open(plain.path), throwsA(isA<FormatException>()));
    });
  });
}
