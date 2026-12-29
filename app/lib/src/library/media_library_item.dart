/// 媒体资料库的数据模型：资料库清单、媒体条目、字幕轨与片段。
///
/// 字段与 Vimpo 1.x 的 `.vimpo` 资料库保持兼容：写入时同时包含它认识的
/// `library.json`（`createdAt` / `format` / `id`）与 `item.json` 公开字段，
/// 因此本应用建立的资料库仍可被 Vimpo 读取，反过来也能直接打开 Vimpo 资料库。
/// `linkedVideoBookmark` 是 macOS 安全作用域书签，本应用不解析；除显式重新定位外原样保留。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/video/remote_source.dart';

const String kLibraryManifestSchema = 'voicesmallasr.library';
const int kLibraryManifestVersion = 1;
const String kLibraryItemSchema = 'voicesmallasr.library.item';
const int kLibraryItemVersion = 1;

/// 资料库目录包支持的扩展名。`.vimpo` 为 Vimpo 资料库，只读其公开字段。
const List<String> kLibraryExtensions = <String>['.vlib', '.vimpo'];

/// 常见视频文件扩展名。用于判断条目是「拷贝入库」（目录里自带视频）还是
/// 「链接入库」（只记路径）——两种在删除时要给不同的警告。
const List<String> kVideoFileExtensions = <String>[
  '.mp4',
  '.mov',
  '.m4v',
  '.mkv',
  '.webm',
  '.avi',
  '.flv',
  '.wmv',
  '.ts',
  '.mpg',
  '.mpeg',
];

/// 字幕来源。Vimpo 的 `recognized` / `translated` 直接映射，未知值保留为 [unknown]，
/// 这样读取别人的资料库时不会把无法识别的来源整条丢掉。
enum LibrarySubtitleOrigin {
  recognized,
  translated,
  platform,
  imported,
  unknown;

  static LibrarySubtitleOrigin parse(Object? value) {
    return switch (value) {
      'recognized' => LibrarySubtitleOrigin.recognized,
      'translated' => LibrarySubtitleOrigin.translated,
      'platform' => LibrarySubtitleOrigin.platform,
      'imported' => LibrarySubtitleOrigin.imported,
      _ => LibrarySubtitleOrigin.unknown,
    };
  }

  String get wireName => switch (this) {
    LibrarySubtitleOrigin.recognized => 'recognized',
    LibrarySubtitleOrigin.translated => 'translated',
    LibrarySubtitleOrigin.platform => 'platform',
    LibrarySubtitleOrigin.imported => 'imported',
    LibrarySubtitleOrigin.unknown => 'unknown',
  };

  String get label => switch (this) {
    LibrarySubtitleOrigin.recognized => '识别',
    LibrarySubtitleOrigin.translated => '翻译',
    LibrarySubtitleOrigin.platform => '平台',
    LibrarySubtitleOrigin.imported => '导入',
    LibrarySubtitleOrigin.unknown => '未知',
  };
}

/// 资料库里的一条字幕轨。
///
/// [source] 保留原始来源元数据（识别模型、口语语言、翻译服务商与模型名等），
/// 读写都按不透明 Map 透传，新增字段不需要改这里。
class LibrarySubtitleTrack {
  const LibrarySubtitleTrack({
    required this.fileName,
    required this.languageCode,
    required this.isOriginal,
    required this.origin,
    this.lineCount = 0,
    this.updatedAt,
    this.source = const <String, Object?>{},
  });

  final String fileName;
  final String languageCode;
  final bool isOriginal;
  final LibrarySubtitleOrigin origin;
  final int lineCount;
  final DateTime? updatedAt;
  final Map<String, Object?> source;

