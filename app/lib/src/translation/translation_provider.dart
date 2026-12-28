/// 翻译层的服务商无关契约，以及识别结果的译文映射。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/provider_request_limiter.dart';
import 'package:vsasr_app/src/translation/translation_cache.dart';

/// 翻译进度回调：已完成的文本数 / 总文本数。
typedef TranslationProgress = void Function(int done, int total);

/// 每完成一个翻译批次，就把当前可用的部分译文交给界面显示。
typedef TranslationResultProgress = void Function(
  TranscriptionResult result,
  int done,
  int total,
);

/// 翻译请求是否已由调用方取消。
typedef TranslationCancellation = bool Function();

/// 在线或离线翻译服务商的最小契约。
///
/// [texts] 与返回值必须一一对应且顺序一致。服务商的 HTTP 协议、认证方式
/// 和重试策略留在实现类里，界面和字幕层只依赖这个接口。
abstract interface class TranslationProvider {
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  });
}

/// 可由调用方主动释放网络资源的 provider。
/// 支持滑动窗口前后文参考（FullContext / Prompt Caching）的高阶翻译服务商契约。
abstract interface class FullContextTranslationProvider
    implements TranslationProvider {
  Future<List<String>> translateWithContext(
    List<String> texts, {
    String? from,
    required String to,
    List<String> contextBefore = const <String>[],
    List<String> contextAfter = const <String>[],
  });
}

/// 可由调用方主动释放网络资源的 provider。
abstract interface class ClosableTranslationProvider
    implements TranslationProvider {
  void close();
}
/// 翻译服务请求或响应无效时抛出的错误。
class TranslationException implements Exception {
  const TranslationException(
    this.message, {
    this.statusCode,
    this.retryAfter,
  });

  final String message;
  final int? statusCode;

  /// 服务端通过 `Retry-After` 给出的建议等待时长。仅 429 等限流响应才会有。
  final Duration? retryAfter;

  @override
  String toString() => 'TranslationException: $message';
}

/// 服务商返回的译文条数与请求段数不一致时的错误。
///
/// 单独建类是为了让批量翻译能识别这种偶发错位并拆批重试 —— 模型偶尔会把
/// 相邻两行合并成一条输出；其它 [TranslationException] 仍按普通失败处理。
class TranslationAlignmentException extends TranslationException {
  const TranslationAlignmentException(
    this.actual,
    this.expected, {
    String prefix = '翻译 API',
  }) : super('$prefix 返回 $actual 条结果，需要 $expected 条，无法安全对应字幕');

  /// 服务商实际返回的条数。
  final int actual;

  /// 请求要求返回的条数。
  final int expected;
}

/// 翻译请求在等待或返回后被调用方取消。
///
/// 该异常不是服务商故障；实时/视频任务收到它时不应把已关闭的翻译开关显示为失败。
class TranslationCancelledException implements Exception {
  const TranslationCancelledException();

  @override
  String toString() => 'TranslationCancelledException';
}

/// 文件、批量、实时和视频字幕共用的网络翻译策略。
///
/// HTTP 429 与瞬时网络/服务端错误会指数退避；认证、地址、模型或响应格式错误会
/// 立即返回给用户，不会浪费请求额度反复重试。
class TranslationRequestPolicy {
  const TranslationRequestPolicy({
    this.maxRetries = 2,
    this.requestTimeout = const Duration(seconds: 30),
    this.initialRetryDelay = const Duration(milliseconds: 250),
  });

  final int maxRetries;
  final Duration requestTimeout;
  final Duration initialRetryDelay;

  Duration retryDelayFor(int retryNumber) {
    if (initialRetryDelay <= Duration.zero) return Duration.zero;
    final int multiplier = 1 << retryNumber.clamp(0, 6).toInt();
    return Duration(
      microseconds: initialRetryDelay.inMicroseconds * multiplier,
    );
  }

