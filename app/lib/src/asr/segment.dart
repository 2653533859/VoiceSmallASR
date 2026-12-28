/// 识别结果的数据结构。对应 Python 端 `voice_small_asr/segments.py`。
///
/// 这些类型是界面层与引擎层之间的契约，不暴露 sherpa_onnx 的任何类型。
library;

/// 一个 token 及其时间范围（秒，相对整段音频起点）。
///
/// 粒度随语言而变：中文、日文、粤语为单字，英文为 subword 或整词。
/// SenseVoice 会把英文词间空格作为独立 token 输出，因此
/// `words.map((w) => w.text).join()` 可以还原文本。
class Word {
  const Word({required this.text, required this.start, required this.end});

  factory Word.fromJson(Object? value) {
    final Map<String, dynamic> map = _jsonMap(value, 'word');
    return Word(
      text: _jsonString(map['text'], 'word.text'),
      start: _jsonDouble(map['start'], 'word.start'),
      end: _jsonDouble(map['end'], 'word.end'),
    );
  }

  final String text;
  final double start;
  final double end;

  double get duration => end > start ? end - start : 0.0;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'text': text,
    'start': _round3(start),
    'end': _round3(end),
  };
}

/// 一个语音段（通常对应一句话）的识别结果。
class Segment {
  const Segment({
    required this.text,
    required this.start,
    required this.end,
    this.words = const <Word>[],
    this.language = '',
    this.isFinal = true,
    this.index = -1,
    this.translation,
    this.speaker,
  });

  factory Segment.fromJson(Object? value) {
    final Map<String, dynamic> map = _jsonMap(value, 'segment');
    final Object? rawWords = map['words'];
    final List<Word> words = rawWords == null
        ? const <Word>[]
        : _jsonList(
            rawWords,
            'segment.words',
          ).map<Word>(Word.fromJson).toList(growable: false);
    final Object? rawTranslation = map['translation'];
    if (rawTranslation != null && rawTranslation is! String) {
      throw FormatException('segment.translation 必须是字符串或 null');
    }
    final Object? rawLanguage = map['language'];
    if (rawLanguage != null && rawLanguage is! String) {
      throw FormatException('segment.language 必须是字符串或 null');
    }
    final Object? rawIsFinal = map['is_final'];
    if (rawIsFinal != null && rawIsFinal is! bool) {
      throw FormatException('segment.is_final 必须是布尔值或 null');
    }
    final Object? rawSpeaker = map['speaker'];
    if (rawSpeaker != null && rawSpeaker is! String) {
      throw FormatException('segment.speaker 必须是字符串或 null');
    }
    final String? speaker = (rawSpeaker as String?)?.trim();
    return Segment(
      text: _jsonString(map['text'], 'segment.text'),
      start: _jsonDouble(map['start'], 'segment.start'),
      end: _jsonDouble(map['end'], 'segment.end'),
      words: words,
      language: rawLanguage as String? ?? '',
      isFinal: rawIsFinal as bool? ?? true,
      index: _jsonInt(map['index'], 'segment.index', fallback: -1),
      translation: rawTranslation as String?,
      speaker: speaker == null || speaker.isEmpty ? null : speaker,
    );
  }

  final String text;
  final double start;
  final double end;

  /// token 级时间戳，可能为空。
  final List<Word> words;

  /// 模型判定或调用方指定的语言代码。
  final String language;

  /// `false` 表示流式过程中的局部结果，后续会被同一句的定稿结果替换；
  /// 界面据此决定是覆盖还是追加。
  final bool isFinal;

  /// 定稿段的序号，从 0 开始；局部结果为 -1。
  final int index;

  /// 译文（翻译功能填充），未翻译时为 null。
  final String? translation;

  /// 说话人标签。自动分离或人工校对均可填充，未标注时为 null。
  final String? speaker;

  double get duration => end > start ? end - start : 0.0;

  Segment copyWith({
    String? text,
    double? start,
    double? end,
    List<Word>? words,
    String? language,
    bool? isFinal,
    int? index,
    String? translation,
    String? speaker,
    bool clearSpeaker = false,
  }) {
    return Segment(
      text: text ?? this.text,
      start: start ?? this.start,
      end: end ?? this.end,
      words: words ?? this.words,
      language: language ?? this.language,
      isFinal: isFinal ?? this.isFinal,
      index: index ?? this.index,
      translation: translation ?? this.translation,
      speaker: clearSpeaker ? null : speaker ?? this.speaker,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'index': index,
    'text': text,
    'start': _round3(start),
    'end': _round3(end),
    'language': language,
    'is_final': isFinal,
    if (translation != null) 'translation': translation,
    if (speaker != null && speaker!.trim().isNotEmpty)
      'speaker': speaker!.trim(),
    'words': words.map((Word w) => w.toJson()).toList(),
  };
}

/// 整段音频的识别结果。
class TranscriptionResult {
  const TranscriptionResult({
    this.segments = const <Segment>[],
    this.duration = 0.0,
    this.language = 'auto',
    this.translationLanguage = '',
    this.unalignedTranslationCount,
  });

