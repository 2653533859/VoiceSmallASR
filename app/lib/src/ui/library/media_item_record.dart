/// 媒体资料库项目记录（对齐 Vimpo MediaItemRecord / item.json 结构）。
library;

import 'package:vsasr_app/src/asr/segment.dart';

/// 字幕轨状态概览。
enum SubtitleState {
  none,
  recognizedOnly, // 原声 · 语音识别
  embeddedOnly,   // 原声 · 视频自带
  bilingual,      // 双语
}

/// 媒体处理状态。
enum MediaTaskPhase {
  idle,
  queued,       // 排队中
  transcribing, // 正在识别字幕…
  translating,  // 翻译中…
  completed,    // 已就绪
  failed,       // 失败
  missing,      // 原文件丢失
}

/// 媒体资料库单条目数据模型。
class MediaItemRecord {
  const MediaItemRecord({
    required this.id,
    required this.title,
    required this.mediaPath,
    this.duration = Duration.zero,
    this.resolution = '1080p',
    this.subtitleState = SubtitleState.none,
    this.taskPhase = MediaTaskPhase.idle,
    this.progress = 0.0,
    this.coverPath,
    this.spokenLanguage = 'auto',
    this.targetLanguage,
    this.lineCount = 0,
    this.result,
    this.itemDirectory,
    this.createdAt,
  });

  final String id;
  final String title;
  final String mediaPath;

  /// 条目在资料库里的目录（含 item.json）。只记录媒体路径的条目为 null。
  /// 打开条目要靠它找回字幕与片段，不能拿 [id]（是 UUID，不是路径）当目录用。
  final String? itemDirectory;
  final Duration duration;
  final String resolution;
  final SubtitleState subtitleState;
  final MediaTaskPhase taskPhase;
  final double progress;
  final String? coverPath;
  final String spokenLanguage;
  final String? targetLanguage;
  final int lineCount;
  final TranscriptionResult? result;
  final DateTime? createdAt;

  MediaItemRecord copyWith({
    String? id,
    String? title,
    String? mediaPath,
    Duration? duration,
    String? resolution,
    SubtitleState? subtitleState,
    MediaTaskPhase? taskPhase,
    double? progress,
    String? coverPath,
    String? spokenLanguage,
    String? targetLanguage,
    int? lineCount,
    TranscriptionResult? result,
    String? itemDirectory,
    DateTime? createdAt,
  }) {
    return MediaItemRecord(
      id: id ?? this.id,
      title: title ?? this.title,
      mediaPath: mediaPath ?? this.mediaPath,
      duration: duration ?? this.duration,
      resolution: resolution ?? this.resolution,
      subtitleState: subtitleState ?? this.subtitleState,
      taskPhase: taskPhase ?? this.taskPhase,
      progress: progress ?? this.progress,
      coverPath: coverPath ?? this.coverPath,
      spokenLanguage: spokenLanguage ?? this.spokenLanguage,
      targetLanguage: targetLanguage ?? this.targetLanguage,
      lineCount: lineCount ?? this.lineCount,
      result: result ?? this.result,
      itemDirectory: itemDirectory ?? this.itemDirectory,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// 格式化显示时长，如 04:21 或 01:23:45
  String get formattedDuration {
    final int hours = duration.inHours;
    final int minutes = duration.inMinutes.remainder(60);
    final int seconds = duration.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}
