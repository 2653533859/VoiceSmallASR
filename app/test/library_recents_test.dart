import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/library_controller.dart';
import 'package:vsasr_app/src/library/library_recents.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';

class _FakePreferences implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};
  final Map<String, int> ints = <String, int>{};
  final Map<String, double> doubles = <String, double>{};

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<bool?> readBool(String key) async => bools[key];

  @override
  Future<int?> readInt(String key) async => ints[key];

  @override
  Future<double?> readDouble(String key) async => doubles[key];

  @override
  Future<void> writeString(String key, String value) async {
    strings[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    bools[key] = value;
  }

  @override
  Future<void> writeInt(String key, int value) async {
    ints[key] = value;
  }

  @override
  Future<void> writeDouble(String key, double value) async {
    doubles[key] = value;
  }
}

void main() {
  group('LibraryRecentsStore', () {
    test('刚打开时是空列表', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      expect(await store.load(), isEmpty);
    });

    test('最近的排在前面，同一路径去重并刷新标题', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      await store.remember(path: '/a', title: '库 A');
      await store.remember(path: '/b', title: '库 B');
      final List<RecentLibraryEntry> list = await store.remember(
        path: '/a',
        title: '库 A 改名',
      );

      expect(list.map((RecentLibraryEntry e) => e.path), <String>['/a', '/b']);
      expect(list.first.title, '库 A 改名');
    });

    test('标题为空时退化成路径', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      final List<RecentLibraryEntry> list = await store.remember(path: '/x');
      expect(list.single.title, '/x');
    });

    test('超过上限时丢掉最旧的', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
        maxEntries: 3,
      );
      for (final String path in <String>['/1', '/2', '/3', '/4']) {
        await store.remember(path: path);
      }
      final List<RecentLibraryEntry> list = await store.load();
      expect(list.map((RecentLibraryEntry e) => e.path), <String>[
        '/4',
        '/3',
        '/2',
      ]);
    });

    test('forget 只移除指定路径', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      await store.remember(path: '/a');
      await store.remember(path: '/b');
      final List<RecentLibraryEntry> list = await store.forget('/a');
      expect(list.map((RecentLibraryEntry e) => e.path), <String>['/b']);
    });

    test('坏 JSON 与坏条目都不会让列表整体消失', () async {
      final _FakePreferences prefs = _FakePreferences();
      prefs.strings[LibraryRecentsStore.preferenceKey] = '{ not json';
      final LibraryRecentsStore broken = LibraryRecentsStore(
        preferences: prefs,
      );
      expect(await broken.load(), isEmpty);

      prefs.strings[LibraryRecentsStore.preferenceKey] =
          '[{"path":"/ok","title":"好的","openedAt":"2026-10-29T00:00:00Z"},'
          '{"title":"缺路径"},'
          '{"path":"/ok2"}]';
      final LibraryRecentsStore partial = LibraryRecentsStore(
        preferences: prefs,
      );
      final List<RecentLibraryEntry> list = await partial.load();
      expect(list.map((RecentLibraryEntry e) => e.path), <String>[
        '/ok',
        '/ok2',
      ]);
      // 缺 openedAt 也能读，时间退化为纪元
      expect(list.last.openedAt.year, 1970);
    });

    test('空路径不写入', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      expect(await store.remember(path: '   '), isEmpty);
    });
  });

  group('LibraryController 与最近列表', () {
    test('打开资料库后记入最近列表', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_rec_');
      addTearDown(() => root.deleteSync(recursive: true));
      final Directory libDir = Directory(p.join(root.path, 'lib.vlib'));

      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
        recentsStore: store,
      );
      addTearDown(controller.dispose);

      await controller.create(libDir.path, title: '我的库');
      expect(controller.recents, hasLength(1));
      expect(controller.recents.single.path, libDir.path);
      expect(controller.recents.single.title, '我的库');

      // 重新 open 同一路径不会重复
      controller.close();
      await controller.open(libDir.path);
      expect(controller.recents, hasLength(1));
    });

    test('打开失败不会写进最近列表', () async {
      final LibraryRecentsStore store = LibraryRecentsStore(
        preferences: _FakePreferences(),
      );
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
        recentsStore: store,
      );
      addTearDown(controller.dispose);

      await controller.open('/definitely/not/here');
      expect(controller.status, LibraryStatus.error);
      expect(controller.recents, isEmpty);
    });

    test('不注入 recentsStore 时一切照旧', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_norec_');
      addTearDown(() => root.deleteSync(recursive: true));
      final LibraryController controller = LibraryController(
        coverExtractor: const NoopCoverExtractor(),
      );
      addTearDown(controller.dispose);

      await controller.create(p.join(root.path, 'lib.vlib'));
      expect(controller.recents, isEmpty);
      // 不该抛错
      await controller.loadRecents();
      await controller.forgetRecent('/whatever');
    });
  });
}
