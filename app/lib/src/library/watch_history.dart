import 'dart:convert';

import 'package:vsasr_app/src/library/playback_subtitles.dart';

/// 只记录本地播放状态，不把浏览数据写进字幕工程或共享的影视库。
class WatchEntry {
  const WatchEntry({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.playedAt = 0,
    this.favorite = false,
    this.direct = false,
    this.mediaSignature,
    this.itemId,
    this.directSource,
    this.hasEmbedded,
    this.audioTrackIndex = 0,
    this.autoAudioTrack = true,
    this.subtitles = const PlaybackSubtitles(),
  });

  final Duration position;
  final Duration duration;
  final int playedAt;
  final bool favorite;
  final bool direct;
  final String? mediaSignature;
  final String? itemId;
  // 旧直开标记留在本机。只对实际接收这份记录的条目加载，避免跨库串片。
  final String? directSource;
  final bool? hasEmbedded;
  // 自动模式也记录上次实际播放的音轨，供影视库查询字幕。重新打开时重新探测。
  final int audioTrackIndex;
  final bool autoAudioTrack;
  final PlaybackSubtitles subtitles;

  bool get resumable =>
      playedAt > 0 &&
      position.inSeconds >= 2 &&
      duration > Duration.zero &&
      position < duration * 0.98;
  double get progress => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  WatchEntry copyWith({
    Duration? position,
    Duration? duration,
    int? playedAt,
    bool? favorite,
    bool? direct,
    String? mediaSignature,
    String? itemId,
    String? directSource,
    bool? hasEmbedded,
    int? audioTrackIndex,
    bool? autoAudioTrack,
    PlaybackSubtitles? subtitles,
  }) => WatchEntry(
    position: position ?? this.position,
    duration: duration ?? this.duration,
    playedAt: playedAt ?? this.playedAt,
    favorite: favorite ?? this.favorite,
    direct: direct ?? this.direct,
    mediaSignature: mediaSignature ?? this.mediaSignature,
    itemId: itemId ?? this.itemId,
    directSource: directSource ?? this.directSource,
    hasEmbedded: hasEmbedded ?? this.hasEmbedded,
    audioTrackIndex: audioTrackIndex ?? this.audioTrackIndex,
    autoAudioTrack: autoAudioTrack ?? this.autoAudioTrack,
    subtitles: subtitles ?? this.subtitles,
  );

  WatchEntry toggleFavorite() => copyWith(favorite: !favorite);

  bool get _validPlay =>
      playedAt > 0 &&
      duration > Duration.zero &&
      position >= Duration.zero &&
      position <= duration + const Duration(seconds: 1);

  /// 合并同一原片的直开和条目记录。看完或主动从头看也是有效观看，
  /// 不按最大播放位置合并。调用处负责先核对路径和媒体采样并备份。
  WatchEntry linkTo({
    required String path,
    required String id,
    required String signature,
    WatchEntry? existing,
  }) {
    final other = existing ?? const WatchEntry();
    final libraryWins =
        other._validPlay && (!_validPlay || other.playedAt >= playedAt);
    final latest = libraryWins ? other : this;
    final previous = libraryWins ? this : other;
    return latest.copyWith(
      direct: false,
      directSource: path,
      itemId: id,
      mediaSignature: signature,
      favorite: favorite || other.favorite,
      subtitles: latest.subtitles.isEmpty
          ? previous.subtitles
          : latest.subtitles,
      hasEmbedded: latest.hasEmbedded ?? previous.hasEmbedded,
    );
  }

  Map<String, Object> toJson() => {
    'position': position.inMilliseconds,
    'duration': duration.inMilliseconds,
    'playedAt': playedAt,
    'favorite': favorite,
    'direct': direct,
    'mediaSignature': ?mediaSignature,
    'itemId': ?itemId,
    'directSource': ?directSource,
    'hasEmbedded': ?hasEmbedded,
    if (audioTrackIndex != 0) 'audioTrackIndex': audioTrackIndex,
    if (!autoAudioTrack) 'autoAudioTrack': false,
    if (!subtitles.isEmpty) 'subtitles': subtitles.toJson(),
  };

  static Map<String, WatchEntry> decode(String? raw) {
    final entries = <String, WatchEntry>{};
    if (raw == null) return entries;
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return entries;
      for (final item in data.entries) {
        if (item.value case {
          'position': int ms,
          'duration': int total,
          'playedAt': int at,
          'favorite': bool favorite,
          'direct': bool direct,
        }) {
          if (ms < 0 || total < 0 || at < 0) continue;
          final signature = item.value['mediaSignature'];
          final data = item.value as Map;
          final audioIndex = data['audioTrackIndex'];
          entries[item.key] = WatchEntry(
            audioTrackIndex: audioIndex is int && audioIndex >= 0
                ? audioIndex
                : 0,
            autoAudioTrack: data['autoAudioTrack'] != false,
            itemId: data['itemId'] is String ? data['itemId'] as String : null,
            directSource: data['directSource'] is String
                ? data['directSource'] as String
                : null,
            hasEmbedded: data['hasEmbedded'] is bool
                ? data['hasEmbedded'] as bool
                : null,
            subtitles: PlaybackSubtitles.decode(data['subtitles']),
            mediaSignature: signature is String ? signature : null,
            position: Duration(milliseconds: ms),
            duration: Duration(milliseconds: total),
            playedAt: at,
            favorite: favorite,
            direct: direct,
          );
        }
      }
    } on FormatException {
      return entries;
    }
    return entries;
  }
}
