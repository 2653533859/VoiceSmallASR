import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

void main() {
  test('按 OpenAI-compatible 格式发送 endpoint、模型、认证和文本，并解析 JSON 数组', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["你好", "世界"]'},
          },
        ],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: ' test-key ',
      endpoint: 'https://provider.example/v1/chat/completions',
      model: 'translate-model',
      client: client,
    );

    final List<String> result = await provider.translate(
      <String>['hello', 'world'],
      from: 'en',
      to: 'zh-CN',
    );

    expect(result, <String>['你好', '世界']);
    expect(
      client.uri,
      Uri.parse('https://provider.example/v1/chat/completions'),
    );
    expect(client.headers['Authorization'], 'Bearer test-key');
    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    expect(body['model'], 'translate-model');
    expect(body['temperature'], 0);
    final List<dynamic> messages = body['messages'] as List<dynamic>;
    final Map<String, dynamic> request =
        jsonDecode(messages[1]['content'] as String) as Map<String, dynamic>;
    expect(request, <String, dynamic>{
      'source_language': 'en',
      'target_language': 'zh-CN',
      'texts': <String>['hello', 'world'],
    });
  });

  test('返回条数与请求不一致时抛出条数不一致错误', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["只回一条"]'},
          },
        ],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1/chat/completions',
      model: 'translate-model',
      client: client,
    );

    await expectLater(
      provider.translate(<String>['a', 'b', 'c'], to: 'zh'),
      throwsA(
        isA<TranslationAlignmentException>()
            .having(
              (TranslationAlignmentException error) => error.actual,
              'actual',
              1,
            )
            .having(
              (TranslationAlignmentException error) => error.expected,
              'expected',
              3,
            )
            .having(
              (TranslationAlignmentException error) => error.message,
              'message',
              '翻译 API 返回 1 条结果，需要 3 条，无法安全对应字幕',
            ),
      ),
    );
  });

  test('译文条目不是文本时直接失败，不按条数错误拆批重发', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '[1, "乙"]'},
          },
        ],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1/chat/completions',
      model: 'translate-model',
      client: client,
    );

    await expectLater(
      provider.translate(<String>['甲', '乙'], to: 'zh'),
      throwsA(
        allOf(
          isA<TranslationException>().having(
            (TranslationException error) => error.message,
            'message',
            contains('不是文本'),
          ),
          isNot(isA<TranslationAlignmentException>()),
        ),
      ),
    );
  });

  test('从 OpenAI-compatible models 接口获取并去重模型名称', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'data': <Object>[
          <String, Object>{'id': 'model-b'},
          <String, Object>{'name': ' model-a '},
          <String, Object>{'model': 'model-b'},
          <String, Object>{'id': ''},
          42,
        ],
      }),
    );

    final List<String> models = await fetchTranslationModels(
      apiKey: ' test-key ',
      endpoint: 'https://provider.example/api/v1/chat/completions',
      client: client,
    );

    expect(models, <String>['model-b', 'model-a']);
    expect(client.uri, Uri.parse('https://provider.example/api/v1/models'));
    expect(client.headers['Authorization'], 'Bearer test-key');
  });

  test('兼容直接返回 models 字符串数组的第三方服务', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'models': <String>['translate-a', 'translate-b'],
      }),
    );

    expect(
      await fetchTranslationModels(
        apiKey: 'key',
        endpoint: 'https://provider.example/v1/chat/completions',
        client: client,
      ),
      <String>['translate-a', 'translate-b'],
    );
  });

  test('兼容 translations 响应和单条普通文本响应', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'translations': <String>['你好'],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );

    expect(await provider.translate(<String>['hello'], to: 'zh'), <String>[
      '你好',
    ]);

    client.response = _jsonResponse(<String, Object>{
      'choices': <Map<String, Object>>[
        <String, Object>{
          'message': <String, String>{'content': '你好'},
        },
      ],
    });
    expect(await provider.translate(<String>['hello'], to: 'zh'), <String>[
      '你好',
    ]);
  });

  test('术语表会注入系统提示，并校验每行格式和重复原词', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'translations': <String>['你好'],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      glossary: '# 注释\nASR = 自动语音识别\nVoiceSmall=语音小助手',
      client: client,
    );

    await provider.translate(<String>['ASR'], to: 'zh-CN');

    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    final List<dynamic> messages = body['messages'] as List<dynamic>;
    final String systemPrompt = messages[0]['content'] as String;
    expect(systemPrompt, contains('ASR'));
    expect(systemPrompt, contains('自动语音识别'));
    expect(systemPrompt, contains('VoiceSmall'));

    expect(() => parseTranslationGlossary('a=b\na=c'), throwsArgumentError);
    expect(parseTranslationGlossary(' # comment\n a = b '), <String, String>{
      'a': 'b',
    });
    expect(() => parseTranslationGlossary('invalid-line'), throwsArgumentError);
  });

  test('自定义系统提示词只换风格描述，JSON 数组输出契约始终附加', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'translations': <String>['你好'],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      customPrompt: '  你是一位精通口语的字幕译者。  ',
      client: client,
    );

    await provider.translate(<String>['hello'], to: 'zh-CN');

    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    final List<dynamic> messages = body['messages'] as List<dynamic>;
    final String systemPrompt = messages[0]['content'] as String;
    expect(systemPrompt, startsWith('你是一位精通口语的字幕译者。'));
    expect(systemPrompt, contains('只返回 JSON 字符串数组'));
    expect(systemPrompt, contains('"context_before"'));
    expect(systemPrompt, isNot(contains('高水准影视字幕翻译引擎')));
  });

  test('翻译服务预设可以序列化并且不包含 API Key', () {
    const TranslationProviderPreset preset = TranslationProviderPreset(
      id: 'work',
      name: '工作服务',
      settings: TranslationApiSettings(
        endpoint: 'https://provider.example/v1/chat/completions',
        model: 'translate-model',
        targetLanguage: 'ja',
        glossary: 'ASR=自動音声認識',
      ),
    );

    final TranslationProviderPreset restored =
        TranslationProviderPreset.fromJson(preset.toJson());

    expect(restored.id, preset.id);
    expect(restored.name, preset.name);
    expect(restored.settings.endpoint, preset.settings.endpoint);
    expect(restored.settings.model, preset.settings.model);
    expect(restored.settings.targetLanguage, preset.settings.targetLanguage);
    expect(restored.settings.glossary, preset.settings.glossary);
    expect(jsonEncode(preset.toJson()), isNot(contains('api-key')));
  });

  test('损坏的翻译服务预设不会接受空的服务参数', () {
    expect(
      () => TranslationProviderPreset.fromJson(<String, Object>{
        'id': 'broken',
        'name': '损坏预设',
        'settings': <String, String>{
          'endpoint': '',
          'model': 'model',
          'targetLanguage': 'zh-CN',
          'glossary': '',
        },
      }),
      throwsFormatException,
    );
  });

  test('HTTP 错误不泄露 API Key，响应数量不一致时拒绝映射', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'error': <String, String>{'message': 'quota exceeded'},
      }, statusCode: 429),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'secret-key',
      client: client,
    );

    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(
        isA<TranslationException>()
            .having(
              (TranslationException error) => error.statusCode,
              'statusCode',
              429,
            )
            .having(
              (TranslationException error) => error.toString(),
              'string',
              isNot(contains('secret-key')),
            ),
      ),
    );

    client.response = _jsonResponse(<String, Object>{
      'translations': <String>['一', '二'],
    });
    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(isA<TranslationException>()),
    );
  });

  test('测试连接使用最小文本请求并复用正常响应校验', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'translations': <String>['连接测试完成'],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );

    await provider.testConnection(targetLanguage: 'ja');

    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    final List<dynamic> messages = body['messages'] as List<dynamic>;
    final Map<String, dynamic> request =
        jsonDecode(messages[1]['content'] as String) as Map<String, dynamic>;
    expect(request['target_language'], 'ja');
    expect(request['texts'], <String>['连接测试']);
  });

  test('构造时校验 API Key、地址、模型和超时', () {
    expect(() => ApiTranslationProvider(apiKey: ' '), throwsArgumentError);
    expect(
      () => ApiTranslationProvider(
        apiKey: 'key',
        endpoint: 'ftp://provider.example/api',
      ),
      throwsArgumentError,
    );
    expect(
      () => ApiTranslationProvider(apiKey: 'key', model: ' '),
      throwsArgumentError,
    );
    expect(
      () => ApiTranslationProvider(apiKey: 'key', timeout: Duration.zero),
      throwsArgumentError,
    );
  });

  test('429 响应里的 Retry-After 会被带到异常上', () async {
    final _FakeClient client = _FakeClient(
      http.Response(
        jsonEncode(<String, Object>{
          'error': <String, String>{'message': 'rate limited'},
        }),
        429,
        headers: <String, String>{
          'content-type': 'application/json',
          'retry-after': '7',
        },
      ),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );

    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(
        isA<TranslationException>().having(
          (TranslationException error) => error.retryAfter,
          'retryAfter',
          const Duration(seconds: 7),
        ),
      ),
    );
  });

  test('Retry-After 是 HTTP 日期时也能解析，非法值忽略', () async {
    final DateTime until = DateTime.now().toUtc().add(
      const Duration(seconds: 30),
    );
    final _FakeClient client = _FakeClient(
      http.Response(
        jsonEncode(<String, Object>{
          'error': <String, String>{'message': 'rate limited'},
        }),
        429,
        headers: <String, String>{'retry-after': until.toIso8601String()},
      ),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );
    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(
        isA<TranslationException>().having(
          (TranslationException error) => error.retryAfter,
          'retryAfter',
          isNotNull,
        ),
      ),
    );

    client.response = http.Response(
      jsonEncode(<String, Object>{
        'error': <String, String>{'message': 'rate limited'},
      }),
      429,
      headers: <String, String>{'retry-after': 'not-a-date'},
    );
    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(
        isA<TranslationException>().having(
          (TranslationException error) => error.retryAfter,
          'retryAfter',
          isNull,
        ),
      ),
    );
  });

  test('限流槽按 endpoint 区分', () {
    final ApiTranslationProvider a = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://api.deepseek.com/v1/chat/completions',
    );
    final ApiTranslationProvider b = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://api.openai.com/v1/chat/completions',
    );
    expect(a.limiterKey, 'api.deepseek.com/v1/chat/completions');
    expect(a.limiterKey, isNot(b.limiterKey));
  });

  test('自定义请求头随每个请求发送，同名覆盖默认认证头', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["你好"]'},
          },
        ],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      customHeaders: 'Authorization: Bearer gateway-token\nX-Trace: abc',
      client: client,
    );

    await provider.translate(<String>['hello'], to: 'zh-CN');
    expect(client.headers['Authorization'], 'Bearer gateway-token');
    expect(client.headers['X-Trace'], 'abc');
    expect(client.headers['Content-Type'], 'application/json');

    // 获取模型列表同样带上自定义头（同名覆盖认证头）。
    client.response = _jsonResponse(<String, Object>{
      'data': <Object>[<String, Object>{'id': 'model-a'}],
    });
    await fetchTranslationModels(
      apiKey: 'key',
      customHeaders: 'Authorization: Bearer gateway-token',
      client: client,
    );
    expect(client.headers['Authorization'], 'Bearer gateway-token');
  });

  test('自定义请求头格式非法时给出明确错误', () {
    // 缺冒号。
    expect(
      () => parseTranslationCustomHeaders('Authorization Bearer x'),
      throwsArgumentError,
    );
    // 空值。
    expect(
      () => parseTranslationCustomHeaders('X-Trace:'),
      throwsArgumentError,
    );
    // 大小写不敏感的重复名。
    expect(
      () => parseTranslationCustomHeaders('X-Trace: a\nx-trace: b'),
      throwsArgumentError,
    );
    // 注释行和空行被忽略，合法值正常解析。
    final Map<String, String> parsed = parseTranslationCustomHeaders(
      '# 说明\n\nX-Trace: abc',
    );
    expect(parsed, <String, String>{'X-Trace': 'abc'});
  });

  test('思考强度：关闭时不发送，其余档位写入 reasoning_effort', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["你好"]'},
          },
        ],
      }),
    );

    final ApiTranslationProvider off = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );
    await off.translate(<String>['hello'], to: 'zh-CN');
    Map<String, dynamic> body = jsonDecode(client.body) as Map<String, dynamic>;
    expect(body.containsKey('reasoning_effort'), isFalse);

    final ApiTranslationProvider low = ApiTranslationProvider(
      apiKey: 'key',
      reasoningEffort: TranslationReasoningEffort.low,
      client: client,
    );
    await low.translate(<String>['hello'], to: 'zh-CN');
    body = jsonDecode(client.body) as Map<String, dynamic>;
    expect(body['reasoning_effort'], 'low');
  });

  test('提示词模板：%@ 替换为目标语言，返回格式说明始终由本端附加', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["你好"]'},
          },
        ],
      }),
    );

    // 有占位符：替换，不追加目标语言尾巴。
    final ApiTranslationProvider templated = ApiTranslationProvider(
      apiKey: 'key',
      promptTemplate: '你是口语化字幕译者，目标语言是%@。人名保留英文。',
      client: client,
    );
    await templated.translate(<String>['hello'], to: 'zh-CN');
    Map<String, dynamic> body = jsonDecode(client.body) as Map<String, dynamic>;
    final Map<String, dynamic> system =
        (body['messages'] as List<dynamic>).first as Map<String, dynamic>;
    final String content = system['content'] as String;
    expect(content, contains('目标语言是zh-CN。人名保留英文。'));
    expect(content, isNot(contains('%@')));
    expect(content, contains('只返回 JSON 字符串数组'));

    // 没写占位符：把目标语言附在末尾，保证指令完整。
    final ApiTranslationProvider bare = ApiTranslationProvider(
      apiKey: 'key',
      promptTemplate: '口语化，简洁。',
      client: client,
    );
    await bare.translate(<String>['hello'], to: 'ja');
    body = jsonDecode(client.body) as Map<String, dynamic>;
    final String bareContent =
        ((body['messages'] as List<dynamic>).first
            as Map<String, dynamic>)['content'] as String;
    expect(bareContent, contains('口语化，简洁。目标语言：ja。'));

    // 空模板走内置默认提示词。
    final ApiTranslationProvider defaulted = ApiTranslationProvider(
      apiKey: 'key',
      client: client,
    );
    await defaulted.translate(<String>['hello'], to: 'zh-CN');
    body = jsonDecode(client.body) as Map<String, dynamic>;
    final String defaultContent =
        ((body['messages'] as List<dynamic>).first
            as Map<String, dynamic>)['content'] as String;
    expect(defaultContent, contains('字幕翻译引擎'));
    expect(defaultContent, isNot(contains('口语化')));
  });

  test('提示词或思考强度变化会使缓存命名空间失效，并发数被收拢', () {
    final ApiTranslationProvider base = ApiTranslationProvider(
      apiKey: 'key',
      model: 'm',
    );
    final ApiTranslationProvider otherPrompt = ApiTranslationProvider(
      apiKey: 'key',
      model: 'm',
      promptTemplate: '口语化',
    );
    final ApiTranslationProvider otherEffort = ApiTranslationProvider(
      apiKey: 'key',
      model: 'm',
      reasoningEffort: TranslationReasoningEffort.high,
    );
    expect(base.cacheNamespace, isNot(otherPrompt.cacheNamespace));
    expect(base.cacheNamespace, isNot(otherEffort.cacheNamespace));

    // 并发数收拢到 1–8。
    expect(
      ApiTranslationProvider(apiKey: 'key', maxConcurrency: 0).maxConcurrency,
      1,
    );
    expect(
      ApiTranslationProvider(apiKey: 'key', maxConcurrency: 99).maxConcurrency,
      8,
    );
    expect(clampTranslationConcurrency('5'), 5);
    expect(clampTranslationConcurrency(null), kDefaultTranslationConcurrency);
  });

  test('翻译服务预设携带三项 AI 服务细节且不落请求头', () {
    const TranslationProviderPreset preset = TranslationProviderPreset(
      id: 'work',
      name: '工作服务',
      settings: TranslationApiSettings(
        endpoint: 'https://provider.example/v1/chat/completions',
        model: 'translate-model',
        targetLanguage: 'ja',
        glossary: 'ASR=自動音声認識',
        reasoningEffort: TranslationReasoningEffort.medium,
        maxConcurrency: 6,
        customHeaders: 'X-Org: team',
        promptTemplate: '术语风格正式，%@',
      ),
    );

    final TranslationProviderPreset restored =
        TranslationProviderPreset.fromJson(preset.toJson());

    expect(restored.settings.reasoningEffort, TranslationReasoningEffort.medium);
    expect(restored.settings.maxConcurrency, 6);
    // 请求头属于凭据，只进安全存储，不随预设序列化。
    expect(restored.settings.customHeaders, isEmpty);
    expect(restored.settings.promptTemplate, '术语风格正式，%@');

    // 旧预设没有这些项：默认关闭/3/空。
    final TranslationProviderPreset legacy =
        TranslationProviderPreset.fromJson(<String, Object>{
          'id': 'legacy',
          'name': '旧预设',
          'settings': <String, String>{
            'endpoint': 'https://provider.example/v1/chat/completions',
            'model': 'm',
            'targetLanguage': 'zh-CN',
            'glossary': '',
          },
        });
    expect(legacy.settings.reasoningEffort, TranslationReasoningEffort.off);
    expect(legacy.settings.maxConcurrency, kDefaultTranslationConcurrency);
    expect(legacy.settings.customHeaders, isEmpty);
    expect(legacy.settings.promptTemplate, isEmpty);

    // 旧预设里遗留的自定义请求头字段直接忽略，不再解析也不再写出。
    final TranslationProviderPreset legacyHeaders =
        TranslationProviderPreset.fromJson(<String, Object>{
          'id': 'legacy-headers',
          'name': '旧头',
          'settings': <String, Object>{
            'endpoint': 'https://provider.example/v1/chat/completions',
            'model': 'm',
            'targetLanguage': 'zh-CN',
            'glossary': '',
            'customHeaders': 'X-Org: team',
          },
        });
    expect(legacyHeaders.settings.customHeaders, isEmpty);
  });

  test('Base URL 自动补 /chat/completions，尾斜杠与裸域名都处理', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'choices': <Map<String, Object>>[
          <String, Object>{
            'message': <String, String>{'content': '["你好"]'},
          },
        ],
      }),
    );

    final ApiTranslationProvider trailing = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1/',
      client: client,
    );
    await trailing.translate(<String>['hello'], to: 'zh-CN');
    expect(
      client.uri,
      Uri.parse('https://provider.example/v1/chat/completions'),
    );

    final ApiTranslationProvider bare = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example',
      client: client,
    );
    await bare.translate(<String>['hello'], to: 'zh-CN');
    expect(
      client.uri,
      Uri.parse('https://provider.example/v1/chat/completions'),
    );

    // 完整路径原样使用，不加多余前缀。
    final ApiTranslationProvider full = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/api/paas/v4/chat/completions',
      client: client,
    );
    await full.translate(<String>['hello'], to: 'zh-CN');
    expect(
      client.uri,
      Uri.parse('https://provider.example/api/paas/v4/chat/completions'),
    );
  });

  test('测试连接与真实翻译使用同一套端点归一化', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'translations': <String>['连接测试完成'],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1',
      client: client,
    );
    await provider.testConnection(targetLanguage: 'ja');
    expect(
      client.uri,
      Uri.parse('https://provider.example/v1/chat/completions'),
    );
    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    expect(body.containsKey('messages'), isTrue);
  });

  test('/responses 端点走 Responses 协议：instructions + input，解析 output 数组', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'output': <Object>[
          <String, Object>{
            'type': 'message',
            'content': <Object>[
              <String, Object>{
                'type': 'output_text',
                'text': '["你好", "世界"]',
              },
            ],
          },
        ],
      }),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1/responses/',
      model: 'gpt-5',
      client: client,
    );

    final List<String> result = await provider.translate(
      <String>['hello', 'world'],
      from: 'en',
      to: 'zh-CN',
    );

    expect(result, <String>['你好', '世界']);
    // 尾斜杠被去掉，路径原样使用。
    expect(client.uri, Uri.parse('https://provider.example/v1/responses'));
    final Map<String, dynamic> body =
        jsonDecode(client.body) as Map<String, dynamic>;
    expect(body.containsKey('messages'), isFalse);
    expect(body['model'], 'gpt-5');
    expect(body['temperature'], 0);
    expect(body['instructions'], contains('只返回 JSON 字符串数组'));
    final Map<String, dynamic> request =
        jsonDecode(body['input'] as String) as Map<String, dynamic>;
    expect(request['source_language'], 'en');
    expect(request['target_language'], 'zh-CN');
    expect(request['texts'], <String>['hello', 'world']);
  });

  test('Responses 协议兼容 output_text 便捷字段，坏响应给出明确报错', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{'output_text': '["你好"]'}),
    );
    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'key',
      endpoint: 'https://provider.example/v1/responses',
      client: client,
    );
    expect(
      await provider.translate(<String>['hello'], to: 'zh'),
      <String>['你好'],
    );

    client.response = _jsonResponse(<String, Object>{
      'output': <Object>[
        <String, Object>{'type': 'message'},
      ],
    });
    await expectLater(
      provider.translate(<String>['hello'], to: 'zh'),
      throwsA(isA<TranslationException>()),
    );
  });

  test('模型列表地址识别 /responses 端点', () async {
    final _FakeClient client = _FakeClient(
      _jsonResponse(<String, Object>{
        'data': <Object>[<String, Object>{'id': 'model-a'}],
      }),
    );
    expect(
      await fetchTranslationModels(
        apiKey: 'key',
        endpoint: 'https://provider.example/v1/responses',
        client: client,
      ),
      <String>['model-a'],
    );
    expect(client.uri, Uri.parse('https://provider.example/v1/models'));
  });
}

class _FakeClient extends http.BaseClient {
  _FakeClient(this.response);

  http.Response response;
  Uri? uri;
  Map<String, String> headers = <String, String>{};
  String body = '';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    uri = request.url;
    headers = request.headers;
    body = await request.finalize().bytesToString();
    return http.StreamedResponse(
      Stream<List<int>>.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
      request: request,
    );
  }
}

http.Response _jsonResponse(Object body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: <String, String>{'content-type': 'application/json'},
    );
