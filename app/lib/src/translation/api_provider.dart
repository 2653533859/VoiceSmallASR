/// OpenAI-compatible Chat Completions 翻译 provider。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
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

/// 用户可配置的第三方翻译 API 参数。
class TranslationApiSettings {
  const TranslationApiSettings({
    this.endpoint = kDefaultTranslationApiEndpoint,
    this.model = kDefaultTranslationApiModel,
    this.targetLanguage = kDefaultTranslationTargetLanguage,
    this.glossary = '',
  });

  final String endpoint;
  final String model;
  final String targetLanguage;

  /// 每行一个 `原词=译词`，空行和 `#` 开头的行会被忽略。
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
    return TranslationProviderPreset(
      id: id.trim(),
      name: name.trim(),
      settings: TranslationApiSettings(
        endpoint: endpoint,
        model: model,
        targetLanguage: targetLanguage,
        glossary: glossary,
      ),
    );
  }

  final String id;
  final String name;
  final TranslationApiSettings settings;

  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'name': name,
    'settings': <String, String>{
      'endpoint': settings.endpoint,
      'model': settings.model,
      'targetLanguage': settings.targetLanguage,
      'glossary': settings.glossary,
    },
  };
}

/// 使用 OpenAI-compatible Chat Completions 协议的翻译服务。
///
/// 请求使用 `messages`，要求模型只返回与输入等长的 JSON 字符串数组，
/// 因此兼容大多数提供 OpenAI API 格式的第三方服务。API Key 只存在于
/// provider 实例中，持久化由设置层的安全存储负责。
class ApiTranslationProvider
    implements ClosableTranslationProvider, FullContextTranslationProvider {
  ApiTranslationProvider({
    required String apiKey,
    String endpoint = kDefaultTranslationApiEndpoint,
    String model = kDefaultTranslationApiModel,
    String glossary = '',
    http.Client? client,
    Duration timeout = const Duration(seconds: 30),
  }) : _apiKey = _requireApiKey(apiKey),
       _endpoint = _buildEndpoint(endpoint),
       _model = _requireModel(model),
       _glossary = parseTranslationGlossary(glossary),
       _timeout = _requireTimeout(timeout),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  final String _apiKey;
  final Uri _endpoint;
  final String _model;
  final Map<String, String> _glossary;
  final http.Client _client;
  final bool _ownsClient;
  final Duration _timeout;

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
        .post(
          _endpoint,
          headers: <String, String>{
            'Authorization': 'Bearer $_apiKey',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(payload),
        )
        .timeout(_timeout);

    final Object? decoded = _decodeJson(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TranslationException(
        _errorMessage(decoded) ?? '翻译 API 请求失败（HTTP ${response.statusCode}）',
        statusCode: response.statusCode,
      );
    }
    return _parseTranslations(decoded, expected: texts.length);
  }
  @override
  void close() {
    if (_ownsClient) _client.close();
  }

  Map<String, Object> _payload(
    List<String> texts,
    String? from,
    String target, {
    List<String> contextBefore = const <String>[],
    List<String> contextAfter = const <String>[],
  }) {
    final String source = (from ?? '').trim();
    final String glossaryInstruction = _glossary.isEmpty
        ? ''
        : '必须优先使用以下术语表中的译法：${jsonEncode(_glossary)}。术语表中未出现的词按上下文翻译。';
    return <String, Object>{
      'model': _model,
      'temperature': 0,
      'messages': <Map<String, String>>[
        <String, String>{
          'role': 'system',
          'content':
              '你是高水准影视字幕翻译引擎。'
              '将输入对象中 "texts" 数组里的每一句逐条翻译成目标语言，保持原意、语气、人称代词和顺序。'
              '如果提供了 "context_before"（前文参考）或 "context_after"（后文参考），仅供理解剧情语境与消除代词歧义，严禁翻译它们！'
              '只返回 JSON 字符串数组，数组长度必须与 "texts" 严格相同，不要添加解释、Markdown 或代码围栏。'
              '$glossaryInstruction',
        },
        <String, String>{
          'role': 'user',
          'content': jsonEncode(<String, Object>{
            'source_language': source.isEmpty || source == 'auto'
                ? 'auto'
                : source,
            'target_language': target,
            if (contextBefore.isNotEmpty) 'context_before': contextBefore,
            'texts': texts,
            if (contextAfter.isNotEmpty) 'context_after': contextAfter,
          }),
        },
      ],
    };
  }
}

/// 从 OpenAI-compatible 服务的 Chat Completions 地址获取可用模型。
///
/// 例如 `/v1/chat/completions` 会请求同一服务的 `/v1/models`。
/// 部分第三方服务返回 `data`，也有服务返回 `models`，两种格式都兼容。
Future<List<String>> fetchTranslationModels({
  required String apiKey,
  String endpoint = kDefaultTranslationApiEndpoint,
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final String key = _requireApiKey(apiKey);
  final Uri modelsEndpoint = _buildModelsEndpoint(_buildEndpoint(endpoint));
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

Object? _decodeJson(String body) {
  if (body.trim().isEmpty) return null;
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

List<String> _parseTranslations(Object? decoded, {required int expected}) {
  if (decoded is! Map<String, dynamic>) {
    throw const TranslationException('翻译 API 返回的 JSON 格式无效');
  }
  final dynamic direct = decoded['translations'];
  if (direct is List<dynamic>) {
    return _readStringList(direct, expected: expected);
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
  final String content = _contentText(message['content']);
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

List<String> _readStringList(List<dynamic> values, {required int expected}) {
  if (values.length != expected ||
      values.any((dynamic value) => value is! String)) {
    throw TranslationException(
      '翻译 API 返回 ${values.length} 条结果，需要 $expected 条，无法安全对应字幕',
    );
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

Uri _buildEndpoint(String value) {
  final Uri endpoint;
  try {
    endpoint = Uri.parse(value.trim());
  } on FormatException {
    throw ArgumentError.value(value, 'endpoint', '不是有效的 URL');
  }
  if (endpoint.host.isEmpty ||
      (endpoint.scheme != 'http' && endpoint.scheme != 'https')) {
    throw ArgumentError.value(value, 'endpoint', '必须是 http 或 https URL');
  }
  return endpoint;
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
  } else if (segments.isNotEmpty && segments.last == 'completions') {
    segments.removeLast();
  }
  if (segments.isEmpty || segments.last != 'models') {
    segments.add('models');
  }
  return endpoint.replace(path: '/${segments.join('/')}');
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
