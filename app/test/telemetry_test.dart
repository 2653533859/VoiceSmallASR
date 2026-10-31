import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

class _FakePreferences implements PreferenceStore {
  final Map<String, String> strings = <String, String>{};
  final Map<String, bool> bools = <String, bool>{};

  @override
  Future<String?> readString(String key) async => strings[key];

  @override
  Future<bool?> readBool(String key) async => bools[key];

  @override
  Future<int?> readInt(String key) async => null;

  @override
  Future<double?> readDouble(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async {
    strings[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    bools[key] = value;
  }

  @override
  Future<void> writeInt(String key, int value) async {}

  @override
  Future<void> writeDouble(String key, double value) async {}
}

class _FakeClient extends http.BaseClient {
  _FakeClient({this.statusCode = 200});

  final int statusCode;
  Uri? uri;
  Map<String, String> headers = <String, String>{};
  String body = '';
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    calls++;
    uri = request.url;
    headers = request.headers;
    body = await request.finalize().bytesToString();
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode('{}')),
      statusCode,
    );
  }
}

const TelemetrySettings _on = TelemetrySettings(
  enabled: true,
  host: 'https://eu.i.posthog.com',
  apiKey: 'phc_test',
  distinctId: 'anon-1',
);


class _ThrowingDecoder implements AudioDecoder {
  @override
  Future<Float32List> decodeFile(String path) async {
    throw const AudioDecodeException('解码失败', path: '/Users/parado/secret.m4a');
  }
}

