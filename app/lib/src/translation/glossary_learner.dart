/// 术语表自学习：把字幕里的专有名词交给模型抽成「原词=译词」，并入用户术语表。
///
/// 只在一次翻译跑完之后触发（由播放列表协调器挂钩），每个视频最多学一次；
/// 失败永远静默跳过 —— 学习是锦上添花，绝不能影响翻译主流程。
/// 术语表会进入翻译的缓存指纹，学出来的词条对后续视频的翻译同样生效。
library;

import 'dart:convert';

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/translation/openai_text_completion.dart';

/// 造一个术语抽取用的补全客户端。测试注入替身工厂，不发真实请求。
typedef GlossaryLlmFactory =
    TextCompletionClient Function({
      required String apiKey,
      required String endpoint,
      required String model,
      required Map<String, String> customHeaders,
    });

/// 默认工厂：走用户已配置的 OpenAI 兼容翻译端点。
TextCompletionClient createGlossaryLlm({
  required String apiKey,
  required String endpoint,
  required String model,
  required Map<String, String> customHeaders,
}) {
  return OpenAiCompatibleTextCompletion(
    apiKey: apiKey,
    endpoint: endpoint,
    model: model,
    systemPrompt: kGlossarySystemPrompt,
    customHeaders: customHeaders,
  );
}

/// 术语抽取的 system 提示词。
const String kGlossarySystemPrompt =
    '你是字幕翻译与术语管理助手。请从给出的字幕文本中挑出值得固定译法的专有名词：'
    '人名、作品名、品牌、组织、网络俚语、缩写、专业术语。'
    '只返回 JSON 数组，每项形如 {"source":"原文词","target":"目标语言译法"}，'
    '不要解释、不要 Markdown、不要代码围栏。source 必须是字幕里原样出现的词。';

/// 一次学习的结果。
class GlossaryLearning {
  const GlossaryLearning({required this.glossary, required this.added});

  /// 合并后的完整术语表（已有词条 + 本次新增）。
  final Map<String, String> glossary;

  /// 本次新增的原词（按添加顺序）。
  final List<String> added;

  bool get isEmpty => added.isEmpty;
}

/// 从字幕里抽专有名词并并入已有术语表。
class GlossaryLearner {
  const GlossaryLearner({required this.client});

  final TextCompletionClient client;

  /// 术语表总条数上限；到顶后不再新增（已有词条永远保留）。
  static const int maxTerms = 200;

  /// 一次最多新增多少条，防止模型一口气塞爆术语表。
  static const int maxNewTermsPerRun = 40;

  /// 单次交给模型的字幕文本上限（字符）。
  static const int maxTranscriptChars = 6000;

  /// 抽取并合并。[existing] 是用户当前术语表（原词 → 译词）。
  /// 输出不可解析时抛 [FormatException]，由调用方决定跳过。
  Future<GlossaryLearning> learn({
    required List<Segment> segments,
    required Map<String, String> existing,
    required String targetLanguage,
  }) async {
    final List<String> lines = <String>[];
    int budget = maxTranscriptChars;
    for (final Segment segment in segments) {
      final String text = segment.text.trim();
      if (text.isEmpty) continue;
      if (text.length > budget) break;
      budget -= text.length + 1;
      lines.add(text);
    }
    if (lines.isEmpty || existing.length >= maxTerms) {
      return GlossaryLearning(glossary: existing, added: const <String>[]);
    }
    final String transcript = lines.join('\n');
    final String lowerTranscript = transcript.toLowerCase();
    final StringBuffer prompt = StringBuffer();
    prompt.writeln('目标语言：$targetLanguage。');
    if (existing.isNotEmpty) {
      prompt.writeln('术语表中已有的原词（不要再挑）：${existing.keys.join('、')}。');
    }
    prompt.writeln('字幕文本：');
    prompt.writeln(transcript);
    final String raw = await client.complete(prompt.toString());

    final int start = raw.indexOf('[');
    final int end = raw.lastIndexOf(']');
    if (start < 0 || end <= start) {
      throw const FormatException('术语抽取结果里没有 JSON 数组');
    }
    final Object? decoded = jsonDecode(raw.substring(start, end + 1));
    if (decoded is! List) {
      throw const FormatException('术语抽取结果不是 JSON 数组');
    }

    final Map<String, String> merged = <String, String>{...existing};
    final List<String> added = <String>[];
    for (final Object? entry in decoded) {
      if (added.length >= maxNewTermsPerRun) break;
      if (merged.length >= maxTerms) break;
      if (entry is! Map<String, dynamic>) continue;
      final Object? source = entry['source'];
      final Object? target = entry['target'];
      if (source is! String || target is! String) continue;
      final String sourceText = source.trim();
      final String targetText = target.trim();
      if (sourceText.isEmpty || targetText.isEmpty) continue;
      if (sourceText.length > 60 || targetText.length > 120) continue;
      // 原文与译文完全一样（词本身就是目标语言）没有学习价值。
      if (sourceText == targetText) continue;
      // 模型偶尔会编造字幕里没有的词；只收原样出现过的。
      if (!transcript.contains(sourceText) &&
          !lowerTranscript.contains(sourceText.toLowerCase())) {
        continue;
      }
      if (merged.containsKey(sourceText)) continue;
      merged[sourceText] = targetText;
      added.add(sourceText);
    }
    return GlossaryLearning(glossary: merged, added: added);
  }
}
