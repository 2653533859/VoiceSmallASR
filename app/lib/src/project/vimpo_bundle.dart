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

  // 1. 查找原文字幕轨道
  VimpoSubtitleMetadata? originalTrack;
  VimpoSubtitleMetadata? translatedTrack;

  for (final VimpoSubtitleMetadata sub in metadata.subtitles) {
    if (sub.isOriginal) {
      originalTrack = sub;
    } else if (sub.origin == 'translated') {
      translatedTrack = sub;
    }
  }

  originalTrack ??= metadata.subtitles.isNotEmpty ? metadata.subtitles.first : null;

  List<Segment> originalSegments = <Segment>[];
  if (originalTrack != null) {
    final File origFile = File(p.join(itemDir.path, originalTrack.fileName));
    if (await origFile.exists()) {
      final String srtText = await origFile.readAsString();
      final TranscriptionResult parsed = parseSubtitleText(srtText, format: 'srt');
      originalSegments = parsed.segments;
    }
  }

  // 2. 如果有译文字轨，解析并对齐译文
  if (translatedTrack != null && originalSegments.isNotEmpty) {
    final File transFile = File(p.join(itemDir.path, translatedTrack.fileName));
    if (await transFile.exists()) {
      final String transText = await transFile.readAsString();
      final TranscriptionResult parsedTrans = parseSubtitleText(transText, format: 'srt');
      final List<Segment> transSegments = parsedTrans.segments;

      final List<Segment> merged = <Segment>[];
      for (int i = 0; i < originalSegments.length; i++) {
        final Segment orig = originalSegments[i];
        final String? trans = (i < transSegments.length) ? transSegments[i].text : null;
        merged.add(orig.copyWith(translation: trans));
      }
      originalSegments = merged;
    }
  }

  final String primaryLang = originalTrack?.languageCode ?? 'auto';
  // item.json 的 duration 来自容器探测，实测普遍比原版 Vimpo（Whisper）字幕的末条
  // 短 0.1～0.9 秒。照抄会让载入的项目自带「第 N 条字幕超出音频时长」，自动保存
  // 直接失败、用户以为字幕坏了。字幕时间轴不会真的长过媒体，探测值偏短只是容器
  // 舍入，因此取两者较大值，保证载入结果自洽。
  final double lastSegmentEnd = originalSegments.isEmpty
      ? 0.0
      : originalSegments
            .map((Segment segment) => segment.end)
            .reduce(math.max);
  final TranscriptionResult result = TranscriptionResult(
    language: primaryLang,
    duration: math.max(metadata.duration, lastSegmentEnd),
    segments: originalSegments,
  );

  return VsasrProject(
    mediaPath: metadata.linkedVideo.isNotEmpty ? metadata.linkedVideo : null,
    config: AsrConfig(language: primaryLang),
    result: result,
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
  String? targetLanguage = 'zh-Hans',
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
    targetLanguage ?? 'zh-Hans',
    fallback: 'zh-Hans',
  );
  final String transFileName = 'video.$targetLangCode.srt';

  final List<VimpoSubtitleMetadata> subtitleTracks = <VimpoSubtitleMetadata>[];

  // 1. 写出原文字幕
  final String origSrt = renderSubtitles(project.result, 'srt', bilingual: false);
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
    // 构造纯译文结果
    final List<Segment> transOnlySegments = project.result.segments.map((Segment s) {
      return s.copyWith(text: s.translation ?? '');
    }).toList();
    final TranscriptionResult transResult = project.result.copyWith(segments: transOnlySegments);
    final String transSrt = renderSubtitles(transResult, 'srt', bilingual: false);
    final File transFile = File(p.join(bundleDir.path, transFileName));
    await _writeTextAtomically(transFile, transSrt);

    subtitleTracks.add(
      VimpoSubtitleMetadata(
        fileName: transFileName,
        isOriginal: false,
        languageCode: targetLangCode,
        lineCount: project.result.length,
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