  void validate() {
    if (maxRetries < 0) {
      throw ArgumentError.value(maxRetries, 'maxRetries', '不能为负');
    }
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(requestTimeout, 'requestTimeout', '必须大于 0');
    }
    if (initialRetryDelay.isNegative) {
      throw ArgumentError.value(initialRetryDelay, 'initialRetryDelay', '不能为负');
    }
  }
}

/// 统一执行一批文本翻译，校验数量、超时、取消与可重试错误。
///
/// [limiter] 为空时退到进程级共享限流器：同一个服务商跨任务共用并发额度，
/// 撞到 429 时整体退避并遵守 `Retry-After`，而不是各 worker 各自重试。
Future<List<String>> translateTexts(
  TranslationProvider provider,
  List<String> texts, {
  String? from,
  required String to,
  List<String> contextBefore = const <String>[],
  List<String> contextAfter = const <String>[],
  TranslationRequestPolicy policy = const TranslationRequestPolicy(),
  TranslationCancellation? isCancelled,
  ProviderRequestLimiter? limiter,
  String? limiterKey,
}) async {
  policy.validate();
  if (texts.isEmpty) return const <String>[];
  final String target = to.trim();
  if (target.isEmpty) {
    throw ArgumentError.value(to, 'to', '目标语言不能为空');
  }
  if (texts.any((String text) => text.trim().isEmpty)) {
    throw ArgumentError.value(texts, 'texts', '不能包含空文本');
  }

  final ProviderRequestLimiter requestLimiter =
      limiter ?? sharedProviderRequestLimiter;
  final String key = limiterKey ?? _limiterKeyFor(provider);

  Object? lastError;
  StackTrace? lastStack;
  for (int attempt = 0; attempt <= policy.maxRetries; attempt++) {
    if (isCancelled?.call() == true) {
      throw const TranslationCancelledException();
    }
    try {
      // 真实请求必须放在限流器内部发起，否则排队/退避都形同虚设。
      // provider 自报了「最高并发数」就按它的来，没有则用全局默认额度。
      // 先收窄成 Object 再判断：两个接口互不相关，Dart 提升不出交集类型。
      final Object candidate = provider;
      final int? concurrency = candidate is TranslationConcurrencyScope
          ? candidate.maxConcurrency
          : null;
      final List<String> translated = await requestLimiter.run<List<String>>(
        key,
        () {
          final Future<List<String>> callFuture =
              (provider is FullContextTranslationProvider)
                  ? provider.translateWithContext(
                      texts,
                      from: from,
                      to: target,
                      contextBefore: contextBefore,
                      contextAfter: contextAfter,
                    )
                  : provider.translate(texts, from: from, to: target);
          return callFuture.timeout(policy.requestTimeout);
        },
        limit: concurrency,
        isCancelled: isCancelled,
      );
      if (isCancelled?.call() == true) {
        throw const TranslationCancelledException();
      }
      if (translated.length != texts.length) {
        throw TranslationAlignmentException(
          translated.length,
          texts.length,
          prefix: '翻译服务',
        );
      }
      return translated;
    } on TranslationCancelledException {
      rethrow;
    } on Object catch (error, stack) {
      lastError = error;
      lastStack = stack;
      if (!_isRetryableTranslationError(error) ||
          attempt == policy.maxRetries) {
        break;
      }
      final Duration delay = policy.retryDelayFor(attempt);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
    }
  }
  Error.throwWithStackTrace(lastError!, lastStack!);
}

/// provider 自己声明了限流槽就用它，否则落到同一个默认槽。
///
/// 先收窄成 Object 再判断：`TranslationLimitScope` 与 `TranslationProvider`
/// 没有继承关系，Dart 不会为两个无关接口生成交集类型，直接写 `provider is …`
/// 提升不出 `limiterKey`。
String _limiterKeyFor(TranslationProvider provider) {
  final Object candidate = provider;
  if (candidate is TranslationLimitScope) return candidate.limiterKey;
  return 'default';
}

