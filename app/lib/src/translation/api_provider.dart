/// OpenAI-compatible Chat Completions 翻译 provider。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/translation/openai_endpoint.dart';
import 'package:vsasr_app/src/translation/provider_request_limiter.dart';
import 'package:vsasr_app/src/translation/translation_cache.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

/// 常见 OpenAI-compatible 服务的默认地址；第三方服务可在设置中覆盖。
const String kDefaultTranslationApiEndpoint =
    'https://api.openai.com/v1/chat/completions';

const String kDefaultTranslationApiModel = 'gpt-4o-mini';
const String kDefaultTranslationTargetLanguage = 'zh-CN';

/// 设置页提供的目标语言。provider 本身仍接受任意非空语言标识，方便第三方扩展。
const Map<String, String> kTranslationLanguageLabels = <String, String>{
  'zh-CN': '中文（简体）',
  'en': '英文',
  'ja': '日文',
  'ko': '韩文',
  'yue': '粤语',
};

const List<String> kTranslationLanguages = <String>[
  'zh-CN',
  'en',
  'ja',
  'ko',
  'yue',
];

/// 「思考强度」（Reasoning Effort）。对应 OpenAI-compatible 请求里的
/// `reasoning_effort` 字段；「关闭」时不发送该字段。
///
/// 翻译通常不需要深度思考，默认关闭——更快也更省钱。
enum TranslationReasoningEffort {
  off,
  low,
  medium,
  high;

  String get label => switch (this) {
    TranslationReasoningEffort.off => '关闭',
    TranslationReasoningEffort.low => '低',
    TranslationReasoningEffort.medium => '中',
    TranslationReasoningEffort.high => '高',
  };

  /// 偏好里存的是枚举名；读不到或拼写错误回退到关闭。
  static TranslationReasoningEffort fromName(String? name) =>
      TranslationReasoningEffort.values.firstWhere(
        (TranslationReasoningEffort value) => value.name == name,
        orElse: () => TranslationReasoningEffort.off,
      );
}

/// 「最高并发数」的取值范围。超出按边界收拢，不让设置页直接报错。
const int kMinTranslationConcurrency = 1;
const int kMaxTranslationConcurrency = 8;
const int kDefaultTranslationConcurrency = 3;

/// 把任意来源的并发数收拢到 1–8；解析不出就用默认值。
int clampTranslationConcurrency(Object? value) {
  final int parsed = value is int
      ? value
      : value is String
      ? int.tryParse(value.trim()) ?? kDefaultTranslationConcurrency
      : kDefaultTranslationConcurrency;
  if (parsed < kMinTranslationConcurrency) return kMinTranslationConcurrency;
  if (parsed > kMaxTranslationConcurrency) return kMaxTranslationConcurrency;
  return parsed;
}

/// 用户可配置的第三方翻译 API 参数。
class TranslationApiSettings {
  const TranslationApiSettings({
    this.endpoint = kDefaultTranslationApiEndpoint,
    this.model = kDefaultTranslationApiModel,
    this.targetLanguage = kDefaultTranslationTargetLanguage,
    this.glossary = '',
    this.contextWindowSize = 15,
    this.customPrompt = '',
    this.reasoningEffort = TranslationReasoningEffort.off,
    this.maxConcurrency = kDefaultTranslationConcurrency,
    this.customHeaders = '',
    this.promptTemplate = '',
  });

  final String endpoint;
  final String model;
  final String targetLanguage;

  /// 每行一个 `原词=译词`，空行和 `#` 开头的行会被忽略。
  final int contextWindowSize;
  final String customPrompt;

  /// 请求是否带 `reasoning_effort` 以及带哪一档。
  final TranslationReasoningEffort reasoningEffort;

  /// 同一服务商共享的并发上限（1–8），接到进程级限流器上。
  final int maxConcurrency;

  /// 每行一条 `名称: 值` 的自定义请求头原文；同名覆盖默认认证头。
  final String customHeaders;

  /// 提示词模板，`%@` 代表目标语言；留空表示使用内置默认提示词。
  final String promptTemplate;

  final String glossary;
}

/// 可复用的第三方翻译服务预设；API Key 永远不属于预设内容。
class TranslationProviderPreset {
  const TranslationProviderPreset({
    required this.id,
    required this.name,
    required this.settings,
  });

