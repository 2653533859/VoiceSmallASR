/// 语义优先的断句。
///
/// Vimpo 在 macOS 上用 NaturalLanguage 同时看"停顿"和"从句边界"来决定在哪里断。
/// 本项目要跨平台、且不引入平台专属依赖，所以改成一条纯规则的优先级链：
///
/// 句末标点 > 从句标点（逗号/顿号/冒号/破折号）> 连接词起点 > 空格 > 安全硬切
///
/// 硬切是最后手段，且不会把 ASCII 单词劈开。规则是纯函数，行为可测，
/// 也方便以后按语种加特例。
library;

/// 句末标点：在这里断开最自然。
const String _sentenceEnds = '。！？!?…；;';

/// 从句标点：断在这里次优。
const String _clauseMarks = '，、,：:—';

/// 常见连接词。命中它们的起点时，断在前一个字符之后。
const List<String> _clauseLeads = <String>[
  '因为',
  '所以',
  '但是',
  '可是',
  '不过',
  '然后',
  '而且',
  '并且',
  '如果',
  '虽然',
  '因此',
  '于是',
  '结果',
  '否则',
  '再说',
  'but ',
  'so ',
  'because ',
  'and then ',
  'however ',
  'although ',
  'while ',
  'which ',
  'when ',
];

/// 把 [text] 切成若干行，尽量断在语义边界上。
///
/// [maxChars] 是软上限：断点若在窗口内存在，就断在那里而不是硬切。
/// [hardMaxChars] 是绝对上限，只在找不到任何断点时用来兜底硬切。
/// [minChars] 之下的碎片会并回上一行（除非并起来超过 [hardMaxChars]）。
List<String> splitTextIntoLines(
  String text, {
  required int maxChars,
  int? hardMaxChars,
  int minChars = 4,
}) {
  final String source = text.trim();
  if (source.isEmpty) return const <String>[];
  final int soft = maxChars < 1 ? 1 : maxChars;
  final int hardRaw = hardMaxChars ?? soft * 2;
  final int hard = hardRaw < soft ? soft : hardRaw;

  final List<String> lines = <String>[];
  int cursor = 0;
  while (cursor < source.length) {
    if (source.length - cursor <= soft) {
      lines.add(source.substring(cursor).trim());
      break;
    }
    final int windowEnd = _min(cursor + soft, source.length);
    int cut = _lastMarkCut(source, cursor, windowEnd, _sentenceEnds);
    if (cut <= cursor) {
      cut = _lastMarkCut(source, cursor, windowEnd, _clauseMarks);
    }
    if (cut <= cursor) {
      cut = _lastClauseLeadCut(source, cursor, windowEnd);
    }
    if (cut <= cursor) {
      cut = source.lastIndexOf(' ', windowEnd - 1);
      if (cut > cursor) cut += 1;
    }
    if (cut <= cursor) {
      cut = _safeHardCut(source, cursor, _min(cursor + hard, source.length));
    }
    if (cut <= cursor) {
      // 兜底：按软上限切，至少往前推进一个字符，保证循环收敛。
      cut = windowEnd;
    }
    final String piece = source.substring(cursor, cut).trim();
    if (piece.isNotEmpty) lines.add(piece);
    cursor = cut;
  }

  return _mergeShortLines(lines, minChars: minChars, hardMaxChars: hard);
}

/// 从 [start, endExclusive) 里找最后一个标点，返回"标点之后"的断点位置。
int _lastMarkCut(String source, int start, int endExclusive, String marks) {
  int cut = -1;
  for (int i = start; i < endExclusive && i < source.length; i++) {
    if (marks.contains(source[i])) cut = i + 1;
  }
  return cut;
}

/// 在窗口里找最后一个连接词的起点，断在它之前。
int _lastClauseLeadCut(String source, int start, int endExclusive) {
  int cut = -1;
  for (final String lead in _clauseLeads) {
    int index = source.indexOf(lead, start);
    while (index >= 0 && index < endExclusive) {
      if (index > start && index > cut) cut = index;
      index = source.indexOf(lead, index + 1);
    }
  }
  return cut;
}

/// 硬切，但不要把一个 ASCII 单词劈成两半。
int _safeHardCut(String source, int start, int limit) {
  int cut = limit;
  if (cut <= start) return cut;
  // 往左回退到上一个非字母数字边界；最多回退 6 个字符，避免整行被拉短。
  int back = 0;
  // 硬切点可能正好落在文本末尾之后（limit == source.length），先挡掉越界。
  while (cut < source.length &&
      cut > start + 1 &&
      back < 6 &&
      _isAsciiWordChar(source[cut - 1]) &&
      _isAsciiWordChar(source[cut])) {
    cut -= 1;
    back += 1;
  }
  return cut;
}

bool _isAsciiWordChar(String ch) {
  final int code = ch.codeUnitAt(0);
  final bool digit = code >= 0x30 && code <= 0x39;
  final bool upper = code >= 0x41 && code <= 0x5A;
  final bool lower = code >= 0x61 && code <= 0x7A;
  return digit || upper || lower;
}

List<String> _mergeShortLines(
  List<String> lines, {
  required int minChars,
  required int hardMaxChars,
}) {
  if (lines.length < 2 || minChars <= 0) return lines;
  final List<String> merged = <String>[];
  for (final String line in lines) {
    if (merged.isNotEmpty && line.length < minChars) {
      final String combined = merged.last + line;
      if (combined.length <= hardMaxChars) {
        merged[merged.length - 1] = combined;
        continue;
      }
    }
    merged.add(line);
  }
  return merged;
}

int _min(int a, int b) => a < b ? a : b;
