import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vsasr_app/src/translation/openai_text_completion.dart';

void main() {
  test('chat 协议：complete 解析 choices[0].message.content 而非返回整个信封', () async {
    late Uri requestedUri;
    final http.Client client = MockClient((http.Request request) async {
      requestedUri = request.url;
      return _jsonResponse(<String, Object>{
        'choices': <Object>[
          <String, Object>{
            'message': <String, String>{
              'content': '[{"source":"阿凡达","target":"Avatar"}]',
            },
          },
        ],
      });
    });
    final OpenAiCompatibleTextCompletion completion =
        OpenAiCompatibleTextCompletion(
      apiKey: 'sk-test',
      endpoint: 'https://api.example.com/v1',
      model: 'gpt-test',
      systemPrompt: '你是术语助手',
      client: client,
    );

    expect(
      await completion.complete('提示词'),
      '[{"source":"阿凡达","target":"Avatar"}]',
    );
    expect(requestedUri.path, endsWith('/chat/completions'));
  });

  test('chat 协议：content 是分段数组时拼接文本', () async {
    final http.Client client = MockClient((http.Request request) async {
      return _jsonResponse(<String, Object>{
        'choices': <Object>[
          <String, Object>{
            'message': <String, Object>{
              'content': <Object>[
                <String, String>{'type': 'text', 'text': '甲'},
                <String, String>{'type': 'text', 'text': '乙'},
              ],
            },
          },
        ],
      });
    });
    final OpenAiCompatibleTextCompletion completion =
        OpenAiCompatibleTextCompletion(
      apiKey: 'sk-test',
      endpoint: 'https://api.example.com/v1/chat/completions',
      model: 'gpt-test',
      systemPrompt: '你是术语助手',
      client: client,
    );

    expect(await completion.complete('提示词'), '甲乙');
  });

  test('chat 协议：响应缺少 choices 时给出明确错误', () async {
    final http.Client client = MockClient(
      (http.Request request) async => _jsonResponse(<String, String>{'error': 'bad'}),
    );
    final OpenAiCompatibleTextCompletion completion =
        OpenAiCompatibleTextCompletion(
      apiKey: 'sk-test',
      endpoint: 'https://api.example.com/v1',
      model: 'gpt-test',
      systemPrompt: '你是术语助手',
      client: client,
    );

    await expectLater(
      completion.complete('提示词'),
      throwsA(
        isA<StateError>().having(
          (StateError error) => error.message,
          'message',
          contains('choices'),
        ),
      ),
    );
  });

  test('responses 协议：带 instructions 请求并解析 output_text', () async {
    late Map<String, dynamic> sentBody;
    final http.Client client = MockClient((http.Request request) async {
      sentBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _jsonResponse(<String, String>{'output_text': '答案是 42'});
    });
    final OpenAiCompatibleTextCompletion completion =
        OpenAiCompatibleTextCompletion(
      apiKey: 'sk-test',
      endpoint: 'https://api.example.com/v1/responses',
      model: 'gpt-test',
      systemPrompt: '你是术语助手',
      client: client,
    );

    expect(await completion.complete('问题'), '答案是 42');
    expect(sentBody['instructions'], '你是术语助手');
    expect(sentBody['input'], '问题');
  });

  test('close 只关闭自建的 client，注入的 client 由调用方管理', () {
    final _RecordingClient recording = _RecordingClient();
    final OpenAiCompatibleTextCompletion completion =
        OpenAiCompatibleTextCompletion(
      apiKey: 'sk-test',
      endpoint: 'https://api.example.com/v1',
      model: 'gpt-test',
      systemPrompt: '你是术语助手',
      client: recording,
    );

    completion.close();

    expect(recording.closed, isFalse);
  });
}

/// MockClient 的响应不带 content-type 时按 latin1 编码，中文 body 会直接
/// 抛 Invalid argument；统一走这里补上 UTF-8 的 JSON 响应头。
http.Response _jsonResponse(Object body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

List<int> _emptyBody() => <int>[];

class _RecordingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream<List<int>>.value(_emptyBody()), 200);

  @override
  void close() {
    closed = true;
  }
}