  factory TranslationProviderPreset.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('翻译服务预设格式无效');
    }
    final Object? id = value['id'];
    final Object? name = value['name'];
    final Object? rawSettings = value['settings'];
    if (id is! String ||
        id.trim().isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        rawSettings is! Map) {
      throw const FormatException('翻译服务预设缺少必要字段');
    }
    final Object? endpoint = rawSettings['endpoint'];
    final Object? model = rawSettings['model'];
    final Object? targetLanguage = rawSettings['targetLanguage'];
    final Object? glossary = rawSettings['glossary'];
    if (endpoint is! String ||
        model is! String ||
        targetLanguage is! String ||
        glossary is! String ||
        endpoint.trim().isEmpty ||
        model.trim().isEmpty ||
        targetLanguage.trim().isEmpty) {
      throw const FormatException('翻译服务预设参数格式无效');
    }
    parseTranslationGlossary(glossary);
    // 旧预设没有这三项，按默认值补齐；自定义请求头属于凭据，只进安全存储，
    // 不随预设序列化，旧数据里遗留的 customHeaders 字段直接忽略。
    return TranslationProviderPreset(
      id: id.trim(),
      name: name.trim(),
      settings: TranslationApiSettings(
        endpoint: endpoint,
        model: model,
        targetLanguage: targetLanguage,
        glossary: glossary,
        reasoningEffort: TranslationReasoningEffort.fromName(
          rawSettings['reasoningEffort'] is String
              ? rawSettings['reasoningEffort'] as String
              : null,
        ),
        maxConcurrency: clampTranslationConcurrency(
          rawSettings['maxConcurrency'],
        ),
        promptTemplate: rawSettings['promptTemplate'] is String
            ? rawSettings['promptTemplate'] as String
            : '',
      ),
    );
  }

  final String id;
  final String name;
  final TranslationApiSettings settings;

  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'name': name,
    'settings': <String, Object>{
      'endpoint': settings.endpoint,
      'model': settings.model,
      'targetLanguage': settings.targetLanguage,
      'glossary': settings.glossary,
      'reasoningEffort': settings.reasoningEffort.name,
      'maxConcurrency': settings.maxConcurrency,
      'promptTemplate': settings.promptTemplate,
    },
  };
}

