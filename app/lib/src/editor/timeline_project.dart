/// 多轨时间线工程。
///
/// 与 Vimpo 的剪辑思路对齐：用户在时间线上排片段，最后导出一个成片。
/// 差别在于这里的模型刻意做小——**不提供拖拽 UI 与转场**，只提供
/// "排好顺序 + 定好位置 → 一条 ffmpeg 命令出片"。
///
/// 轨道分工：
/// - [TimelineTrackKind.video] 主视频轨。片段按顺序首尾相接，
///   位置由前面片段的时长累加得出，不接受手工指定；
/// - [TimelineTrackKind.overlay] 叠加轨（画中画/贴图）。靠 [TimelineClip.position]
///   对齐主轨时间，可留空档；
/// - [TimelineTrackKind.audio] 配音/音乐轨。同样靠 [TimelineClip.position] 对齐。
///
/// 主轨不做空档是有意的：真要留空档得插一段黑场素材，那是剪辑软件该操心的事，
/// 这里不想把"-t 静音片段"这种隐式行为塞进模型。
library;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';

/// 轨道类型。
enum TimelineTrackKind {
  video,
  overlay,
  audio;

  /// 中文名。留着是因为工程文件里可能已经存了它，界面显示走 [labelIn]。
  String get label => switch (this) {
    TimelineTrackKind.video => '主视频',
    TimelineTrackKind.overlay => '叠加',
    TimelineTrackKind.audio => '音频',
  };

  /// 按界面语言取轨道类型名。
  String labelIn(AppStrings strings) => switch (this) {
    TimelineTrackKind.video => strings.ui('主视频'),
    TimelineTrackKind.overlay => strings.ui('叠加'),
    TimelineTrackKind.audio => strings.ui('音频'),
  };

  static TimelineTrackKind? fromName(String? value) {
    if (value == null) return null;
    for (final TimelineTrackKind kind in TimelineTrackKind.values) {
      if (kind.name == value) return kind;
    }
    return null;
  }
}

/// 轨道上的一个片段：引用源媒体的某一段，放在时间线的某个位置。
class TimelineClip {
  const TimelineClip({
    required this.id,
    required this.sourcePath,
    required this.sourceStart,
    required this.sourceEnd,
    this.position = Duration.zero,
    this.label,
  });

  final String id;

  /// 源媒体路径（本地文件或 http/https 之外的可解码路径）。
  final String sourcePath;

  /// 在源媒体里的入点。
  final Duration sourceStart;

  /// 在源媒体里的出点。
  final Duration sourceEnd;

  /// 在时间线上的起点。主视频轨会被重新计算（见库文档）。
  final Duration position;

  final String? label;

  Duration get duration => sourceEnd - sourceStart;

  Duration get timelineEnd => position + duration;

  bool get isEmpty => duration <= Duration.zero;

  TimelineClip copyWith({
    String? id,
    String? sourcePath,
    Duration? sourceStart,
    Duration? sourceEnd,
    Duration? position,
    String? label,
  }) {
    return TimelineClip(
      id: id ?? this.id,
      sourcePath: sourcePath ?? this.sourcePath,
      sourceStart: sourceStart ?? this.sourceStart,
      sourceEnd: sourceEnd ?? this.sourceEnd,
      position: position ?? this.position,
      label: label ?? this.label,
    );
  }

  /// 从资料库片段转换：源媒体为整段，入出点即片段本身。
  factory TimelineClip.fromLibraryClip({
    required String id,
    required String sourcePath,
    required LibraryClip clip,
  }) {
    return TimelineClip(
      id: id,
      sourcePath: sourcePath,
      sourceStart: clip.start,
      sourceEnd: clip.end,
      label: clip.label,
    );
  }

  LibraryClip toLibraryClip() =>
      LibraryClip(start: sourceStart, end: sourceEnd, label: label);

  factory TimelineClip.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('时间线片段必须是 JSON 对象');
    }
    num secondsOf(Object? raw) => raw is num ? raw : 0;
    return TimelineClip(
      id: value['id'] is String ? value['id']! as String : '',
      sourcePath: value['source'] is String ? value['source']! as String : '',
      sourceStart: _duration(secondsOf(value['source_start'])),
      sourceEnd: _duration(secondsOf(value['source_end'])),
      position: _duration(secondsOf(value['position'])),
      label: value['label'] is String ? value['label'] as String : null,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'source': sourcePath,
    'source_start': _seconds(sourceStart),
    'source_end': _seconds(sourceEnd),
    'position': _seconds(position),
    if (label != null) 'label': label,
  };
}

