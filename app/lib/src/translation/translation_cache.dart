/// 译文缓存。
///
/// 对标 Vimpo 的 `TranslationCache` 协议与两个实现（`InMemoryTranslationCache` /
/// `MMKVTranslationCache`）：同一句话在同一目标语言、同一模型、同一术语表下
/// 只花一次钱。跨会话持久化才有意义——重复转写同一批素材是常态。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 译文缓存的最小契约。
abstract interface class TranslationCache {
  /// 命中返回译文，未命中返回 null。
  Future<String?> read(String key);

  Future<void> write(String key, String value);
}

/// provider 声明自己缓存命名空间（模型 + 术语表指纹）的接口。
///
/// 换模型或改术语表后键自然不同，旧译文不会污染新配置。
abstract interface class TranslationCacheScope {
  String get cacheNamespace;
}

/// 稳定且短的缓存键：把命名空间、语言和原文一起摘要。
///
/// 不用原文本身当键——字幕原文可能很长，也不适合放进 JSON 的键里。
String translationCacheKey({
  required String namespace,
  required String text,
  required String? from,
  required String to,
}) {
  final String payload = <String>[
    namespace,
    from ?? '',
    to,
    text.trim(),
  ].join('\u0000');
  return sha256.convert(utf8.encode(payload)).toString();
}

/// 只存在内存里的实现。测试与"不想落盘"的场景用。
class InMemoryTranslationCache implements TranslationCache {
  InMemoryTranslationCache({this.maxEntries = 5000});

  /// 上限，超过后按插入顺序淘汰最旧的。
  final int maxEntries;

  final Map<String, String> _entries = <String, String>{};

  int get length => _entries.length;

  @override
  Future<String?> read(String key) async => _entries[key];

  @override
  Future<void> write(String key, String value) async {
    _put(key, value);
  }

  void _put(String key, String value) {
    // 先删再插，让"刚用过"的条目回到队尾，近似 LRU。
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > maxEntries && _entries.isNotEmpty) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

/// 落盘到 JSON 文件的缓存。
///
/// [fileResolver] 为空或解析失败（例如测试环境没有 path_provider 插件）时，
/// 自动退化成纯内存，不抛错——缓存失败不该让翻译失败。
class PersistentTranslationCache implements TranslationCache {
  PersistentTranslationCache({
    Future<File?> Function()? fileResolver,
    this.maxEntries = 5000,
    this.flushDelay = const Duration(milliseconds: 1500),
  }) : _fileResolver = fileResolver ?? _defaultFile;

  /// 条目上限。
  final int maxEntries;

  /// 写入后延迟落盘，避免每句都写一次文件。
  final Duration flushDelay;

  final Future<File?> Function() _fileResolver;

  final Map<String, String> _entries = <String, String>{};
  File? _file;
  bool _loadAttempted = false;
  Future<void>? _loadFuture;
  bool _dirty = false;
  Timer? _flushTimer;

  /// 当前是否真的落盘（用于界面/日志判断）。
  bool get persistent => _file != null;

  int get length => _entries.length;

  static Future<File?> _defaultFile() async {
    final Directory dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'translation-cache.json'));
  }

  /// 后台加载磁盘缓存，**不由调用方等待**。
  ///
  /// 关键：读缓存不能卡在磁盘上。早期版本在 `read` 里 await 目录解析，
  /// 结果在 widget 测试里（平台通道不返回）把整条翻译链路挂死。
  /// 现在首次读先给内存里的答案，磁盘内容异步补进来。
  void _kickLoad() {
    if (_loadAttempted) return;
    _loadAttempted = true;
    _loadFuture = _load();
    unawaited(_loadFuture!);
  }

  /// 等待磁盘缓存加载完成。
  ///
  /// 应用启动时顺手调一下即可；不调也不影响正确性——只是最开始几句可能未命中。
  Future<void> warmUp() async {
    _kickLoad();
    final Future<void>? pending = _loadFuture;
    if (pending != null) await pending;
  }

  Future<void> _load() async {
    try {
      final File? file = await _fileResolver();
      if (file == null) return;
      _file = file;
      // 加载完成前写进来的条目那时 _file 还是 null，没能排上落盘，这里补一次。
      if (_dirty) _scheduleFlush();
      if (!await file.exists()) return;
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      decoded.forEach((Object? key, Object? value) {
        if (key is String && value is String) _entries.putIfAbsent(key, () => value);
      });
    } on Object {
      // 解析不了或者拿不到目录就当纯内存缓存用，别把翻译拖下水。
      _file = null;
    }
  }

  @override
  Future<String?> read(String key) {
    _kickLoad();
    return Future<String?>.value(_entries[key]);
  }

  @override
  Future<void> write(String key, String value) {
    _kickLoad();
    _put(key, value);
    return Future<void>.value();
  }

  void _put(String key, String value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > maxEntries && _entries.isNotEmpty) {
      _entries.remove(_entries.keys.first);
    }
    _dirty = true;
    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (_file == null) return;
    _flushTimer?.cancel();
    _flushTimer = Timer(flushDelay, () {
      unawaited(flush());
    });
  }

  /// 立即落盘。写临时文件再改名，避免半截 JSON。
  Future<void> flush() async {
    final File? file = _file;
    if (file == null || !_dirty) return;
    _dirty = false;
    try {
      await file.parent.create(recursive: true);
      final File temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(_entries), flush: true);
      await temp.rename(file.path);
    } on Object {
      _dirty = true;
    }
  }

  /// 停止定时器并落盘。应用退出前调用。
  Future<void> dispose() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await flush();
  }
}

/// 什么都不缓存。明确表达"这个场景不要缓存"，也用作测试隔离。
class NoTranslationCache implements TranslationCache {
  const NoTranslationCache();

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {}
}

/// 进程级共享缓存：所有翻译入口默认都用它。
///
/// 测试进程里退化为 [NoTranslationCache]。原因不是"怕测缓存"，而是
/// 同一个测试文件内的多个用例会各自造假 provider（命名空间都落到 `default`），
/// 共享缓存会让后一个用例直接命中前一个用例的译文，把请求计数断言搅乱。
/// 缓存本身由显式注入的用例覆盖（见 `translation_cache_test.dart`）。
final TranslationCache sharedTranslationCache = _createSharedCache();

TranslationCache _createSharedCache() {
  final bool? underTest =
      bool.tryParse(Platform.environment['FLUTTER_TEST'] ?? '');
  if (underTest ?? false) return const NoTranslationCache();
  return PersistentTranslationCache();
}
