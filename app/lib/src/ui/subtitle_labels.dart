/// 播放器、片库和工作室共用的字幕轨标签。
library;

import 'package:vsasr_app/src/asr/segment.dart';

String subtitleLanguageName(String? code) {
  final normalized = code?.trim().toLowerCase().replaceAll('_', '-') ?? '';
  return switch (normalized.split('-').first) {
    'zh' || 'zho' || 'chi' || 'cmn' => '中文',
    'en' || 'eng' => '英语',
    'ja' || 'jpn' => '日语',
    'ko' || 'kor' => '韩语',
    'yue' => '粤语',
    'fr' || 'fra' || 'fre' => '法语',
    'de' || 'deu' || 'ger' => '德语',
    'es' || 'spa' => '西班牙语',
    'ru' || 'rus' => '俄语',
    'pt' || 'por' => '葡萄牙语',
    'mul' => '多种语言',
    '' || 'auto' || 'und' || 'unknown' || '自动检测' => '未知语种',
    _ => code!.trim(),
  };
}

/// 自动检测时按实际分句显示语种，文件命名仍使用原先的主语种规则。
String subtitleSourceLabel(TranscriptionResult? result) {
  final language = subtitleLanguageName(result?.language);
  if (result == null || language != '未知语种') return language;
  String? detected;
  for (final segment in result.segments) {
    final label = subtitleLanguageName(segment.language);
    if (label == '未知语种') continue;
    if (detected != null && detected != label) return '多种语言';
    detected = label;
  }
  return detected ?? language;
}

/// 目标语言需要标清简繁，和当前轨道的语种分开展示。
String translationTargetLabel(String code) =>
    switch (code.trim().toLowerCase()) {
      'zh-cn' || 'zh-hans' => '简体中文',
      'zh-tw' || 'zh-hant' || 'zh-hk' => '繁体中文',
      'en' || 'en-us' || 'en-gb' => '英文',
      'ja' || 'ja-jp' => '日文',
      'ko' => '韩文',
      _ => subtitleLanguageName(code),
    };

/// 时间码能配对时一对原译算一句，不能配对时分别列出原始轨道的句数。
String subtitleCountLabel(
  int count, {
  String? source,
  String? target,
  int? unaligned,
}) {
  if (unaligned == null) return '$count 句';
  final a = subtitleLanguageName(source);
  final b = subtitleLanguageName(target);
  final original = a == b || a == '未知语种' ? '原文' : a;
  final translation = a == b || b == '未知语种' ? '译文' : b;
  return '$original $count 句 · $translation $unaligned 句';
}

extension SubtitleCounts on TranscriptionResult {
  String get subtitleCount => subtitleCountLabel(
    length,
    source: language,
    target: translationLanguage,
    unaligned: unalignedTranslationCount,
  );
}
