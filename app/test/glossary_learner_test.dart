import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/glossary_learner.dart';
import 'package:vsasr_app/src/translation/openai_text_completion.dart';

class _FakeLlm implements TextCompletionClient {
  _FakeLlm(this.reply);

  final String reply;
  String? lastPrompt;
  int calls = 0;

  @override
  Future<String> complete(String prompt) async {
    calls++;
    lastPrompt = prompt;
    return reply;
  }

  @override
  void close() {}
}

List<Segment> _segments(List<String> texts) => <Segment>[
  for (int i = 0; i < texts.length; i++)
    Segment(text: texts[i], start: i * 2.0, end: i * 2.0 + 1.5),
];

void main() {
  test('抽出术语并入已有表，过滤幻觉词、重复项与无效项', () async {
    final _FakeLlm llm = _FakeLlm(
      jsonEncode(<Map<String, String>>[
        <String, String>{'source': '阿凡达', 'target': 'Avatar'},
        <String, String>{'source': '潘多拉', 'target': 'Pandora'},
        <String, String>{'source': '不存在的词', 'target': 'Nowhere'},
        <String, String>{'source': '阿凡达', 'target': 'Avatar 2'},
        <String, String>{'source': '', 'target': '空'},
        <String, String>{'source': '纳美', 'target': '纳美'},
      ]),
    );
    final GlossaryLearning learning = await GlossaryLearner(client: llm).learn(
      segments: _segments(<String>['昨天看了阿凡达', '潘多拉的风景很美', '纳美族人出现了']),
      existing: <String, String>{'已有词': 'Exists'},
      targetLanguage: '英语',
    );

    expect(llm.calls, 1);
    expect(llm.lastPrompt, contains('目标语言：英语'));
    expect(llm.lastPrompt, contains('已有的原词'));
    // 「不存在的词」是幻觉（字幕里没有）、重复项、空项、同文同译都要滤掉。
    expect(learning.added, <String>['阿凡达', '潘多拉']);
    expect(learning.glossary['阿凡达'], 'Avatar');
    expect(learning.glossary['潘多拉'], 'Pandora');
    expect(learning.glossary.containsKey('不存在的词'), isFalse);
    expect(learning.glossary.containsKey('纳美'), isFalse);
    // 已有词条永远保留。
    expect(learning.glossary['已有词'], 'Exists');
    expect(learning.isEmpty, isFalse);
  });

  test('大小写不同也算在字幕里出现过', () async {
    final _FakeLlm llm = _FakeLlm(
      '[{"source":"sensevoice","target":"SenseVoice 语音模型"}]',
    );
    final GlossaryLearning learning = await GlossaryLearner(client: llm).learn(
      segments: _segments(<String>['SenseVoice 又快又准']),
      existing: const <String, String>{},
      targetLanguage: '简体中文',
    );
    expect(learning.added, <String>['sensevoice']);
  });

  test('单次新增封顶 maxNewTermsPerRun 条', () async {
    final List<Map<String, String>> entries = <Map<String, String>>[];
    final List<String> texts = <String>[];
    for (int i = 0; i < 50; i++) {
      entries.add(<String, String>{'source': '术语$i', 'target': 'term-$i'});
      texts.add('这里出现了术语$i的用法');
    }
    final GlossaryLearning learning = await GlossaryLearner(
      client: _FakeLlm(jsonEncode(entries)),
    ).learn(
      segments: _segments(texts),
      existing: const <String, String>{},
      targetLanguage: '英语',
    );

    expect(learning.added, hasLength(GlossaryLearner.maxNewTermsPerRun));
    expect(learning.added.first, '术语0');
    expect(learning.added.last, '术语39');
  });

  test('术语表到上限后不再调模型', () async {
    final Map<String, String> existing = <String, String>{
      for (int i = 0; i < GlossaryLearner.maxTerms; i++) '词$i': 'term-$i',
    };
    final _FakeLlm llm = _FakeLlm('[]');
    final GlossaryLearning learning = await GlossaryLearner(client: llm).learn(
      segments: _segments(<String>['随便什么内容']),
      existing: existing,
      targetLanguage: '英语',
    );
    expect(llm.calls, 0);
    expect(learning.isEmpty, isTrue);
    expect(learning.glossary.length, GlossaryLearner.maxTerms);
  });

  test('没有可用字幕时不调模型', () async {
    final _FakeLlm llm = _FakeLlm('[]');
    final GlossaryLearning learning = await GlossaryLearner(client: llm).learn(
      segments: _segments(<String>['   ', '']),
      existing: const <String, String>{},
      targetLanguage: '英语',
    );
    expect(llm.calls, 0);
    expect(learning.isEmpty, isTrue);
  });

  test('模型输出不可解析时抛 FormatException，由调用方跳过', () async {
    final GlossaryLearner learner = GlossaryLearner(
      client: _FakeLlm('抱歉，我无法完成这个请求'),
    );
    await expectLater(
      learner.learn(
        segments: _segments(<String>['阿凡达']),
        existing: const <String, String>{},
        targetLanguage: '英语',
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('超长字幕按字符预算截断，只把前段交给模型', () async {
    // 每段约 164 字符，40 段远超 6000 字符预算。
    final List<String> texts = <String>[
      for (int i = 0; i < 40; i++)
        '第$i段${List<String>.filled(80, '内容').join()}',
    ];
    final _FakeLlm llm = _FakeLlm('[]');
    await GlossaryLearner(client: llm).learn(
      segments: _segments(texts),
      existing: const <String, String>{},
      targetLanguage: '英语',
    );
    expect(llm.calls, 1);
    expect(llm.lastPrompt, contains('第0段'));
    expect(llm.lastPrompt, isNot(contains('第39段')));
    expect(
      llm.lastPrompt!.length,
      lessThan(GlossaryLearner.maxTranscriptChars + 500),
    );
  });
}
