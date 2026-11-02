import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

void main() {
  test('translateResult 只发送非空段，并按原位置写回译文', () async {
    final _FakeProvider provider = _FakeProvider();
    const TranscriptionResult source = TranscriptionResult(
      language: 'en',
      duration: 4.0,
      segments: <Segment>[
        Segment(text: ' hello ', start: 0.0, end: 1.0, index: 0),
        Segment(text: '  ', start: 1.0, end: 2.0, index: 1),
        Segment(text: 'world', start: 2.0, end: 4.0, index: 2),
      ],
    );

    final TranscriptionResult translated = await translateResult(
      source,
      provider,
      to: ' zh ',
    );

    expect(provider.texts, <String>['hello', 'world']);
    expect(provider.from, 'en');
    expect(provider.to, 'zh');
    expect(translated.segments[0].translation, '译文：hello');
    expect(translated.segments[1].translation, isNull);
    expect(translated.segments[2].translation, '译文：world');
    expect(translated.segments[2].start, 2.0);
    expect(translated.duration, 4.0);
  });

  test('自动语言不强行传 source，空结果不调用服务商', () async {
    final _FakeProvider provider = _FakeProvider();
    const TranscriptionResult empty = TranscriptionResult();

    final TranscriptionResult result = await translateResult(
      empty,
      provider,
      to: 'zh',
    );

    expect(result, same(empty));
    expect(provider.calls, 0);
    expect(provider.from, isNull);
  });

  test('服务商返回数量不一致时自动对半拆批重试', () async {
    final _FakeProvider provider = _FakeProvider(resultCount: 1);
    const TranscriptionResult source = TranscriptionResult(
      segments: <Segment>[
        Segment(text: '拆批甲', start: 0.0, end: 1.0, index: 0),
        Segment(text: '拆批乙', start: 1.0, end: 2.0, index: 1),
      ],
    );

    final TranscriptionResult translated = await translateResult(
      source,
      provider,
      to: 'zh',
      maxRetries: 0,
    );

    expect(translated.segments[0].translation, '译文：拆批甲');
    expect(translated.segments[1].translation, '译文：拆批乙');
    // 整批两条对不上后，拆成两条单句各自重发。
    expect(provider.batches, <List<String>>[
      <String>['拆批甲', '拆批乙'],
      <String>['拆批甲'],
      <String>['拆批乙'],
    ]);
  });

  test('模型把两条并成一条时拆批后按序回填译文', () async {
    final _SequencedProvider provider = _SequencedProvider(<Object>[
      <String>['合并输出'],
      <String>['译文甲'],
      <String>['译文乙'],
    ]);
    const TranscriptionResult source = TranscriptionResult(
      segments: <Segment>[
        Segment(text: '合并一', start: 0.0, end: 1.0, index: 0),
        Segment(text: '合并二', start: 1.0, end: 2.0, index: 1),
      ],
    );

    final TranscriptionResult translated = await translateResult(
      source,
      provider,
      to: 'zh',
      maxRetries: 0,
    );

    expect(translated.segments[0].translation, '译文甲');
    expect(translated.segments[1].translation, '译文乙');
    expect(provider.calls, 3);
  });

  test('拆到单条仍对不上时抛出条数不一致错误', () async {
    final _FakeProvider provider = _FakeProvider(resultCount: 0);
    const TranscriptionResult source = TranscriptionResult(
      segments: <Segment>[
        Segment(text: '空回甲', start: 0.0, end: 1.0, index: 0),
        Segment(text: '空回乙', start: 1.0, end: 2.0, index: 1),
      ],
    );

    await expectLater(
      translateResult(source, provider, to: 'zh', maxRetries: 0),
      throwsA(
        isA<TranslationAlignmentException>().having(
          (TranslationAlignmentException error) => error.message,
          'message',
          contains('无法安全对应字幕'),
        ),
      ),
    );
    // 整批试一次、左半边单句再试一次后放弃剩余部分。
    expect(provider.calls, 2);
  });

  test('按批次翻译并报告累计进度', () async {
    final _FakeProvider provider = _FakeProvider();
    final List<List<int>> progress = <List<int>>[];
    final List<List<String?>> partialTranslations = <List<String?>>[];
    const TranscriptionResult source = TranscriptionResult(
      language: 'en',
      segments: <Segment>[
        Segment(text: 'one', start: 0.0, end: 1.0),
        Segment(text: 'two', start: 1.0, end: 2.0),
        Segment(text: 'three', start: 2.0, end: 3.0),
      ],
    );

    final TranscriptionResult translated = await translateResult(
      source,
      provider,
      to: 'zh',
      batchSize: 2,
      maxRetries: 0,
      onProgress: (int done, int total) => progress.add(<int>[done, total]),
      onPartialResult: (TranscriptionResult partial, int done, int total) {
        partialTranslations.add(
          partial.segments
              .map((Segment segment) => segment.translation)
              .toList(),
        );
      },
    );

    expect(provider.batches, <List<String>>[
      <String>['one', 'two'],
      <String>['three'],
    ]);
    expect(progress, <List<int>>[
      <int>[0, 3],
      <int>[2, 3],
      <int>[3, 3],
    ]);
    expect(partialTranslations, <List<String?>>[
      <String?>['译文：one', '译文：two', null],
      <String?>['译文：one', '译文：two', '译文：three'],
    ]);
    expect(translated.segments.map((Segment s) => s.translation), <String?>[
      '译文：one',
      '译文：two',
      '译文：three',
    ]);
  });

  test('逐句翻译可并发请求并在每句完成后发布结果', () async {
    final provider = _ConcurrentProvider();
    final List<int> completed = <int>[];
    const source = TranscriptionResult(
      segments: <Segment>[
        Segment(text: 'one', start: 0, end: 1),
        Segment(text: 'two', start: 1, end: 2),
        Segment(text: 'three', start: 2, end: 3),
      ],
    );

    final future = translateResult(
      source,
      provider,
      to: 'zh',
      batchSize: 1,
      maxConcurrentBatches: 3,
      maxRetries: 0,
      onPartialResult: (_, int done, int total) => completed.add(done),
    );
    await Future<void>.delayed(Duration.zero);
    expect(provider.pending, hasLength(3));
    provider.complete('two');
    await Future<void>.delayed(Duration.zero);
    expect(completed, <int>[1]);
    provider.complete('one');
    provider.complete('three');

    final result = await future;
    expect(result.segments.map((segment) => segment.translation), <String?>[
      '译文：one',
      '译文：two',
      '译文：three',
    ]);
  });

  test('首批单句后使用大批次，并从优先位置开始且跳过已有译文', () async {
    final provider = _FakeProvider();
    final segments = List<Segment>.generate(
      11,
      (int index) => Segment(
        text: 'line-$index',
        start: index.toDouble(),
        end: index + 1.0,
        translation: index == 6 ? '已有译文' : null,
      ),
    );

    final translated = await translateResult(
      TranscriptionResult(segments: segments),
      provider,
      to: 'zh',
      batchSize: 3,
      initialBatchSize: 1,
      prioritySegmentIndex: 5,
      skipTranslated: true,
      maxRetries: 0,
    );

    expect(provider.batches, <List<String>>[
      <String>['line-5'],
      <String>['line-7', 'line-8', 'line-9'],
      <String>['line-10', 'line-0', 'line-1'],
      <String>['line-2', 'line-3', 'line-4'],
    ]);
    expect(translated.segments[6].translation, '已有译文');
    expect(translated.segments[5].translation, '译文：line-5');
  });

  test('临时服务商失败时按 maxRetries 重试，成功后才报告进度', () async {
    final _FakeProvider provider = _FakeProvider(failuresBeforeSuccess: 2);
    final List<List<int>> progress = <List<int>>[];
    const TranscriptionResult source = TranscriptionResult(
      segments: <Segment>[Segment(text: 'hello', start: 0.0, end: 1.0)],
    );

    await translateResult(
      source,
      provider,
      to: 'zh',
      maxRetries: 2,
      retryDelay: Duration.zero,
      onProgress: (int done, int total) => progress.add(<int>[done, total]),
    );

    expect(provider.calls, 3);
    expect(progress, <List<int>>[
      <int>[0, 1],
      <int>[1, 1],
    ]);
  });

  test('目标语言为空时在调用服务商前报错', () async {
    final _FakeProvider provider = _FakeProvider();

    await expectLater(
      translateResult(
        const TranscriptionResult(
          segments: <Segment>[Segment(text: 'hello', start: 0.0, end: 1.0)],
        ),
        provider,
        to: '  ',
      ),
      throwsArgumentError,
    );
    expect(provider.calls, 0);
  });

  test('限流会退避重试，配置错误不会重复发送请求', () async {
    final _SequencedProvider retryable = _SequencedProvider(<Object>[
      const TranslationException('请求过于频繁', statusCode: 429),
      <String>['你好'],
    ]);
    expect(
      await translateTexts(
        retryable,
        <String>['hello'],
        to: 'zh',
        policy: const TranslationRequestPolicy(
          maxRetries: 1,
          initialRetryDelay: Duration.zero,
        ),
      ),
      <String>['你好'],
    );
    expect(retryable.calls, 2);

    final _SequencedProvider invalidSettings = _SequencedProvider(<Object>[
      const TranslationException('API Key 无效', statusCode: 401),
    ]);
    await expectLater(
      translateTexts(
        invalidSettings,
        <String>['hello'],
        to: 'zh',
        policy: const TranslationRequestPolicy(
          maxRetries: 2,
          initialRetryDelay: Duration.zero,
        ),
      ),
      throwsA(isA<TranslationException>()),
    );
    expect(invalidSettings.calls, 1);

    final _SequencedProvider networkFailure = _SequencedProvider(<Object>[
      const SocketException('temporary network failure'),
      <String>['你好'],
    ]);
    expect(
      await translateTexts(
        networkFailure,
        <String>['hello'],
        to: 'zh',
        policy: const TranslationRequestPolicy(
          maxRetries: 1,
          initialRetryDelay: Duration.zero,
        ),
      ),
      <String>['你好'],
    );
    expect(networkFailure.calls, 2);
  });

  test('翻译返回后如任务已取消，不会把结果映射给字幕', () async {
    bool cancelled = false;
    final _SequencedProvider provider = _SequencedProvider(<Object>[
      <String>['你好'],
    ], onCall: () => cancelled = true);

    await expectLater(
      translateTexts(
        provider,
        <String>['hello'],
        to: 'zh',
        isCancelled: () => cancelled,
      ),
      throwsA(isA<TranslationCancelledException>()),
    );
    expect(provider.calls, 1);
  });
  test('TLS 握手中断与连接半途关闭按瞬时网络错误重试', () async {
    const TranslationRequestPolicy policy = TranslationRequestPolicy(
      maxRetries: 1,
      initialRetryDelay: Duration.zero,
    );
    final _SequencedProvider handshake = _SequencedProvider(<Object>[
      const HandshakeException('Connection terminated during handshake'),
      <String>['你好'],
    ]);
    expect(
      await translateTexts(handshake, <String>['hello'], to: 'zh', policy: policy),
      <String>['你好'],
    );
    expect(handshake.calls, 2);

    final _SequencedProvider halfClosed = _SequencedProvider(<Object>[
      const HttpException('Connection closed before full header was received'),
      <String>['你好'],
    ]);
    expect(
      await translateTexts(halfClosed, <String>['hello'], to: 'zh', policy: policy),
      <String>['你好'],
    );
    expect(halfClosed.calls, 2);
  });

  test('describeTranslationError 把异常压成一行给用户看的中文', () {
    expect(
      describeTranslationError(
        const HandshakeException('Connection terminated during handshake'),
      ),
      allOf(contains('安全连接'), contains('重试')),
    );
    expect(
      describeTranslationError(const SocketException('Failed host lookup')),
      allOf(contains('无法连接翻译服务'), contains('Failed host lookup')),
    );
    expect(describeTranslationError(TimeoutException('slow')), contains('超时'));
    expect(
      describeTranslationError(
        const TranslationException('API Key 无效', statusCode: 401),
      ),
      'API Key 无效',
    );
    expect(describeTranslationError(StateError('临时翻译失败')), '临时翻译失败');
    expect(describeTranslationError(Exception('boom')), 'boom');
    expect(
      describeTranslationError(ArgumentError.value('x', 'endpoint', '不是有效的 URL')),
      '不是有效的 URL',
    );
  });
}

