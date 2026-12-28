/// 字幕校对编辑状态：时间轴约束、合并/拆分与撤销/重做。
library;

import 'package:flutter/foundation.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

/// 用户输入不满足字幕编辑约束时抛出的异常。
class SubtitleEditException implements Exception {
  const SubtitleEditException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 字幕阅读速度超过阈值时的报告项。
class SubtitleReadingSpeedIssue {
  const SubtitleReadingSpeedIssue({
    required this.index,
    required this.characters,
    required this.duration,
    required this.charactersPerSecond,
  });

  /// 在当前字幕结果中的 0-based 序号。
  final int index;

  /// 原文和译文中较长一行的 Unicode 字符数。
  final int characters;

  final double duration;
  final double charactersPerSecond;
}

enum SubtitleQualityIssueKind {
  overlap,
  readingSpeed,
  longGap,
  emptyText,
  duplicateText,
  languageMismatch,
}

class SubtitleQualityIssue {
  const SubtitleQualityIssue({
    required this.kind,
    required this.index,
    required this.message,
    required this.start,
    required this.end,
  });

  final SubtitleQualityIssueKind kind;
  final int index;
  final String message;
  final double start;
  final double end;
}

/// 默认最大阅读速度，单位为 Unicode 字符/秒。
const double kDefaultMaxCharactersPerSecond = 17.0;

/// 管理一份可校对的字幕结果。
///
/// 每次成功编辑保存一个不可变快照，因此撤销/重做不会共享可变列表，也不会
/// 影响识别控制器当前正在显示的结果。
class SubtitleEditorController extends ChangeNotifier {
  SubtitleEditorController({required TranscriptionResult initial})
    : _result = _withIndexes(initial) {
    _ensureValid(_result);
  }

  /// 界面文案。页面在 build 时同步当前语言；没同步过时按简体中文走。
  AppStrings strings = const AppStrings(UiLanguage.zhHans);

  TranscriptionResult _result;
  final List<TranscriptionResult> _undo = <TranscriptionResult>[];
  final List<TranscriptionResult> _redo = <TranscriptionResult>[];

  TranscriptionResult get result => _result;

  bool get canUndo => _undo.isNotEmpty;

  bool get canRedo => _redo.isNotEmpty;

  /// 扩展到完整字幕边界，避免替换半句话而丢失选区外文字。
  ({double start, double end}) resolveRange(
    double start,
    double end, {
    double? mediaDuration,
  }) {
    final double limit = mediaDuration ?? _result.duration;
    if (!start.isFinite ||
        !end.isFinite ||
        start < 0 ||
        end <= start ||
        !limit.isFinite ||
        limit <= 0 ||
        end > limit) {
      throw SubtitleEditException(strings.ui('选区必须位于媒体时长内，且结束时间大于开始时间'));
    }
    for (final segment in _result.segments) {
      if (segment.end > start && segment.start < end) {
        if (segment.start < start) start = segment.start;
        if (segment.end > end) end = segment.end;
      }
    }
    return (start: start, end: end);
  }

  /// 整片重识别时一并替换原文语种、对齐信息和译文，撤销时完整恢复旧稿。
  void replaceTranscript(TranscriptionResult result) {
    if (result.isEmpty) {
      throw SubtitleEditException(strings.ui('没有识别到语音，保留原字幕'));
    }
    _commitResult(_withIndexes(result));
  }

  /// 替换完整选区；新字幕采用绝对时间，作为一次可撤销编辑。
  void replaceRange(
    double start,
    double end,
    List<Segment> replacements, {
    double? mediaDuration,
  }) {
    final range = resolveRange(start, end, mediaDuration: mediaDuration);
    if (range.start != start || range.end != end) {
      throw SubtitleEditException(strings.ui('选区必须包含完整字幕'));
    }
    if (replacements.isEmpty) {
      throw SubtitleEditException(strings.ui('没有识别到语音，保留原字幕'));
    }
    if (replacements.any((s) => s.start < start || s.end > end)) {
      throw SubtitleEditException(strings.ui('新字幕超出选区'));
    }
    _commit(<Segment>[
      ..._result.segments.where((s) => s.end <= start),
      ...replacements.map(
        (s) => Segment(
          text: s.text,
          start: s.start,
          end: s.end,
          words: s.words,
          language: s.language,
        ),
      ),
      ..._result.segments.where((s) => s.start >= end),
    ], duration: mediaDuration);
  }

