import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/diagnostics/feedback_center.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/feedback_dialog.dart';

class _RecordingClient extends http.BaseClient {
  _RecordingClient(this.respond);

  final http.Response Function(http.BaseRequest request) respond;

  final List<String> bodies = <String>[];
  final List<Uri> urls = <Uri>[];
  final List<Map<String, String>> headers = <Map<String, String>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    urls.add(request.url);
    headers.add(Map<String, String>.from(request.headers));
    final String body = await request.finalize().bytesToString();
    bodies.add(body);
    final http.Response response = respond(request);
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable(<List<int>>[response.bodyBytes]),
      response.statusCode,
      request: request,
    );
  }
}

/// 内存版偏好存储，避免单测依赖平台 channel。
class _MemoryPreferences implements PreferenceStore {
  final Map<String, Object?> values = <String, Object?>{};

  @override
  Future<String?> readString(String key) async => values[key] as String?;

  @override
  Future<bool?> readBool(String key) async => values[key] as bool?;

  @override
  Future<int?> readInt(String key) async => values[key] as int?;

  @override
  Future<double?> readDouble(String key) async => values[key] as double?;

  @override
  Future<void> writeString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    values[key] = value;
  }

  @override
  Future<void> writeInt(String key, int value) async {
    values[key] = value;
  }

  @override
  Future<void> writeDouble(String key, double value) async {
    values[key] = value;
  }
}