void main() {
  group('TelemetrySettings', () {
    test('默认关闭', () {
      const TelemetrySettings settings = TelemetrySettings();
      expect(settings.enabled, isFalse);
      expect(settings.usable, isFalse);
    });

    test('缺字段时不可用', () {
      expect(_on.usable, isTrue);
      expect(_on.copyWith(host: '  ').usable, isFalse);
      expect(_on.copyWith(apiKey: '').usable, isFalse);
      expect(_on.copyWith(distinctId: '').usable, isFalse);
      expect(_on.copyWith(enabled: false).usable, isFalse);
    });

    test('读写往返', () async {
      final _FakePreferences prefs = _FakePreferences();
      final TelemetrySettingsStore store = TelemetrySettingsStore(
        preferences: prefs,
      );
      expect((await store.load()).enabled, isFalse);

      await store.save(_on);
      final TelemetrySettings loaded = await store.load();
      expect(loaded.enabled, isTrue);
      expect(loaded.host, 'https://eu.i.posthog.com');
      expect(loaded.apiKey, 'phc_test');
      expect(loaded.distinctId, 'anon-1');
    });
  });

  group('sanitizeForTelemetry', () {
    test('绝对路径被替换', () {
      expect(
        sanitizeForTelemetry('打开失败 /Users/parado/Movies/a.mp4 超时'),
        contains('<path>'),
      );
      expect(
        sanitizeForTelemetry('打开失败 /Users/parado/Movies/a.mp4 超时'),
        isNot(contains('parado')),
      );
      expect(
        sanitizeForTelemetry(r'读取 C:\Users\me\a.mp4 失败'),
        isNot(contains('me\\a.mp4')),
      );
    });

    test('密钥与 Bearer 头被替换', () {
      expect(sanitizeForTelemetry('key sk-abcdefghijklmnop1234'), contains('<secret>'));
      expect(
        sanitizeForTelemetry('Authorization: Bearer abc.def.ghi'),
        'Authorization: Bearer <secret>',
      );
    });

    test('普通文本不被改动', () {
      expect(sanitizeForTelemetry('HTTP 429 请求过于频繁'), 'HTTP 429 请求过于频繁');
    });

    test('URL 里的查询凭据与 user:pass@ 会被替换', () {
      expect(
        sanitizeForTelemetry('https://h/cb?api_key=SECRET123&x=1'),
        'https://h/cb?api_key=<secret>&x=1',
      );
      expect(
        sanitizeForTelemetry('回调 https://user:pa55@host/v1 失败'),
        '回调 https://<secret>@host/v1 失败',
      );
    });

    test('含空格的路径整体替换，白名单外的常见根目录也覆盖', () {
      final String spaced = sanitizeForTelemetry(
        '打开失败 /Users/parado/Library/Application Support/vsasr/a.mp4',
      );
      expect(spaced, contains('<path>'));
      expect(spaced, isNot(contains('Application Support')));
      expect(spaced, isNot(contains('a.mp4')));

      expect(
        sanitizeForTelemetry('/opt/vsasr/model.onnx 缺失'),
        contains('<path>'),
      );
      expect(
        sanitizeForTelemetry('/Applications/VSASR.app 打不开'),
        contains('<path>'),
      );
    });

    test('密钥形态大小写不敏感，且容忍内部连字符', () {
      expect(sanitizeForTelemetry('sk-ant-api03-abc123XYZ456def789'), '<secret>');
      expect(sanitizeForTelemetry('Bearer abc.def.ghi'), 'Bearer <secret>');
      expect(sanitizeForTelemetry('bearer abc.def.ghi'), 'Bearer <secret>');
      expect(sanitizeForTelemetry('Key-abcdefghijklmnop123456'), '<secret>');
    });
  });

  group('TelemetryClient', () {
    test('未启用时一个请求都不发', () async {
      final _FakeClient client = _FakeClient();
      final TelemetryClient telemetry = TelemetryClient(
        settings: const TelemetrySettings(),
        client: client,
      );
      expect(await telemetry.capture('app_started'), isFalse);
      expect(client.calls, 0);
    });

    test('启用后按 capture 形状发送', () async {
      final _FakeClient client = _FakeClient();
      final TelemetryClient telemetry = TelemetryClient(
        settings: _on,
        client: client,
      );

      expect(
        await telemetry.capture(
          'translate_done',
          properties: <String, Object?>{'segments': 12},
        ),
        isTrue,
      );
      expect(client.uri.toString(), 'https://eu.i.posthog.com/capture');
      final Map<String, dynamic> body =
          jsonDecode(client.body) as Map<String, dynamic>;
      expect(body['api_key'], 'phc_test');
      expect(body['event'], 'translate_done');
      expect(body['distinct_id'], 'anon-1');
      expect((body['properties'] as Map<String, dynamic>)['segments'], 12);
    });

    test('host 带路径时也能拼出 capture 地址', () async {
      final _FakeClient client = _FakeClient();
      await TelemetryClient(
        settings: _on.copyWith(host: 'https://example.com/ingest'),
        client: client,
      ).capture('e');
      expect(client.uri.toString(), 'https://example.com/ingest/capture');
    });

    test('HTTP 失败时返回 false 且不抛', () async {
      final _FakeClient client = _FakeClient(statusCode: 500);
      expect(
        await TelemetryClient(
          settings: _on,
          client: client,
        ).capture('e'),
        isFalse,
      );
    });

    test('属性里的密钥字段整个替换成占位符', () async {
      final _FakeClient client = _FakeClient();
      await TelemetryClient(settings: _on, client: client).capture(
        'e',
        properties: <String, Object?>{
          'apiKey': 'sk-real-secret',
          'endpoint': 'https://api.openai.com/v1/chat/completions',
          'path': '/Users/parado/a.mp4',
        },
      );
      final Map<String, dynamic> properties =
          (jsonDecode(client.body) as Map<String, dynamic>)['properties']
              as Map<String, dynamic>;
      expect(properties['apiKey'], '<secret>');
      expect(properties['path'], '<path>');
      expect(properties['endpoint'], 'https://api.openai.com/v1/chat/completions');
      expect(client.body, isNot(contains('sk-real-secret')));
    });

    test('异常上报只带类型、消息与脱敏栈', () async {
      final _FakeClient client = _FakeClient();
      final bool sent = await TelemetryClient(
        settings: _on,
        client: client,
      ).captureError(
        StateError('打开 /Users/parado/a.mp4 失败'),
        stackTrace: StackTrace.fromString(
          '#0 main (/Users/parado/app/lib/main.dart:1:1)',
        ),
        context: 'library.open',
      );

      expect(sent, isTrue);
      final Map<String, dynamic> body =
          jsonDecode(client.body) as Map<String, dynamic>;
      expect(body['event'], r'$exception');
      final Map<String, dynamic> properties =
          body['properties'] as Map<String, dynamic>;
      expect(properties['error_type'], 'StateError');
      expect(properties['message'], contains('<path>'));
      expect(properties['context'], 'library.open');
      expect(client.body, isNot(contains('parado')));
    });
  });

  group('TelemetryReporter（全局入口）', () {
    tearDown(() => telemetry.disable());

    test('未配置时所有调用都是空操作', () async {
      telemetry.disable();
      expect(telemetry.enabled, isFalse);
      expect(await telemetry.capture('anything'), isFalse);
      expect(await telemetry.captureError(StateError('boom')), isFalse);
    });

    test('配置不可用时等同于关闭', () async {
      telemetry.configure(settings: _on.copyWith(enabled: false));
      expect(telemetry.enabled, isFalse);
    });

    test('上报会带上版本与平台', () async {
      final _FakeClient client = _FakeClient();
      telemetry.configure(
        settings: _on,
        appVersion: '1.2.3',
        platform: 'macos',
        client: client,
      );
      expect(telemetry.enabled, isTrue);

      final bool sent = await telemetry.capture(
        'app_started',
        properties: <String, Object?>{'extra': 'x'},
      );
      expect(sent, isTrue);
      final Map<String, dynamic> body =
          jsonDecode(client.body) as Map<String, dynamic>;
      final Map<String, dynamic> properties =
          body['properties'] as Map<String, dynamic>;
      expect(properties['app_version'], '1.2.3');
      expect(properties['platform'], 'macos');
      expect(properties['extra'], 'x');
    });

    test('崩溃钩子把框架异常接到上报上，且不改变原有处理', () async {
      final _FakeClient client = _FakeClient();
      telemetry.configure(settings: _on, client: client);
      final void Function(FlutterErrorDetails)? savedFlutter =
          FlutterError.onError;
      final bool Function(Object, StackTrace)? savedPlatform =
          PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = savedFlutter;
        PlatformDispatcher.instance.onError = savedPlatform;
      });

      bool previousCalled = false;
      FlutterError.onError = (FlutterErrorDetails details) {
        previousCalled = true;
      };
      installTelemetryErrorHandlers();
      FlutterError.onError!(
        FlutterErrorDetails(exception: StateError('build boom')),
      );
      await Future<void>.delayed(Duration.zero);

      expect(previousCalled, isTrue, reason: '不能吃掉原有的错误处理');
      expect(client.body, contains('build boom'));
    });

    test('崩溃钩子也接 isolate 层的未捕获异常', () async {
      final _FakeClient client = _FakeClient();
      telemetry.configure(settings: _on, client: client);
      final bool Function(Object, StackTrace)? savedPlatform =
          PlatformDispatcher.instance.onError;
      addTearDown(() => PlatformDispatcher.instance.onError = savedPlatform);
      PlatformDispatcher.instance.onError = null;
      installTelemetryErrorHandlers();

      final bool handled = PlatformDispatcher.instance.onError!(
        StateError('isolate boom'),
        StackTrace.current,
      );
      await Future<void>.delayed(Duration.zero);

      // 没处理过就交回框架默认行为：必须返回 false。
      expect(handled, isFalse);
      expect(client.body, contains('isolate boom'));
    });
  });

  group('控制器接线', () {
    tearDown(() => telemetry.disable());

    test('解码失败会把错误上报且不带真实路径', () async {
      final _FakeClient client = _FakeClient();
      telemetry.configure(settings: _on, appVersion: '1.2.3', client: client);
      final TranscribeController controller = TranscribeController(
        decoder: _ThrowingDecoder(),
        telemetry: telemetry,
      );
      addTearDown(controller.shutdown);

      await controller.transcribeFile('/tmp/nope.wav');
      await Future<void>.delayed(Duration.zero);

      expect(client.calls, 1);
      expect(controller.errorText, '解码失败');
      final Map<String, dynamic> body =
          jsonDecode(client.body) as Map<String, dynamic>;
      expect(body['event'], r'$exception');
      final Map<String, dynamic> properties =
          body['properties'] as Map<String, dynamic>;
      expect(properties['context'], 'asr_decode');
      expect(properties['error_type'], 'AudioDecodeException');
      // 路径必须被脱敏，且不能带出用户名。
      expect(client.body, isNot(contains('parado')));
      expect(client.body, isNot(contains('secret.m4a')));
    });

    test('没传上报实例时完全不发请求', () async {
      final _FakeClient client = _FakeClient();
      telemetry.configure(settings: _on, client: client);
      final TranscribeController controller = TranscribeController(
        decoder: _ThrowingDecoder(),
      );
      addTearDown(controller.shutdown);

      await controller.transcribeFile('/tmp/nope.wav');
      await Future<void>.delayed(Duration.zero);
      expect(client.calls, 0);
    });
  });
}