  /// 修改一条字幕的文本和/或时间。
  ///
  /// 文本发生变化时清除旧译文，因为旧译文已经不再对应新的原文；token 时间戳
  /// 也随之失效，因此一并清空。
  void updateSegment(
    int index, {
    String? text,
    double? start,
    double? end,
    String? speaker,
    bool clearSpeaker = false,
    double? mediaDuration,
  }) {
    final Segment current = _segmentAt(index);
    final String nextText = text?.trim() ?? current.text;
    if (nextText.isEmpty) throw SubtitleEditException(strings.ui('字幕文本不能为空'));
    final bool textChanged = nextText != current.text;
    final bool timingChanged = start != null || end != null;
    final String? nextSpeaker = clearSpeaker
        ? null
        : speaker == null
        ? current.speaker
        : speaker.trim().isEmpty
        ? null
        : speaker.trim();
    final bool speakerChanged = nextSpeaker != current.speaker;
    final double nextStart = start ?? current.start;
    final double nextEnd = end ?? current.end;
    if (nextText == current.text &&
        nextStart == current.start &&
        nextEnd == current.end &&
        !speakerChanged) {
      return;
    }
    final Segment next = Segment(
      text: nextText,
      start: nextStart,
      end: nextEnd,
      words: textChanged || timingChanged ? const <Word>[] : current.words,
      language: current.language,
      isFinal: current.isFinal,
      index: current.index,
      translation: textChanged ? null : current.translation,
      speaker: nextSpeaker,
    );
    final List<Segment> segments = List<Segment>.of(_result.segments);
    segments[index] = next;
    _commit(segments, duration: mediaDuration);
  }

  /// 合并第 [index] 条与下一条字幕。
  void mergeSegments(int index) {
    if (index < 0 || index + 1 >= _result.segments.length) {
      throw SubtitleEditException(strings.ui('没有可合并的下一条字幕'));
    }
    final Segment first = _result.segments[index];
    final Segment second = _result.segments[index + 1];
    final Segment merged = Segment(
      text: '${first.text.trim()} ${second.text.trim()}'.trim(),
      start: first.start,
      end: second.end,
      language: first.language,
      isFinal: true,
      index: first.index,
      speaker: first.speaker == second.speaker ? first.speaker : null,
    );
    final List<Segment> segments = List<Segment>.of(_result.segments)
      ..replaceRange(index, index + 2, <Segment>[merged]);
    _commit(segments);
  }

  /// 按字符位置与时间点拆分第 [index] 条字幕。
  void splitSegment(
    int index, {
    required int characterOffset,
    required double splitTime,
  }) {
    final Segment current = _segmentAt(index);
    final String text = current.text.trim();
    if (characterOffset <= 0 || characterOffset >= text.length) {
      throw SubtitleEditException(strings.ui('分割位置必须在字幕文本中间'));
    }
    if (!splitTime.isFinite ||
        splitTime <= current.start ||
        splitTime >= current.end) {
      throw SubtitleEditException(strings.ui('分割时间必须位于当前字幕的起止时间之间'));
    }
    final List<Segment> segments = List<Segment>.of(_result.segments)
      ..replaceRange(index, index + 1, <Segment>[
        Segment(
          text: text.substring(0, characterOffset).trim(),
          start: current.start,
          end: splitTime,
          language: current.language,
          isFinal: true,
          index: current.index,
          speaker: current.speaker,
        ),
        Segment(
          text: text.substring(characterOffset).trim(),
          start: splitTime,
          end: current.end,
          language: current.language,
          isFinal: true,
          index: current.index + 1,
          speaker: current.speaker,
        ),
      ]);
    _commit(segments);
  }