/// 把翻译链路抛出的异常压成一行能直接给用户看的中文。
///
/// 网络层异常（TLS 握手中断、连不上、超时）的 Dart 原文是英文术语，直接
/// `'$error'` 弹给用户等于没说；这里按类型说清"发生了什么、该怎么办"。
/// [TranslationException] 的消息本来就是中文，原样返回。
String describeTranslationError(Object error) {
  final String text = switch (error) {
    TranslationCancelledException() => '翻译已取消',
    TranslationException(message: final String message) => message,
    TimeoutException() => '翻译服务响应超时，请检查网络后重试；模型较慢时可调低并发数',
    // HandshakeException 是 TlsException 的子类，必须排在前面。
    HandshakeException() =>
      '与翻译服务建立安全连接时被中断（TLS 握手失败），多为网络瞬时抖动或'
      '代理、防火墙干扰，请重试；持续出现时请检查端点地址与网络代理',
    TlsException(message: final String message) => '与翻译服务的安全连接异常：$message',
    SocketException(message: final String message) =>
      '无法连接翻译服务（网络不可达或端点地址有误）：$message',
    HttpException(message: final String message) =>
      '翻译服务连接异常（连接可能被中途关闭）：$message',
    http.ClientException(message: final String message) => '翻译请求网络错误：$message',
    FormatException(message: final String message) => '翻译服务响应格式无效：$message',
    StateError(message: final String message) => message,
    ArgumentError(message: final Object? message) when message != null => '$message',
    _ => '$error',
  };
  // isolate 边界或 http 包会给异常文本加 "Bad state: " / "Exception: " 前缀。
  return text.replaceFirst(RegExp(r'^(Bad state: |Exception: )+'), '');
}

bool _isRetryableTranslationError(Object error) {
  if (error is TimeoutException) return true;
  if (error is SocketException || error is http.ClientException) return true;
  // TLS 握手被中断（HandshakeException）与 HTTP 连接半途关闭都是典型的瞬时
  // 网络故障：对端或中间设备掐断了这一条连接，换条新连接重试通常就能成功。
  // 不重试的话一次握手抖动就会让整段字幕翻译直接失败。
  if (error is TlsException || error is HttpException) return true;
  if (error is TranslationException) {
    final int? status = error.statusCode;
    return status == 408 ||
        status == 409 ||
        status == 425 ||
        status == 429 ||
        (status != null && status >= 500 && status <= 599);
  }
  // 兼容既有 provider 对瞬时错误使用 StateError 的实现；配置错误由
  // ArgumentError/TranslationException（4xx）表示，不会走这里。
  return error is StateError && error.message.contains('临时');
}

