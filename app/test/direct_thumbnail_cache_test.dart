import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/ui/library/direct_thumbnail_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File movie;
  const duration = Duration(minutes: 2);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('direct-previews-');
    movie = await File('${root.path}/海岸 01.MP4').writeAsString('video');
  });
  tearDown(() => root.delete(recursive: true));

  test('仅抽本地视频，短片取中点，同一画面复用且不落盘', () async {
    final seeks = <Duration>[];
    final cache = DirectThumbnailCache(
      extract: (path, time) async {
        seeks.add(time);
        return Uint8List.fromList([1, 2]);
      },
    );
    addTearDown(cache.clear);
    for (final path in [
      'https://example.org/movie.mp4',
      'relative.mp4',
      '${root.path}/gone.mp4',
      for (final ext in ['wav', 'm4a', 'm3u8', 'txt'])
        (await File('${root.path}/item.$ext').writeAsString('sample')).path,
    ]) {
      expect(await cache.load(path, duration, null), isNull);
    }
    final signature = await LibraryItem.sampleMedia(movie.path);
    final before = await root.list().length;
    final first = cache.load(movie.path, const Duration(seconds: 3), signature);
    expect(cache.load(movie.path, duration, signature), same(first));
    final image = await first;
    expect(image, isNotNull);
    expect(await cache.load(movie.path, duration, signature), same(image));
    expect(seeks, [const Duration(milliseconds: 1500)]);
    expect(await root.list().length, before);
    cache.forget(movie.path);
    expect(
      await cache.load(movie.path, duration, signature),
      isNot(same(image)),
    );
    expect(seeks.last, const Duration(seconds: 10));
  });

  test('历史缩略图有容量上限，优先保留最近访问的画面', () async {
    var calls = 0;
    final cache = DirectThumbnailCache(
      extract: (_, _) async => Uint8List.fromList([++calls]),
    );
    addTearDown(cache.clear);
    final first = await cache.load(movie.path, duration, null);
    for (var i = 1; i < 32; i++) {
      final file = await movie.copy('${root.path}/$i.mp4');
      expect(await cache.load(file.path, duration, null), isNotNull);
    }
    expect(await cache.load(movie.path, duration, null), same(first));
    final latest = await movie.copy('${root.path}/new.mp4');
    await cache.load(latest.path, duration, null);
    expect(await cache.load(movie.path, duration, null), same(first));
    expect(calls, 33);
    await cache.load('${root.path}/1.mp4', duration, null);
    expect(calls, 34);
  });

  test('同路径替换、文件失效和重新定位不会显示旧片的画面', () async {
    var calls = 0;
    final cache = DirectThumbnailCache(
      extract: (_, _) async => Uint8List.fromList([++calls]),
    );
    addTearDown(cache.clear);
    final signature = await LibraryItem.sampleMedia(movie.path);
    final first = await cache.load(movie.path, duration, signature);
    expect(first, isNotNull);
    await movie.writeAsString('different video');
    expect(await cache.load(movie.path, duration, signature), isNull);
    expect(calls, 1);
    final second = await cache.load(
      movie.path,
      duration,
      await LibraryItem.sampleMedia(movie.path),
    );
    expect(second, isNotNull);
    expect(second, isNot(same(first)));
    await movie.delete();
    expect(await cache.load(movie.path, duration, null), isNull);
  });

  test('关闭预览使进行中和排队中的请求全部失效，重新打开才允许再次取帧', () async {
    final start = Completer<void>();
    final frame = Completer<Uint8List>();
    var calls = 0;
    final cache = DirectThumbnailCache(
      extract: (_, _) async {
        if (++calls == 1) start.complete();
        return frame.future;
      },
    );
    addTearDown(cache.clear);
    final other = await movie.copy('${root.path}/second.mov');
    final pending = cache.load(movie.path, duration, null);
    await start.future;
    final queued = cache.load(other.path, duration, null);
    cache.clear();
    frame.complete(Uint8List.fromList([1]));
    expect(await pending, isNull);
    expect(await queued, isNull);
    expect(calls, 1);
    expect(await cache.load(movie.path, duration, null), isNotNull);
    expect(calls, 2);
  });

  test('切换页面可以接手同一个请求，滚动离开、解码失败和文件变化不污染后续预览', () async {
    var visible = true;
    var calls = 0;
    final cache = DirectThumbnailCache(
      extract: (_, _) async {
        calls++;
        if (calls == 1) throw const FileSystemException('unavailable');
        if (calls == 2) await movie.writeAsString('switched');
        return Uint8List.fromList([calls]);
      },
    );
    addTearDown(cache.clear);
    final abandoned = cache.load(
      movie.path,
      duration,
      null,
      visible: () => visible,
    );
    visible = false;
    expect(await abandoned, isNull);
    expect(calls, 0);
    final first = cache.load(movie.path, duration, null, visible: () => false);
    expect(
      cache.load(movie.path, duration, null, visible: () => true),
      same(first),
    );
    expect(await first, isNull);
    expect(calls, 1);
    expect(await cache.load(movie.path, duration, null), isNull);
    expect(await cache.load(movie.path, duration, null), isNotNull);
    expect(calls, 3);
  });
}
