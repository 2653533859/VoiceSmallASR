/// 按服务商分槽的请求限流器。
///
/// 对标 Vimpo 的 `ProviderRequestLimiter`——二进制里能看到它的
/// `acquire(_:limit:)`、`inFlight`、`waiters`、`retryAfter` 这几个标识，
/// 也就是「同一个服务商共享并发额度 + 排队 + 收到限流就整体退避」。
///
/// 与「多个 worker 各跑各的」相比，这里多出三件事：
/// 1. 额度按服务商（endpoint）分槽，跨任务共享——三个并发任务不会各开三路；
/// 2. 撞到 429 时**整体**退避并遵守 `Retry-After`，而不是各 worker 一起重试把服务商打得更狠；
/// 3. 等待期间可取消，不会把已取消的任务卡在退避里。
library;

import 'dart:async';

import 'package:vsasr_app/src/translation/translation_provider.dart';

/// 说明"这个 provider 属于哪个限流槽"的接口。
///
/// 实现它就能让同一个 endpoint 的所有请求共用额度；不实现则统一落到默认槽。
abstract interface class TranslationLimitScope {
  /// 限流槽的键。同一套餐/同一地址的请求应当给出相同的键。
  String get limiterKey;
}

/// 说明"这个 provider 希望的并发上限"的接口。
///
/// 对应 Vimpo 设置里的「最高并发数」：撞 429 时调低它。不实现则用
/// 限流器的全局默认值。
abstract interface class TranslationConcurrencyScope {
  /// 该 provider 的并发上限（≥1）。限流器以此替代全局默认额度。
  int get maxConcurrency;
}

/// 进程级共享限流器：同一服务商的额度跨任务共享。
///
/// 默认额度取 3，与播放器逐句翻译的 worker 数一致，
/// 因此正常路径不会因为多了一个限流器而变慢。
final ProviderRequestLimiter sharedProviderRequestLimiter =
    ProviderRequestLimiter();

/// 按 key 分槽的并发限流器。
class ProviderRequestLimiter {
  /// 每个槽的并发上限。<= 1 视为 1。
  ///
  /// 「最高并发数」来自设置页，运行中可改——所以可变字段，
  /// 已创建的请求不受影响，新的 acquire 按新额度走。
  int defaultLimit;

  /// 第一次 429 后的等待时长，之后按 2 倍递增。
  final Duration baseBackoff;

  /// 退避上限，避免被一个长时间限流卡死整个任务。
  final Duration maxBackoff;

  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;

  final Map<String, _LimiterScope> _scopes = <String, _LimiterScope>{};

  static const Duration _pollSlice = Duration(milliseconds: 200);

  static Future<void> _realDelay(Duration duration) =>
      Future<void>.delayed(duration);

  ProviderRequestLimiter({
    this.defaultLimit = 3,
    this.baseBackoff = const Duration(milliseconds: 500),
    this.maxBackoff = const Duration(seconds: 8),
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  }) : _delay = delay ?? _realDelay,
       _now = now ?? DateTime.now;

  /// 取一个槽位执行 [action]。
  ///
  /// [limit] 仅用于临时收紧/放宽本次请求的额度，不改变该槽后续的默认额度。
  /// [isCancelled] 返回 true 时抛 [TranslationCancelledException]。
  Future<T> run<T>(
    String key,
    Future<T> Function() action, {
    int? limit,
    TranslationCancellation? isCancelled,
  }) async {
    final _LimiterScope scope = _scopeFor(key);
    final int requested = limit ?? defaultLimit;
    await _acquire(scope, requested < 1 ? 1 : requested, isCancelled);
    try {
      final T value = await action();
      // 成功即解除退避：说明服务商已经缓过来了。
      scope.backoff = Duration.zero;
      scope.backoffUntil = null;
      return value;
    } on Object catch (error) {
      _noteFailure(scope, error);
      rethrow;
    } finally {
      scope.inFlight -= 1;
      _wakeAll(scope);
    }
  }

  /// 主动记一次限流。调用方若自己解析了响应体里的等待时长，可直接写进来。
  void reportRetryAfter(String key, Duration after) {
    final _LimiterScope scope = _scopeFor(key);
    final Duration wait = after < baseBackoff ? baseBackoff : after;
    scope.backoff = wait;
    scope.backoffUntil = _now().add(wait);
  }

  /// 当前正在执行的请求数。
  int inFlightFor(String key) => _scopeFor(key).inFlight;

  /// 当前排队等待的请求数。
  int waitingFor(String key) => _scopeFor(key).waiters.length;

  /// 距离退避结束还有多久；没有退避时为零。
  Duration backoffRemainingFor(String key) =>
      _backoffRemaining(_scopeFor(key));

  /// 清空所有槽位状态。测试用，也让"换服务商"后不必担心残留退避。
  void reset() {
    for (final _LimiterScope scope in _scopes.values) {
      scope
        ..inFlight = 0
        ..backoff = Duration.zero
        ..backoffUntil = null
        ..waiters.clear();
    }
  }

  _LimiterScope _scopeFor(String key) =>
      _scopes.putIfAbsent(key, _LimiterScope.new);

  Future<void> _acquire(
    _LimiterScope scope,
    int limit,
    TranslationCancellation? isCancelled,
  ) async {
    while (true) {
      if (isCancelled?.call() ?? false) {
        throw const TranslationCancelledException();
      }
      final Duration remaining = _backoffRemaining(scope);
      if (remaining <= Duration.zero && scope.inFlight < limit) {
        scope.inFlight += 1;
        return;
      }
      if (remaining > Duration.zero) {
        // 退避期间不占坑也不排队，切片等待以便及时响应取消。
        await _delay(remaining > _pollSlice ? _pollSlice : remaining);
        continue;
      }
      final Completer<void> waiter = Completer<void>();
      scope.waiters.add(waiter);
      try {
        // 带上限地等，醒来重新竞争槽位（可能已被别人抢走，也可能刚进入退避）。
        await waiter.future.timeout(_pollSlice, onTimeout: () {});
      } finally {
        // 等超时的那一片必须把自己摘掉，否则每 200ms 就往队列里堆一个没人等的 Completer。
        scope.waiters.remove(waiter);
      }
    }
  }

  void _noteFailure(_LimiterScope scope, Object error) {
    if (error is! TranslationException || error.statusCode != 429) return;
    final Duration grown = scope.backoff == Duration.zero
        ? baseBackoff
        : scope.backoff * 2;
    scope.backoff = grown > maxBackoff ? maxBackoff : grown;
    final Duration? retryAfter = error.retryAfter;
    final Duration wait = retryAfter != null && retryAfter > scope.backoff
        ? retryAfter
        : scope.backoff;
    scope.backoffUntil = _now().add(wait);
  }

  Duration _backoffRemaining(_LimiterScope scope) {
    final DateTime? until = scope.backoffUntil;
    if (until == null) return Duration.zero;
    final Duration left = until.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  /// 槽位释放时把等待者全部唤醒，让它们重新竞争；抢不到的会重新排队。
  void _wakeAll(_LimiterScope scope) {
    if (scope.waiters.isEmpty) return;
    final List<Completer<void>> pending =
        List<Completer<void>>.of(scope.waiters);
    scope.waiters.clear();
    for (final Completer<void> waiter in pending) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }
}

class _LimiterScope {
  int inFlight = 0;
  Duration backoff = Duration.zero;
  DateTime? backoffUntil;
  final List<Completer<void>> waiters = <Completer<void>>[];
}