/// 一条轨道。
class TimelineTrack {
  const TimelineTrack({
    required this.id,
    required this.kind,
    this.name,
    this.clips = const <TimelineClip>[],
  });

  final String id;
  final TimelineTrackKind kind;

  /// 用户给的名字，为空时用类型名。
  final String? name;

  final List<TimelineClip> clips;

  bool get isEmpty => clips.isEmpty;

  /// 最后一个片段的结束时间。
  Duration get end => clips.isEmpty
      ? Duration.zero
      : clips
            .map((TimelineClip clip) => clip.timelineEnd)
            .reduce((Duration a, Duration b) => a > b ? a : b);

  /// 插入一个片段。同一轨道上时间重叠会被拒绝。
  ///
  /// 主视频轨的位置由已有片段累加得出，传进来的 position 会被忽略。
  TimelineTrack addClip(TimelineClip clip) {
    final Duration position = kind == TimelineTrackKind.video
        ? end
        : clip.position;
    final TimelineClip placed = clip.copyWith(position: position);
    if (kind != TimelineTrackKind.video) {
      for (final TimelineClip existing in clips) {
        if (placed.position < existing.timelineEnd &&
            placed.timelineEnd > existing.position) {
          return this;
        }
      }
    }
    return TimelineTrack(
      id: id,
      kind: kind,
      name: name,
      clips: <TimelineClip>[...clips, placed]..sort(_byPosition),
    );
  }

  TimelineTrack removeClip(String clipId) => TimelineTrack(
    id: id,
    kind: kind,
    name: name,
    clips: <TimelineClip>[
      for (final TimelineClip clip in clips)
        if (clip.id != clipId) clip,
    ],
  );

  TimelineTrack replaceClips(List<TimelineClip> next) => TimelineTrack(
    id: id,
    kind: kind,
    name: name,
    clips: <TimelineClip>[...next]..sort(_byPosition),
  );

  factory TimelineTrack.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('时间线轨道必须是 JSON 对象');
    }
    final TimelineTrackKind? kind = TimelineTrackKind.fromName(
      value['kind'] is String ? value['kind'] as String : null,
    );
    return TimelineTrack(
      id: value['id'] is String ? value['id']! as String : '',
      kind: kind ?? TimelineTrackKind.video,
      name: value['name'] is String ? value['name'] as String : null,
      clips: <TimelineClip>[
        for (final Object? entry in _list(value['clips']))
          TimelineClip.fromJson(entry),
      ],
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind.name,
    if (name != null) 'name': name,
    'clips': <Object?>[for (final TimelineClip clip in clips) clip.toJson()],
  };
}

/// 一个剪辑工程。
class TimelineProject {
  const TimelineProject({this.tracks = const <TimelineTrack>[]});

  static const int formatVersion = 1;

  final List<TimelineTrack> tracks;

  TimelineTrack? trackById(String id) {
    for (final TimelineTrack track in tracks) {
      if (track.id == id) return track;
    }
    return null;
  }

  Iterable<TimelineTrack> tracksOfKind(TimelineTrackKind kind) sync* {
    for (final TimelineTrack track in tracks) {
      if (track.kind == kind) yield track;
    }
  }

  /// 主视频轨（取第一条）。
  TimelineTrack? get videoTrack {
    for (final TimelineTrack track in tracks) {
      if (track.kind == TimelineTrackKind.video) return track;
    }
    return null;
  }

  /// 成片总时长：主视频轨优先，其次取所有轨道最晚结束时间。
  Duration get totalDuration {
    final TimelineTrack? main = videoTrack;
    if (main != null && main.clips.isNotEmpty) return main.end;
    Duration max = Duration.zero;
    for (final TimelineTrack track in tracks) {
      if (track.end > max) max = track.end;
    }
    return max;
  }

  bool get isEmpty => tracks.every((TimelineTrack track) => track.isEmpty);