  factory LibrarySubtitleTrack.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('字幕轨必须是 JSON 对象');
    }
    final Object? fileName = value['fileName'];
    if (fileName is! String || fileName.isEmpty) {
      throw const FormatException('字幕轨缺少 fileName');
    }
    final Object? rawSource = value['source'];
    return LibrarySubtitleTrack(
      fileName: fileName,
      languageCode: value['languageCode'] is String
          ? value['languageCode'] as String
          : '',
      isOriginal: value['isOriginal'] == true,
      origin: LibrarySubtitleOrigin.parse(value['origin']),
      lineCount: value['lineCount'] is num
          ? (value['lineCount']! as num).toInt()
          : 0,
      updatedAt: value['updatedAt'] is String
          ? DateTime.tryParse(value['updatedAt'] as String)
          : null,
      source: rawSource is Map
          ? rawSource.map(
              (Object? key, Object? item) =>
                  MapEntry<String, Object?>(key.toString(), item),
            )
          : const <String, Object?>{},
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'fileName': fileName,
    'languageCode': languageCode,
    'isOriginal': isOriginal,
    'origin': origin.wireName,
    'lineCount': lineCount,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    if (source.isNotEmpty) 'source': source,
  };

  LibrarySubtitleTrack copyWith({
    String? fileName,
    String? languageCode,
    bool? isOriginal,
    LibrarySubtitleOrigin? origin,
    int? lineCount,
    DateTime? updatedAt,
    Map<String, Object?>? source,
  }) {
    return LibrarySubtitleTrack(
      fileName: fileName ?? this.fileName,
      languageCode: languageCode ?? this.languageCode,
      isOriginal: isOriginal ?? this.isOriginal,
      origin: origin ?? this.origin,
      lineCount: lineCount ?? this.lineCount,
      updatedAt: updatedAt ?? this.updatedAt,
      source: source ?? this.source,
    );
  }
}

/// 资料库里的一个片段标记（Vimpo 的 clips）。
class LibraryClip {
  const LibraryClip({
    required this.start,
    required this.end,
    this.label,
  });

  final Duration start;
  final Duration end;
  final String? label;

  factory LibraryClip.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('片段必须是 JSON 对象');
    }
    return LibraryClip(
      start: Duration(
        microseconds:
            ((value['start'] is num ? value['start']! as num : 0) * 1000000)
                .round(),
      ),
      end: Duration(
        microseconds:
            ((value['end'] is num ? value['end']! as num : 0) * 1000000)
                .round(),
      ),
      label: value['label'] is String ? value['label'] as String : null,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start.inMicroseconds / 1000000,
    'end': end.inMicroseconds / 1000000,
    if (label != null) 'label': label,
  };
}