/// 把一批字幕文本交给 [provider] 翻译，并将译文写回对应的识别段。
///
/// 空文本段不会发送给服务商，但会原样保留在结果中。服务商必须返回与
/// 非空输入等长的列表，否则说明响应无法安全映射，直接抛错而不返回部分结果。
Future<TranscriptionResult> translateResult(
  TranscriptionResult result,
  TranslationProvider provider, {
  required String to,
  int batchSize = 20,
  int? initialBatchSize,
  int maxConcurrentBatches = 1,
  int? prioritySegmentIndex,
  bool skipTranslated = false,
  int maxRetries = 2,
  Duration retryDelay = const Duration(milliseconds: 250),
  Duration requestTimeout = const Duration(seconds: 30),
  int contextWindowSize = 15,
  ProviderRequestLimiter? limiter,
  String? limiterKey,
  TranslationCache? cache,
  String? cacheNamespace,
  TranslationProgress? onProgress,
  TranslationResultProgress? onPartialResult,
  TranslationCancellation? isCancelled,
}) async {
  final String target = to.trim();
  if (target.isEmpty) {
    throw ArgumentError.value(to, 'to', '目标语言不能为空');
  }
  if (batchSize < 1) {
    throw ArgumentError.value(batchSize, 'batchSize', '必须 >= 1');
  }
  if (initialBatchSize != null && initialBatchSize < 1) {
    throw ArgumentError.value(initialBatchSize, 'initialBatchSize', '必须 >= 1');
  }
  if (maxConcurrentBatches < 1) {
    throw ArgumentError.value(
      maxConcurrentBatches,
      'maxConcurrentBatches',
      '必须 >= 1',
    );
  }
  final TranslationRequestPolicy policy = TranslationRequestPolicy(
    maxRetries: maxRetries,
    requestTimeout: requestTimeout,
    initialRetryDelay: retryDelay,
  );
  policy.validate();

  final List<int> availablePositions = <int>[];
  for (int index = 0; index < result.segments.length; index++) {
    final Segment segment = result.segments[index];
    final String text = segment.text.trim();
    if (text.isEmpty) continue;
    if (skipTranslated && (segment.translation ?? '').trim().isNotEmpty) {
      continue;
    }
    availablePositions.add(index);
  }
  final int priority = (prioritySegmentIndex ?? 0).clamp(
    0,
    result.segments.isEmpty ? 0 : result.segments.length - 1,
  );
  final List<int> positions = prioritySegmentIndex == null
      ? availablePositions
      : <int>[
          ...availablePositions.where((int index) => index >= priority),
          ...availablePositions.where((int index) => index < priority),
        ];
  final List<String> texts = positions
      .map((int index) => result.segments[index].text.trim())
      .toList(growable: false);
  if (texts.isEmpty) {
    onProgress?.call(0, 0);
    return result;
  }

  final language = skipTranslated
      ? result.languageAfterPartialTranslation(target)
      : target;
  final String source = result.language.trim();
  final String? from = source.isEmpty || source == 'auto' ? null : source;
  final List<Segment> segments = List<Segment>.of(result.segments);
  int translatedCount = 0;
  final List<({int start, int end})> batches = <({int start, int end})>[];
  int cursor = 0;
  if (texts.isNotEmpty) {
    final int firstEnd = (initialBatchSize ?? batchSize).clamp(1, texts.length);
    batches.add((start: 0, end: firstEnd));
    cursor = firstEnd;
  }
  while (cursor < texts.length) {
    final int end = (cursor + batchSize).clamp(0, texts.length);
    batches.add((start: cursor, end: end));
    cursor = end;
  }
  int nextBatch = 0;
  Object? firstError;
  StackTrace? firstStack;
  final TranslationCache requestCache = cache ?? sharedTranslationCache;
  final String requestNamespace =
      cacheNamespace ?? _cacheNamespaceFor(provider);
  onProgress?.call(0, texts.length);
  /// 翻译下标 start（含）到 end（不含）的区间并按原位置回写；
  /// 条数不一致时对半拆批重试。
  Future<void> translateRange(int start, int end) async {
    final List<String> batch = texts.sublist(start, end);
    late final List<String> translatedBatch;
    try {
      final List<String> contextBefore = (start > 0 && contextWindowSize > 0)
          ? texts.sublist(math.max(0, start - contextWindowSize), start)
          : const <String>[];
      final List<String> contextAfter = (end < texts.length && contextWindowSize > 0)
          ? texts.sublist(end, math.min(texts.length, end + contextWindowSize))
          : const <String>[];

      translatedBatch = await _translateBatchWithCache(
        provider: provider,
        batch: batch,
        from: from,
        to: target,
        contextBefore: contextBefore,
        contextAfter: contextAfter,
        policy: policy,
        isCancelled: isCancelled,
        limiter: limiter,
        limiterKey: limiterKey,
        cache: requestCache,
        namespace: requestNamespace,
      );
    } on TranslationAlignmentException {
      // 服务商偶然把相邻两行合并成一条返回时整批条数会对不上；直接判死
      // 会让用户重试也大概率再撞上。先对半拆批重发，拆到单条仍不符才抛出。
      if (end - start <= 1) rethrow;
      final int mid = start + (end - start) ~/ 2;
      await translateRange(start, mid);
      if (firstError != null) return;
      await translateRange(mid, end);
      return;
    } on Object catch (error, stack) {
      firstError ??= error;
      firstStack ??= stack;
      return;
    }
    if (firstError != null) return;
    for (int offset = 0; offset < translatedBatch.length; offset++) {
      final int position = positions[start + offset];
      segments[position] = segments[position].copyWith(
        translation: translatedBatch[offset].trim(),
      );
    }
    translatedCount += translatedBatch.length;
    final TranscriptionResult partial = result.copyWith(
      segments: List<Segment>.of(segments),
      translationLanguage: language,
    );
    onPartialResult?.call(partial, translatedCount, texts.length);
    onProgress?.call(translatedCount, texts.length);
  }

  Future<void> translateNextBatches() async {
    while (firstError == null && nextBatch < batches.length) {
      final ({int start, int end}) range = batches[nextBatch++];
      try {
        await translateRange(range.start, range.end);
      } on Object catch (error, stack) {
        firstError ??= error;
        firstStack ??= stack;
        return;
      }
    }
  }

  final int workerCount = maxConcurrentBatches.clamp(1, batches.length);
  await Future.wait<void>(
    List<Future<void>>.generate(workerCount, (_) => translateNextBatches()),
  );
  if (firstError != null) {
    Error.throwWithStackTrace(firstError!, firstStack!);
  }
  return result.copyWith(
    segments: segments,
    translationLanguage: language,
    resetAlignment: !skipTranslated,
  );
}

