/// Vimpo 复合目录工程包（.vimpo）解析与导出。
///
/// 格式规范对齐 macOS Vimpo 原版：
/// - 根目录或条目目录包含 item.json 与 library.json
/// - 原文与译文字幕分语言存储为 `video.<lang>.srt`
/// - 媒体文件通过 linkedVideo 路径与 linkedVideoBookmark 关联
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/project/project_file.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

/// Vimpo 字幕轨道元数据。
class VimpoSubtitleMetadata {
  const VimpoSubtitleMetadata({
    required this.fileName,
    required this.isOriginal,
    required this.languageCode,
    required this.lineCount,
    required this.origin,
    required this.source,
    required this.updatedAt,
  });

  factory VimpoSubtitleMetadata.fromJson(Map<String, dynamic> json) {
    return VimpoSubtitleMetadata(
      fileName: json['fileName'] as String? ?? 'video.srt',
      isOriginal: json['isOriginal'] as bool? ?? false,
      languageCode: json['languageCode'] as String? ?? 'auto',
      lineCount: json['lineCount'] as int? ?? 0,
      origin: json['origin'] as String? ?? 'recognized',
      source: (json['source'] as Map<String, dynamic>?) ?? <String, dynamic>{},
      updatedAt: json['updatedAt'] as String? ?? DateTime.now().toUtc().toIso8601String(),
    );
  }

  final String fileName;
  final bool isOriginal;
  final String languageCode;
  final int lineCount;
  final String origin;
  final Map<String, dynamic> source;
  final String updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fileName': fileName,
        'isOriginal': isOriginal,
        'languageCode': languageCode,
        'lineCount': lineCount,
        'origin': origin,
        'source': source,
        'updatedAt': updatedAt,
      };
}

/// Vimpo 媒体条目元数据（item.json）。
class VimpoItemMetadata {
  const VimpoItemMetadata({
    required this.id,
    required this.title,
    required this.duration,
    required this.linkedVideo,
    this.linkedVideoBookmark,
    this.playbackPosition = 0.0,
    this.cover = 'cover.jpg',
    required this.createdAt,
    this.clips = const <Map<String, dynamic>>[],
    this.subtitles = const <VimpoSubtitleMetadata>[],
  });

  factory VimpoItemMetadata.fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawSubs = json['subtitles'] as List<dynamic>? ?? <dynamic>[];
    final List<VimpoSubtitleMetadata> subs = rawSubs
        .whereType<Map<String, dynamic>>()
        .map(VimpoSubtitleMetadata.fromJson)
        .toList();

