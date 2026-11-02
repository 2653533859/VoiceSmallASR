/// OpenAI 兼容的纯文本补全客户端（Chat Completions 与 Responses 双协议）。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:vsasr_app/src/translation/openai_endpoint.dart';

/// 给一段提示词、回一段文本的最小契约。测试可注入替身。
abstract interface class TextCompletionClient {
  Future<String> complete(String prompt);

  /// 释放底层连接资源；用完即调。不需要资源的实现可为空实现。
  void close();
}

/// OpenAI 兼容端点上的「一问一答」补全：翻译之外的 AI 能力（挑片段、
/// 学术语表）都走这条路，系统提示词由构造方给。
///
/// 端点归一化与翻译共用 [resolveOpenAiEndpoint]：Base URL 自动补路径、
/// `/responses` 自动切换协议，两种协议的作答文本都归一化成纯字符串。
class OpenAiCompatibleTextCompletion implements TextCompletionClient {
  OpenAiCompatibleTextCompletion({
    required this.apiKey,
    required this.endpoint,
    required this.model,
    required this.systemPrompt,
    this.customHeaders = const <String, String>{},
    http.Client? client,
    this.timeout = const Duration(seconds: 45),
  }) : _ownsClient = client == null,
       _client = client ?? http.Client();

  final String apiKey;
  final String endpoint;
  final String model;

  /// 系统提示词（Responses 协议里对应 instructions）。
  final String systemPrompt;

  /// 自定义请求头；同名时覆盖默认认证头，与设置页的翻译自定义头保持一致。
  final Map<String, String> customHeaders;

  final http.Client _client;

  /// 是否由本实例自建了 [_client]；只有自建的才由 [close] 关闭。
  final bool _ownsClient;
  final Duration timeout;

  @override
  Future<String> complete(String prompt) async {
    final ResolvedOpenAiEndpoint resolved = resolveOpenAiEndpoint(endpoint);
    final Object requestBody = resolved.responses
        ? <String, Object>{
            'model': model,
            'temperature': 0.2,
            'instructions': systemPrompt,
            'input': prompt,
          }
        : <String, Object>{
            'model': model,
            'temperature': 0.2,
            'messages': <Map<String, String>>[
              <String, String>{'role': 'system', 'content': systemPrompt},
              <String, String>{'role': 'user', 'content': prompt},
            ],
          };
    final http.Response response = await _client
        .post(
          resolved.uri,
          headers: <String, String>{
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            ...customHeaders,
          },
          body: jsonEncode(requestBody),
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('AI 请求失败（HTTP ${response.statusCode}）');
    }
    return resolved.responses
        ? responsesAnswerText(response.body)
        : chatAnswerText(response.body);
  }

  /// 从 Responses 协议的响应里取出模型作答文本（JSON 字符串所在处）。
  String responsesAnswerText(String body) {
    final Object? decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('AI 请求返回的不是 JSON 对象');
    }
    final dynamic outputText = decoded['output_text'];
    if (outputText is String && outputText.trim().isNotEmpty) return outputText;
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
    throw StateError('AI 请求响应缺少 output_text 或 output[].content');
  }

  /// 从 Chat Completions 协议的响应里取出模型作答文本。
  String chatAnswerText(String body) {
    final Object? decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('AI 请求返回的不是 JSON 对象');
    }
    final dynamic choices = decoded['choices'];
    if (choices is! List<dynamic> ||
        choices.isEmpty ||
        choices.first is! Map<String, dynamic>) {
      throw StateError('AI 请求响应缺少 choices');
    }
    final dynamic message = (choices.first as Map<String, dynamic>)['message'];
    if (message is! Map<String, dynamic>) {
      throw StateError('AI 请求响应缺少 choices[0].message');
    }
    final dynamic content = message['content'];
    if (content is String && content.trim().isNotEmpty) return content;
    if (content is List<dynamic>) {
      final StringBuffer buffer = StringBuffer();
      for (final dynamic part in content) {
        if (part is Map<String, dynamic> && part['text'] is String) {
          buffer.write(part['text'] as String);
        }
      }
      if (buffer.isNotEmpty) return buffer.toString();
    }
    throw StateError('AI 请求响应缺少 choices[0].message.content');
  }

  /// 只关闭自建的 HTTP client；注入的 client 由调用方管理。
  @override
  void close() {
    if (_ownsClient) _client.close();
  }
}