  /// 删除第 [index] 条字幕。
  void deleteSegment(int index) {
    if (index < 0 || index >= _result.segments.length) {
      throw SubtitleEditException(strings.ui('字幕序号无效'));
    }
    if (_result.segments.length <= 1) {
      throw SubtitleEditException(strings.ui('至少保留一条字幕'));
    }
    final List<Segment> segments = List<Segment>.of(_result.segments)
      ..removeAt(index);
    _commit(segments);
  }

  /// 更新第 [index] 条字幕的译文。
  void updateTranslation(
    int index,
    String? translation, {
    String? targetLanguage,
  }) {
    final Segment current = _segmentAt(index);
    final String? next = translation == null || translation.trim().isEmpty
        ? null
        : translation.trim();
    final language = targetLanguage == null || next == null
        ? _result.translationLanguage
        : _result.languageAfterPartialTranslation(
            targetLanguage,
            replacingIndex: index,
          );
    if (next == current.translation && language == _result.translationLanguage) {
      return;
    }
    final Segment updated = Segment(
      text: current.text,
      start: current.start,
      end: current.end,
      words: current.words,
      language: current.language,
      isFinal: current.isFinal,
      index: current.index,
      translation: next,
      speaker: current.speaker,
    );
    final List<Segment> segments = List<Segment>.of(_result.segments);
    segments[index] = updated;
    _commit(segments, translationLanguage: language);
  }

  /// 将整份字幕和 token 时间戳一起平移 [seconds] 秒。
  void shiftTimeOffset(double seconds) => _shiftTimeOffset(seconds);

  void _shiftTimeOffset(double seconds, {double? duration}) {
    if (!seconds.isFinite) {
      throw SubtitleEditException(strings.ui('时间偏移必须是有限数字'));
    }
    if (seconds == 0) return;
    final List<Segment> segments = _result.segments
        .map((Segment segment) {
          final List<Word> words = segment.words
              .map(
                (Word word) => Word(
                  text: word.text,
                  start: word.start + seconds,
                  end: word.end + seconds,
                ),
              )
              .toList(growable: false);
          return segment.copyWith(
            start: segment.start + seconds,
            end: segment.end + seconds,
            words: words,
          );
        })
        .toList(growable: false);
    _commit(segments, duration: duration);
  }

  /// 将第 [index] 条字幕的开始时间对齐到 [anchorTime]，并整体平移字幕。
  ///
  /// 复用整体偏移可以保留每条字幕的相对间隔、时长、译文与 token 时间戳，
  /// 同时仍作为一次编辑进入撤销记录。
  void alignToAnchor(int index, double anchorTime, {double? mediaDuration}) {
    if (!anchorTime.isFinite || anchorTime < 0) {
      throw SubtitleEditException(strings.ui('锚点时间必须是非负有限数字'));
    }
    final Segment anchor = _segmentAt(index);
    final double offset = anchorTime - anchor.start;
    final double shiftedEnd = _result.segments.fold<double>(
      0,
      (double maximum, Segment segment) =>
          segment.end + offset > maximum ? segment.end + offset : maximum,
    );
    final double? expandedDuration =
        mediaDuration != null &&
            mediaDuration.isFinite &&
            mediaDuration >= shiftedEnd &&
            mediaDuration > _result.duration
        ? mediaDuration
        : null;
    _shiftTimeOffset(offset, duration: expandedDuration);
  }

  /// 在所有字幕文本中替换 [query]，返回实际替换次数。
  ///
  /// 文本发生变化的字幕会清除旧译文和 token 时间戳，未匹配到内容时不新增
  /// 撤销记录。
  int replaceText({
    required String query,
    required String replacement,
    bool caseSensitive = true,
  }) {
    if (query.isEmpty) {
      throw SubtitleEditException(strings.ui('搜索内容不能为空'));
    }
    final RegExp pattern = RegExp(
      RegExp.escape(query),
      caseSensitive: caseSensitive,
    );
    int replacements = 0;
    final List<Segment> segments = _result.segments
        .map((Segment segment) {
          final int count = pattern.allMatches(segment.text).length;
          if (count == 0) return segment;
          final String nextText = segment.text.replaceAll(pattern, replacement);
          if (nextText == segment.text) return segment;
          replacements += count;
          return Segment(
            text: nextText,
            start: segment.start,
            end: segment.end,
            language: segment.language,
            isFinal: segment.isFinal,
            index: segment.index,
            speaker: segment.speaker,
          );
        })
        .toList(growable: false);
    if (replacements == 0) return 0;
    _commit(segments);
    return replacements;
  }