/// 使用 OpenAI-compatible Chat Completions 协议的翻译服务。
///
/// 请求使用 `messages`，要求模型只返回与输入等长的 JSON 字符串数组，
/// 因此兼容大多数提供 OpenAI API 格式的第三方服务。API Key 只存在于
/// provider 实例中，持久化由设置层的安全存储负责。
class ApiTranslationProvider
    implements
        ClosableTranslationProvider,
        FullContextTranslationProvider,
        TranslationLimitScope,
        TranslationConcurrencyScope,
        TranslationCacheScope {
  /// 从设置页的完整配置构造 provider；各调用点（主页/播放页/播放列表）共用，
  /// 避免每处都手动搬一遍字段、新增设置项时漏掉某一处。
  factory ApiTranslationProvider.fromSettings({
    required String apiKey,
    required TranslationApiSettings settings,
    http.Client? client,
    Duration timeout = const Duration(seconds: 30),
  }) => ApiTranslationProvider(
    apiKey: apiKey,
    endpoint: settings.endpoint,
    model: settings.model,
    glossary: settings.glossary,
    customPrompt: settings.customPrompt,
    reasoningEffort: settings.reasoningEffort,
    maxConcurrency: settings.maxConcurrency,
    customHeaders: settings.customHeaders,
    promptTemplate: settings.promptTemplate,
    client: client,
    timeout: timeout,
  );

  ApiTranslationProvider({
    required String apiKey,
    String endpoint = kDefaultTranslationApiEndpoint,
    String model = kDefaultTranslationApiModel,
    String glossary = '',
    this.customPrompt = '',
    this.reasoningEffort = TranslationReasoningEffort.off,
    int maxConcurrency = kDefaultTranslationConcurrency,
    String customHeaders = '',
    String promptTemplate = '',
    http.Client? client,
    Duration timeout = const Duration(seconds: 30),
  }) : _apiKey = _requireApiKey(apiKey),
       _endpoint = resolveOpenAiEndpoint(endpoint),
       _model = _requireModel(model),
       _glossary = parseTranslationGlossary(glossary),
       _maxConcurrency = clampTranslationConcurrency(maxConcurrency),
       _customHeaders = parseTranslationCustomHeaders(customHeaders),
       _promptTemplate = promptTemplate.trim(),
       _timeout = _requireTimeout(timeout),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  final String _apiKey;
  final ResolvedOpenAiEndpoint _endpoint;
  final String _model;
  final Map<String, String> _glossary;
  final http.Client _client;
  final bool _ownsClient;
  final String customPrompt;
  final Duration _timeout;

  /// 请求是否带 `reasoning_effort` 以及带哪一档。
  final TranslationReasoningEffort reasoningEffort;
  final int _maxConcurrency;
  final Map<String, String> _customHeaders;
  final String _promptTemplate;

  /// 同一个 endpoint 的请求共用一个限流槽：不同服务商的额度互相独立。
  @override
  String get limiterKey => '${_endpoint.uri.host}${_endpoint.uri.path}';

  /// 该服务商建议的并发上限；限流器用它替代全局默认值。
  @override
  int get maxConcurrency => _maxConcurrency;

  /// 缓存命名空间带上模型、术语表、提示词与思考强度指纹：
  /// 任何会影响译文结果的输入变了，旧译文自然失效。
  @override
  late final String cacheNamespace = _buildCacheNamespace();

  String _buildCacheNamespace() {
    final String glossaryPrint = sha256
        .convert(utf8.encode(jsonEncode(_glossary)))
        .toString();
    final String promptPrint = sha256
        .convert(utf8.encode('${customPrompt.trim()}\u0000$_promptTemplate'))
        .toString();
    return '$_model|$glossaryPrint|${reasoningEffort.name}|$promptPrint';
  }

  /// 每个请求都带的请求头；自定义头同名时覆盖默认认证头。
  Map<String, String> _headers() => <String, String>{
    'Authorization': 'Bearer $_apiKey',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    ..._customHeaders,
  };

  /// 发送一条最小请求，验证 endpoint、模型和 API Key 是否可用。
  ///
  /// 不返回或记录测试文本，调用方只需根据是否抛错展示连接结果。
  Future<void> testConnection({
    String targetLanguage = kDefaultTranslationTargetLanguage,
  }) async {
    await translate(<String>['连接测试'], to: targetLanguage);
  }

  @override
  Future<List<String>> translate(
    List<String> texts, {
    String? from,
    required String to,
  }) {
    return translateWithContext(texts, from: from, to: to);
  }

  @override
  Future<List<String>> translateWithContext(
    List<String> texts, {
    String? from,
    required String to,
    List<String> contextBefore = const <String>[],
    List<String> contextAfter = const <String>[],
  }) async {
    if (texts.isEmpty) return const <String>[];
    final String target = to.trim();
    if (target.isEmpty) {
      throw ArgumentError.value(to, 'to', '目标语言不能为空');
    }
    if (texts.any((String text) => text.trim().isEmpty)) {
      throw ArgumentError.value(texts, 'texts', '不能包含空文本');
    }

    final Map<String, Object> payload = _payload(
      texts,
      from,
      target,
      contextBefore: contextBefore,
      contextAfter: contextAfter,
    );
    final http.Response response = await _client
        .post(_endpoint.uri, headers: _headers(), body: jsonEncode(payload))
        .timeout(_timeout);

    final Object? decoded = _decodeJson(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TranslationException(
        _errorMessage(decoded) ?? '翻译 API 请求失败（HTTP ${response.statusCode}）',
        statusCode: response.statusCode,
        retryAfter: _parseRetryAfter(response.headers['retry-after']),
      );
    }
    return _parseTranslations(
      decoded,
      expected: texts.length,
      responses: _endpoint.responses,
    );
  }
  @override
  void close() {
    if (_ownsClient) _client.close();
  }

  /// 默认系统提示词：只描述译者角色与质量要求，输入输出格式由 [_kIoContract] 约定。
  static const String _kDefaultSystemPrompt =
      '你是高水准影视字幕翻译引擎。将输入对象中 "texts" 数组里的每一句逐条翻译成目标语言，'
      '保持原意、语气、人称代词和顺序。';

  /// 输入输出契约。无论是否自定义提示词都会附加：解析端只认 JSON 字符串数组，
  /// 设置页里的提示词只描述译文风格，若让它整段替换系统提示，批量翻译会整批解析失败。
  static const String _kIoContract =
      '输入是一个 JSON 对象，"texts" 数组是待翻译的句子；'
      '如果提供了 "context_before"（前文参考）或 "context_after"（后文参考），'
      '仅供理解剧情语境与消除代词歧义，严禁翻译它们！'
      '只返回 JSON 字符串数组，数组长度必须与 "texts" 严格相同，不要添加解释、Markdown 或代码围栏。';

  Map<String, Object> _payload(
    List<String> texts,
    String? from,
    String target, {
    List<String> contextBefore = const <String>[],
    List<String> contextAfter = const <String>[],
  }) {
    final String source = (from ?? '').trim();
    final String trimmedPrompt = customPrompt.trim();
    final String glossaryInstruction = _glossary.isEmpty
        ? ''
        : '必须优先使用以下术语表中的译法：${jsonEncode(_glossary)}。术语表中未出现的词按上下文翻译。';
    // 返回格式说明始终由本端 [_kIoContract] 自动附加，提示词只负责翻译风格部分。
    final String styleInstruction = trimmedPrompt.isNotEmpty
        ? trimmedPrompt
        : _promptTemplate.isEmpty
        ? _kDefaultSystemPrompt
        // `%@` 代表目标语言；没写占位符就把目标语言附在末尾，保证指令完整。
        : _promptTemplate.contains('%@')
        ? _promptTemplate.replaceAll('%@', target)
        : '$_promptTemplate目标语言：$target。';
    final String systemContent = <String>[
      styleInstruction,
      _kIoContract,
      if (glossaryInstruction.isNotEmpty) glossaryInstruction,
    ].join('\n');
    final String userContent = jsonEncode(<String, Object>{
      'source_language': source.isEmpty || source == 'auto' ? 'auto' : source,
      'target_language': target,
      if (contextBefore.isNotEmpty) 'context_before': contextBefore,
      'texts': texts,
      if (contextAfter.isNotEmpty) 'context_after': contextAfter,
    });
    final Map<String, Object> payload;
    if (_endpoint.responses) {
      // Responses 协议：系统提示走 instructions，用户内容走 input；
      // 输出在 output[].content[] 里，取文本由 [_responseContentText] 负责。
      payload = <String, Object>{
        'model': _model,
        'temperature': 0,
        'instructions': systemContent,
        'input': userContent,
      };
    } else {
      payload = <String, Object>{
        'model': _model,
        'temperature': 0,
        'messages': <Map<String, String>>[
          <String, String>{'role': 'system', 'content': systemContent},
          <String, String>{'role': 'user', 'content': userContent},
        ],
      };
    }
    if (reasoningEffort != TranslationReasoningEffort.off) {
      payload['reasoning_effort'] = reasoningEffort.name;
    }
    return payload;
  }
}

