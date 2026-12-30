import 'dart:io';

import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/playback_subtitles.dart';
import 'package:vsasr_app/src/video/video_subtitle_cache.dart';

enum SubtitleState { none, recognizedOnly, embeddedOnly, bilingual }

enum SubtitleSource {
  unknown,
  none,
  library,
  cache,
  external,
  embedded,
  loaded,
  draft,
  externalMissing,
  externalChanged,
  libraryMissing,
  offlineCache,
}

/// 只保留来源、可用性与计数。影视墙无需保存台词或解码任何媒体。
class SubtitleAvailability {
  const SubtitleAvailability(
    this.source, {
    this.state = SubtitleState.none,
    this.lines = 0,
    this.language = 'auto',
    this.target,
    this.unaligned,
  });

  final SubtitleSource source;
  final SubtitleState state;
  final int lines;
  final String language;
  final String? target;
  final int? unaligned;

  bool get available => state != SubtitleState.none;
  bool get brokenExternal =>
      source == SubtitleSource.externalMissing ||
      source == SubtitleSource.externalChanged;

  static const unknown = SubtitleAvailability(SubtitleSource.unknown);
  static const none = SubtitleAvailability(SubtitleSource.none);
  static const embedded = SubtitleAvailability(
    SubtitleSource.embedded,
    state: SubtitleState.embeddedOnly,
  );
  static const draft = SubtitleAvailability(SubtitleSource.draft);

  static SubtitleAvailability fromResult(
    SubtitleSource source,
    TranscriptionResult result,
  ) {
    if (result.isEmpty ||
        result.segments.any((s) => !s.isFinal) ||
        !result.segments.any((s) => s.text.trim().isNotEmpty)) {
      return none;
    }
    final translated = result.segments.any(
      (s) => s.translation?.trim().isNotEmpty == true,
    );
    return SubtitleAvailability(
      source,
      state: translated
          ? SubtitleState.bilingual
          : SubtitleState.recognizedOnly,
      lines: result.length,
      language: result.language,
      target: translated ? result.translationLanguage : null,
      unaligned: result.unalignedTranslationCount,
    );
  }

  String get sourceName => switch (source) {
    SubtitleSource.unknown => '字幕待检查',
    SubtitleSource.none => '还没有字幕',
    SubtitleSource.library => '库内',
    SubtitleSource.cache => '本地缓存',
    SubtitleSource.external => '外挂',
    SubtitleSource.embedded => '内嵌字幕',
    SubtitleSource.loaded => '当前文稿',
    SubtitleSource.draft => '可恢复字幕草稿',
    SubtitleSource.externalMissing => '外挂字幕失效',
    SubtitleSource.externalChanged => '外挂字幕已变更',
    SubtitleSource.libraryMissing => '库内字幕失效',
    SubtitleSource.offlineCache => '可离线查看缓存文稿',
  };

  String get label => !available || source == SubtitleSource.embedded
      ? sourceName
      : '$sourceName · ${state == SubtitleState.bilingual ? '双语' : '原文'}';
}

/// 首次验证用与播放器相同的解析和缓存规则。之后只复查文件元数据。
/// 记录有界且仅在本次运行内有效，播放时仍会完整读取选择的文件。
class SubtitleIndex {
  final _memo = <Object, SubtitleAvailability>{};

  Future<SubtitleAvailability> _remember(
    Object key,
    Future<SubtitleAvailability> Function() load,
  ) async {
    final hit = _memo[key];
    if (hit != null) return hit;
    final info = await load();
    if (_memo.length >= 384) _memo.remove(_memo.keys.first);
    return _memo[key] = info;
  }

  Future<SubtitleAvailability> external(ExternalSubtitle link) async {
    try {
      final stat = await File(link.path).stat();
      if (stat.type != FileSystemEntityType.file) {
        return const SubtitleAvailability(SubtitleSource.externalMissing);
      }
      return await _remember(
        (
          link.path,
          link.digest,
          link.split,
          stat.size,
          stat.modified,
          stat.changed,
        ),
        () async => SubtitleAvailability.fromResult(
          SubtitleSource.external,
          await link.load(),
        ),
      );
    } on FormatException {
      return const SubtitleAvailability(SubtitleSource.externalChanged);
    } on FileSystemException {
      return const SubtitleAvailability(SubtitleSource.externalMissing);
    }
  }

  Future<SubtitleAvailability> cached(
    VideoSubtitleCache cache,
    String path,
    String scope, {
    bool offline = false,
  }) async {
    final stat = await cache.resultStat(path);
    if (stat.type != FileSystemEntityType.file) {
      return SubtitleAvailability.none;
    }
    if (offline) {
      // 原片离线时只开放查看，不计入可直接启用的原文、双语筛选。
      return _remember(
        (
          path,
          cache.audioTrackIndex,
          'offline',
          stat.size,
          stat.modified,
          stat.changed,
        ),
        () async {
          final saved = await cache.readForRelink(path);
          return saved == null
              ? SubtitleAvailability.unknown
              : const SubtitleAvailability(SubtitleSource.offlineCache);
        },
      );
    }
    final video = await File(path).stat();
    if (video.type != FileSystemEntityType.file) {
      return SubtitleAvailability.unknown;
    }
    return _remember(
      (
        path,
        cache.audioTrackIndex,
        scope,
        stat.modified,
        stat.changed,
        stat.size,
        video.size,
        video.modified,
      ),
      () async {
        final result = await cache.peek(path, scope);
        return result == null
            ? SubtitleAvailability.none
            : SubtitleAvailability.fromResult(SubtitleSource.cache, result);
      },
    );
  }
}