  /// 全部片段引用的源媒体，按首次出现排序并去重。
  List<String> get sources {
    final List<String> result = <String>[];
    for (final TimelineTrack track in tracks) {
      for (final TimelineClip clip in track.clips) {
        if (!result.contains(clip.sourcePath)) result.add(clip.sourcePath);
      }
    }
    return result;
  }

  /// 轨道标题。存了名字就用名字（工程文件里的数据），否则按「类型 + 同类序号」现算，
  /// 这样切换界面语言后标题会跟着变，而不是把创建时的语言固化进工程。
  String titleOf(TimelineTrack track, AppStrings strings) {
    final String stored = (track.name ?? '').trim();
    if (stored.isNotEmpty) return stored;
    if (track.kind == TimelineTrackKind.video) {
      return track.kind.labelIn(strings);
    }
    int ordinal = 0;
    for (final TimelineTrack other in tracks) {
      if (other.kind != track.kind) continue;
      ordinal++;
      if (other.id == track.id) break;
    }
    return '${track.kind.labelIn(strings)} $ordinal';
  }

  /// 导出前的问题清单。为空表示可以导出。
  ///
  /// [strings] 不传时按简体中文，命令行与既有测试不必为此改签名。
  List<String> validate({AppStrings? strings}) {
    final AppStrings s = strings ?? const AppStrings(UiLanguage.zhHans);
    final List<String> problems = <String>[];
    if (isEmpty) {
      problems.add(s.ui('时间线上还没有片段'));
      return problems;
    }
    final TimelineTrack? main = videoTrack;
    if (main == null || main.clips.isEmpty) {
      problems.add(s.ui('缺少主视频轨，或主视频轨上没有片段'));
    }
    for (final TimelineTrack track in tracks) {
      final String title = titleOf(track, s);
      for (final TimelineClip clip in track.clips) {
        if (clip.sourcePath.trim().isEmpty) {
          problems.add(s.ui('「%1」上有片段没有源媒体', <Object>[title]));
        }
        if (clip.sourceEnd <= clip.sourceStart) {
          problems.add(s.ui('「%1」上有片段的出点不晚于入点', <Object>[title]));
        }
        if (track.kind != TimelineTrackKind.video &&
            clip.position < Duration.zero) {
          problems.add(s.ui('「%1」上有片段位置为负', <Object>[title]));
        }
      }
    }
    // 叠加/配音不能跑到成片之外，否则用户看到的是"加了但没出现"。
    final Duration total = totalDuration;
    for (final TimelineTrack track in tracks) {
      if (track.kind == TimelineTrackKind.video) continue;
      final String title = titleOf(track, s);
      for (final TimelineClip clip in track.clips) {
        if (total > Duration.zero && clip.position >= total) {
          problems.add(s.ui('「%1」上有片段起点晚于成片结尾', <Object>[title]));
        }
      }
    }
    return problems;
  }

  TimelineProject addTrack(TimelineTrack track) =>
      TimelineProject(tracks: <TimelineTrack>[...tracks, track]);

  TimelineProject replaceTrack(TimelineTrack next) => TimelineProject(
    tracks: <TimelineTrack>[
      for (final TimelineTrack track in tracks)
        if (track.id == next.id) next else track,
    ],
  );

  TimelineProject removeTrack(String trackId) => TimelineProject(
    tracks: <TimelineTrack>[
      for (final TimelineTrack track in tracks)
        if (track.id != trackId) track,
    ],
  );

  factory TimelineProject.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('时间线工程必须是 JSON 对象');
    }
    return TimelineProject(
      tracks: <TimelineTrack>[
        for (final Object? entry in _list(value['tracks']))
          TimelineTrack.fromJson(entry),
      ],
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'version': formatVersion,
    'tracks': <Object?>[
      for (final TimelineTrack track in tracks) track.toJson(),
    ],
  };
}

int _byPosition(TimelineClip a, TimelineClip b) =>
    a.position.compareTo(b.position);

Duration _duration(num seconds) =>
    Duration(milliseconds: (seconds.toDouble() * 1000).round());

double _seconds(Duration value) =>
    value.inMicroseconds / Duration.microsecondsPerSecond;

List<Object?> _list(Object? value) {
  if (value is List) return value;
  return const <Object?>[];
}
