/// 可选的匿名错误与使用上报。
///
/// **默认关闭**，必须在设置里显式打开并填地址才会发请求。这是本项目唯一会
/// 主动往机器外发数据的地方，因此：
/// - 只在开关打开时发送，关掉后完全不出网；
/// - 上报前统一脱敏：绝对路径、API Key、疑似密钥字段一律替换成占位符；
/// - 不发送任何媒体内容、字幕文本或识别结果；
/// - 发送失败静默吞掉，绝不影响主流程。
///
/// Vimpo 用 PostHog（EU 区）；这里不引入 SDK，直接打 PostHog 的 `capture` 接口，
/// 保持零依赖，也方便换成自建端点。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:vsasr_app/src/settings/app_settings.dart';

/// 上报配置。
class TelemetrySettings {
  const TelemetrySettings({
    this.enabled = false,
    this.host = '',
    this.apiKey = '',
    this.distinctId = '',
  });

  final bool enabled;

  /// 形如 `https://eu.i.posthog.com`。留空则等同于关闭。
  final String host;

  final String apiKey;

  /// 匿名标识。首次生成后固定，不含任何设备指纹。
  final String distinctId;

  bool get usable =>
      enabled &&
      host.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      distinctId.trim().isNotEmpty;

  TelemetrySettings copyWith({
    bool? enabled,
    String? host,
    String? apiKey,
    String? distinctId,
  }) => TelemetrySettings(
    enabled: enabled ?? this.enabled,
    host: host ?? this.host,
    apiKey: apiKey ?? this.apiKey,
    distinctId: distinctId ?? this.distinctId,
  );
}

/// 读写信箱。PostHog 的 ingest key 只能写入、不能读数据，等同公开标识，
/// 不属于必须进安全存储的凭据；host 与匿名 ID 同样不含敏感信息。
class TelemetrySettingsStore {
  TelemetrySettingsStore({required this.preferences});

  final PreferenceStore preferences;

  static const String enabledKey = 'telemetry.enabled';
  static const String hostKey = 'telemetry.host';
  static const String apiKeyKey = 'telemetry.api_key';
  static const String distinctIdKey = 'telemetry.distinct_id';

  Future<TelemetrySettings> load() async => TelemetrySettings(
    enabled: await preferences.readBool(enabledKey) ?? false,
    host: await preferences.readString(hostKey) ?? '',
    apiKey: await preferences.readString(apiKeyKey) ?? '',
    distinctId: await preferences.readString(distinctIdKey) ?? '',
  );

  Future<void> save(TelemetrySettings settings) async {
    await preferences.writeBool(enabledKey, settings.enabled);
    await preferences.writeString(hostKey, settings.host.trim());
    await preferences.writeString(apiKeyKey, settings.apiKey.trim());
    await preferences.writeString(distinctIdKey, settings.distinctId.trim());
  }
}

/// 脱敏：路径、密钥、URL 里的凭据都替换成占位符。
///
/// 只做"能确定是敏感信息"的替换，不猜内容；宁可少发也不误伤可读性。
String sanitizeForTelemetry(String value) {
  String result = value;
  // URL 查询参数里的凭据：?token=…、&api_key=…
  result = result.replaceAllMapped(
    RegExp(
      r'([?&](?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|token|secret|password|signature|sig)=)[^&#\s]+',
      caseSensitive: false,
    ),
    (Match match) => '${match[1]}<secret>',
  );
  // URL 里的 user:pass@ 凭据
  result = result.replaceAll(
    RegExp(r'//[^/\s:@]{1,64}:[^/\s:@]{1,64}@'),
    '//<secret>@',
  );
  // 绝对路径（macOS/Linux）。允许路径里带空格（如 Application Support），
  // 到行尾或常见标点为止 —— 宁可多盖一点也不漏文件名。
  result = result.replaceAll(
    RegExp(
      r'/(?:Users|home|var|tmp|private|Volumes|opt|Applications|mnt|media|Library|usr|etc|root)(?:/[^\n\r<>|;,，。、；：！？]*)?',
    ),
    '<path>',
  );
  // Windows 盘符路径
  result = result.replaceAll(
    RegExp(r'[A-Za-z]:\\[^\n\r<>|;,，。、；：！？]*'),
    '<path>',
  );
  // 常见密钥前缀：大小写不敏感，容忍内部连字符（如 sk-ant-api03-…）。
  result = result.replaceAll(
    RegExp(
      r'\b(?:sk|pk)[-_][A-Za-z0-9][A-Za-z0-9_-]{13,}|\b(?:api|key)[-_]?[A-Za-z0-9]{16,}',
      caseSensitive: false,
    ),
    '<secret>',
  );
  // Bearer 头
  result = result.replaceAll(
    RegExp(r'bearer\s+[A-Za-z0-9._-]+', caseSensitive: false),
    'Bearer <secret>',
  );
  return result;
}

/// 全局上报入口。
///
/// 页面与控制器只认这个单例：没配置（或开关关闭）时所有调用都是空操作，
/// 调用方不必到处写 `if (enabled)`。配置在启动时由入口装载，设置页保存后重新装载。
class TelemetryReporter {
  TelemetryReporter._();

  static final TelemetryReporter instance = TelemetryReporter._();

  TelemetryClient? _client;
  String _appVersion = '';
  String _platform = '';

  /// 是否真的会发请求。
  bool get enabled => _client != null;