  /// 查找阅读速度超过 [maxCharactersPerSecond] 的字幕，不修改编辑结果。
  List<SubtitleReadingSpeedIssue> checkReadingSpeed({
    double maxCharactersPerSecond = kDefaultMaxCharactersPerSecond,
  }) {
    if (!maxCharactersPerSecond.isFinite || maxCharactersPerSecond <= 0) {
      throw SubtitleEditException(strings.ui('阅读速度阈值必须是正数'));
    }
    final List<SubtitleReadingSpeedIssue> issues =
        <SubtitleReadingSpeedIssue>[];
    for (int index = 0; index < _result.segments.length; index++) {
      final Segment segment = _result.segments[index];
      final double duration = segment.duration;
      if (duration <= 0) continue;
      final int textCharacters = segment.text.trim().runes.length;
      final int translationCharacters =
          segment.translation?.trim().runes.length ?? 0;
      final int characters = textCharacters > translationCharacters
          ? textCharacters
          : translationCharacters;
      if (characters == 0) continue;
      final double charactersPerSecond = characters / duration;
      if (charactersPerSecond > maxCharactersPerSecond) {
        issues.add(
          SubtitleReadingSpeedIssue(
            index: index,
            characters: characters,
            duration: duration,
            charactersPerSecond: charactersPerSecond,
          ),
        );
      }
    }
    return List<SubtitleReadingSpeedIssue>.unmodifiable(issues);
  }

  /// 汇总需要人工确认的时间轴、文本与语言问题，不修改编辑结果。
  List<SubtitleQualityIssue> checkQuality({
    double maxCharactersPerSecond = kDefaultMaxCharactersPerSecond,
    double longGapSeconds = 8.0,
  }) {
    if (!maxCharactersPerSecond.isFinite ||
        maxCharactersPerSecond <= 0 ||
        !longGapSeconds.isFinite ||
        longGapSeconds <= 0) {
      throw SubtitleEditException(strings.ui('质量检查阈值必须是正数'));
    }
    final issues = <SubtitleQualityIssue>[];
    final segments = _result.segments;
    for (int index = 0; index < segments.length; index++) {
      final segment = segments[index];
      final text = segment.text.trim();
      if (text.isEmpty) {
        issues.add(
          SubtitleQualityIssue(
            kind: SubtitleQualityIssueKind.emptyText,
            index: index,
            message: strings.ui('字幕文本为空'),
            start: segment.start,
            end: segment.end,
          ),
        );
      }
      if (segment.duration > 0) {
        final translatedLength = segment.translation?.trim().runes.length ?? 0;
        final characters = text.runes.length > translatedLength
            ? text.runes.length
            : translatedLength;
        final speed = characters / segment.duration;
        if (characters > 0 && speed > maxCharactersPerSecond) {
          issues.add(
            SubtitleQualityIssue(
              kind: SubtitleQualityIssueKind.readingSpeed,
              index: index,
              message: strings.ui('%1 字/秒，超过 %2', <Object>[
                speed.toStringAsFixed(1),
                maxCharactersPerSecond.toStringAsFixed(1),
              ]),
              start: segment.start,
              end: segment.end,
            ),
          );
        }
      }
      if (_suspectedLanguageMismatch(segment, _result.language)) {
        final declared = segment.language.trim().isEmpty
            ? _result.language
            : segment.language;
        issues.add(
          SubtitleQualityIssue(
            kind: SubtitleQualityIssueKind.languageMismatch,
            index: index,
            message: strings.ui('文本字符与语言标签 %1 疑似不一致', <Object>[declared]),
            start: segment.start,
            end: segment.end,
          ),
        );
      }
      if (index == 0) continue;
      final previous = segments[index - 1];
      if (segment.start < previous.end - 0.000001) {
        issues.add(
          SubtitleQualityIssue(
            kind: SubtitleQualityIssueKind.overlap,
            index: index,
            message: strings.ui('与上一条字幕重叠'),
            start: segment.start,
            end: previous.end > segment.end ? previous.end : segment.end,
          ),
        );
      } else if (segment.start - previous.end >= longGapSeconds) {
        issues.add(
          SubtitleQualityIssue(
            kind: SubtitleQualityIssueKind.longGap,
            index: index,
            message: strings.ui('与上一条之间空白 %1 秒', <Object>[
              (segment.start - previous.end).toStringAsFixed(1),
            ]),
            start: previous.end,
            end: segment.start,
          ),
        );
      }
      if (text.isNotEmpty && text == previous.text.trim()) {
        issues.add(
          SubtitleQualityIssue(
            kind: SubtitleQualityIssueKind.duplicateText,
            index: index,
            message: strings.ui('与上一条字幕文本重复'),
            start: previous.start,
            end: segment.end,
          ),
        );
      }
    }
    return List<SubtitleQualityIssue>.unmodifiable(issues);
  }

