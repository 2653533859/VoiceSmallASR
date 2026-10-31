/// 翻译服务的密钥安全存储。
library;

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 第三方翻译 API Key 在系统安全存储中的固定键名。
const String kTranslationApiKeyStorageKey = 'translation.api_key';

/// 自定义请求头与 API Key 一样进安全存储（Vimpo 同款语义：同名覆盖认证头）。
const String kTranslationCustomHeadersStorageKey = 'translation.custom_headers';

/// 旧版 DeepL 配置的键名，仅用于升级时清理。
const String kLegacyDeepLApiKeyStorageKey = 'translation.deepl.api_key';

/// 兼容旧调用方的常量，新的代码应使用 [kTranslationApiKeyStorageKey]。
@Deprecated('请使用 kTranslationApiKeyStorageKey')
const String kDeepLApiKeyStorageKey = kLegacyDeepLApiKeyStorageKey;

/// 可替换的密钥存储契约，便于在没有平台 channel 的单测里验证配置逻辑。
abstract interface class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// 基于 flutter_secure_storage 的跨平台实现。
class FlutterSecureSecretStore implements SecretStore {
  FlutterSecureSecretStore({FlutterSecureStorage? storage})
    : _storage = storage ?? FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 安全存储操作在测试/异常平台下可能**永不回包**（平台通道没人应答），
/// 一律带超时兜底：超时按"存储不可用"走会话回退，不能把设置链路挂死。
const Duration _secretStoreTimeout = Duration(milliseconds: 800);

/// 测试环境下平台通道没人应答，真实存储的 await 会把 FakeAsync 挂死
/// （与 sharedTranslationCache 的处理同思路）。内存实现只活在进程内。
bool get _runningInTest => Platform.environment.containsKey('FLUTTER_TEST');

/// 进程内密钥存储：测试与"存储不可用"回退共用。
class _MemorySecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// 第三方翻译 API 配置使用的密钥服务。
///
/// 只返回去掉首尾空白的密钥，不记录、不缓存，也不把密钥复制到普通配置文件。
class TranslationSecrets {
  TranslationSecrets({SecretStore? store})
    : _store =
          store ??
          (_runningInTest ? _MemorySecretStore() : FlutterSecureSecretStore());

  final SecretStore _store;
  String? _sessionApiKey;
  String? _sessionCustomHeaders;
  bool _sessionOnly = false;

  /// 无签名 macOS 包无法使用 Keychain Sharing 时，API Key 只保留在当前进程内。
  ///
  /// 这个回退不把密钥写入普通配置或明文文件；应用退出后需要重新输入。
  bool get sessionOnly => _sessionOnly;

  Future<String?> readApiKey() async {
    try {
      final String? value = await _store
          .read(kTranslationApiKeyStorageKey)
          .timeout(_secretStoreTimeout);
      final String key = (value ?? '').trim();
      _sessionOnly = false;
      return key.isEmpty ? _sessionApiKey : key;
    } on Object {
      _sessionOnly = true;
      return _sessionApiKey;
    }
  }

  Future<void> saveApiKey(String apiKey) async {
    final String key = apiKey.trim();
    if (key.isEmpty) {
      throw ArgumentError.value(apiKey, 'apiKey', 'API Key 不能为空');
    }
    try {
      await _store
          .write(kTranslationApiKeyStorageKey, key)
          .timeout(_secretStoreTimeout);
      await _store.delete(kLegacyDeepLApiKeyStorageKey);
      _sessionApiKey = null;
      _sessionOnly = false;
    } on Object {
      _sessionApiKey = key;
      _sessionOnly = true;
    }
  }

  Future<void> deleteApiKey() async {
    _sessionApiKey = null;
    try {
      await _store
          .delete(kTranslationApiKeyStorageKey)
          .timeout(_secretStoreTimeout);
      await _store.delete(kLegacyDeepLApiKeyStorageKey);
    } on Object {
      // 无签名 macOS 的 Keychain 可能不可用；当前会话密钥已经清除即可。
      _sessionOnly = true;
    }
  }

  /// 读取自定义请求头（每行一条 `名称: 值`），空串表示没有配置。
  ///
  /// 与 API Key 一样走安全存储；存储不可用时退回当前会话。
  Future<String?> readCustomHeaders() async {
    try {
      final String? value = await _store
          .read(kTranslationCustomHeadersStorageKey)
          .timeout(_secretStoreTimeout);
      final String trimmed = (value ?? '').trim();
      _sessionOnly = false;
      return trimmed.isEmpty ? _sessionCustomHeaders : trimmed;
    } on Object {
      _sessionOnly = true;
      return _sessionCustomHeaders;
    }
  }

  /// 保存自定义请求头；空串视为清除。
  Future<void> saveCustomHeaders(String rawHeaders) async {
    final String trimmed = rawHeaders.trim();
    if (trimmed.isEmpty) {
      await deleteCustomHeaders();
      return;
    }
    try {
      await _store
          .write(kTranslationCustomHeadersStorageKey, trimmed)
          .timeout(_secretStoreTimeout);
      _sessionCustomHeaders = null;
      _sessionOnly = false;
    } on Object {
      _sessionCustomHeaders = trimmed;
      _sessionOnly = true;
    }
  }

  Future<void> deleteCustomHeaders() async {
    _sessionCustomHeaders = null;
    try {
      await _store
          .delete(kTranslationCustomHeadersStorageKey)
          .timeout(_secretStoreTimeout);
    } on Object {
      _sessionOnly = true;
    }
  }

  @Deprecated('请使用 readApiKey')
  Future<String?> readDeepLApiKey() => readApiKey();

  @Deprecated('请使用 saveApiKey')
  Future<void> saveDeepLApiKey(String apiKey) => saveApiKey(apiKey);

  @Deprecated('请使用 deleteApiKey')
  Future<void> deleteDeepLApiKey() => deleteApiKey();
}