class _FakeProvider implements TranslationProvider {
  _FakeProvider({this.resultCount, this.failuresBeforeSuccess = 0});

  final int? resultCount;
  int failuresBeforeSuccess;
  int calls = 0;
  List<String> texts = <String>[];
  List<List<String>> batches = <List<String>>[];
  String? from;
  String? to;

  @override
  Future<List<String>> translate(
    List<String> values, {
    String? from,
    required String to,
  }) async {
    calls++;
    texts = List<String>.of(values);
    batches.add(List<String>.of(values));
    this.from = from;
    this.to = to;
    if (failuresBeforeSuccess > 0) {
      failuresBeforeSuccess--;
      throw StateError('临时翻译失败');
    }
    final int count = resultCount ?? values.length;
    return values.take(count).map((String value) => '译文：$value').toList();
  }
}

class _SequencedProvider implements TranslationProvider {
  _SequencedProvider(this.responses, {this.onCall});

  final List<Object> responses;
  final void Function()? onCall;
  int calls = 0;

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) async {
    calls++;
    onCall?.call();
    final Object response = responses.removeAt(0);
    if (response is List<String>) return response;
    throw response;
  }
}

class _ConcurrentProvider implements TranslationProvider {
  final Map<String, Completer<List<String>>> pending =
      <String, Completer<List<String>>>{};

  void complete(String text) {
    pending[text]!.complete(<String>['译文：$text']);
  }

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) {
    final completer = Completer<List<String>>();
    pending[texts.single] = completer;
    return completer.future;
  }
}
