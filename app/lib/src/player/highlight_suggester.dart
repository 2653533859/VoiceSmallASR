/// 自动挑高光片段。
///
/// 两条路：
/// 1. **规则打分**（[HeuristicHighlightSuggester]）：不联网、不看内容语义，
///    按语速、强调句、标点与句子边界对齐挑窗口。任何情况下都能出结果。
/// 2. **模型挑**（[LlmHighlightSuggester]）：把带时间轴的稿子交给 OpenAI 兼容
///    接口，让它挑最有信息量的段落。失败（没配 Key / 超时 / 返回不合格式）
///    一律回落到规则打分，绝不因为"AI 不可用"就没有建议。
///
/// Vimpo 的同类能力靠它自带的 LLM 通道；这里复用用户已经配好的
/// 翻译服务端点（同为 OpenAI Chat Completions），不额外引入配置。
library;

import 'dart:convert';

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/translation/openai_text_completion.dart';

/// 一个候选高光片段。
class HighlightSuggestion {
  const HighlightSuggestion({
    required this.start,
    required this.end,
    required this.score,
    required this.reason,
    this.title,
  });

  final Duration start;
  final Duration end;

  /// 0~1 的相对分。只用于排序，不同来源的分数不具可比性。
  final double score;

  /// 为什么挑它：给用户看的中文说明。
  final String reason;

  /// 模型给的短标题（规则通道没有）。
  final String? title;

  Duration get duration => end - start;

  LibraryClip toClip({String? label}) => LibraryClip(
    start: start,
    end: end,
    label: label ?? title ?? reason,
  );
}

/// 一次建议的结果。
class HighlightSuggestions {
  const HighlightSuggestions({
    required this.items,
    required this.source,
    this.note,
  });

  final List<HighlightSuggestion> items;

  /// 出结果的通道：`llm` 或 `heuristic`。
  final String source;

  /// 给用户看的补充说明，例如模型不可用时的回落原因。
  final String? note;

  bool get isEmpty => items.isEmpty;
}

/// 挑片段的参数。
class HighlightRequest {
  const HighlightRequest({
    required this.result,
    required this.duration,
    this.maxSuggestions = 3,
    this.window = const Duration(seconds: 45),
    this.step = const Duration(seconds: 5),
    this.minDuration = const Duration(seconds: 10),
  });

  /// 带时间轴的稿子。
  final TranscriptionResult result;

  /// 媒体总时长。比稿子末尾更可信（末尾可能有静音）。
  final Duration duration;

  final int maxSuggestions;

  /// 候选窗口长度。
  final Duration window;

  /// 滑窗步长。
  final Duration step;

  /// 短于这个时长的候选直接丢掉。
  final Duration minDuration;
}

/// 强调/转折/结论类表达的词表。中英日韩都收了一点，够用即可。
const Set<String> kHighlightKeywords = <String>{
  '怎么', '如何', '关键', '重点', '最重要', '注意', '总结', '结论', '其实',
  '但是', '不过', '然而', '没想到', '惊喜', '第一次', '终于', '一定', '必须',
  '为什么', '秘密', '技巧', '方法', '建议', '推荐', '警告', '错误',
  'why', 'how', 'key', 'important', 'must', 'never', 'always', 'actually',
  'however', 'secret', 'tip', 'best', 'worst', 'amazing', 'finally',
};

/// 规则打分：语速 + 强调句 + 标点 + 句子边界对齐。
///
/// 内部一律用秒算（[Segment.start] 本身就是秒），只在产出时转回 [Duration]。
class HeuristicHighlightSuggester {
  const HeuristicHighlightSuggester();

  /// 起止与句子边界相差不超过这么多秒，就算"贴着边界"。
  static const double _boundaryTolerance = 1.0;

  /// 候选至少要达到最优窗口分数的这个比例，才值得呈现给用户。
  static const double _minScoreRatio = 0.5;

