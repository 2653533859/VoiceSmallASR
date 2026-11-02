/// 把一段字幕拆成带「原文/译文」身份的行。
///
/// 播放器叠加、工作室监看与硬字幕导出都从这里取行，保证三处对
/// 「哪一行是译文」的判断完全一致——译文单独样式、ASS 的 Secondary
/// 样式都依赖这个身份。空行（空文本）会被跳过。
library;

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_style.dart';

/// 字幕叠加层里的一行。
class SubtitleLine {
  const SubtitleLine(this.text, {required this.isTranslation});

  final String text;

  /// 译文行（说话人前缀与原文行都是 false）。
  final bool isTranslation;
}

/// 按显示模式与双语排布拆行；语义与旧版整段拼接完全一致。
List<SubtitleLine> subtitleLinesForSegment(
  Segment segment,
  VideoSubtitleDisplayMode mode, {
  SubtitleBilingualOrder order = SubtitleBilingualOrder.originalFirst,
}) {
  final String speaker = (segment.speaker ?? '').trim();
  final String text = segment.text;
  final String translation = (segment.translation ?? '').trim();
  SubtitleLine? speakerLine() => speaker.isEmpty
      ? null
      : SubtitleLine('【$speaker】', isTranslation: false);
  return switch (mode) {
    VideoSubtitleDisplayMode.off => const <SubtitleLine>[],
    VideoSubtitleDisplayMode.original => <SubtitleLine>[
      ?speakerLine(),
      if (text.isNotEmpty) SubtitleLine(text, isTranslation: false),
    ],
    VideoSubtitleDisplayMode.translation => <SubtitleLine>[
      if (translation.isNotEmpty)
        SubtitleLine(translation, isTranslation: true),
    ],
    VideoSubtitleDisplayMode.bilingual => <SubtitleLine>[
      ?speakerLine(),
      // 双语时原文的上下位置跟着样式走：有人习惯先看译文，有人习惯先看原文。
      if (order == SubtitleBilingualOrder.translationFirst &&
          translation.isNotEmpty)
        SubtitleLine(translation, isTranslation: true),
      if (text.isNotEmpty) SubtitleLine(text, isTranslation: false),
      if (order == SubtitleBilingualOrder.originalFirst &&
          translation.isNotEmpty)
        SubtitleLine(translation, isTranslation: true),
    ],
  };
}
