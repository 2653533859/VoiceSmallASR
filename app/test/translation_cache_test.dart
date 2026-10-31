import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/translation_cache.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

class _CountingProvider implements TranslationProvider {
  _CountingProvider();

  final List<List<String>> batches = <List<String>>[];

  int get calls => batches.length;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async {
    batches.add(List<String>.of(texts));
    return texts.map((String text) => '译文：$text').toList();
  }
}

void main() {
  group('translationCacheKey', () {
    test('同文本同参数得到同一个键', () {
      final String a = translationCacheKey(
        namespace: 'gpt-5.4-mini|abc',
        text: '你好',
        from: 'ja',
        to: 'zh',
      );
      final String b = translationCacheKey(
        namespace: 'gpt-5.4-mini|abc',
        text: ' 你好 ',
        from: 'ja',
        to: 'zh',
      );
      expect(a, b, reason: '首尾空白不该产生不同的键');
    });

    test('任一维度变化都会换键', () {
      final String base = translationCacheKey(
        namespace: 'n',
        text: 't',
        from: 'ja',
        to: 'zh',
      );
      expect(
        translationCacheKey(namespace: 'n2', text: 't', from: 'ja', to: 'zh'),
        isNot(base),
      );
      expect(
        translationCacheKey(namespace: 'n', text: 't2', from: 'ja', to: 'zh'),
        isNot(base),
      );
      expect(
        translationCacheKey(namespace: 'n', text: 't', from: 'en', to: 'zh'),
        isNot(base),
      );
      expect(
        translationCacheKey(namespace: 'n', text: 't', from: 'ja', to: 'en'),
        isNot(base),
      );
    });

    test('源语言未知时也能稳定成键', () {
      expect(
        translationCacheKey(namespace: 'n', text: 't', from: null, to: 'zh'),
        translationCacheKey(namespace: 'n', text: 't', from: '', to: 'zh'),
      );
    });
  });

  group('InMemoryTranslationCache', () {
    test('写进去能读出来', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache();
      expect(await cache.read('k'), isNull);
      await cache.write('k', 'v');
      expect(await cache.read('k'), 'v');
    });

    test('超过上限淘汰最旧的条目', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache(
        maxEntries: 2,
      );
      await cache.write('a', '1');
      await cache.write('b', '2');
      await cache.write('c', '3');
      expect(await cache.read('a'), isNull);
      expect(await cache.read('b'), '2');
      expect(await cache.read('c'), '3');
      expect(cache.length, 2);
    });

    test('重写同一键会刷新它的新旧顺序', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache(
        maxEntries: 2,
      );
      await cache.write('a', '1');
      await cache.write('b', '2');
      await cache.write('a', '1'); // 再写一次，a 变成"最近使用"
      await cache.write('c', '3');
      expect(await cache.read('a'), '1');
      expect(await cache.read('b'), isNull);
    });
  });

  group('PersistentTranslationCache', () {
    test('加载完成之前的写入也会被落盘', () async {
      final Directory dir = Directory.systemTemp.createTempSync('tcache_early');
      addTearDown(() => dir.deleteSync(recursive: true));
      final File file = File(p.join(dir.path, 'cache.json'));

      final PersistentTranslationCache cache = PersistentTranslationCache(
        fileResolver: () async => file,
        flushDelay: Duration.zero,
      );
      // 不等 warmUp 就写：这时磁盘缓存还没加载完，_file 仍然是 null，
      // 排不上落盘就得靠加载完成后的补调度。
      await cache.write('early', 'v');
      await cache.warmUp();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), contains('early'));
    });

    test('落盘后新实例能读回', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_cache_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File file = File(p.join(root.path, 'cache.json'));

      final PersistentTranslationCache first = PersistentTranslationCache(
        fileResolver: () async => file,
        flushDelay: Duration.zero,
      );
      await first.warmUp();
      await first.write('k1', 'v1');
      await first.flush();
      expect(file.existsSync(), isTrue);

      final PersistentTranslationCache second = PersistentTranslationCache(
        fileResolver: () async => file,
      );
      await second.warmUp();
      expect(await second.read('k1'), 'v1');
    });

    test('损坏的缓存文件不影响翻译', () async {
      final Directory root = Directory.systemTemp.createTempSync('vsasr_bad_');
      addTearDown(() => root.deleteSync(recursive: true));
      final File file = File(p.join(root.path, 'cache.json'))
        ..writeAsStringSync('{ this is not json');

      final PersistentTranslationCache cache = PersistentTranslationCache(
        fileResolver: () async => file,
      );
      await cache.warmUp();
      expect(await cache.read('anything'), isNull);
      // 还能继续写
      await cache.write('k', 'v');
      expect(await cache.read('k'), 'v');
    });

    test('拿不到目录时退化成纯内存而不是抛错', () async {
      final PersistentTranslationCache cache = PersistentTranslationCache(
        fileResolver: () async => throw StateError('no plugin'),
      );
      await cache.warmUp();
      expect(cache.persistent, isFalse);
      await cache.write('k', 'v');
      expect(await cache.read('k'), 'v');
    });
  });

  test('NoTranslationCache 永远不命中', () async {
    const NoTranslationCache cache = NoTranslationCache();
    await cache.write('k', 'v');
    expect(await cache.read('k'), isNull);
  });

  group('与 translateResult 配合', () {
    const TranscriptionResult source = TranscriptionResult(
      segments: <Segment>[
        Segment(text: 'one', start: 0, end: 1),
        Segment(text: 'two', start: 1, end: 2),
      ],
    );

    test('第二次翻译整批命中，不再请求服务商', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache();
      final _CountingProvider provider = _CountingProvider();

      final TranscriptionResult first = await translateResult(
        source,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'n',
      );
      expect(provider.calls, 1);
      expect(
        first.segments.map((Segment segment) => segment.translation),
        <String?>['译文：one', '译文：two'],
      );

      final TranscriptionResult second = await translateResult(
        source,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'n',
      );
      expect(provider.calls, 1, reason: '全部命中缓存，不该再发请求');
      expect(
        second.segments.map((Segment segment) => segment.translation),
        <String?>['译文：one', '译文：two'],
      );
    });

    test('只有改动的句子会被重新请求，且位置对得上', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache();
      final _CountingProvider provider = _CountingProvider();
      await translateResult(
        source,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'n',
      );

      provider.batches.clear();
      const TranscriptionResult changed = TranscriptionResult(
        segments: <Segment>[
          Segment(text: 'one', start: 0, end: 1),
          Segment(text: 'three', start: 1, end: 2),
        ],
      );
      final TranscriptionResult result = await translateResult(
        changed,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'n',
      );

      expect(provider.batches, <List<String>>[
        <String>['three'],
      ]);
      expect(
        result.segments.map((Segment segment) => segment.translation),
        <String?>['译文：one', '译文：three'],
      );
    });

    test('换命名空间后旧译文不再命中', () async {
      final InMemoryTranslationCache cache = InMemoryTranslationCache();
      final _CountingProvider provider = _CountingProvider();
      await translateResult(
        source,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'model-a',
      );
      expect(provider.calls, 1);

      await translateResult(
        source,
        provider,
        to: 'zh',
        batchSize: 10,
        cache: cache,
        cacheNamespace: 'model-b',
      );
      expect(provider.calls, 2, reason: '换模型后必须重新翻译');
    });
  });
}