  static bool _suspectedLanguageMismatch(
    Segment segment,
    String resultLanguage,
  ) {
    final language =
        (segment.language.trim().isEmpty ? resultLanguage : segment.language)
            .toLowerCase();
    if (language == 'auto' || language.isEmpty) return false;
    final runes = segment.text.trim().runes.toList(growable: false);
    if (runes.length < 2) return false;
    final kana = runes
        .where(
          (rune) =>
              (rune >= 0x3040 && rune <= 0x30ff) ||
              (rune >= 0x31f0 && rune <= 0x31ff),
        )
        .length;
    final cjk = runes.where((rune) => rune >= 0x3400 && rune <= 0x9fff).length;
    final latin = runes
        .where(
          (rune) =>
              (rune >= 0x0041 && rune <= 0x005a) ||
              (rune >= 0x0061 && rune <= 0x007a),
        )
        .length;
    if ((language == 'zh' || language == 'yue') && kana > 0) return true;
    if (language == 'en' && cjk + kana > latin) return true;
    if ((language == 'zh' || language == 'ja' || language == 'ko') &&
        latin >= 4 &&
        latin / runes.length >= 0.7) {
      return true;
    }
    return false;
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_result);
    _result = _undo.removeLast();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_result);
    _result = _redo.removeLast();
    notifyListeners();
  }

  Segment _segmentAt(int index) {
    if (index < 0 || index >= _result.segments.length) {
      throw SubtitleEditException(strings.ui('字幕序号无效'));
    }
    return _result.segments[index];
  }

  void _commit(
    List<Segment> segments, {
    double? duration,
    String? translationLanguage,
  }) {
    final TranscriptionResult next = _result.copyWith(
      segments: _withIndexesFrom(segments),
      duration: duration,
      translationLanguage: translationLanguage,
    );
    _commitResult(next);
  }

  void _commitResult(TranscriptionResult next) {
    _ensureValid(next);
    _undo.add(_result);
    _result = next;
    _redo.clear();
    notifyListeners();
  }

  static TranscriptionResult _withIndexes(TranscriptionResult result) =>
      result.copyWith(segments: _withIndexesFrom(result.segments));

  static List<Segment> _withIndexesFrom(Iterable<Segment> source) {
    final List<Segment> items = List<Segment>.of(source);
    return <Segment>[
      for (int i = 0; i < items.length; i++)
        items[i].copyWith(index: i, isFinal: true),
    ];
  }

  void _ensureValid(TranscriptionResult result) {
    final List<String> errors = validateSubtitleTimeline(
      result.segments,
      duration: result.duration,
    );
    if (errors.isNotEmpty) throw SubtitleEditException(errors.first);
    for (final Segment segment in result.segments) {
      if (segment.text.trim().isEmpty) {
        throw SubtitleEditException(strings.ui('字幕文本不能为空'));
      }
    }
  }
}