  HighlightSuggestions suggest(HighlightRequest request) {
    final List<Segment> segments = request.result.segments
        .where((Segment segment) => segment.end > segment.start)
        .toList(growable: false);
    final double total = request.duration.inMicroseconds / 1000000;
    if (segments.isEmpty || total <= 0) {
      return const HighlightSuggestions(
        items: <HighlightSuggestion>[],
        source: 'heuristic',
      );
    }

    final double window = request.window.inMicroseconds / 1000000;
    final double step = request.step <= Duration.zero
        ? 5.0
        : request.step.inMicroseconds / 1000000;
    final double span = window > total ? total : window;
    final double minSeconds = request.minDuration.inMicroseconds / 1000000;

    final List<_Candidate> candidates = <_Candidate>[];
    for (double start = 0; start + span <= total + 0.001; start += step) {
      final double end = start + span;
      final _WindowStats stats = _measure(segments, start, end);
      if (stats.speechSeconds <= 0) continue;
      final double score = _score(stats);
      if (score <= 0) continue;
      candidates.add(
        _Candidate(start: start, end: end, score: score, stats: stats),
      );
    }
    if (candidates.isEmpty) {
      // 视频比窗口还短：整段就是候选。
      final _WindowStats stats = _measure(segments, 0, total);
      candidates.add(
        _Candidate(start: 0, end: total, score: _score(stats), stats: stats),
      );
    }

    // 同分时先要对齐句子边界的，再要时间靠前的。Dart 的 sort 不稳定，
    // 不显式定序的话，等价窗口谁排前面是随机的，结果就没法复现。
    candidates.sort((_Candidate a, _Candidate b) {
      final int byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final int byAlignment =
          (a.stats.boundaryAligned ? 1 : 0).compareTo(b.stats.boundaryAligned ? 1 : 0);
      if (byAlignment != 0) return byAlignment;
      return a.start.compareTo(b.start);
    });

    // 只保留跟最优窗口同一量级的候选。否则素材本身平淡时也会凑满 3 条，
    // 推给用户一堆"相对没那么差"的片段，等于没有建议。
    final double bestScore = candidates.first.score;
    final double keepAbove = bestScore * _minScoreRatio;

    final List<HighlightSuggestion> picked = <HighlightSuggestion>[];
    for (final _Candidate candidate in candidates) {
      if (picked.length >= request.maxSuggestions) break;
      if (candidate.score < keepAbove) break;
      if (candidate.end - candidate.start < minSeconds) continue;
      final bool overlaps = picked.any(
        (HighlightSuggestion item) =>
            _seconds(item.start) < candidate.end &&
            _seconds(item.end) > candidate.start,
      );
      if (overlaps) continue;
      picked.add(
        HighlightSuggestion(
          start: _duration(candidate.start),
          end: _duration(candidate.end),
          score: candidate.score,
          reason: candidate.stats.reason(),
        ),
      );
    }
    picked.sort(
      (HighlightSuggestion a, HighlightSuggestion b) => a.start.compareTo(b.start),
    );
    return HighlightSuggestions(items: picked, source: 'heuristic');
  }

  /// 各分项加权。语速是最稳定的信号，强调句与标点其次，边界对齐只做微调。
  ///
  /// 三项一律**按秒归一化**：窗口长度不同不该影响"多密才算密"。
  /// 早先按"命中次数"封顶，结果一个 45 秒窗口里出现 3 个关键词就满分，
  /// 任何带点口号的铺垫段都能白拿 0.45 的权重，真正的密段反而被淹没。
  /// 饱和线取的是经验值：中文口播匀速大约 3~4 字/秒，密到 10 字/秒基本
  /// 就是不停顿的输出了。
  double _score(_WindowStats stats) {
    final double width = stats.width <= 0 ? 1.0 : stats.width;
    final double density = (stats.charsPerSecond / _fullCharsPerSecond).clamp(
      0.0,
      1.0,
    );
    final double emphasis = (stats.keywordHits / width / _fullKeywordsPerSecond)
        .clamp(0.0, 1.0);
    final double punct =
        (stats.strongPunctuation / width / _fullPunctPerSecond).clamp(0.0, 1.0);
    final double alignment = stats.boundaryAligned ? 1.0 : 0.0;
    return density * 0.45 + emphasis * 0.3 + punct * 0.15 + alignment * 0.1;
  }

  /// 语速、强调、标点的满分门限，含义见 [_score]。
  static const double _fullCharsPerSecond = 10;
  static const double _fullKeywordsPerSecond = 1.5;
  static const double _fullPunctPerSecond = 0.5;