  factory TranscriptionResult.fromJson(Object? value) {
    final Map<String, dynamic> map = _jsonMap(value, 'result');
    final List<Segment> segments = _jsonList(
      map['segments'],
      'result.segments',
    ).map<Segment>(Segment.fromJson).toList(growable: false);
    return TranscriptionResult(
      segments: segments,
      duration: _jsonDouble(map['duration'], 'result.duration'),
      language: _jsonString(map['language'], 'result.language'),
      translationLanguage: map['translation_language'] == null
          ? ''
          : _jsonString(
              map['translation_language'],
              'result.translation_language',
            ),
      unalignedTranslationCount: map['unaligned_translation_count'] == null
          ? null
          : _jsonInt(
              map['unaligned_translation_count'],
              'result.unaligned_translation_count',
            ),
    );
  }

  final List<Segment> segments;

  /// 音频总时长（秒）。
  final double duration;

  /// 调用方请求的语言。
  final String language;

  /// 来自实际译轨或已完成的翻译。旧稿和未标注的外挂保持未知。
  final String translationLanguage;

  /// 仅双轨时间码不完全对应时记录译轨原始句数，主时间轴仍沿用原文。
  final int? unalignedTranslationCount;

  /// 拼接所有定稿段的文本。
  String get text => segments
      .where((Segment s) => s.text.isNotEmpty)
      .map((Segment s) => s.text)
      .join(' ')
      .trim();

  bool get isEmpty => segments.isEmpty;

  int get length => segments.length;

  /// 补译部分句子时，保留的旧译文不能被标记为这次选择的目标语言。
  String languageAfterPartialTranslation(String target, {int? replacingIndex}) {
    final previous = translationLanguage.trim();
    final keep = segments.indexed.any(
      (entry) =>
          entry.$1 != replacingIndex &&
          (entry.$2.translation?.trim().isNotEmpty ?? false),
    );
    if (!keep || previous.toLowerCase() == target.toLowerCase()) return target;
    return switch (previous.toLowerCase()) {
      '' || 'auto' || 'unknown' || 'und' => '',
      _ => 'mul',
    };
  }

  TranscriptionResult copyWith({
    List<Segment>? segments,
    double? duration,
    String? language,
    String? translationLanguage,
    bool resetAlignment = false,
  }) {
    return TranscriptionResult(
      segments: segments ?? this.segments,
      duration: duration ?? this.duration,
      language: language ?? this.language,
      translationLanguage: translationLanguage ?? this.translationLanguage,
      unalignedTranslationCount: resetAlignment
          ? null
          : unalignedTranslationCount,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'language': language,
    if (translationLanguage.isNotEmpty)
      'translation_language': translationLanguage,
    if (unalignedTranslationCount != null)
      'unaligned_translation_count': unalignedTranslationCount,
    'duration': _round3(duration),
    'text': text,
    'segments': segments.map((Segment s) => s.toJson()).toList(),
  };
}

/// 判断语种码是否属于中文（含粤语）：`zh`、`zh-CN`/`zh-TW` 等 `zh-` 变体、
/// `cmn`（普通话 ISO 639-3）与 `yue`（粤语）都算中文。空串是未知语言，返回 false。
///
/// 「非中文才翻译」这类判定统一复用本函数（导入自动翻译、播放列表后台补译）。
bool isChineseLanguageCode(String code) {
  final String language = code.trim().toLowerCase();
  return language == 'zh' ||
      language == 'cmn' ||
      language == 'yue' ||
      language.startsWith('zh-');
}

/// 保留三位小数（毫秒级），避免 JSON 里出现 float 长尾数。
double _round3(double value) => (value * 1000).round() / 1000;

Map<String, dynamic> _jsonMap(Object? value, String field) {
  if (value is Map<String, dynamic>) return value;
  throw FormatException('$field 必须是 JSON 对象');
}

List<Object?> _jsonList(Object? value, String field) {
  if (value is List<Object?>) return value;
  throw FormatException('$field 必须是 JSON 数组');
}

String _jsonString(Object? value, String field) {
  if (value is String) return value;
  throw FormatException('$field 必须是字符串');
}

double _jsonDouble(Object? value, String field) {
  if (value is num && value.isFinite) return value.toDouble();
  throw FormatException('$field 必须是有限数字');
}

int _jsonInt(Object? value, String field, {int? fallback}) {
  if (value == null && fallback != null) return fallback;
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.round()) {
    return value.toInt();
  }
  throw FormatException('$field 必须是整数');
}