/// 资料库里的一个媒体条目，对应磁盘上的一个条目目录。
///
/// 媒体本身只保存引用（[linkedVideo]），不复制大视频——与 Vimpo 一致。
class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.title,
    this.coverFile,
    this.duration = Duration.zero,
    this.createdAt,
    this.linkedVideo,
    this.linkedVideoBookmark,
    this.mediaSignature,
    this.remoteSource,
    this.playbackPosition = Duration.zero,
    this.subtitles = const <LibrarySubtitleTrack>[],
    this.clips = const <LibraryClip>[],
    this.folderName,
  });

  final String id;
  final String title;
  final String? coverFile;
  final Duration duration;
  final DateTime? createdAt;

  /// 引用的原始媒体绝对路径。为空表示媒体缺失，需要重新定位。
  final String? linkedVideo;

  /// macOS 安全作用域书签（base64）。本应用不解析，回写时原样保留。
  final String? linkedVideoBookmark;

  /// 可选的本机文件采样，用于找回原片。旧版和外部资料库没有此字段。
  final String? mediaSignature;

  /// 入库、直接打开和找回文件时抽样，普通浏览无需逐个读取媒体。
  static Future<String?> sampleMedia(String path) async {
    try {
      if (AndroidMediaDocuments.manages(path) &&
          !await AndroidMediaDocuments.available(path, restore: true)) {
        return null;
      }
      final file = await File(path).open();
      try {
        final size = await file.length();
        if (size <= 0) return null;
        const block = 4096;
        final bytes = <int>[];
        final last = (size - block).clamp(0, size);
        for (final offset in {0, last ~/ 2, last}) {
          await file.setPosition(offset);
          bytes.addAll(await file.read(block));
        }
        return 'v1-$size-${sha256.convert(bytes)}';
      } finally {
        await file.close();
      }
    } on FileSystemException {
      return null;
    }
  }

  /// 这条媒体的网页来源。只存了声音的条目靠它联网补画面。
  ///
  /// 写进 `item.json` 的 `remoteSource` 字段；Vimpo 读到自己不认识的字段会
  /// 忽略，因此两个应用仍能互相打开对方的资料库。
  final RemoteSourceRef? remoteSource;

  final Duration playbackPosition;
  final List<LibrarySubtitleTrack> subtitles;
  final List<LibraryClip> clips;

  /// 条目目录名。新建时为空，由资料库写入后回填。
  final String? folderName;

  /// 磁盘上的条目目录名：优先用已记录的，新建时按「标题 [ID 前段]」生成。
  String get resolvedFolderName => folderName ?? defaultFolderName;

  String get defaultFolderName =>
      '${_sanitizeForPath(title)} [${shortId(id).toUpperCase()}]';

  bool get hasSubtitles => subtitles.isNotEmpty;

  bool get isMediaMissing => linkedVideo == null || linkedVideo!.isEmpty;

  LibrarySubtitleTrack? get originalTrack {
    for (final LibrarySubtitleTrack track in subtitles) {
      if (track.isOriginal) return track;
    }
    return subtitles.isEmpty ? null : subtitles.first;
  }

  List<LibrarySubtitleTrack> get translatedTracks => subtitles
      .where((LibrarySubtitleTrack track) => !track.isOriginal)
      .toList(growable: false);

  factory LibraryItem.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('媒体条目必须是 JSON 对象');
    }
    final Object? id = value['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('媒体条目缺少 id');
    }
    final Object? title = value['title'];
    final Object? rawSubtitles = value['subtitles'];
    final Object? rawClips = value['clips'];
    return LibraryItem(
      id: id,
      title: title is String && title.isNotEmpty ? title : '未命名',
      coverFile: value['cover'] is String ? value['cover'] as String : null,
      duration: Duration(
        milliseconds:
            ((value['duration'] is num ? value['duration']! as num : 0) * 1000)
                .round(),
      ),
      createdAt: value['createdAt'] is String
          ? DateTime.tryParse(value['createdAt'] as String)
          : null,
      linkedVideo: value['linkedVideo'] is String
          ? value['linkedVideo'] as String
          : null,
      mediaSignature: value['mediaSignature'] is String
          ? value['mediaSignature'] as String
          : null,
      linkedVideoBookmark: value['linkedVideoBookmark'] is String
          ? value['linkedVideoBookmark'] as String
          : null,
      remoteSource: RemoteSourceRef.tryParse(value['remoteSource']),
      playbackPosition: Duration(
        milliseconds: ((value['playbackPosition'] is num
                    ? value['playbackPosition']! as num
                    : 0) *
                1000)
            .round(),
      ),
      subtitles: rawSubtitles is List
          ? rawSubtitles
              .map(LibrarySubtitleTrack.fromJson)
              .toList(growable: false)
          : const <LibrarySubtitleTrack>[],
      clips: rawClips is List
          ? rawClips.map(LibraryClip.fromJson).toList(growable: false)
          : const <LibraryClip>[],
      folderName: null,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': kLibraryItemSchema,
    'version': kLibraryItemVersion,
    'id': id,
    'title': title,
    if (coverFile != null) 'cover': coverFile,
    'duration': duration.inMilliseconds / 1000,
    if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    if (linkedVideo != null) 'linkedVideo': linkedVideo,
    if (mediaSignature != null) 'mediaSignature': mediaSignature,
    if (linkedVideoBookmark != null) 'linkedVideoBookmark': linkedVideoBookmark,
    if (remoteSource != null) 'remoteSource': remoteSource!.toJson(),
    'playbackPosition': playbackPosition.inMilliseconds / 1000,
    'subtitles': subtitles
        .map((LibrarySubtitleTrack track) => track.toJson())
        .toList(growable: false),
    'clips': clips
        .map((LibraryClip clip) => clip.toJson())
        .toList(growable: false),
  };

  LibraryItem copyWith({
    String? id,
    String? title,
    String? coverFile,
    Duration? duration,
    DateTime? createdAt,
    String? linkedVideo,
    String? linkedVideoBookmark,
    String? mediaSignature,
    RemoteSourceRef? remoteSource,
    bool clearRemoteSource = false,
    Duration? playbackPosition,
    List<LibrarySubtitleTrack>? subtitles,
    List<LibraryClip>? clips,
    String? folderName,
  }) {
    return LibraryItem(
      id: id ?? this.id,
      title: title ?? this.title,
      coverFile: coverFile ?? this.coverFile,
      duration: duration ?? this.duration,
      createdAt: createdAt ?? this.createdAt,
      linkedVideo: linkedVideo ?? this.linkedVideo,
      linkedVideoBookmark: linkedVideoBookmark ?? this.linkedVideoBookmark,
      mediaSignature:
          mediaSignature ??
          (linkedVideo == null || linkedVideo == this.linkedVideo
              ? this.mediaSignature
              : null),
      remoteSource: clearRemoteSource
          ? null
          : (remoteSource ?? this.remoteSource),
      playbackPosition: playbackPosition ?? this.playbackPosition,
      subtitles: subtitles ?? this.subtitles,
      clips: clips ?? this.clips,
      folderName: folderName ?? this.folderName,
    );
  }

  /// 生成稳定的条目 ID。用路径加时间戳做种子，保证同一份媒体重复导入也能区分，
  /// 同时格式化成 UUID 形状，方便与 Vimpo 的目录命名习惯对齐。
  static String newId(String seed) {
    final String hex = sha256.convert(utf8.encode(seed)).toString();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  static String shortId(String id) {
    final String compact = id.replaceAll('-', '');
    return compact.length <= 8 ? compact : compact.substring(0, 8);
  }

  static String titleFromPath(String path) =>
      p.basenameWithoutExtension(path).trim().isEmpty
          ? '未命名'
          : p.basenameWithoutExtension(path);
}

