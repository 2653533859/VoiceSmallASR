import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/player/highlight_suggester.dart';

TranscriptionResult _result(List<Segment> segments, double duration) =>
    TranscriptionResult(segments: segments, duration: duration, language: 'zh');

/// 造一段稿子：[speechAt] 起的一段说得很密，其余位置稀疏。
TranscriptionResult _sample({
  double duration = 300,
  double denseFrom = 120,
  double denseTo = 165,
}) {
  final List<Segment> segments = <Segment>[];
  for (double t = 0; t < denseFrom; t += 10) {
    segments.add(Segment(text: '前面铺垫', start: t, end: t + 2));
  }
  // 密集段：每 2 秒一句，还带关键词与感叹号。
  for (double t = denseFrom; t < denseTo; t += 2) {
    segments.add(
      Segment(
        text: '这里是最关键的方法，为什么这样做？',
        start: t,
        end: t + 1.8,
      ),
    );
  }
  for (double t = denseTo; t < duration; t += 10) {
    segments.add(Segment(text: '后面收尾', start: t, end: t + 2));
  }
  return _result(segments, duration);
}

class _FakeLlm implements HighlightLlmClient {
  _FakeLlm(this.reply);

  final String reply;
  String? lastPrompt;
  int calls = 0;

  @override
  Future<String> complete(String prompt) async {
    calls++;
    lastPrompt = prompt;
    return reply;
  }

  @override
  void close() {}
}

class _ThrowingLlm implements HighlightLlmClient {
  @override
  Future<String> complete(String prompt) async {
    throw StateError('网络不可用');
  }

  @override
  void close() {}
}

