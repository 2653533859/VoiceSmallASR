import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

/// 仅保存在本机的文件引用。播放时校验的是用户实际导入的内容，
/// 即便时间戳和大小未变，也不自动用改写过的字幕替换校对稿。
class ExternalSubtitle {
  const ExternalSubtitle(this.path, this.digest, {required this.split});

  factory ExternalSubtitle.fromText(
    String path,
    String text, {
    required bool split,
  }) => ExternalSubtitle(path, _digest(text), split: split);

  final String path;
  final String digest;
  final bool split;

  static String _digest(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  bool matches(String text) => _digest(text) == digest;

  Map<String, Object> toJson() => {
    'path': path,
    'digest': digest,
    'split': split,
  };

  static ExternalSubtitle? decode(Object? value) {
    if (value case {
      'path': String path,
      'digest': String digest,
      'split': bool split,
    }) {
      if (p.isAbsolute(path) && digest.length == 64) {
        return ExternalSubtitle(path, digest, split: split);
      }
    }
    return null;
  }

  Future<TranscriptionResult> load() async {
    final content = await File(path).readAsString();
    if (!matches(content)) throw const FormatException('外挂字幕已变更');
    final result = parseSubtitleText(
      content,
      format: p.extension(path).replaceFirst('.', '').toLowerCase(),
    );
    if (!split) return result;
    return suggestBilingualImport(result) ??
        (throw const FormatException('无法恢复双语字幕'));
  }
}

/// 每部影片仅记播放偏好，字幕文本由原文件、缓存或独立草稿提供。
class PlaybackSubtitles {
  const PlaybackSubtitles({
    this.external,
    this.mode,
    this.translationFirst,
    this.offsetMs = 0,
    this.embeddedId,
  });

  final ExternalSubtitle? external;
  final String? mode;
  final bool? translationFirst;
  final int offsetMs;
  final String? embeddedId;

  bool get isOff => mode == 'off' && embeddedId == null;

  bool get isEmpty =>
      external == null &&
      mode == null &&
      translationFirst == null &&
      offsetMs == 0 &&
      embeddedId == null;

  PlaybackSubtitles copyWith({
    ExternalSubtitle? external,
    bool clearExternal = false,
    String? mode,
    bool? translationFirst,
    int? offsetMs,
    String? embeddedId,
  }) => PlaybackSubtitles(
    external: clearExternal ? null : external ?? this.external,
    mode: mode ?? this.mode,
    translationFirst: translationFirst ?? this.translationFirst,
    offsetMs: offsetMs ?? this.offsetMs,
    embeddedId: mode != null ? null : embeddedId ?? this.embeddedId,
  );

  Map<String, Object> toJson() => {
    'external': ?external?.toJson(),
    'mode': ?mode,
    'translationFirst': ?translationFirst,
    if (offsetMs != 0) 'offsetMs': offsetMs,
    'embeddedId': ?embeddedId,
  };

  static PlaybackSubtitles decode(Object? data) {
    if (data is! Map) return const PlaybackSubtitles();
    final ms = data['offsetMs'];
    final mode = data['mode'];
    return PlaybackSubtitles(
      external: ExternalSubtitle.decode(data['external']),
      translationFirst: data['translationFirst'] is bool
          ? data['translationFirst'] as bool
          : null,
      offsetMs: ms is int ? ms.clamp(-60000, 60000) : 0,
      mode: const {'off', 'original', 'translation', 'bilingual'}.contains(mode)
          ? mode as String
          : null,
      embeddedId: data['embeddedId'] is String
          ? data['embeddedId'] as String
          : null,
    );
  }
}