/// 资料库清单，对应资料库根目录下的 `library.json`。
class LibraryManifest {
  const LibraryManifest({
    required this.id,
    this.title,
    this.createdAt,
    this.format = 1,
  });

  final String id;
  final String? title;
  final DateTime? createdAt;

  /// 资料库格式版本，与 Vimpo 的 `format` 字段同名同义。
  final int format;

  factory LibraryManifest.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('资料库清单必须是 JSON 对象');
    }
    final Object? id = value['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('资料库缺少 id');
    }
    return LibraryManifest(
      id: id,
      title: value['title'] is String ? value['title'] as String : null,
      createdAt: value['createdAt'] is String
          ? DateTime.tryParse(value['createdAt'] as String)
          : null,
      format: value['format'] is num ? (value['format']! as num).toInt() : 1,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schema': kLibraryManifestSchema,
    'version': kLibraryManifestVersion,
    'format': format,
    'id': id,
    if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    if (title != null) 'title': title,
  };
}

/// 一个已打开的媒体资料库。
class MediaLibrary {
  const MediaLibrary({
    required this.directory,
    required this.manifest,
    required this.items,
  });

  final Directory directory;
  final LibraryManifest manifest;
  final List<LibraryItem> items;

  String get path => directory.path;

  String get title =>
      manifest.title ?? p.basenameWithoutExtension(directory.path);

  LibraryItem? itemById(String id) {
    for (final LibraryItem item in items) {
      if (item.id == id) return item;
    }
    return null;
  }
}

/// 把标题清洗成可安全用作目录名的形式。
String _sanitizeForPath(String value) {
  final String cleaned = value
      .replaceAll(RegExp(r'[/\:\*\?"<>\|\r\n\t]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return '未命名';
  return cleaned.length <= 80 ? cleaned : cleaned.substring(0, 80);
}
