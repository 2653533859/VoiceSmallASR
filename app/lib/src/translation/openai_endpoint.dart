/// 用户填写的 OpenAI 兼容端点的归一化解析。
///
/// 设置页的地址栏语义是「Base URL / Endpoint」：用户常把 `https://xx.us.kg/v1`
/// 这样的前缀直接粘进来。旧的实现把地址原样使用，而设置页的「测试连接」自己
/// 补了 `/chat/completions`，于是「测试成功、真实翻译 404」。两端必须共用
/// 同一份归一化规则。
///
/// 规则（路径去尾斜杠后判断）：
/// - 以 `/chat/completions` 或 `/completions` 结尾：原样使用（Chat Completions 协议）；
/// - 以 `/responses` 结尾：原样使用并切到 Responses 协议；
/// - 路径为空：补 `/v1/chat/completions`；
/// - 其余（Base URL）：补 `/chat/completions`。
library;

/// 归一化后的端点。
class ResolvedOpenAiEndpoint {
  const ResolvedOpenAiEndpoint(this.uri, {required this.responses});

  /// 最终请求地址。查询串原样保留（Azure 之类的 `api-version` 参数要用）。
  final Uri uri;

  /// 是否使用 Responses 协议（路径以 `/responses` 结尾）。
  /// 为假时使用 Chat Completions（`messages` 数组）。
  final bool responses;
}

/// 解析并归一化端点；地址非法时抛 [ArgumentError]（与旧 `_buildEndpoint` 同文案）。
ResolvedOpenAiEndpoint resolveOpenAiEndpoint(String value) {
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
  final List<String> segments = endpoint.pathSegments
      .where((String segment) => segment.isNotEmpty)
      .toList(growable: true);
  if (segments.length >= 2 &&
      segments[segments.length - 2] == 'chat' &&
      segments.last == 'completions') {
    return ResolvedOpenAiEndpoint(
      endpoint.replace(path: '/${segments.join('/')}'),
      responses: false,
    );
  }
  if (segments.isNotEmpty && segments.last == 'responses') {
    return ResolvedOpenAiEndpoint(
      endpoint.replace(path: '/${segments.join('/')}'),
      responses: true,
    );
  }
  if (segments.isNotEmpty && segments.last == 'completions') {
    return ResolvedOpenAiEndpoint(
      endpoint.replace(path: '/${segments.join('/')}'),
      responses: false,
    );
  }
  if (segments.isEmpty) {
    segments.add('v1');
  }
  segments.add('chat');
  segments.add('completions');
  return ResolvedOpenAiEndpoint(
    endpoint.replace(path: '/${segments.join('/')}'),
    responses: false,
  );
}