  /// 当前生效的配置，主要给设置页回显用。
  TelemetrySettings get settings =>
      _client?.settings ?? const TelemetrySettings();

  /// 装载客户端。[settings] 不可用时等同于关闭。
  void configure({
    required TelemetrySettings settings,
    String appVersion = '',
    String platform = '',
    http.Client? client,
  }) {
    _appVersion = appVersion;
    _platform = platform;
    if (!settings.usable) {
      _client = null;
      return;
    }
    _client = TelemetryClient(settings: settings, client: client);
  }

  /// 立即停止上报（设置页关掉开关时用）。
  void disable() {
    _client = null;
  }

  Future<bool> capture(
    String event, {
    Map<String, Object?> properties = const <String, Object?>{},
  }) async {
    final TelemetryClient? active = _client;
    if (active == null) return false;
    return active.capture(
      event,
      properties: <String, Object?>{..._baseProperties(), ...properties},
    );
  }

  Future<bool> captureError(
    Object error, {
    StackTrace? stackTrace,
    String? context,
    Map<String, Object?> properties = const <String, Object?>{},
  }) async {
    final TelemetryClient? active = _client;
    if (active == null) return false;
    return active.captureError(
      error,
      stackTrace: stackTrace,
      context: context,
      properties: <String, Object?>{..._baseProperties(), ...properties},
    );
  }

  Map<String, Object?> _baseProperties() => <String, Object?>{
    if (_appVersion.isNotEmpty) 'app_version': _appVersion,
    if (_platform.isNotEmpty) 'platform': _platform,
  };
}

/// 全局单例。
final TelemetryReporter telemetry = TelemetryReporter.instance;

/// 把未捕获异常接到上报上。
///
/// 两条通道都要接：`FlutterError.onError` 只覆盖框架内（主要是 build/layout）
/// 的异常，isolate 里其它未捕获错误走 `PlatformDispatcher.onError`。
/// 原来的处理函数照旧调用 —— 上报绝不能改变既有的错误展示行为。
void installTelemetryErrorHandlers() {
  final void Function(FlutterErrorDetails)? previousFlutterHandler =
      FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    unawaited(
      telemetry.captureError(
        details.exception,
        stackTrace: details.stack,
        context: 'flutter',
      ),
    );
    if (previousFlutterHandler != null) {
      previousFlutterHandler(details);
    } else {
      FlutterError.presentError(details);
    }
  };

  final bool Function(Object, StackTrace)? previousPlatformHandler =
      PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    unawaited(
      telemetry.captureError(error, stackTrace: stack, context: 'platform'),
    );
    // 返回 false 表示没处理，交给框架默认行为（打印到控制台）。
    return previousPlatformHandler?.call(error, stack) ?? false;
  };
}

/// 上报客户端。
class TelemetryClient {
  TelemetryClient({
    required this.settings,
    this.client,
    this.timeout = const Duration(seconds: 8),
  });

  final TelemetrySettings settings;
  final Duration timeout;
  final http.Client? client;

  /// 发送一个事件。未启用时直接返回；失败静默。
  Future<bool> capture(
    String event, {
    Map<String, Object?> properties = const <String, Object?>{},
  }) async {
    if (!settings.usable) return false;
    final Uri? uri = _captureUri();
    if (uri == null) return false;
    final http.Client httpClient = client ?? http.Client();
    try {
      final http.Response response = await httpClient
          .post(
            uri,
            headers: const <String, String>{
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, Object?>{
              'api_key': settings.apiKey.trim(),
              'event': event,
              'distinct_id': settings.distinctId.trim(),
              'properties': _sanitizeProperties(properties),
            }),
          )
          .timeout(timeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } on Object {
      return false;
    } finally {
      if (client == null) httpClient.close();
    }
  }

  /// 上报一次异常。只带类型、消息和栈的前若干行，都已脱敏。
  Future<bool> captureError(
    Object error, {
    StackTrace? stackTrace,
    String? context,
    Map<String, Object?> properties = const <String, Object?>{},
  }) async {
    final String message = sanitizeForTelemetry(error.toString());
    final String stack = stackTrace == null
        ? ''
        : sanitizeForTelemetry(
            stackTrace.toString().split('\n').take(8).join('\n'),
          );
    return capture(
      r'$exception',
      properties: <String, Object?>{
        ...properties,
        'error_type': error.runtimeType.toString(),
        'message': message.length > 500 ? message.substring(0, 500) : message,
        if (stack.isNotEmpty) 'stack': stack,
        if (context != null) 'context': sanitizeForTelemetry(context),
      },
    );
  }

  Uri? _captureUri() {
    final Uri? base = Uri.tryParse(settings.host.trim());
    if (base == null || !base.hasScheme) return null;
    if (base.scheme != 'http' && base.scheme != 'https') return null;
    final String path = base.path.endsWith('/')
        ? '${base.path}capture'
        : '${base.path}/capture';
    return base.replace(path: path);
  }

  Map<String, Object?> _sanitizeProperties(Map<String, Object?> source) {
    final Map<String, Object?> result = <String, Object?>{};
    source.forEach((String key, Object? value) {
      final String lower = key.toLowerCase();
      if (lower.contains('key') ||
          lower.contains('token') ||
          lower.contains('secret') ||
          lower.contains('password')) {
        result[key] = '<secret>';
        return;
      }
      if (value is String) {
        result[key] = sanitizeForTelemetry(value);
        return;
      }
      result[key] = value;
    });
    return result;
  }
}