    return VimpoItemMetadata(
      id: json['id'] as String? ?? 'item-${DateTime.now().millisecondsSinceEpoch}',
      title: json['title'] as String? ?? 'Untitled',
      duration: (json['duration'] as num?)?.toDouble() ?? 0.0,
      linkedVideo: json['linkedVideo'] as String? ?? '',
      linkedVideoBookmark: json['linkedVideoBookmark'] as String?,
      playbackPosition: (json['playbackPosition'] as num?)?.toDouble() ?? 0.0,
      cover: json['cover'] as String?,
      createdAt: json['createdAt'] as String? ?? DateTime.now().toUtc().toIso8601String(),
      clips: (json['clips'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? <Map<String, dynamic>>[],
      subtitles: subs,
    );
  }

  final String id;
  final String title;
  final double duration;
  final String linkedVideo;
  final String? linkedVideoBookmark;
  final double playbackPosition;
  final String? cover;
  final String createdAt;
  final List<Map<String, dynamic>> clips;
  final List<VimpoSubtitleMetadata> subtitles;

  /// 同一条目有多条历史译轨时，与播放器一致，取最后写入的一条。
  VimpoSubtitleMetadata? get originalTrack =>
      subtitles.where((track) => track.isOriginal).lastOrNull ??
      subtitles.firstOrNull;

  VimpoSubtitleMetadata? get translatedTrack {
    final original = originalTrack;
    final other = subtitles.where(
      (track) => !track.isOriginal && track.fileName != original?.fileName,
    );
    final translated = other
        .where((track) => track.origin == 'translated')
        .lastOrNull;
    if (translated != null) return translated;
    // 旧版双轨资料库只有 isOriginal 标记。多条未标注的备选轨道不猜测。
    return original?.isOriginal == true && other.length == 1
        ? other.single
        : null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'clips': clips,
        if (cover != null) 'cover': cover,
        'createdAt': createdAt,
        'duration': duration,
        'id': id,
        'linkedVideo': linkedVideo,
        if (linkedVideoBookmark != null) 'linkedVideoBookmark': linkedVideoBookmark,
        'playbackPosition': playbackPosition,
        'subtitles': subtitles.map((s) => s.toJson()).toList(),
        'title': title,
      };
}

/// 检查路径是否为 Vimpo Bundle 目录或包含 item.json 的包。
bool isVimpoBundle(FileSystemEntity entity) {
  if (entity is! Directory) return false;
  final String path = entity.path;
  if (path.endsWith('.vimpo')) return true;
  return File(p.join(path, 'item.json')).existsSync() ||
      File(p.join(path, 'library.json')).existsSync();
}

/// 从 Vimpo 目录工程包中读取并解析工程。
Future<VsasrProject> loadVimpoBundle(Directory bundleDir) async {
  File? itemJsonFile = File(p.join(bundleDir.path, 'item.json'));
  Directory itemDir = bundleDir;

  if (!await itemJsonFile.exists()) {
    // 可能是 Library 根目录，搜索子目录里的 item.json
    final List<FileSystemEntity> children = await bundleDir.list().toList();
    for (final FileSystemEntity child in children) {
      if (child is Directory) {
        final File subItem = File(p.join(child.path, 'item.json'));
        if (await subItem.exists()) {
          itemJsonFile = subItem;
          itemDir = child;
          break;
        }
      }
    }
  }

  if (itemJsonFile == null || !await itemJsonFile.exists()) {
    throw FormatException('未在 ${bundleDir.path} 中找到有效的 item.json 元数据');
  }

  final String content = await itemJsonFile.readAsString();
  final Map<String, dynamic> json = jsonDecode(content) as Map<String, dynamic>;
  final VimpoItemMetadata metadata = VimpoItemMetadata.fromJson(json);

  final result = await readVimpoSubtitles(itemDir, metadata);
  return VsasrProject(
    mediaPath: metadata.linkedVideo.isNotEmpty ? metadata.linkedVideo : null,
    config: AsrConfig(language: result.language),
    result: result,
  );
}

/// 外部片库可能缺译、加句或重排。只用同一毫秒起止范围配对，避免缺一句后整轨串行。
Future<TranscriptionResult> readVimpoSubtitles(
  Directory directory,
  VimpoItemMetadata metadata,
) async {
  Future<List<Segment>> read(VimpoSubtitleMetadata? track) async {
    if (track == null || p.basename(track.fileName) != track.fileName) {
      return const [];
    }
    final file = File(p.join(directory.path, track.fileName));
    if (!await file.exists()) return const [];
    return parseSubtitleText(await file.readAsString(), format: 'srt').segments;
  }

  final original = metadata.originalTrack;
  final target = metadata.translatedTrack;
  var segments = await read(original);
  final translations = await read(target);
  int? unaligned;
  if (translations.isNotEmpty) {
    (int, int) time(Segment s) =>
        ((s.start * 1000).round(), (s.end * 1000).round());
    final byTime = {for (final cue in translations) time(cue): cue.text};
    var matches = 0;
    segments = segments
        .map((s) {
          final text = byTime.remove(time(s));
          if (text == null) return s;
          matches++;
          return s.copyWith(translation: text);
        })
        .toList(growable: false);
    if (matches != segments.length || matches != translations.length) {
      unaligned = translations.length;
    }
  }

  // 容器探测时长可能略短于末句，保留完整时间轴。
  return TranscriptionResult(
    language: original?.languageCode ?? 'auto',
    translationLanguage: translations.isEmpty ? '' : target!.languageCode,
    unalignedTranslationCount: unaligned,
    duration: segments.fold<double>(
      metadata.duration,
      (end, s) => math.max(end, s.end),
    ),
    segments: segments,
  );
}

String _sanitizeSegment(String raw, {required String fallback}) {
  final String cleaned = raw
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
      .replaceAll('..', '_');
  return cleaned.isEmpty ? fallback : cleaned;
}

Future<void> _writeTextAtomically(File target, String content) async {
  final File temp = File('${target.path}.tmp');
  await temp.writeAsString(content, flush: true);
  await temp.rename(target.path);
}

/// 将当前的识别、翻译与媒体结果导出为 Vimpo 规范的 .vimpo 目录工程包。
Future<Directory> exportVimpoBundle({
  required Directory targetParentDir,
  required String bundleName,
  required VsasrProject project,
  String? targetLanguage,
  String? translationProvider = 'custom',
  String? translationModel = 'gemini-3.5-flash-lite',
}) async {
  final String safeBase = _sanitizeSegment(
    bundleName.endsWith('.vimpo')
        ? bundleName.substring(0, bundleName.length - '.vimpo'.length)
        : bundleName,
    fallback: 'project',
  );
  final String dirName = '$safeBase.vimpo';
  final Directory bundleDir = Directory(p.join(targetParentDir.path, dirName));
  if (!await bundleDir.exists()) {
    await bundleDir.create(recursive: true);
  }

  final String nowIso = DateTime.now().toUtc().toIso8601String();
  // 语言未知时写 'auto'（与库内原文字幕的命名口径一致），不要兜底成日语：
  // 那会把未标注语言的识别结果一律标成日语，用户会以为英文被识别成了日语。
  final String origLang = _sanitizeSegment(
    project.result.language,
    fallback: 'auto',
  );
  final String origFileName = 'video.$origLang.srt';
  final String targetLangCode = _sanitizeSegment(
    targetLanguage ?? project.result.translationLanguage,
    fallback: 'auto',
  );
  final String transFileName =
      targetLangCode.toLowerCase() == origLang.toLowerCase()
      ? 'video.$targetLangCode.translated.srt'
      : 'video.$targetLangCode.srt';

  final List<VimpoSubtitleMetadata> subtitleTracks = <VimpoSubtitleMetadata>[];

  // 1. 写出原文字幕
  final String origSrt = renderSubtitleTrack(project.result.segments);
  final File origFile = File(p.join(bundleDir.path, origFileName));
  await _writeTextAtomically(origFile, origSrt);
  subtitleTracks.add(
    VimpoSubtitleMetadata(
      fileName: origFileName,
      isOriginal: true,
      languageCode: origLang,
      lineCount: project.result.length,
      origin: 'recognized',
      source: <String, dynamic>{
        'spokenLanguage': origLang,
        'smartLineBreaks': true,
        'whisperModel': 'large-v3-turbo-q5_0',
      },
      updatedAt: nowIso,
    ),
  );

  // 2. 如果包含译文，写出独立译文字幕
  final bool hasTranslation = project.result.segments.any(
    (Segment s) => s.translation != null && s.translation!.trim().isNotEmpty,
  );
  if (hasTranslation) {
    final transOnlySegments = project.result.segments
        .where((s) => s.translation?.trim().isNotEmpty ?? false)
        .map((s) => s.copyWith(text: s.translation))
        .toList(growable: false);
    final transSrt = renderSubtitleTrack(transOnlySegments);
    final File transFile = File(p.join(bundleDir.path, transFileName));
    await _writeTextAtomically(transFile, transSrt);

    subtitleTracks.add(
      VimpoSubtitleMetadata(
        fileName: transFileName,
        isOriginal: false,
        languageCode: targetLangCode,
        lineCount: transOnlySegments.length,
        origin: 'translated',
        source: <String, dynamic>{
          'fullContext': true,
          'provider': translationProvider,
          'model': translationModel,
        },
        updatedAt: nowIso,
      ),
    );
  }

  // 3. 写出 item.json
  final VimpoItemMetadata itemMeta = VimpoItemMetadata(
    id: 'F6DF1D39-${DateTime.now().millisecondsSinceEpoch.toRadixString(16).toUpperCase()}',
    title: p.basenameWithoutExtension(bundleName),
    duration: project.result.duration,
    linkedVideo: project.mediaPath ?? '',
    playbackPosition: 0.0,
    createdAt: nowIso,
    subtitles: subtitleTracks,
  );
  final File itemJsonFile = File(p.join(bundleDir.path, 'item.json'));
  await _writeTextAtomically(
    itemJsonFile,
    const JsonEncoder.withIndent('  ').convert(itemMeta.toJson()),
  );

  // 4. 写出 library.json 保证能被当成独立 Library 打开
  final File libraryJsonFile = File(p.join(bundleDir.path, 'library.json'));
  final Map<String, dynamic> libMeta = <String, dynamic>{
    'createdAt': nowIso,
    'format': 1,
    'id': 'LIB-${DateTime.now().millisecondsSinceEpoch.toRadixString(16).toUpperCase()}',
  };
  await _writeTextAtomically(
    libraryJsonFile,
    const JsonEncoder.withIndent('  ').convert(libMeta),
  );

  return bundleDir;
}