/// provider 声明的缓存命名空间，没有声明就落到默认命名空间。
String _cacheNamespaceFor(TranslationProvider provider) {
  final Object candidate = provider;
  if (candidate is TranslationCacheScope) return candidate.cacheNamespace;
  return 'default';
}

/// 先查缓存，只把未命中的句子发给服务商，命中部分按原位置回填。
///
/// 整批命中时一个请求都不发；部分命中时仍只发一个请求（装的是未命中的那些），
/// 所以请求数不会因为加了缓存而变多。
Future<List<String>> _translateBatchWithCache({
  required TranslationProvider provider,
  required List<String> batch,
  required String? from,
  required String to,
  required List<String> contextBefore,
  required List<String> contextAfter,
  required TranslationRequestPolicy policy,
  required TranslationCancellation? isCancelled,
  required ProviderRequestLimiter? limiter,
  required String? limiterKey,
  required TranslationCache cache,
  required String namespace,
}) async {
  final List<String> resolved = List<String>.filled(batch.length, '');
  final List<int> missOffsets = <int>[];
  final List<String> missTexts = <String>[];
  final List<String> missKeys = <String>[];
  for (int i = 0; i < batch.length; i++) {
    final String key = translationCacheKey(
      namespace: namespace,
      text: batch[i],
      from: from,
      to: to,
    );
    final String? hit = await cache.read(key);
    if (hit != null && hit.trim().isNotEmpty) {
      resolved[i] = hit;
    } else {
      missOffsets.add(i);
      missTexts.add(batch[i]);
      missKeys.add(key);
    }
  }
  if (missTexts.isEmpty) return resolved;

  final List<String> fresh = await translateTexts(
    provider,
    missTexts,
    from: from,
    to: to,
    contextBefore: contextBefore,
    contextAfter: contextAfter,
    policy: policy,
    isCancelled: isCancelled,
    limiter: limiter,
    limiterKey: limiterKey,
  );
  for (int i = 0; i < fresh.length; i++) {
    resolved[missOffsets[i]] = fresh[i];
    await cache.write(missKeys[i], fresh[i]);
  }
  return resolved;
}