void main() {
  test('规则打分挑中密集段，且片段互不重叠', () {
    const HeuristicHighlightSuggester suggester = HeuristicHighlightSuggester();
    final HighlightSuggestions suggestions = suggester.suggest(
      HighlightRequest(
        result: _sample(),
        duration: const Duration(seconds: 300),
        window: const Duration(seconds: 45),
        step: const Duration(seconds: 5),
      ),
    );

    expect(suggestions.source, 'heuristic');
    expect(suggestions.items, isNotEmpty);
    expect(suggestions.items.length, lessThanOrEqualTo(3));
    final HighlightSuggestion top = suggestions.items.first;
    // 候选按时间排序，第一条就是密集段那一段（120~165 秒）。
    expect(top.start.inSeconds, greaterThanOrEqualTo(90));
    expect(top.end.inSeconds, lessThanOrEqualTo(200));
    expect(top.reason, contains('语速'));

    // 纯铺垫/收尾段分数远低于密集段，不该为了凑数被推出来。
    expect(suggestions.items, hasLength(1));

    for (int i = 1; i < suggestions.items.length; i++) {
      expect(
        suggestions.items[i].start,
        greaterThanOrEqualTo(suggestions.items[i - 1].end),
      );
    }
  });

  test('内容平淡时不硬凑候选', () {
    const HeuristicHighlightSuggester suggester = HeuristicHighlightSuggester();
    final List<Segment> flat = <Segment>[];
    for (double t = 0; t < 300; t += 10) {
      flat.add(Segment(text: '平淡的叙述内容', start: t, end: t + 2));
    }
    final HighlightSuggestions suggestions = suggester.suggest(
      HighlightRequest(
        result: _result(flat, 300),
        duration: const Duration(seconds: 300),
        window: const Duration(seconds: 45),
        step: const Duration(seconds: 5),
      ),
    );
    // 各窗口分数几乎一样，全都能过门槛，所以仍然会给出建议，但不会堆满。
    expect(suggestions.items, isNotEmpty);
    expect(suggestions.items.length, lessThanOrEqualTo(3));
    for (int i = 1; i < suggestions.items.length; i++) {
      expect(
        suggestions.items[i].start,
        greaterThanOrEqualTo(suggestions.items[i - 1].end),
      );
    }
  });

  test('没有字幕或时长为 0 时不给建议', () {
    const HeuristicHighlightSuggester suggester = HeuristicHighlightSuggester();
    expect(
      suggester
          .suggest(
            HighlightRequest(
              result: _result(const <Segment>[], 0),
              duration: Duration.zero,
            ),
          )
          .isEmpty,
      isTrue,
    );
  });

  test('视频比窗口还短时整段就是候选', () {
    const HeuristicHighlightSuggester suggester = HeuristicHighlightSuggester();
    final HighlightSuggestions suggestions = suggester.suggest(
      HighlightRequest(
        result: _sample(duration: 20, denseFrom: 0, denseTo: 15),
        duration: const Duration(seconds: 20),
        window: const Duration(seconds: 45),
        minDuration: const Duration(seconds: 5),
      ),
    );
    expect(suggestions.items, hasLength(1));
    expect(suggestions.items.single.start, Duration.zero);
    expect(suggestions.items.single.end, const Duration(seconds: 20));
  });

  test('模型给的结果会被夹回时长范围并去重', () async {
    final _FakeLlm llm = _FakeLlm(
      '```json\n'
      '[{"start":10,"end":70,"title":"开场","reason":"最有信息量"},'
      '{"start":100,"end":140,"title":"中段"},'
      '{"start":280,"end":999,"title":"越界"},'
      '{"start":5,"end":8,"title":"太短"}]\n'
      '```',
    );
    final HighlightSuggester suggester = HighlightSuggester(
      llm: LlmHighlightSuggester(client: llm),
    );
    final HighlightSuggestions suggestions = await suggester.suggest(
      HighlightRequest(
        result: _sample(),
        duration: const Duration(seconds: 300),
      ),
    );

    expect(suggestions.source, 'llm');
    expect(llm.calls, 1);
    expect(llm.lastPrompt, contains('视频总时长 300 秒'));
    // 10-70、100-140、280-300（越界被夹回）；5-8 太短，被丢掉。
    expect(suggestions.items, hasLength(3));
    expect(suggestions.items.first.title, '开场');
    expect(suggestions.items.first.start, const Duration(seconds: 10));
    expect(suggestions.items[1].title, '中段');
    expect(suggestions.items.last.end, const Duration(seconds: 300));
  });

  test('模型失败时回落到规则打分并说明原因', () async {
    final HighlightSuggester suggester = HighlightSuggester(
      llm: LlmHighlightSuggester(client: _ThrowingLlm()),
    );
    final HighlightSuggestions suggestions = await suggester.suggest(
      HighlightRequest(
        result: _sample(),
        duration: const Duration(seconds: 300),
      ),
    );

    expect(suggestions.source, 'heuristic');
    expect(suggestions.items, isNotEmpty);
    expect(suggestions.note, contains('模型挑片段失败'));
  });

  test('模型返回不可解析的内容时抛错，由上层回落', () async {
    final LlmHighlightSuggester llm = LlmHighlightSuggester(
      client: _FakeLlm('抱歉，我无法完成这个请求'),
    );
    await expectLater(
      llm.suggest(
        HighlightRequest(
          result: _sample(),
          duration: const Duration(seconds: 300),
        ),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('高光片段可以直接转成资料库片段', () {
    const HighlightSuggestion suggestion = HighlightSuggestion(
      start: Duration(seconds: 30),
      end: Duration(seconds: 75),
      score: 0.8,
      reason: '语速快',
      title: '开场',
    );
    final clip = suggestion.toClip();
    expect(clip.start, const Duration(seconds: 30));
    expect(clip.end, const Duration(seconds: 75));
    expect(clip.label, '开场');
  });

  test('LLM 客户端对接 Base URL：补全 /chat/completions 并带上自定义请求头', () async {
    final _CaptureClient client = _CaptureClient(
      '{"choices":[{"message":{"content":"[\\"片段一\\"]"}}]}',
    );
    final OpenAiCompatibleHighlightLlm llm = OpenAiCompatibleHighlightLlm(
      apiKey: 'sk-test',
      endpoint: 'https://relay.example/v1',
      model: 'gpt-4o-mini',
      customHeaders: const <String, String>{'X-Relay': 'on'},
      client: client,
    );

    expect(await llm.complete('片段提示词'), '["片段一"]');
    expect(client.uri, Uri.parse('https://relay.example/v1/chat/completions'));
    expect(client.headers['X-Relay'], 'on');
    final Map<String, dynamic> sent =
        jsonDecode(client.sentBody) as Map<String, dynamic>;
    expect(sent['model'], 'gpt-4o-mini');
    expect(sent.containsKey('messages'), isTrue);
    expect(sent.containsKey('instructions'), isFalse);
    final List<dynamic> messages = sent['messages'] as List<dynamic>;
    expect((messages.first as Map<String, dynamic>)['role'], 'system');
  });

  test('LLM 客户端遇 /responses 端点改发 instructions + input，并解析 output 数组', () async {
    final _CaptureClient client = _CaptureClient(
      '{"output":[{"type":"message","content":[{"type":"output_text",'
      '"text":"[{\\"start\\":1,\\"end\\":20}]"}]}]}',
    );
    final OpenAiCompatibleHighlightLlm llm = OpenAiCompatibleHighlightLlm(
      apiKey: 'sk-test',
      endpoint: 'https://relay.example/v1/responses',
      model: 'gpt-5',
      client: client,
    );

    expect(await llm.complete('片段提示词'), '[{"start":1,"end":20}]');
    expect(client.uri, Uri.parse('https://relay.example/v1/responses'));
    final Map<String, dynamic> sent =
        jsonDecode(client.sentBody) as Map<String, dynamic>;
    expect(sent.containsKey('messages'), isFalse);
    expect(sent['instructions'], contains('JSON 数组'));
    expect(sent['input'], '片段提示词');
  });

  test('模型给的时间会吸附到最近的字幕边界', () async {
    // 10.0 与 60.5 是目标段真正的边界；模型把起止各差了一秒左右。
    const List<Segment> segments = <Segment>[
      Segment(text: '开场铺垫', start: 0, end: 5),
      Segment(text: '这里是最关键的方法', start: 10.0, end: 60.5),
      Segment(text: '收尾', start: 100, end: 150),
    ];
    final _FakeLlm llm = _FakeLlm('[{"start":9.0,"end":61.2,"title":"方法"}]');
    final HighlightSuggestions suggestions = await HighlightSuggester(
      llm: LlmHighlightSuggester(client: llm),
    ).suggest(
      HighlightRequest(
        result: _result(segments, 200),
        duration: const Duration(seconds: 200),
      ),
    );

    expect(suggestions.source, 'llm');
    final HighlightSuggestion item = suggestions.items.single;
    expect(item.start, const Duration(seconds: 10));
    expect(item.end, const Duration(milliseconds: 60500));
  });

  test('超长稿子按字符预算截断并附上说明', () async {
    final List<Segment> segments = <Segment>[
      for (int i = 0; i < 400; i++)
        Segment(
          text: '第$i段${List<String>.filled(60, '内容').join()}',
          start: i * 5.0,
          end: i * 5.0 + 4.0,
        ),
    ];
    final _FakeLlm llm = _FakeLlm('[]');
    await expectLater(
      LlmHighlightSuggester(client: llm).suggest(
        HighlightRequest(
          result: _result(segments, 2000),
          duration: const Duration(seconds: 2000),
        ),
      ),
      throwsA(isA<FormatException>()),
    );
    expect(llm.calls, 1);
    expect(llm.lastPrompt, contains('第0段'));
    expect(llm.lastPrompt, contains('稿子太长'));
    expect(llm.lastPrompt, isNot(contains('第399段')));
    expect(
      llm.lastPrompt!.length,
      lessThanOrEqualTo(24000 + 600),
    );
  });
}

/// 捕获请求内容的假 http 客户端：返回指定的响应体。
class _CaptureClient extends http.BaseClient {
  _CaptureClient(this.body);

  final String body;
  Uri? uri;
  Map<String, String> headers = <String, String>{};
  String sentBody = '';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    uri = request.url;
    headers = request.headers;
    sentBody = await request.finalize().bytesToString();
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      200,
      // 与真实服务一致声明 charset，否则 http 包按 latin1 解码响应体。
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );
  }
}
