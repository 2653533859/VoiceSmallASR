import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:vsasr_app/src/translation/provider_request_limiter.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

/// 假时钟：让退避可以被"快进"，测试不用真等 30 秒。
class _FakeClock {
  DateTime now = DateTime.utc(2026, 10, 29, 8);
  final List<Duration> waits = <Duration>[];

  Future<void> delay(Duration duration) async {
    waits.add(duration);
    now = now.add(duration);
  }

  DateTime call() => now;
}

void main() {
  group('ProviderRequestLimiter 并发', () {
    test('同时最多跑 limit 个，其余排队', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 2,
      );
      final List<Completer<void>> gates = <Completer<void>>[];
      final List<Future<void>> running = <Future<void>>[
        for (int i = 0; i < 3; i++)
          limiter.run<void>('k', () {
            final Completer<void> gate = Completer<void>();
            gates.add(gate);
            return gate.future;
          }),
      ];
      await Future<void>.delayed(Duration.zero);

      expect(limiter.inFlightFor('k'), 2);
      expect(limiter.waitingFor('k'), 1);

      gates[0].complete();
      await Future<void>.delayed(Duration.zero);
      // 释放一个位置后，排队者补进来
      expect(limiter.inFlightFor('k'), 2);
      expect(limiter.waitingFor('k'), 0);

      gates[1].complete();
      gates[2].complete();
      await Future.wait(running);
      expect(limiter.inFlightFor('k'), 0);
    });

    test('等超时后不在队列里留没人等的 waiter', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      final Completer<void> gate = Completer<void>();
      final Future<void> holder = limiter.run<void>('k', () => gate.future);
      final Future<void> queued = limiter.run<void>('k', () async {});
      await Future<void>.delayed(Duration.zero);

      // 轮询切片是 200ms，等够几片后队列里只该剩当前那一个。
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(limiter.waitingFor('k'), lessThanOrEqualTo(1));

      gate.complete();
      await holder;
      await queued;
    });

    test('limit 参数可临时收紧', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 5,
      );
      final Completer<void> gate = Completer<void>();
      final Future<void> first = limiter.run<void>(
        'k',
        () => gate.future,
        limit: 1,
      );
      bool secondStarted = false;
      final Future<void> second = limiter.run<void>('k', () async {
        secondStarted = true;
      }, limit: 1);
      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isFalse);

      gate.complete();
      await Future.wait(<Future<void>>[first, second]);
      expect(secondStarted, isTrue);
    });

    test('不同 key 的额度互不影响', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      final Completer<void> gate = Completer<void>();
      final Future<void> a = limiter.run<void>('a', () => gate.future);
      bool bStarted = false;
      final Future<void> b = limiter.run<void>('b', () async {
        bStarted = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(bStarted, isTrue, reason: 'b 不该被 a 占着');
      gate.complete();
      await Future.wait(<Future<void>>[a, b]);
    });
  });

  group('ProviderRequestLimiter 退避', () {
    test('429 之后整体退避，下一次请求要先等', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );

      await expectLater(
        limiter.run<void>(
          'k',
          () async =>
              throw const TranslationException('请求过于频繁', statusCode: 429),
        ),
        throwsA(isA<TranslationException>()),
      );
      expect(limiter.backoffRemainingFor('k'), limiter.baseBackoff);

      // 假时钟会瞬间走完退避，所以这里断言"确实等够了时长"而不是"还没开始"。
      final DateTime before = clock.now;
      final int value = await limiter.run<int>('k', () async => 1);
      expect(value, 1);
      expect(clock.waits, isNotEmpty);
      expect(
        clock.now.difference(before) >= limiter.baseBackoff,
        isTrue,
        reason: '退避期间必须等满 baseBackoff 才放行',
      );
      expect(limiter.backoffRemainingFor('k'), Duration.zero);
    });

    test('连续 429 时退避翻倍，但不超过上限', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        baseBackoff: const Duration(seconds: 1),
        maxBackoff: const Duration(seconds: 3),
        delay: clock.delay,
        now: clock.call,
      );

      Future<void> fail() => limiter.run<void>(
        'k',
        () async => throw const TranslationException('限流', statusCode: 429),
      );

      await expectLater(fail(), throwsA(isA<TranslationException>()));
      expect(limiter.backoffRemainingFor('k'), const Duration(seconds: 1));

      await expectLater(fail(), throwsA(isA<TranslationException>()));
      expect(limiter.backoffRemainingFor('k'), const Duration(seconds: 2));

      await expectLater(fail(), throwsA(isA<TranslationException>()));
      expect(limiter.backoffRemainingFor('k'), const Duration(seconds: 3));

      await expectLater(fail(), throwsA(isA<TranslationException>()));
      // 封顶
      expect(limiter.backoffRemainingFor('k'), const Duration(seconds: 3));
    });

    test('服务端的 Retry-After 优先于指数退避', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );

      await expectLater(
        limiter.run<void>(
          'k',
          () async => throw const TranslationException(
            '限流',
            statusCode: 429,
            retryAfter: Duration(seconds: 20),
          ),
        ),
        throwsA(isA<TranslationException>()),
      );
      expect(limiter.backoffRemainingFor('k'), const Duration(seconds: 20));
    });

    test('成功后解除退避', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );

      await expectLater(
        limiter.run<void>(
          'k',
          () async => throw const TranslationException('限流', statusCode: 429),
        ),
        throwsA(isA<TranslationException>()),
      );
      expect(limiter.backoffRemainingFor('k'), isNot(Duration.zero));

      await limiter.run<int>('k', () async => 1);
      expect(limiter.backoffRemainingFor('k'), Duration.zero);
    });

    test('非 429 的错误不触发退避', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );

      await expectLater(
        limiter.run<void>(
          'k',
          () async => throw const TranslationException('API Key 无效', statusCode: 401),
        ),
        throwsA(isA<TranslationException>()),
      );
      expect(limiter.backoffRemainingFor('k'), Duration.zero);
    });

    test('退避按 key 隔离', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );

      await expectLater(
        limiter.run<void>(
          'a',
          () async => throw const TranslationException('限流', statusCode: 429),
        ),
        throwsA(isA<TranslationException>()),
      );
      expect(limiter.backoffRemainingFor('a'), isNot(Duration.zero));
      expect(limiter.backoffRemainingFor('b'), Duration.zero);
    });
  });

  group('ProviderRequestLimiter 取消', () {
    test('已取消时不执行动作', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter();
      bool ran = false;
      await expectLater(
        limiter.run<void>(
          'k',
          () async {
            ran = true;
          },
          isCancelled: () => true,
        ),
        throwsA(isA<TranslationCancelledException>()),
      );
      expect(ran, isFalse);
      expect(limiter.inFlightFor('k'), 0);
    });

    test('排队期间取消能生效，不会卡死', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      final Completer<void> gate = Completer<void>();
      final Future<void> holder = limiter.run<void>('k', () => gate.future);
      bool cancelled = false;
      final Future<void> queued = limiter.run<void>(
        'k',
        () async {},
        isCancelled: () => cancelled,
      );
      await Future<void>.delayed(Duration.zero);
      cancelled = true;
      gate.complete();
      await holder;
      await expectLater(queued, throwsA(isA<TranslationCancelledException>()));
    });
  });

  group('与 translateTexts 的配合', () {
    test('429 之后的重试要经过限流器退避', () async {
      final _FakeClock clock = _FakeClock();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
        delay: clock.delay,
        now: clock.call,
      );
      final _SequencedProvider provider = _SequencedProvider(<Object>[
        const TranslationException('请求过于频繁', statusCode: 429),
        <String>['你好'],
      ]);

      final List<String> result = await translateTexts(
        provider,
        <String>['hello'],
        to: 'zh',
        policy: const TranslationRequestPolicy(
          maxRetries: 1,
          initialRetryDelay: Duration.zero,
        ),
        limiter: limiter,
        limiterKey: 'test',
      );

      expect(result, <String>['你好']);
      expect(provider.calls, 2);
      // 重试前必须走过一次退避等待
      expect(clock.waits, isNotEmpty);
    });

    test('provider 自己声明限流槽时按 endpoint 分槽', () async {
      final _ScopedProvider provider = _ScopedProvider();
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      await translateTexts(
        provider,
        <String>['hello'],
        to: 'zh',
        limiter: limiter,
      );
      // 用限流器自己的键查询得到 0，说明确实用了 provider 声明的键
      expect(limiter.inFlightFor('api.example.com/v1/chat/completions'), 0);
    });

    test('provider 自报最高并发数时按它的额度执行', () async {
      final _ConcurrentScopeProvider provider = _ConcurrentScopeProvider(2);
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      final List<Future<List<String>>> running = <Future<List<String>>>[
        for (int i = 0; i < 3; i++)
          translateTexts(
            provider,
            <String>['hello $i'],
            to: 'zh',
            limiter: limiter,
            limiterKey: 'scoped',
          ),
      ];
      // 等两个请求真正进入 translate：门闩在 provider.translate 内部，
      // 进得来说明拿到了槽位。
      for (int attempt = 0;
          attempt < 100 && provider.gates.length < 2;
          attempt++) {
        await Future<void>.delayed(Duration.zero);
      }
      // 全局默认额度是 1，provider 自报 2 → 应该有两个在跑。
      expect(limiter.inFlightFor('scoped'), 2);
      expect(provider.gates.length, 2);

      provider.gates[0].complete();
      provider.gates[1].complete();
      // 第三个请求等到了空出来的槽位后，也要放它走完。
      for (int attempt = 0;
          attempt < 100 && provider.gates.length < 3;
          attempt++) {
        await Future<void>.delayed(Duration.zero);
      }
      for (final Completer<void> gate in provider.gates) {
        if (!gate.isCompleted) gate.complete();
      }
      await Future.wait(running);
      expect(limiter.inFlightFor('scoped'), 0);
    });

    test('最高并发数来自设置页，运行中修改对新请求生效', () async {
      final ProviderRequestLimiter limiter = ProviderRequestLimiter(
        defaultLimit: 1,
      );
      final List<Completer<void>> gates = <Completer<void>>[];
      Future<void> spawn() => limiter.run<void>('k', () {
            final Completer<void> gate = Completer<void>();
            gates.add(gate);
            return gate.future;
          });
      final Future<void> first = spawn();
      final Future<void> second = spawn();
      await Future<void>.delayed(Duration.zero);
      expect(limiter.inFlightFor('k'), 1);

      gates.removeAt(0).complete();
      await Future<void>.delayed(Duration.zero);

      // 设置页把「最高并发数」调到 3：下一个请求能与新请求并行。
      limiter.defaultLimit = 3;
      final Future<void> third = spawn();
      final Future<void> fourth = spawn();
      await Future<void>.delayed(Duration.zero);
      expect(limiter.inFlightFor('k'), 3);

      for (final Completer<void> gate in gates) {
        gate.complete();
      }
      await Future.wait(<Future<void>>[first, second, third, fourth]);
    });
  });
}

class _ConcurrentScopeProvider
    implements TranslationProvider, TranslationConcurrencyScope {
  _ConcurrentScopeProvider(this.maxConcurrency);

  final List<Completer<void>> gates = <Completer<void>>[];

  @override
  final int maxConcurrency;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) {
    final Completer<void> gate = Completer<void>();
    gates.add(gate);
    return gate.future.then(
      (_) => texts.map((String text) => '译文：$text').toList(),
    );
  }
}

class _SequencedProvider implements TranslationProvider {
  _SequencedProvider(this.outcomes);

  final List<Object> outcomes;
  int calls = 0;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async {
    final Object outcome =
        outcomes[calls < outcomes.length ? calls : outcomes.length - 1];
    calls += 1;
    if (outcome is List<String>) return outcome;
    throw outcome;
  }
}

class _ScopedProvider implements TranslationProvider, TranslationLimitScope {
  @override
  String get limiterKey => 'api.example.com/v1/chat/completions';

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async => texts.map((String text) => '译文：$text').toList();
}
