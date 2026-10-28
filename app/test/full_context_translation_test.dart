import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';

void main() {
  test('ApiTranslationProvider 正确组装 FullContext 前后文参考并发送', () async {
    Map<String, dynamic>? capturedBody;

    final http.Client client = MockClient((http.Request request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      final List<dynamic> messages = capturedBody!['messages'] as List<dynamic>;
      final Map<String, dynamic> userContent =
          jsonDecode(messages[1]['content']) as Map<String, dynamic>;
      final List<dynamic> texts = userContent['texts'] as List<dynamic>;

      // 返回与 texts 数量一致的模拟译文
      final List<String> translations =
          texts.map((t) => '译: $t').toList();
      return http.Response(
        jsonEncode(<String, dynamic>{
          'choices': <Map<String, dynamic>>[
            <String, dynamic>{
              'message': <String, dynamic>{
                'content': jsonEncode(translations),
              },
            },
          ],
        }),
        200,
        headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
      );
    });

    final ApiTranslationProvider provider = ApiTranslationProvider(
      apiKey: 'test-key',
      client: client,
    );

    final List<String> result = await provider.translateWithContext(
      <String>['当前待译第一句', '当前待译第二句'],
      to: 'zh-Hans',
      contextBefore: <String>['上文参考 A', '上文参考 B'],
      contextAfter: <String>['下文参考 C'],
    );

    expect(result, <String>['译: 当前待译第一句', '译: 当前待译第二句']);
    expect(capturedBody, isNotNull);

    final List<dynamic> messages = capturedBody!['messages'] as List<dynamic>;
    final Map<String, dynamic> userContent =
        jsonDecode(messages[1]['content']) as Map<String, dynamic>;

    expect(userContent['context_before'], <String>['上文参考 A', '上文参考 B']);
    expect(userContent['texts'], <String>['当前待译第一句', '当前待译第二句']);
    expect(userContent['context_after'], <String>['下文参考 C']);
  });

  test('translateResult 自动向支持 FullContext 的服务商注入滑动窗口上下文', () async {
    final List<List<String>> recordedBefore = <List<String>>[];
    final List<List<String>> recordedTexts = <List<String>>[];
    final List<List<String>> recordedAfter = <List<String>>[];

    final _RecordingFullContextProvider provider =
        _RecordingFullContextProvider((texts, before, after) {
      recordedTexts.add(texts);
      recordedBefore.add(before);
      recordedAfter.add(after);
    });

    final List<Segment> testSegments = List<Segment>.generate(
      10,
      (int i) => Segment(
        text: '句子 $i',
        start: i * 2.0,
        end: (i + 1) * 2.0,
        index: i,
      ),
    );

    final TranscriptionResult source = TranscriptionResult(
      language: 'ja',
      duration: 20.0,
      segments: testSegments,
    );

    // 每次处理 4 句
    final TranscriptionResult translated = await translateResult(
      source,
      provider,
      to: 'zh-Hans',
      batchSize: 4,
    );

    expect(translated.segments.length, 10);
    expect(translated.segments.first.translation, '译：句子 0');

    // 校验第 1 批 (0..3): 前文为空，后文为后序句子
    expect(recordedBefore[0], isEmpty);
    expect(recordedTexts[0], <String>['句子 0', '句子 1', '句子 2', '句子 3']);
    expect(recordedAfter[0], isNotEmpty);

    // 校验第 2 批 (4..7): 前文包含句子 0..3
    expect(recordedBefore[1], contains('句子 0'));
    expect(recordedBefore[1], contains('句子 3'));
    expect(recordedTexts[1], <String>['句子 4', '句子 5', '句子 6', '句子 7']);

    // 校验第 3 批 (8..9): 后文为空
    expect(recordedAfter[2], isEmpty);
  });
}

class _RecordingFullContextProvider
    implements ClosableTranslationProvider, FullContextTranslationProvider {
  _RecordingFullContextProvider(this.onRecord);

  final void Function(
    List<String> texts,
    List<String> before,
    List<String> after,
  ) onRecord;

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
    onRecord(texts, contextBefore, contextAfter);
    return texts.map((t) => '译：$t').toList();
  }

  @override
  void close() {}
}