/// 从 OpenAI-compatible 服务的 Chat Completions 地址获取可用模型。
///
/// 例如 `/v1/chat/completions` 会请求同一服务的 `/v1/models`。
/// 部分第三方服务返回 `data`，也有服务返回 `models`，两种格式都兼容。
Future<List<String>> fetchTranslationModels({
  required String apiKey,
  String endpoint = kDefaultTranslationApiEndpoint,
  String customHeaders = '',
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final String key = _requireApiKey(apiKey);
  final Map<String, String> extraHeaders = parseTranslationCustomHeaders(
    customHeaders,
  );
  final Uri modelsEndpoint = _buildModelsEndpoint(
    resolveOpenAiEndpoint(endpoint).uri,
  );
  final Duration requestTimeout = _requireTimeout(timeout);
  final http.Client requestClient = client ?? http.Client();
  final bool ownsClient = client == null;
  try {
    final http.Response response = await requestClient
        .get(
          modelsEndpoint,
          headers: <String, String>{
            'Authorization': 'Bearer $key',
            'Accept': 'application/json',
            ...extraHeaders,
          },
        )
        .timeout(requestTimeout);
    final Object? decoded = _decodeJson(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TranslationException(
        _errorMessage(decoded) ?? '模型列表请求失败（HTTP ${response.statusCode}）',
        statusCode: response.statusCode,
      );
    }
    return _parseModelIds(decoded);
  } finally {
    if (ownsClient) requestClient.close();
  }
}

/// 解析并校验设置页填写的术语表。
Map<String, String> parseTranslationGlossary(String raw) {
  final Map<String, String> terms = <String, String>{};
  for (final String rawLine in raw.replaceAll('\r\n', '\n').split('\n')) {
    final String line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final int separator = line.indexOf('=');
    if (separator <= 0 || separator == line.length - 1) {
      throw ArgumentError.value(raw, 'glossary', '术语表每行必须是“原词=译词”，空行和 # 注释行除外');
    }
    final String source = line.substring(0, separator).trim();
    final String target = line.substring(separator + 1).trim();
    if (source.isEmpty || target.isEmpty) {
      throw ArgumentError.value(raw, 'glossary', '术语表的原词和译词不能为空');
    }
    if (terms.containsKey(source)) {
      throw ArgumentError.value(raw, 'glossary', '术语表不能包含重复原词：$source');
    }
    terms[source] = target;
  }
  return Map<String, String>.unmodifiable(terms);
}

/// 解析并校验自定义请求头：每行一条 `名称: 值`。
///
/// 名称大小写不敏感地查重——HTTP 头本身大小写不敏感，重复只会让人困惑
/// 到底哪一份生效。返回不可变映射；同名时覆盖默认认证头由调用方合并实现。
Map<String, String> parseTranslationCustomHeaders(String raw) {
  final Map<String, String> headers = <String, String>{};
  final Map<String, String> seen = <String, String>{};
  for (final String rawLine in raw.replaceAll('\r\n', '\n').split('\n')) {
    final String line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final int separator = line.indexOf(':');
    if (separator <= 0) {
      throw ArgumentError.value(raw, 'customHeaders', '自定义请求头每行必须是“名称: 值”');
    }
    final String name = line.substring(0, separator).trim();
    final String value = line.substring(separator + 1).trim();
    if (name.isEmpty || value.isEmpty) {
      throw ArgumentError.value(raw, 'customHeaders', '自定义请求头的名称和值不能为空');
    }
    final String key = name.toLowerCase();
    if (seen.containsKey(key)) {
      throw ArgumentError.value(raw, 'customHeaders', '自定义请求头重复：$name');
    }
    seen[key] = name;
    headers[name] = value;
  }
  return Map<String, String>.unmodifiable(headers);
}

Object? _decodeJson(String body) {
  if (body.trim().isEmpty) return null;
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

List<String> _parseTranslations(
  Object? decoded, {
  required int expected,
  bool responses = false,
}) {
  if (decoded is! Map<String, dynamic>) {
    throw const TranslationException('翻译 API 返回的 JSON 格式无效');
  }
  final dynamic direct = decoded['translations'];
  if (direct is List<dynamic>) {
    return _readStringList(direct, expected: expected);
  }

  final String content = _responseContentText(decoded, responses: responses);
  final Object? parsed = _decodeJson(_stripCodeFence(content));
  if (parsed is List<dynamic>) {
    return _readStringList(parsed, expected: expected);
  }
  if (parsed is Map<String, dynamic> &&
      parsed['translations'] is List<dynamic>) {
    return _readStringList(
      parsed['translations'] as List<dynamic>,
      expected: expected,
    );
  }
  if (expected == 1 && content.trim().isNotEmpty) {
    return <String>[content.trim()];
  }
  throw const TranslationException('翻译 API 返回的 content 不是 JSON 字符串数组');
}

/// 从两种协议的响应里取出正文文本：Chat 在 choices[0].message.content，
/// Responses 在 output_text 便捷字段或 output[].content[].text 里。
String _responseContentText(
  Map<String, dynamic> decoded, {
  required bool responses,
}) {
  if (responses) {
    final dynamic outputText = decoded['output_text'];
    if (outputText is String && outputText.trim().isNotEmpty) {
      return outputText;
    }
    final dynamic output = decoded['output'];
    if (output is List<dynamic>) {
      final StringBuffer buffer = StringBuffer();
      for (final dynamic item in output) {
        if (item is! Map<String, dynamic>) continue;
        final dynamic content = item['content'];
        if (content is! List<dynamic>) continue;
        for (final dynamic part in content) {
          if (part is Map<String, dynamic> && part['text'] is String) {
            buffer.write(part['text'] as String);
          }
        }
      }
      if (buffer.isNotEmpty) return buffer.toString();
    }
    throw const TranslationException('翻译 API 返回缺少 output_text 或 output[].content');
  }

  final dynamic choices = decoded['choices'];
  if (choices is! List<dynamic> ||
      choices.isEmpty ||
      choices.first is! Map<String, dynamic>) {
    throw const TranslationException('翻译 API 返回缺少 choices 或 translations');
  }
  final dynamic message = (choices.first as Map<String, dynamic>)['message'];
  if (message is! Map<String, dynamic>) {
    throw const TranslationException('翻译 API 返回缺少 choices[0].message');
  }
  return _contentText(message['content']);
}

List<String> _readStringList(List<dynamic> values, {required int expected}) {
  if (values.length != expected) {
    throw TranslationAlignmentException(values.length, expected);
  }
  // 条目不是文本属于响应格式错误、不是「条数对不上」：抛普通
  // TranslationException 让调用方直接失败，拆批重发只会白烧请求。
  if (values.any((dynamic value) => value is! String)) {
    throw const TranslationException('翻译 API 返回的译文条目不是文本，请检查接口配置');
  }
  return values.map((dynamic value) => (value as String).trim()).toList();
}

String _contentText(dynamic content) {
  if (content is String) return content;
  if (content is List<dynamic>) {
    final StringBuffer buffer = StringBuffer();
    for (final dynamic item in content) {
      if (item is Map<String, dynamic> && item['text'] is String) {
        buffer.write(item['text']);
      }
    }
    return buffer.toString();
  }
  throw const TranslationException('翻译 API 返回的 message.content 格式无效');
}

String _stripCodeFence(String value) {
  final String trimmed = value.trim();
  final RegExpMatch? fenced = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$')
      .firstMatch(trimmed);
  return fenced?.group(1)?.trim() ?? trimmed;
}

String? _errorMessage(Object? decoded) {
  if (decoded is Map<String, dynamic>) {
    final dynamic error = decoded['error'];
    if (error is Map<String, dynamic> && error['message'] is String) {
      final String message = (error['message'] as String).trim();
      if (message.isNotEmpty) return '翻译 API：$message';
    }
    if (decoded['message'] is String) {
      final String message = (decoded['message'] as String).trim();
      if (message.isNotEmpty) return '翻译 API：$message';
    }
  }
  return null;
}

String _requireApiKey(String value) {
  final String key = value.trim();
  if (key.isEmpty) throw ArgumentError.value(value, 'apiKey', 'API Key 不能为空');
  return key;
}

String _requireModel(String value) {
  final String model = value.trim();
  if (model.isEmpty) throw ArgumentError.value(value, 'model', '模型名不能为空');
  return model;
}

Duration _requireTimeout(Duration value) {
  if (value <= Duration.zero) {
    throw ArgumentError.value(value, 'timeout', '必须大于 0');
  }
  return value;
}

Uri _buildModelsEndpoint(Uri endpoint) {
  final List<String> segments = endpoint.pathSegments
      .where((String segment) => segment.isNotEmpty)
      .toList(growable: true);
  if (segments.length >= 2 &&
      segments[segments.length - 2] == 'chat' &&
      segments.last == 'completions') {
    segments.removeLast();
    segments.removeLast();
  } else if (segments.isNotEmpty &&
      (segments.last == 'completions' || segments.last == 'responses')) {
    segments.removeLast();
  }
  if (segments.isEmpty || segments.last != 'models') {
    segments.add('models');
  }
  return endpoint.replace(path: '/${segments.join('/')}');
}

/// 解析 `Retry-After`。支持秒数与 HTTP 日期两种写法，解析不出返回 null。
Duration? _parseRetryAfter(String? header) {
  final String value = (header ?? '').trim();
  if (value.isEmpty) return null;
  final int? seconds = int.tryParse(value);
  if (seconds != null) {
    return seconds <= 0 ? null : Duration(seconds: seconds);
  }
  try {
    final DateTime until = DateTime.parse(value);
    final Duration wait = until.difference(DateTime.now());
    return wait <= Duration.zero ? null : wait;
  } on FormatException {
    return null;
  }
}

List<String> _parseModelIds(Object? decoded) {
  if (decoded is! Map<String, dynamic>) {
    throw const TranslationException('模型列表响应的 JSON 格式无效');
  }
  final dynamic rawModels = decoded['data'] ?? decoded['models'];
  if (rawModels is! List) {
    throw const TranslationException('模型列表响应缺少 data 或 models');
  }
  final Set<String> seen = <String>{};
  final List<String> models = <String>[];
  for (final dynamic rawModel in rawModels) {
    String? id;
    if (rawModel is String) {
      id = rawModel;
    } else if (rawModel is Map) {
      final Object? value =
          rawModel['id'] ?? rawModel['name'] ?? rawModel['model'];
      if (value is String) id = value;
    }
    final String normalized = id?.trim() ?? '';
    if (normalized.isNotEmpty && seen.add(normalized)) {
      models.add(normalized);
    }
  }
  if (models.isEmpty) {
    throw const TranslationException('模型列表响应中没有可用模型');
  }
  return models;
}
