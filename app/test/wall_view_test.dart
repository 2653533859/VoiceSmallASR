import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/ui/library/direct_thumbnail_cache.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/library/watch_history.dart';
import 'package:vsasr_app/src/ui/library/wall_view.dart';

/// 把平台层的拖放消息灌进 desktop_drop 的通道，模拟真实拖放。
Future<void> _sendDropMessage(
  WidgetTester tester,
  String method,
  Object? arguments,
) {
  return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'desktop_drop',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (ByteData? _) {},
  );
}

class _PreviewRequests extends DirectThumbnailCache {
  final paths = <String>[];

  @override
  Future<MemoryImage?> load(
    String path,
    Duration duration,
    String? signature, {
    bool Function()? visible,
  }) async {
    paths.add(path);
    return null;
  }
}

void main() {
  testWidgets('首页私密续播、失效文件和音频不取帧，最近播放窄列表保留完整来源', (tester) async {
    const movie = '/影片/海岸线.mp4';
    final cache = _PreviewRequests();
    tester.view.physicalSize = const Size(325, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> show(WallSection section, {bool hidden = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: const [
                MediaItemRecord(
                  id: 'library',
                  title: '库内影片',
                  mediaPath: '/片库.mp4',
                ),
              ],
              section: section,
              listView: section == WallSection.recent,
              directThumbnails: hidden ? null : cache,
              history: {
                for (final path in [movie, '/声音.m4a', '/失效.mov'])
                  path: WatchEntry(
                    playedAt: DateTime.now().microsecondsSinceEpoch,
                    duration: const Duration(seconds: 96),
                    position: const Duration(seconds: 18),
                    direct: true,
                  ),
              },
              missingFiles: const {'/失效.mov': false},
              onFavorite: (_) {},
              onForget: (_) {},
              onPlayLocal: () {},
              onOpenMedia: (_) {},
              onImportMedia: () {},
              onOpenProject: () {},
              onOpenBatch: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(WallSection.library);
    expect(find.text('上次播放的文件'), findsOneWidget);
    expect(cache.paths, isEmpty);
    await show(WallSection.recent, hidden: true);
    expect(cache.paths, isEmpty);
    await show(WallSection.recent);
    expect(cache.paths, [movie]);
    expect(find.text('已看 00:18 · 剩余 01:18'), findsOneWidget);
    expect(find.textContaining('直接播放 · 今天'), findsNWidgets(2));
    await show(WallSection.recent, hidden: true);
    await show(WallSection.recent);
    expect(cache.paths, [movie, movie]);
  }, skip: !Platform.isMacOS);

  testWidgets('失效文件全选含屏外项，按搜索范围批量操作，取消不丢选择', (tester) async {
    final items = [
      for (var i = 0; i < 20; i++)
        MediaItemRecord(
          id: '$i',
          title: '${i.isEven ? '海岸' : '山川'} $i',
          mediaPath: '/$i.mp4',
          itemDirectory: '/$i',
          taskPhase: MediaTaskPhase.missing,
        ),
      const MediaItemRecord(id: 'ok', title: '海岸原片', mediaPath: '/ok.mp4'),
    ];
    final requests = <Set<String>>[];
    Future<void> show({bool rows = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: items,
              listView: rows,
              onOpenMedia: (_) => fail('选择不应打开影片'),
              onOpenBatch: () {},
              onOpenProject: () {},
              onImportMedia: () {},
              onRemoveMissing: (selected) async {
                requests.add(selected.map((e) => e.id).toSet());
                return {};
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder key(String id) => find.byKey(Key(id));
    Future<void> tap(String id) async {
      await tester.tap(key(id));
      await tester.pumpAndSettle();
    }

    await show();
    expect(key('wallRemoveMissing'), findsNothing);
    await tap('wallMissingOnly');
    expect(
      tester.widget<TextButton>(key('wallRemoveMissing')).onPressed,
      isNull,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选 20 / 20'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(requests.single, {for (var i = 0; i < 20; i++) '$i'});
    expect(find.text('已选 20 / 20'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('已选 0 / 20'), findsOneWidget);
    await tap('wallSelectAllMissing');
    await tester.enterText(key('wallSearchField'), '海岸');
    await tester.pumpAndSettle();
    expect(find.text('已选 0 / 10'), findsOneWidget);
    // 搜索框内的全选仍然只选择文字。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选 0 / 10'), findsOneWidget);
    await tap('wallSelectAllMissing');
    await tap('wallSelect-/0');
    expect(find.text('已选 9 / 10'), findsOneWidget);
    await show(rows: true);
    await tap('wallRemoveMissing');
    expect(requests.last, {for (var i = 2; i < 20; i += 2) '$i'});
    await tap('wallMissingOnly');
    expect(key('wallRemoveMissing'), findsNothing);
    await tap('wallMissingOnly');
    expect(find.text('已选 0 / 10'), findsOneWidget);
  });

  testWidgets('混合片库按历史和续播展示，失效项只提供找回入口，队列保留其余顺序', (tester) async {
    const items = [
      MediaItemRecord(
        id: 'a',
        title: '音频',
        mediaPath: '/a.m4a',
        itemDirectory: '/A',
      ),
      MediaItemRecord(
        id: 'x',
        title: '缺失',
        mediaPath: '/x.mp4',
        itemDirectory: '/X',
        taskPhase: MediaTaskPhase.missing,
        subtitleState: SubtitleState.recognizedOnly,
      ),
      MediaItemRecord(
        id: 'b',
        title: '片名',
        mediaPath: '/长文件名.mp4',
        itemDirectory: '/B',
      ),
    ];
    final now = DateTime.now().microsecondsSinceEpoch;
    List<MediaItemRecord>? queued;
    String? menu;
    Future<void> show(WallSection section) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: items,
              section: section,
              listView: true,
              history: {
                for (final (i, m) in items.indexed)
                  m.watchKey: WatchEntry(
                    playedAt: now - i,
                    position: const Duration(seconds: 2),
                    duration: const Duration(seconds: 83),
                  ),
              },
              onOpenMedia: (_) => fail('应按队列播放'),
              onPlayQueue: (_, {required queue, required restart}) =>
                  queued = queue,
              onImportMedia: () {},
              onOpenBatch: () {},
              onOpenProject: () {},
              onRecognize: (_) {},
              onRelocate: (m) => menu = '定位${m.id}',
              onReadSubtitles: (m) => menu = '查看${m.id}',
              onRetry: (m) => menu = '重试${m.id}',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(WallSection.recent);
    expect(find.textContaining('今天'), findsNWidgets(3));
    expect(find.textContaining('剩余 1 分 21 秒'), findsNWidgets(2));
    expect(find.textContaining('已听 00:02 · 剩余 1 分 21 秒 · 影视库'), findsOneWidget);
    await show(WallSection.resume);
    expect(find.textContaining('已听 00:02'), findsOneWidget);
    expect(find.text('剩余 1 分 21 秒'), findsNWidgets(2));
    expect(find.text('文件失效 · 剩余 1 分 21 秒'), findsOneWidget);
    await tester.tap(find.text('音频'));
    expect(queued?.map((m) => m.id), ['a', 'b']);
    await tester.tap(find.text('缺失'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('识别字幕'), findsNothing);
    await tester.tap(find.text('查看字幕'));
    await tester.pumpAndSettle();
    expect(menu, '查看x');
    await tester.tap(find.byKey(const Key('wallMissingOnly')));
    await tester.pumpAndSettle();
    expect(find.text('音频'), findsNothing);
    await tester.tap(find.text('重新定位'));
    expect(menu, '定位x');
    await tester.tap(find.byKey(const Key('wallMissingOnly')));
    await tester.enterText(
      find.byKey(const Key('wallSearchField')),
      '长文件名.MP4',
    );
    await tester.pumpAndSettle();
    expect(find.text('片名'), findsOneWidget);
    expect(find.text('缺失'), findsNothing);
  });

  testWidgets('播放器行、收藏、更多操作和布局切换有独立的辅助功能名称', (tester) async {
    const row = MediaItemRecord(
      id: 'clip',
      title: '访谈',
      mediaPath: '/film.mp4',
      itemDirectory: '/film',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const [row],
            listView: true,
            section: WallSection.resume,
            history: const {
              '/film': WatchEntry(
                playedAt: 1,
                favorite: true,
                position: Duration(seconds: 9),
                duration: Duration(seconds: 83),
              ),
            },
            onOpenMedia: (_) {},
            onForget: (_) {},
            onFavorite: (_) {},
            onLayout: () {},
            onImportMedia: () {},
            onOpenBatch: () {},
            onOpenProject: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final item = tester.getSemantics(find.byKey(const ValueKey('/film')));
    expect(item, isSemantics(isButton: true, hasToggledState: false));
    for (final pair in {
      'favorite-clip': '取消收藏',
      'more-clip': '更多操作',
      'resume-clip': '继续播放',
    }.entries) {
      final button = tester.getSemantics(find.byKey(ValueKey(pair.key)));
      expect(button, isSemantics(isButton: true, label: pair.value));
      expect(button.id, isNot(item.id));
    }
    expect(find.bySemanticsLabel(RegExp('^封面视图.*1')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^筛选')), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const Key('wallSearchField'))),
      isSemantics(isTextField: true, label: '搜索片名或文件名'),
    );
  });

  testWidgets('右键操作结束后重新定位，单击原行的片名和留白均可播放', (tester) async {
    const movie = MediaItemRecord(
      id: 'one',
      title: '原片',
      mediaPath: '/old.mp4',
      itemDirectory: '/library/one',
      taskPhase: MediaTaskPhase.missing,
    );
    var located = false;
    final opened = <String>[];
    Future<void> draw(MediaItemRecord item) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: [item],
              listView: true,
              onImportMedia: () {},
              onOpenProject: () {},
              onOpenBatch: () {},
              onRelocate: (_) => located = true,
              onOpenMedia: (m) => opened.add(m.mediaPath),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await draw(movie);
    final title = find.text('原片');
    await tester.tap(title, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新定位').last);
    await tester.pumpAndSettle();
    expect(located, isTrue);
    expect(opened, isEmpty);
    await draw(
      movie.copyWith(mediaPath: '/new.mp4', taskPhase: MediaTaskPhase.idle),
    );
    await tester.tap(title);
    expect(opened, ['/new.mp4']);
    final rect = tester.getRect(find.byKey(const ValueKey('/library/one')));
    await tester.tapAt(rect.center + const Offset(0, 3));
    expect(opened, ['/new.mp4', '/new.mp4']);
  });

  testWidgets('长列表返回恢复筛选和滚动位置，更换搜索词回到顶部', (tester) async {
    final storage = PageStorageBucket();
    final opened = <String>[];
    final search = find.byKey(const Key('wallSearchField'));
    Future<void> show(bool visible) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageStorage(
              bucket: storage,
              child: visible
                  ? WallView(
                      key: const PageStorageKey('原库'),
                      items: [
                        for (int i = 0; i < 90; i++)
                          MediaItemRecord(
                            id: '$i',
                            title: '原片 $i',
                            mediaPath: '/$i.mp4',
                            createdAt: DateTime.fromMillisecondsSinceEpoch(
                              200 - i,
                            ),
                          ),
                      ],
                      listView: true,
                      onOpenMedia: (item) => opened.add(item.id),
                      onImportMedia: () {},
                      onOpenProject: () {},
                      onOpenBatch: () {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(true);
    await tester.enterText(search, '原片');
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(search),
      isSemantics(isTextField: true, label: '搜索片名或文件名', value: '原片'),
    );
    final view = find.byType(CustomScrollView);
    await tester.drag(view, const Offset(0, -1420));
    await tester.pumpAndSettle();
    double offset() => tester.widget<CustomScrollView>(view).controller!.offset;
    final before = offset();
    expect(before, greaterThan(500));
    await tester.tap(find.text('原片 21'));
    expect(opened, ['21']);
    await show(false);
    await show(true);
    expect(tester.widget<TextField>(search).controller!.text, '原片');
    expect(offset(), closeTo(before, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, ['21', '21']);
    await tester.enterText(search, '原片 1');
    await tester.pumpAndSettle();
    expect(offset(), 0);
    expect(
      find.descendant(of: view, matching: find.text('原片 1')),
      findsOneWidget,
    );
  });

  testWidgets('从收藏里搜索后，队列沿用可见影片与名称排序', (tester) async {
    final items = [
      for (final name in ['剧集 C', '剧集 A', '剧集 B', '短片 D'])
        MediaItemRecord(id: name, title: name, mediaPath: '/tmp/$name.mp4'),
    ];
    List<MediaItemRecord>? captured;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WallView(
          items: items,
          history: {
            for (final item in items)
              item.watchKey: WatchEntry(favorite: item.title != '剧集 B'),
          },
          section: WallSection.favorites,
          onOpenMedia: (_) => fail('筛选后的两项应按队列打开'),
          onPlayQueue: (item, {required queue, required restart}) {
            expect(item.title, '剧集 A');
            expect(restart, isFalse);
            captured = queue;
          },
          onImportMedia: () {},
          onOpenProject: () {},
          onOpenBatch: () {},
        ),
      ),
    ));
    expect(find.text('影视库'), findsNWidgets(3));
    expect(find.textContaining('1970'), findsNothing);
    await tester.enterText(find.byKey(const Key('wallSearchField')), '剧集');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名称 A-Z'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧集 A'));
    await tester.pumpAndSettle();
    expect(captured?.map((item) => item.title), ['剧集 A', '剧集 C']);
    expect(() => captured!.clear(), throwsUnsupportedError);
  });

  testWidgets('默认续播不重复，切换列表、排序或搜索后队列保持可见顺序', (tester) async {
    final items = [
      for (final name in ['长片甲', '短片乙', '长片丙'])
        MediaItemRecord(
          id: name,
          title: name,
          mediaPath: '/library/$name.mp4',
          itemDirectory: '/library/$name',
          duration: const Duration(minutes: 2),
        ),
    ];
    final watched = items[1];
    List<String>? played;
    Future<void> show({required bool list}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: items,
              history: {
                watched.watchKey: const WatchEntry(
                  duration: Duration(minutes: 2),
                  position: Duration(seconds: 45),
                  playedAt: 10,
                ),
              },
              listView: list,
              onPlayLocal: () {},
              onPlayStream: () {},
              onPlayQueue: (_, {required queue, required restart}) =>
                  played = queue.map((item) => item.title).toList(),
              onOpenMedia: (_) => fail('不能丢掉队列'),
              onImportMedia: () {},
              onOpenBatch: () {},
              onOpenProject: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(list: false);
    expect(find.text(watched.title), findsOneWidget);
    final latest = find.byKey(const Key('continueLatest'));
    await tester.tap(latest);
    expect(played, ['短片乙', '长片甲', '长片丙']);
    await show(list: true);
    expect(latest, findsNothing);
    await tester.tap(find.text('长片甲'));
    expect(played, ['长片甲', '短片乙', '长片丙']);
    await show(list: false);
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名称 A-Z'));
    await tester.pumpAndSettle();
    expect(latest, findsNothing);
    await tester.enterText(find.byKey(const Key('wallSearchField')), '长片');
    await tester.pumpAndSettle();
    await tester.tap(find.text('长片甲'));
    expect(played, ['长片丙', '长片甲']);
  });

  testWidgets('从窄窗到宽屏，首页和海报、历史列表的长标题保持可用', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final movie = MediaItemRecord(
      id: 'long',
      title: '片名特别长的本地访谈节目' * 8,
      mediaPath: '/media/title.mp4',
      itemDirectory: '/media/title',
      duration: const Duration(hours: 2),
      subtitleState: SubtitleState.bilingual,
    );
    const watch = WatchEntry(
      duration: Duration(hours: 2),
      position: Duration(minutes: 54),
      playedAt: 15,
    );
    for (final size in [
      const Size(280, 240),
      const Size(410, 350),
      const Size(517, 394),
      const Size(590, 400),
      const Size(690, 480),
      const Size(1440, 800),
    ]) {
      tester.view.physicalSize = size;
      for (final section in [null, WallSection.library, WallSection.recent]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WallView(
                items: section == null ? const [] : [movie],
                history: {
                  if (section == null)
                    '/verylong.mp4': const WatchEntry(
                      duration: Duration(minutes: 4),
                      position: Duration(seconds: 18),
                      playedAt: 20,
                      direct: true,
                    )
                  else
                    movie.watchKey: watch,
                },
                section: section ?? WallSection.library,
                listView: section == WallSection.recent,
                onLayout: () {},
                onSection: (_) {},
                onPlayLocal: () {},
                onPlayStream: () {},
                onOpenMedia: (_) {},
                onFavorite: (_) {},
                onRestart: (_) {},
                onForget: (_) {},
                onImportMedia: () {},
                onOpenProject: () {},
                onOpenBatch: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size · $section');
        if (section == null) {
          expect(find.byKey(const Key('playerQuickOpenLocal')), findsOneWidget);
          expect(
            find.byKey(const Key('playerQuickOpenStream')),
            findsOneWidget,
          );
          expect(find.text('verylong.mp4'), findsNothing);
          if (size.width >= 500) {
            expect(
              find.byKey(const Key('continueLatest')).hitTestable(),
              findsOneWidget,
              reason: '短窗也应直接看到续播入口 · $size',
            );
          }
        } else {
          expect(find.text(movie.title), findsOneWidget);
          expect(find.byKey(const Key('libraryPlayLocal')), findsOneWidget);
          expect(find.byKey(const Key('libraryPlayStream')), findsOneWidget);
        }
      }
    }
  });

  testWidgets('Mac 片库搜索与打开按钮同行时完整显示网址入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [590.0, 660.0, 730.0, 800.0, 832.0, 880.0, 1120.0]) {
      tester.view.physicalSize = Size(width, 500);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              items: [
                MediaItemRecord(
                  id: 'a',
                  title: '海岸线',
                  mediaPath: '/Bay.mp4',
                  taskPhase: width == 660 || width >= 880
                      ? MediaTaskPhase.missing
                      : MediaTaskPhase.idle,
                ),
              ],
              onPlayLocal: () {},
              onPlayStream: () {},
              onOpenDrafts: width >= 660 ? () {} : null,
              onLayout: () {},
              onOpenMedia: (_) {},
              onImportMedia: () {},
              onOpenProject: () {},
              onOpenBatch: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final stream = find.byKey(const Key('libraryPlayStream'));
      final search = find.byKey(const Key('wallSearchField'));
      expect(tester.takeException(), isNull, reason: '宽度 $width');
      if (width == 660) {
        expect(
          tester.getRect(search).top,
          greaterThan(tester.getRect(stream).bottom),
        );
      } else {
        expect(
          tester.getRect(stream).right,
          lessThanOrEqualTo(tester.getRect(search).left - 6),
          reason: '宽度 $width',
        );
      }
      expect(stream.hitTestable(), findsOneWidget);
      expect(tester.getSize(search).width, greaterThanOrEqualTo(90));
    }
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.macOS}));

  testWidgets('返回原库恢复搜索、字幕筛选和排序，换库不继承条件', (tester) async {
    Future<void> open(String library) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WallView(
              key: PageStorageKey(library),
              items: const [
                MediaItemRecord(
                  id: 'a',
                  title: '访谈 A',
                  mediaPath: 'a.mp4',
                  subtitleState: SubtitleState.bilingual,
                ),
                MediaItemRecord(id: 'b', title: '访谈 B', mediaPath: 'b.mp4'),
              ],
              onOpenMedia: (_) {},
              onImportMedia: () {},
              onOpenProject: () {},
              onOpenBatch: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open('甲库');
    final input = find.byKey(const Key('wallSearchField'));
    await tester.enterText(input, '访谈');
    await tester.tap(find.byTooltip('筛选字幕'));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .ancestor(
            of: find.text('双语字幕'),
            matching: find.byWidgetPredicate(
              (widget) => widget is CheckedPopupMenuItem,
            ),
          )
          .hitTestable(),
    );
    await tester.pumpAndSettle();
    expect(find.text('访谈 A'), findsOneWidget);
    expect(find.text('访谈 B'), findsNothing);
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名称 A-Z'));
    await tester.pumpAndSettle();
    await open('乙库');
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(find.text('访谈 B'), findsOneWidget);
    await open('甲库');
    expect(tester.widget<TextField>(input).controller!.text, '访谈');
    expect(find.text('名称 A-Z'), findsOneWidget);
    expect(find.text('双语字幕'), findsOneWidget);
    expect(find.text('访谈 A'), findsOneWidget);
    expect(find.text('访谈 B'), findsNothing);
    await tester.enterText(input, '没有这部');
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.text('访谈 B'), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
  });

  testWidgets('最近播放按时间倒序，直接打开的文件只出现在个人分类中', (tester) async {
    const history = {
      '/movie/first.mp4': WatchEntry(
        duration: Duration(seconds: 60), position: Duration(seconds: 12),
        playedAt: 5, direct: true, favorite: true,
      ),
      '/movie/last.mp4': WatchEntry(
        duration: Duration(seconds: 60), position: Duration(seconds: 60),
        playedAt: 20, direct: true,
      ),
    };
    Future<void> show(WallSection section) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: WallView(
        items: const [], history: history, section: section,
        onOpenMedia: (_) {}, onImportMedia: () {}, onOpenProject: () {},
        onOpenBatch: () {}, onSection: (_) {}, onFavorite: (_) {},
      ))));
      await tester.pumpAndSettle();
    }
    await show(WallSection.recent);
    expect(tester.getCenter(find.text('last.mp4')).dx,
        lessThan(tester.getCenter(find.text('first.mp4')).dx));
    for (final section in [WallSection.resume, WallSection.favorites]) {
      await show(section);
      expect(find.text('last.mp4'), findsNothing);
      expect(find.text('first.mp4'), findsOneWidget);
    }
    await show(WallSection.library);
    expect(find.text('全部影片 · 0 部影片'), findsOneWidget);
    expect(find.byKey(const Key('continueLatest')), findsOneWidget);
    expect(wallColumnCount(1200), greaterThan(3));
  });

  testWidgets('片库续播默认收起未入库的文件名，展开状态不会带到下一部', (tester) async {
    const movie = MediaItemRecord(
      id: 'movie',
      title: '片库影片',
      mediaPath: '/library/movie.mp4',
      itemDirectory: '/library/movie',
    );
    String? opened;
    Future<void> show(
      String key, {
      WallSection section = WallSection.library,
    }) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const [movie],
            history: {
              key: WatchEntry(
                duration: const Duration(minutes: 2),
                position: const Duration(seconds: 32),
                playedAt: 1,
                direct: key != movie.watchKey,
              ),
            },
            section: section,
            onOpenMedia: (item) => opened = item.mediaPath,
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await show('/local/long-video-title-for-testing.mp4');
    expect(find.text('long-video-title-for-testing.mp4'), findsNothing);
    expect(find.text('上次播放的文件'), findsOneWidget);
    await tester.tap(find.byKey(const Key('continueLatest')));
    expect(opened, '/local/long-video-title-for-testing.mp4');
    final toggle = tester.getCenter(find.byTooltip('显示文件名'));
    await tester.tapAt(toggle);
    await tester.pumpAndSettle();
    expect(find.text('long-video-title-for-testing.mp4'), findsOneWidget);
    expect(tester.getCenter(find.byTooltip('隐藏文件名')), toggle);
    await tester.tapAt(toggle);
    await tester.pumpAndSettle();
    expect(find.text('long-video-title-for-testing.mp4'), findsNothing);
    await tester.tap(find.byTooltip('显示文件名'));
    await tester.pumpAndSettle();
    await show('/local/second.mp4');
    expect(find.text('second.mp4'), findsNothing);
    await tester.tap(find.byTooltip('显示文件名'));
    await tester.pumpAndSettle();
    await show('/local/second.mp4', section: WallSection.recent);
    expect(find.text('second.mp4'), findsOneWidget);
    await show('/local/second.mp4');
    expect(find.text('second.mp4'), findsNothing);
    await show(movie.watchKey);
    expect(find.byTooltip('显示文件名'), findsNothing);
    expect(find.text('片库影片'), findsOneWidget);
    expect(find.byKey(const Key('continueLatest')), findsOneWidget);
  });

  testWidgets('WallView 空状态提示与操作按钮正常呈现', (WidgetTester tester) async {
    bool importClicked = false;
    bool projectClicked = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () => importClicked = true,
            onOpenProject: () => projectClicked = true,
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    // 输入框 hint 按平台写快捷键；空态正文指向上方输入框，不暗示全局快捷键。
    expect(find.text('⌘V 粘贴视频链接下载，或把本地视频拖进来'), findsOneWidget);
    expect(find.text('把本地视频拖到这里导入，或在上方输入框粘贴链接下载'), findsOneWidget);
    expect(find.text('全部影片 · 0 部影片'), findsOneWidget);
    // 没传 onDropMedia 就不挂拖放目标。
    expect(find.byType(DropTarget), findsNothing);

    await tester.tap(find.text('加入影视库'));
    expect(importClicked, isTrue);

    await tester.tap(find.text('打开剪辑工程'));
    expect(projectClicked, isTrue);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.macOS}));

  testWidgets('Windows 上粘贴快捷键写成 Ctrl+V', (WidgetTester tester) async {

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('Ctrl+V 粘贴视频链接下载，或把本地视频拖进来'), findsOneWidget);
    expect(find.textContaining('⌘V'), findsNothing);
  }, variant: const TargetPlatformVariant(<TargetPlatform>{TargetPlatform.windows}));

  testWidgets('拖入文件：悬停时铺提示层，松开后把路径交给 onDropMedia',
      (WidgetTester tester) async {
    final List<List<String>> dropped = <List<String>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDropMedia: dropped.add,
          ),
        ),
      ),
    );

    expect(find.byType(DropTarget), findsOneWidget);
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
    final Offset center = tester.getCenter(find.byType(DropTarget));

    await _sendDropMessage(tester, 'entered', <double>[center.dx, center.dy]);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsOneWidget);
    expect(find.text('松开即可导入到当前影视库'), findsOneWidget);

    await _sendDropMessage(
      tester,
      'performOperation',
      <String>['/tmp/a.mp4', '/tmp/b.mkv'],
    );
    await tester.pump();
    expect(dropped, <List<String>>[
      <String>['/tmp/a.mp4', '/tmp/b.mkv'],
    ]);
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
  });

  testWidgets('拖到一半离开：提示层收起且不触发导入', (WidgetTester tester) async {
    final List<List<String>> dropped = <List<String>>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDropMedia: dropped.add,
          ),
        ),
      ),
    );
    final Offset center = tester.getCenter(find.byType(DropTarget));

    await _sendDropMessage(tester, 'entered', <double>[center.dx, center.dy]);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsOneWidget);

    await _sendDropMessage(tester, 'exited', null);
    await tester.pump();
    expect(find.byKey(const Key('wallDropOverlay')), findsNothing);
    expect(dropped, isEmpty);
  });

  testWidgets('WallView 正常渲染媒体卡片、时长、分辨率与字幕状态药丸', (WidgetTester tester) async {
    MediaItemRecord? opened;

    final List<MediaItemRecord> testItems = <MediaItemRecord>[
      const MediaItemRecord(
        id: 'item-1',
        title: '测试视频 01',
        mediaPath: '/tmp/test1.mp4',
        duration: Duration(minutes: 50, seconds: 21),
        resolution: '720p',
        subtitleState: SubtitleState.bilingual,
        lineCount: 1384,
      ),
      const MediaItemRecord(
        id: 'item-2',
        title: '测试视频 02',
        mediaPath: '/tmp/test2.mp4',
        duration: Duration(minutes: 12, seconds: 30),
        resolution: '1080p',
        subtitleState: SubtitleState.recognizedOnly,
        taskPhase: MediaTaskPhase.transcribing,
        progress: 0.65,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: testItems,
            onOpenMedia: (MediaItemRecord item) => opened = item,
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('测试视频 01'), findsOneWidget);
    expect(find.text('50:21'), findsOneWidget);
    expect(find.text('720p'), findsOneWidget);
    expect(find.text('双语'), findsOneWidget);
    expect(find.text('1384 句'), findsOneWidget);

    expect(find.text('测试视频 02'), findsOneWidget);
    expect(find.text('12:30'), findsOneWidget);
    expect(find.text('1080p'), findsOneWidget);
    expect(find.text('识别中 65%'), findsOneWidget);

    // 点击打开测试
    await tester.tap(find.text('测试视频 01'));
    expect(opened?.id, 'item-1');
  });

  testWidgets('语言标牌按条目数据显示，底栏长库名省略不溢出', (WidgetTester tester) async {
    const List<MediaItemRecord> items = <MediaItemRecord>[
      // 日语原声 + 中文译文：两枚标牌
      MediaItemRecord(
        id: 'ja-zh',
        title: '日剧',
        mediaPath: '/tmp/ja.mp4',
        spokenLanguage: 'ja',
        targetLanguage: 'zh-CN',
        subtitleState: SubtitleState.bilingual,
      ),
      // 自动检测且未翻译：不显示任何标牌（之前写死成「日」「中」）
      MediaItemRecord(id: 'auto', title: '未识别', mediaPath: '/tmp/auto.mp4'),
      // 英语原声，译文语言写成中文名
      MediaItemRecord(
        id: 'en',
        title: '英剧',
        mediaPath: '/tmp/en.mp4',
        spokenLanguage: 'en',
        targetLanguage: '简体中文',
        subtitleState: SubtitleState.bilingual,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: items,
            libraryTitle: '为了验证底栏省略而刻意起得非常非常长的影视库名字' * 4,
            onOpenMedia: (MediaItemRecord _) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    expect(find.text('日'), findsOneWidget);
    expect(find.text('英'), findsOneWidget);
    expect(find.text('中'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('右键 / 长按卡片弹出菜单，「移到废纸篓」把条目交给 onDeleteMedia',
      (WidgetTester tester) async {
    const MediaItemRecord item = MediaItemRecord(
      id: 'item-1',
      title: '待删影片',
      mediaPath: '/tmp/a.mp4',
    );
    final List<String> deleted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[item],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
            onDeleteMedia: (MediaItemRecord it) => deleted.add(it.id),
          ),
        ),
      ),
    );

    // 桌面右键。
    await tester.tap(find.text('待删影片'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsOneWidget);
    await tester.tap(find.text('移到废纸篓'));
    await tester.pumpAndSettle();
    expect(deleted, <String>['item-1']);

    // 触屏长按弹同一份菜单；点菜单外关闭不触发回调。
    await tester.longPress(find.text('待删影片'));
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsNothing);
    expect(deleted, hasLength(1));
  });

  testWidgets('没接 onDeleteMedia 时右键不弹菜单', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: const <MediaItemRecord>[
              MediaItemRecord(id: 'item-1', title: '待删影片', mediaPath: '/tmp/a.mp4'),
            ],
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('待删影片'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移到废纸篓'), findsNothing);
    expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);
  });

  testWidgets('WallView 默认按最新添加排序，并支持切换最早/名称/时长排序',
      (WidgetTester tester) async {
    final List<MediaItemRecord> items = <MediaItemRecord>[
      MediaItemRecord(
        id: 'old',
        title: 'B_旧视频',
        mediaPath: '/tmp/old.mp4',
        duration: const Duration(minutes: 30),
        createdAt: DateTime.utc(2026, 1, 1),
      ),
      MediaItemRecord(
        id: 'new',
        title: 'C_新视频',
        mediaPath: '/tmp/new.mp4',
        duration: const Duration(minutes: 5),
        createdAt: DateTime.utc(2026, 12, 3),
      ),
      MediaItemRecord(
        id: 'mid',
        title: 'A_中视频',
        mediaPath: '/tmp/mid.mp4',
        duration: const Duration(minutes: 10),
        createdAt: DateTime.utc(2026, 6, 1),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WallView(
            items: items,
            onOpenMedia: (_) {},
            onImportMedia: () {},
            onOpenProject: () {},
            onOpenBatch: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 默认最新添加排第一（C_新视频 在 B_旧视频 左边）
    expect(
      tester.getTopLeft(find.text('C_新视频')).dx <
          tester.getTopLeft(find.text('B_旧视频')).dx,
      isTrue,
    );

    // 切换为「最早添加」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最早添加'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('B_旧视频')).dx <
          tester.getTopLeft(find.text('C_新视频')).dx,
      isTrue,
    );

    // 切换为「名称 A-Z」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('名称 A-Z'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('A_中视频')).dx <
          tester.getTopLeft(find.text('B_旧视频')).dx,
      isTrue,
    );

    // 切换为「时长最长」
    await tester.tap(find.byKey(const Key('wallSortButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('时长最长'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('B_旧视频')).dx <
          tester.getTopLeft(find.text('A_中视频')).dx,
      isTrue,
    );
  });
}