  _WindowStats _measure(List<Segment> segments, double start, double end) {
    int chars = 0;
    int keywordHits = 0;
    int strongPunctuation = 0;
    double speechSeconds = 0;
    bool boundaryAligned = false;
    for (final Segment segment in segments) {
      if (segment.end <= start || segment.start >= end) continue;
      final double overlapEnd = segment.end < end ? segment.end : end;
      final double overlapStart = segment.start > start ? segment.start : start;
      speechSeconds += overlapEnd - overlapStart;
      final String text = segment.text;
      chars += text.trim().length;
      final String lower = text.toLowerCase();
      for (final String keyword in kHighlightKeywords) {
        if (lower.contains(keyword)) keywordHits++;
      }
      strongPunctuation += RegExp(r'[!?！？]').allMatches(text).length;
      // 起止都贴着句子边界，剪出来不会半句话开头。
      if ((segment.start - start).abs() <= _boundaryTolerance &&
          (segment.end - end).abs() <= _boundaryTolerance) {
        boundaryAligned = true;
      }
    }
    final double width = end - start;
    return _WindowStats(
      width: width,
      speechSeconds: speechSeconds,
      charsPerSecond: width <= 0 ? 0 : chars / width,
      keywordHits: keywordHits,
      strongPunctuation: strongPunctuation,
      boundaryAligned: boundaryAligned,
    );
  }

  static double _seconds(Duration value) => value.inMicroseconds / 1000000;

  static Duration _duration(double seconds) =>
      Duration(milliseconds: (seconds * 1000).round());
}

class _Candidate {
  const _Candidate({
    required this.start,
    required this.end,
    required this.score,
    required this.stats,
  });

  /// 起止秒数。
  final double start;
  final double end;
  final double score;
  final _WindowStats stats;
}

class _WindowStats {
  const _WindowStats({
    required this.width,
    required this.speechSeconds,
    required this.charsPerSecond,
    required this.keywordHits,
    required this.strongPunctuation,
    required this.boundaryAligned,
  });

  /// 窗口长度（秒）。分项按秒归一化时用。
  final double width;

  final double speechSeconds;
  final double charsPerSecond;
  final int keywordHits;
  final int strongPunctuation;
  final bool boundaryAligned;

  String reason() {
    final List<String> parts = <String>[];
    parts.add('语速约 ${charsPerSecond.toStringAsFixed(1)} 字/秒');
    if (keywordHits > 0) parts.add('含 $keywordHits 处强调/转折表达');
    if (strongPunctuation > 0) parts.add('$strongPunctuation 处感叹或疑问');
    if (boundaryAligned) parts.add('起止对齐句子边界');
    return parts.join('，');
  }
}

/// 模型侧的最小契约，与术语表学习共用同一份文本补全接口。测试可注入替身。
typedef HighlightLlmClient = TextCompletionClient;

/// OpenAI 兼容的高光挑选客户端（Chat Completions / Responses 双协议）。
///
/// 与翻译共用同一类端点，但用的是自己的 system 提示词 —— 翻译的提示词要求
/// "只返回等长数组"，拿来做挑选会把输出带偏。协议与端点归一化都在
/// [OpenAiCompatibleTextCompletion] 里。
class OpenAiCompatibleHighlightLlm extends OpenAiCompatibleTextCompletion {
  OpenAiCompatibleHighlightLlm({
    required super.apiKey,
    required super.endpoint,
    required super.model,
    super.customHeaders,
    super.client,
    super.timeout,
  }) : super(systemPrompt: _systemPrompt);

  static const String _systemPrompt =
      '你是视频剪辑助手。从带时间轴的稿子里挑出最有信息量、最适合单独成段的片段。'
      '只返回 JSON 数组，每项形如 {"start":秒数,"end":秒数,"title":"短标题","reason":"一句话理由"}，'
      '不要解释、不要 Markdown、不要代码围栏。时间必须落在给定范围内，且 end 大于 start。';
}

/// 让模型挑片段。
class LlmHighlightSuggester {
  const LlmHighlightSuggester({required this.client});

  final HighlightLlmClient client;

  /// 提示词里最多带这么多字符的稿子。按字符而不是段数封顶：
  /// 一小时的视频约上千段，只带前 200 段会让模型看不到后半程。
  static const int _maxPromptChars = 24000;

  Future<HighlightSuggestions> suggest(HighlightRequest request) async {
    final String prompt = _buildPrompt(request);
    final String raw = await client.complete(prompt);
    final List<HighlightSuggestion> items = _parse(
      raw,
      segments: request.result.segments,
      total: request.duration,
      minDuration: request.minDuration,
      max: request.maxSuggestions,
    );
    if (items.isEmpty) {
      throw const FormatException('模型没有给出可用的片段');
    }
    return HighlightSuggestions(items: items, source: 'llm');
  }