void main() {
  test('正文太短或邮箱不像邮箱时会被拦下', () {
    expect(
      const FeedbackDraft(message: '不行').validate(),
      contains('至少写'),
    );
    expect(
      const FeedbackDraft(message: '这里有个问题', contact: '不是邮箱').validate(),
      contains('邮箱'),
    );
    expect(
      const FeedbackDraft(message: '这里有个问题', contact: 'a@b.com').validate(),
      isNull,
    );
    expect(const FeedbackDraft(message: '这里有个问题').validate(), isNull);
  });

  test('正文超长会被拦下', () {
    expect(
      FeedbackDraft(message: '长' * (FeedbackDraft.maxMessageLength + 1))
          .validate(),
      contains('最多'),
    );
  });

  test('没配地址时直接拒绝，不发请求', () async {
    final FeedbackCenter center = FeedbackCenter(
      endpoint: '',
      client: _RecordingClient(
        (_) => http.Response('{}', 200),
      ),
    );
    final FeedbackResult result = await center.send(
      const FeedbackDraft(message: '播放 4K 视频时字幕会错位'),
    );
    expect(result, isA<FeedbackRejected>());
    expect((result as FeedbackRejected).message, contains('接收地址'));
  });

  test('非 http 地址会被拒绝', () async {
    final FeedbackCenter center = FeedbackCenter(
      endpoint: 'ftp://example.com/feedback',
      client: _RecordingClient((_) => http.Response('{}', 200)),
    );
    final FeedbackResult result = await center.send(
      const FeedbackDraft(message: '播放 4K 视频时字幕会错位'),
    );
    expect(result, isA<FeedbackRejected>());
  });

  test('提交成功会带上版本、平台与类型', () async {
    final _RecordingClient client = _RecordingClient(
      (_) => http.Response('{"ticket":"FB-42"}', 200),
    );
    final FeedbackCenter center = FeedbackCenter(
      endpoint: 'https://example.com/api/feedback',
      appVersion: '1.0.5+5',
      platform: 'macos',
      diagnostics: const <String, Object?>{'asr_language': 'zh'},
      client: client,
    );
    final FeedbackResult result = await center.send(
      const FeedbackDraft(
        kind: FeedbackKind.feature,
        message: '希望支持导出 SRT',
        contact: 'me@example.com',
      ),
    );

    expect(result, isA<FeedbackAccepted>());
    expect((result as FeedbackAccepted).ticket, 'FB-42');
    expect(client.urls.single.host, 'example.com');
    // ignore: avoid_print
    print('HEADERS=${client.headers.single}');
    final Map<String, Object?> body =
        jsonDecode(client.bodies.single) as Map<String, Object?>;
    expect(body['kind'], 'feature');
    expect(body['message'], '希望支持导出 SRT');
    expect(body['contact'], 'me@example.com');
    expect(body['app_version'], '1.0.5+5');
    expect(body['platform'], 'macos');
    expect(body['diagnostics'], <String, Object?>{'asr_language': 'zh'});
  });

  test('关掉诊断信息就不带 diagnostics 字段', () async {
    final _RecordingClient client = _RecordingClient(
      (_) => http.Response('ok', 200),
    );
    final FeedbackCenter center = FeedbackCenter(
      endpoint: 'https://example.com/api/feedback',
      diagnostics: const <String, Object?>{'num_threads': 4},
      client: client,
    );
    await center.send(
      const FeedbackDraft(
        message: '导出成片时直接闪退，日志里是空指针',
        includeDiagnostics: false,
      ),
    );
    final Map<String, Object?> body =
        jsonDecode(client.bodies.single) as Map<String, Object?>;
    expect(body.containsKey('diagnostics'), isFalse);
  });

  test('服务端报错时给出状态码', () async {
    final FeedbackCenter center = FeedbackCenter(
      endpoint: 'https://example.com/api/feedback',
      client: _RecordingClient((_) => http.Response('nope', 500)),
    );
    final FeedbackResult result = await center.send(
      const FeedbackDraft(
        message: '导出成片时直接闪退，日志里是空指针',
      ),
    );
    expect(result, isA<FeedbackRejected>());
    expect((result as FeedbackRejected).message, contains('500'));
  });

  test('网络异常时不会抛出，转成拒绝原因', () async {
    final FeedbackCenter center = FeedbackCenter(
      endpoint: 'https://example.com/api/feedback',
      client: _RecordingClient((_) => throw const SocketException('断网')),
    );
    final FeedbackResult result = await center.send(
      const FeedbackDraft(
        message: '导出成片时直接闪退，日志里是空指针',
      ),
    );
    expect(result, isA<FeedbackRejected>());
  });

  test('反馈配置可存可读', () async {
    final _MemoryPreferences prefs = _MemoryPreferences();
    final FeedbackSettingsStore store = FeedbackSettingsStore(
      preferences: prefs,
    );
    expect((await store.load()).endpoint, isEmpty);
    await store.save(
      const FeedbackSettings(
        endpoint: 'https://example.com/api/feedback',
        includeDiagnostics: false,
      ),
    );
    final FeedbackSettings loaded = await store.load();
    expect(loaded.endpoint, 'https://example.com/api/feedback');
    expect(loaded.includeDiagnostics, isFalse);
    expect(loaded.isConfigured, isTrue);
  });

  testWidgets('反馈窗口：写正文后提交，成功会显示工单号', (WidgetTester tester) async {
    final _RecordingClient client = _RecordingClient(
      (_) => http.Response('{"ticket":"FB-7"}', 200),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeedbackDialog(
            center: FeedbackCenter(
              endpoint: 'https://example.com/api/feedback',
              appVersion: '1.0.5+5',
              platform: 'macos',
              client: client,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('feedbackSendButton')), findsOneWidget);
    // 正文太短时提交按钮不可点。
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('feedbackSendButton')),
          )
          .onPressed,
      isNull,
    );

    await tester.enterText(
      find.byKey(const Key('feedbackMessage')),
      '播放 4K 视频时字幕会错位，重启后依旧',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('feedbackSendButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(client.bodies, hasLength(1));
    expect(find.byKey(const Key('feedbackStatus')), findsOneWidget);
    expect(find.text('已提交，工单号 FB-7'), findsOneWidget);
  });

  testWidgets('反馈窗口：没配地址时给出提示且不发请求', (WidgetTester tester) async {
    final _RecordingClient client = _RecordingClient(
      (_) => http.Response('{}', 200),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeedbackDialog(
            center: FeedbackCenter(endpoint: '', client: client),
          ),
        ),
      ),
    );
    expect(find.textContaining('（未配置，请先在设置里填写）'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('feedbackMessage')),
      '播放 4K 视频时字幕会错位',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('feedbackSendButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(client.bodies, isEmpty);
    expect(find.textContaining('还没有配置反馈接收地址'), findsOneWidget);
  });

  testWidgets('反馈窗口：诊断开关按传入的偏好播种', (WidgetTester tester) async {
    final _RecordingClient client = _RecordingClient(
      (_) => http.Response('{}', 200),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeedbackDialog(
            center: FeedbackCenter(
              endpoint: 'https://example.com/api/feedback',
              platform: 'macos',
              diagnostics: const <String, Object?>{'asr_language': 'zh'},
              client: client,
            ),
            includeDiagnostics: false,
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('feedbackIncludeDiagnostics')),
          )
          .value,
      isFalse,
      reason: '应播种已保存的「不附带诊断信息」',
    );

    await tester.enterText(
      find.byKey(const Key('feedbackMessage')),
      '播放 4K 视频时字幕会错位',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('feedbackSendButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(client.bodies, hasLength(1));
    expect(client.bodies.single, isNot(contains('asr_language')));
  });
}
