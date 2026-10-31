/// 反馈中心。
///
/// 对位 Vimpo 的 `FeedbackCenter`：用户在应用里直接写反馈，附带版本与平台，
/// 一次 POST 发到接收端。区别在于 Vimpo 的接收端是它自己的
/// `vimpo.app/api/feedback`，写死在包里；这里**必须由使用者自己填地址**——
/// 默认把用户写的东西往别人的域名上发，是不该有的行为。
///
/// 附带诊断信息默认开启，但只包含版本号、平台、识别语言与线程数这类元数据，
/// 不含媒体路径、字幕或任何识别文本。
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:vsasr_app/src/settings/app_settings.dart';

/// 反馈类型。与接收端约定用英文短名，界面显示中文。
enum FeedbackKind {
  bug,
  feature,
  question,
  other;

  String get label => switch (this) {
    FeedbackKind.bug => '问题报告',
    FeedbackKind.feature => '功能建议',
    FeedbackKind.question => '使用咨询',
    FeedbackKind.other => '其它',
  };

  /// 传给接收端的值。
  String get apiValue => name;
}

/// 一条待发送的反馈。
class FeedbackDraft {
  const FeedbackDraft({
    required this.message,
    this.kind = FeedbackKind.bug,
    this.contact = '',
    this.includeDiagnostics = true,
  });

  final FeedbackKind kind;

  /// 正文。
  final String message;

  /// 联系方式，可空。只在该字段看起来像邮箱时才会被发送。
  final String contact;

  /// 是否附带版本/平台等诊断元数据。
  final bool includeDiagnostics;

  /// 正文最短长度。短于这个基本是误触。
  static const int minMessageLength = 5;

  /// 正文最长长度。超了接收端一般也存不下。
  static const int maxMessageLength = 2000;

  String get trimmedMessage => message.trim();
  String get trimmedContact => contact.trim();

  /// 联系方式要么留空，要么得像个邮箱。
  static final RegExp _emailPattern = RegExp(
    r'^[^@\s]+@[^@\s]+\.[^@\s]+$',
  );

  /// 校验不通过时返回中文原因，通过返回 null。
  String? validate() {
    if (trimmedMessage.length < minMessageLength) {
      return '请至少写 $minMessageLength 个字，方便定位问题';
    }
    if (trimmedMessage.length > maxMessageLength) {
      return '正文最多 $maxMessageLength 字，当前 ${trimmedMessage.length} 字';
    }
    final String mail = trimmedContact;
    if (mail.isNotEmpty && !_emailPattern.hasMatch(mail)) {
      return '联系方式请填邮箱，或留空';
    }
    return null;
  }
}

/// 反馈接收配置。
class FeedbackSettings {
  const FeedbackSettings({this.endpoint = '', this.includeDiagnostics = true});

  /// 接收地址。留空表示不启用。
  final String endpoint;

  final bool includeDiagnostics;

  bool get isConfigured => endpoint.trim().isNotEmpty;

  FeedbackSettings copyWith({String? endpoint, bool? includeDiagnostics}) =>
      FeedbackSettings(
        endpoint: endpoint ?? this.endpoint,
        includeDiagnostics: includeDiagnostics ?? this.includeDiagnostics,
      );
}

/// 反馈配置持久化。
class FeedbackSettingsStore {
  const FeedbackSettingsStore({required this.preferences});

  static const String endpointKey = 'feedback.endpoint';
  static const String includeDiagnosticsKey = 'feedback.include_diagnostics';

  final PreferenceStore preferences;

  Future<FeedbackSettings> load() async {
    final String endpoint = await preferences.readString(endpointKey) ?? '';
    final bool? includeDiagnostics = await preferences.readBool(
      includeDiagnosticsKey,
    );
    return FeedbackSettings(
      endpoint: endpoint,
      includeDiagnostics: includeDiagnostics ?? true,
    );
  }

  Future<void> save(FeedbackSettings settings) async {
    await preferences.writeString(endpointKey, settings.endpoint.trim());
    await preferences.writeBool(
      includeDiagnosticsKey,
      settings.includeDiagnostics,
    );
  }
}

/// 发送结果。
sealed class FeedbackResult {
  const FeedbackResult();
}

class FeedbackAccepted extends FeedbackResult {
  const FeedbackAccepted({this.ticket});

  /// 接收端回执里的工单号，没有就是 null。
  final String? ticket;
}

class FeedbackRejected extends FeedbackResult {
  const FeedbackRejected(this.message);

  final String message;
}

/// 反馈发送器。
class FeedbackCenter {
  const FeedbackCenter({
    required this.endpoint,
    this.appVersion = '',
    this.platform = '',
    this.diagnostics = const <String, Object?>{},
    this.client,
    this.timeout = const Duration(seconds: 15),
  });
  final String endpoint;
  final String appVersion;
  final String platform;

  /// 额外的诊断元数据。只放数值与短字符串，不放路径、字幕或识别文本。
  final Map<String, Object?> diagnostics;

  /// 注入的 HTTP 客户端。为空时每次发送临时创建、发完关闭。
  final http.Client? client;

  final Duration timeout;

  bool get isConfigured => endpoint.trim().isNotEmpty;

  /// 组装要发的 JSON。单独暴露出来，便于测试与"先看一眼要发什么"。
  Map<String, Object?> payloadFor(FeedbackDraft draft) {
    return <String, Object?>{
      'kind': draft.kind.apiValue,
      'message': draft.trimmedMessage,
      if (draft.trimmedContact.isNotEmpty) 'contact': draft.trimmedContact,
      'app_version': appVersion,
      'platform': platform,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      if (draft.includeDiagnostics)
        'diagnostics': <String, Object?>{...diagnostics},
    };
  }

  Future<FeedbackResult> send(FeedbackDraft draft) async {
    final String? problem = draft.validate();
    if (problem != null) return FeedbackRejected(problem);

    final String url = endpoint.trim();
    if (url.isEmpty) {
      return const FeedbackRejected('还没有配置反馈接收地址');
    }
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const FeedbackRejected('反馈接收地址必须是 http/https 链接');
    }

    final http.Client active = client ?? http.Client();
    try {
      final http.Response response = await active
          .post(
            uri,
            headers: const <String, String>{
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(payloadFor(draft)),
          )
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return FeedbackRejected('提交失败（HTTP ${response.statusCode}）');
      }
      return FeedbackAccepted(ticket: _readTicket(response.body));
    } on Object catch (error) {
      return FeedbackRejected('提交失败：$error');
    } finally {
      if (client == null) active.close();
    }
  }

  /// 接收端可能回 `{"ticket":"..."}` 或 `{"id":"..."}`，读不到就算了。
  String? _readTicket(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      for (final String key in <String>['ticket', 'id', 'feedback_id']) {
        final Object? value = decoded[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
        if (value is num) return value.toString();
      }
    } on FormatException {
      return null;
    }
    return null;
  }
}