  String _buildPrompt(HighlightRequest request) {
    final StringBuffer buffer = StringBuffer();
    buffer.writeln(
      '视频总时长 ${request.duration.inSeconds} 秒，请挑 ${request.maxSuggestions} 个片段，'
      '每个 15~60 秒，互不重叠，按时间顺序排列。'
      '优先选信息密度高、观点明确、脱离上下文也能看懂的段落；'
      '起止尽量贴句子边界，别从半句话中间开始。',
    );
    buffer.writeln('字幕：');
    int budget = _maxPromptChars;
    bool truncated = false;
    for (final Segment segment in request.result.segments) {
      final String line =
          '[${segment.start.toStringAsFixed(1)}-${segment.end.toStringAsFixed(1)}] '
          '${segment.text.trim()}';
      if (line.length > budget) {
        truncated = true;
        break;
      }
      budget -= line.length + 1;
      buffer.writeln(line);
    }
    if (truncated) {
      buffer.writeln('（稿子太长，以上只节选了前段，请在这部分里挑。）');
    }
    return buffer.toString();
  }

  /// 模型把时间四舍五入到整秒时，最多允许往回吸这么多秒到字幕边界。
  static const double _snapToleranceSeconds = 2.0;

  /// 把时间点吸附到最近的字幕边界：模型常把 10.2 秒说成 10 秒，
  /// 不吸附剪出来就从半句话中间开始。
  double _snap(double seconds, List<double> boundaries) {
    double best = seconds;
    double bestDistance = _snapToleranceSeconds;
    for (final double boundary in boundaries) {
      final double distance = (boundary - seconds).abs();
      if (distance < bestDistance) {
        best = boundary;
        bestDistance = distance;
      }
    }
    return best;
  }

  List<HighlightSuggestion> _parse(
    String raw, {
    required List<Segment> segments,
    required Duration total,
    required Duration minDuration,
    required int max,
  }) {
    final int start = raw.indexOf('[');
    final int end = raw.lastIndexOf(']');
    if (start < 0 || end <= start) return const <HighlightSuggestion>[];
    final Object? decoded = jsonDecode(raw.substring(start, end + 1));
    if (decoded is! List) return const <HighlightSuggestion>[];

    final double totalSeconds = total.inMicroseconds / 1000000;
    final List<double> starts = segments
        .map((Segment segment) => segment.start)
        .toList(growable: false)..sort();
    final List<double> ends = segments
        .map((Segment segment) => segment.end)
        .toList(growable: false)..sort();

    final List<HighlightSuggestion> items = <HighlightSuggestion>[];
    for (final Object? entry in decoded) {
      if (entry is! Map<String, dynamic>) continue;
      final double? rawStart = _asDouble(entry['start']);
      final double? rawEnd = _asDouble(entry['end']);
      if (rawStart == null || rawEnd == null) continue;
      // 模型给错范围时直接夹回来，而不是丢掉整条结果。
      double startValue = rawStart < 0 ? 0 : rawStart;
      double endValue = rawEnd > totalSeconds ? totalSeconds : rawEnd;
      // 吸附到最近的字幕边界，剪出来才是完整句子。
      startValue = _snap(startValue, starts);
      endValue = _snap(endValue, ends);
      final Duration from = Duration(
        milliseconds: (startValue * 1000).round(),
      );
      final Duration to = Duration(milliseconds: (endValue * 1000).round());
      if (to <= from || to - from < minDuration) continue;
      if (items.any(
        (HighlightSuggestion item) => from < item.end && to > item.start,
      )) {
        continue;
      }
      items.add(
        HighlightSuggestion(
          start: from,
          end: to,
          score: 1.0,
          title: entry['title'] is String ? entry['title'] as String : null,
          reason: entry['reason'] is String
              ? entry['reason'] as String
              : '模型挑出的高光段落',
        ),
      );
      if (items.length >= max) break;
    }
    items.sort((HighlightSuggestion a, HighlightSuggestion b) => a.start.compareTo(b.start));
    return items;
  }

  double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

/// 对外入口：先试模型，失败就走规则。
class HighlightSuggester {
  const HighlightSuggester({this.llm});

  /// 模型通道。为空表示纯规则模式。
  final LlmHighlightSuggester? llm;

  static const HeuristicHighlightSuggester _heuristic =
      HeuristicHighlightSuggester();

  Future<HighlightSuggestions> suggest(HighlightRequest request) async {
    final LlmHighlightSuggester? model = llm;
    if (model != null) {
      try {
        return await model.suggest(request);
      } on Object catch (error) {
        final HighlightSuggestions fallback = _heuristic.suggest(request);
        return HighlightSuggestions(
          items: fallback.items,
          source: fallback.source,
          note: '模型挑片段失败，已改用规则打分：$error',
        );
      }
    }
    return _heuristic.suggest(request);
  }
}
