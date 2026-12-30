/// 视频播放列表的本地字幕缓存。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

const String kVideoSubtitleCacheDirectoryName = 'video_subtitles';
const String kVideoSubtitleCacheSchema = 'voicesmallasr.video_subtitle_cache';
const int kVideoSubtitleCacheVersion = 2;
const int kDefaultVideoSubtitleCacheMaxBytes = 2 * 1024 * 1024 * 1024;

/// 与播放列表的纯原文缓存兼容。模型、语言、分句等任一配置变化都会失效。
String localSubtitleCacheScope(AsrConfig config) => sha256
    .convert(
      utf8.encode(jsonEncode({'asr': config.toJson(), 'translation': null})),
    )
    .toString();

class VideoSubtitleCacheEntry {
  const VideoSubtitleCacheEntry({
    required this.mediaPath,
    this.audioTrackIndex = 0,
    required this.jsonPath,
    required this.srtPath,
    required this.checkpointPath,
    required this.bytes,
    required this.updatedAt,
    required this.lastAccessedAt,
    required this.isValid,
    required this.isComplete,
    required this.mediaExists,
    required this.mediaMatches,
    required this.configurationMatches,
  });

  final String mediaPath;
  final int audioTrackIndex;
  final String jsonPath;
  final String srtPath;
  final String checkpointPath;
  final int bytes;
  final DateTime updatedAt;
  final DateTime lastAccessedAt;
  final bool isValid;
  final bool isComplete;
  final bool mediaExists;
  final bool mediaMatches;
  final bool configurationMatches;
}

class VideoSubtitleCacheSummary {
  const VideoSubtitleCacheSummary({required this.entries, required this.bytes});

  final List<VideoSubtitleCacheEntry> entries;
  final int bytes;
}

class VideoSubtitleCacheCleanupReport {
  const VideoSubtitleCacheCleanupReport({
    required this.removedEntries,
    required this.removedBytes,
    required this.skippedEntries,
  });

  final int removedEntries;
  final int removedBytes;
  final int skippedEntries;
}

class VideoSubtitleCheckpoint {
  const VideoSubtitleCheckpoint({
    required this.result,
    required this.processedSamples,
    required this.updatedAt,
  });

  final TranscriptionResult result;
  final int processedSamples;
  final DateTime updatedAt;
}

class VideoSubtitleCache {
  const VideoSubtitleCache({this.rootDirectory}) : audioTrackIndex = 0;
  const VideoSubtitleCache._(this.rootDirectory, this.audioTrackIndex);

  final Directory? rootDirectory;
  final int audioTrackIndex;

  /// 序号只在音频流中计数。旧版本始终解码第一轨，沿用它的文件名和元数据。
  VideoSubtitleCache forAudioTrack(int index) {
    if (index < 0) throw RangeError.value(index, 'index');
    return index == audioTrackIndex
        ? this
        : VideoSubtitleCache._(rootDirectory, index);
  }

  Future<String> directoryPath({bool create = false}) async {
    final Directory support =
        rootDirectory ?? await getApplicationSupportDirectory();
    final Directory directory = Directory(
      p.join(support.path, kVideoSubtitleCacheDirectoryName),
    );
    if (create) await directory.create(recursive: true);
    return directory.path;
  }

  Future<TranscriptionResult?> read(
    String mediaPath, {
    String configurationScope = '',
  }) => _read(mediaPath, configurationScope, touch: true);

  /// 片库浏览不能改变缓存淘汰顺序。只校验完整结果，断点文件不算字幕。
  Future<TranscriptionResult?> peek(String mediaPath, String scope) =>
      _read(mediaPath, scope, touch: false);

  Future<FileStat> resultStat(String mediaPath) async =>
      (await _jsonFile(mediaPath, createDirectory: false)).stat();

  Future<TranscriptionResult?> _read(
    String mediaPath,
    String configurationScope, {
    required bool touch,
  }) async {
    final File media = File(mediaPath);
    if (!await media.exists()) return null;
    final File cacheFile = await _jsonFile(mediaPath, createDirectory: false);
    if (!await cacheFile.exists()) return null;
    try {
      final Object? decoded = jsonDecode(await cacheFile.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['schema'] != kVideoSubtitleCacheSchema ||
          decoded['version'] != kVideoSubtitleCacheVersion ||
          decoded['media_path'] != p.normalize(mediaPath) ||
          (decoded['audio_track_index'] ?? 0) != audioTrackIndex ||
          decoded['configuration_scope'] != configurationScope) {
        return null;
      }
      final FileStat stat = await media.stat();
      if (decoded['media_size'] != stat.size ||
          decoded['media_modified_ms'] !=
              stat.modified.millisecondsSinceEpoch) {
        return null;
      }
      final TranscriptionResult result = TranscriptionResult.fromJson(
        decoded['result'],
      );
      ensureValidSubtitleTimeline(result.segments, duration: result.duration);
      if (!touch) return result;
      try {
        await cacheFile.setLastModified(DateTime.now());
      } on Object {
        // 最近使用时间只是 LRU 提示，写入失败不应使有效缓存变成未命中。
      }
      return result;
    } on Object {
      return null;
    }
  }

  /// 影视库只查询缓存是否存在，打开文稿时再读取和验证完整内容。
  Future<bool> hasSavedResult(String mediaPath) async {
    try {
      return await (await _jsonFile(
        mediaPath,
        createDirectory: false,
      )).exists();
    } on Object {
      return false;
    }
  }

  /// 仅供用户主动找回文件时只读查看。正常播放仍须通过 read 的媒体及配置检查。
  Future<({TranscriptionResult result, int size, String scope})?> readForRelink(
    String oldPath,
  ) async {
    final file = await _jsonFile(oldPath, createDirectory: false);
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString());
    if (data is! Map<String, dynamic> ||
        data['schema'] != kVideoSubtitleCacheSchema ||
        data['version'] != kVideoSubtitleCacheVersion ||
        data['media_path'] != p.normalize(oldPath) ||
        (data['audio_track_index'] ?? 0) != audioTrackIndex ||
        data['media_size'] is! int ||
        data['configuration_scope'] is! String) {
      throw const FormatException('原字幕缓存无法核实');
    }
    final result = TranscriptionResult.fromJson(data['result']);
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    if (result.isEmpty || result.segments.any((s) => !s.isFinal)) return null;
    return (
      result: result,
      size: data['media_size'] as int,
      scope: data['configuration_scope'] as String,
    );
  }

  /// 保留旧副本。已有独立缓存或未完成的识别时，绝不覆盖目标文件的结果。
  Future<void> copyForRelink(String oldPath, String newPath) async {
    final first = await _jsonFile(oldPath, createDirectory: false);
    if (!await first.parent.exists()) return;
    final prefix = '${p.withoutExtension(first.path)}-audio-';
    final tracks = <VideoSubtitleCache>[this];
    await for (final file in first.parent.list()) {
      if (file is! File ||
          !file.path.startsWith(prefix) ||
          !file.path.endsWith('.json')) {
        continue;
      }
      final index = _trackFromPath(file.path);
      if (index > 0) tracks.add(forAudioTrack(index));
    }
    // 所有目标轨都检查完再落盘，避免某条副轨冲突时留下部分新缓存。
    final copies = <Future<void> Function()>[];
    for (final track in tracks) {
      final copy = await track._prepareRelink(oldPath, newPath);
      if (copy != null) copies.add(copy);
    }
    for (final copy in copies) {
      await copy();
    }
  }

  Future<Future<void> Function()?> _prepareRelink(
    String oldPath,
    String newPath,
  ) async {
    final previous = await readForRelink(oldPath);
    if (previous == null) return null;
    if ((await File(newPath).length()) != previous.size) {
      throw StateError('文件大小与原字幕记录不符');
    }
    final target = await _jsonFile(newPath, createDirectory: false);
    final checkpoint = await _checkpointFile(newPath, createDirectory: false);
    if (await target.exists() ||
        await checkpoint.exists() ||
        await File(p.setExtension(target.path, '.srt')).exists()) {
      final existing = await read(newPath, configurationScope: previous.scope);
      if (existing != null &&
          jsonEncode(previous.result.toJson()) ==
              jsonEncode(existing.toJson())) {
        return null;
      }
      throw StateError('所选文件已有其他字幕缓存，请检查文件');
    }
    return () =>
        write(newPath, previous.result, configurationScope: previous.scope);
  }

  /// 读取上次异常退出时留下的未完成字幕检查点。
  Future<VideoSubtitleCheckpoint?> readCheckpoint(
    String mediaPath, {
    String configurationScope = '',
  }) async {
    final File checkpointFile = await _checkpointFile(
      mediaPath,
      createDirectory: false,
    );
    if (!await checkpointFile.exists()) return null;
    try {
      final File media = File(mediaPath);
      final Object? decoded = jsonDecode(await checkpointFile.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded['schema'] != kVideoSubtitleCacheSchema ||
          decoded['version'] != kVideoSubtitleCacheVersion ||
          decoded['complete'] != false ||
          decoded['media_path'] != p.normalize(mediaPath) ||
          (decoded['audio_track_index'] ?? 0) != audioTrackIndex ||
          decoded['configuration_scope'] != configurationScope) {
        return null;
      }
      final FileStat stat = await media.stat();
      if (decoded['media_size'] != stat.size ||
          decoded['media_modified_ms'] !=
              stat.modified.millisecondsSinceEpoch) {
        return null;
      }
      final Object? rawSamples = decoded['processed_samples'];
      if (rawSamples is! int || rawSamples < 0) return null;
      final TranscriptionResult result = TranscriptionResult.fromJson(
        decoded['result'],
      );
      ensureValidSubtitleTimeline(result.segments, duration: result.duration);
      if (result.duration <= 0 && rawSamples > 0) return null;
      final Object? rawUpdatedAt = decoded['updated_at'];
      final DateTime? updatedAt = rawUpdatedAt is String
          ? DateTime.tryParse(rawUpdatedAt)
          : null;
      if (updatedAt == null) return null;
      try {
        await checkpointFile.setLastModified(DateTime.now());
      } on Object {
        // 检查点的访问时间只是清理排序提示。
      }
      return VideoSubtitleCheckpoint(
        result: result,
        processedSamples: rawSamples,
        updatedAt: updatedAt,
      );
    } on Object {
      return null;
    }
  }

  /// 保存未完成转写的检查点；完成态字幕写入时会清理它。
  Future<void> writeCheckpoint(
    String mediaPath,
    TranscriptionResult result, {
    required int processedSamples,
    String configurationScope = '',
  }) async {
    if (processedSamples < 0) {
      throw ArgumentError.value(processedSamples, 'processedSamples', '不能小于 0');
    }
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    final File media = File(mediaPath);
    if (!await media.exists()) throw StateError('视频文件不存在，无法保存字幕检查点');
    final FileStat stat = await media.stat();
    final File checkpointFile = await _checkpointFile(
      mediaPath,
      createDirectory: true,
    );
    final String content = const JsonEncoder.withIndent(' ')
        .convert(<String, Object?>{
          'schema': kVideoSubtitleCacheSchema,
          'version': kVideoSubtitleCacheVersion,
          'complete': false,
          'media_path': p.normalize(mediaPath),
          if (audioTrackIndex > 0) 'audio_track_index': audioTrackIndex,
          'configuration_scope': configurationScope,
          'media_size': stat.size,
          'media_modified_ms': stat.modified.millisecondsSinceEpoch,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'processed_samples': processedSamples,
          'result': result.toJson(),
        });
    await _atomicWrite(checkpointFile, '$content\n');
  }

  /// 保存结构化 JSON，并同时生成一个可直接使用的同名 SRT 文件。
  Future<String> write(
    String mediaPath,
    TranscriptionResult result, {
    String configurationScope = '',
  }) async {
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    final File media = File(mediaPath);
    if (!await media.exists()) throw StateError('视频文件不存在，无法缓存字幕');
    final FileStat stat = await media.stat();
    final File jsonFile = await _jsonFile(mediaPath, createDirectory: true);
    final String content = const JsonEncoder.withIndent(' ')
        .convert(<String, Object?>{
          'schema': kVideoSubtitleCacheSchema,
          'version': kVideoSubtitleCacheVersion,
          'media_path': p.normalize(mediaPath),
          if (audioTrackIndex > 0) 'audio_track_index': audioTrackIndex,
          'configuration_scope': configurationScope,
          'media_size': stat.size,
          'media_modified_ms': stat.modified.millisecondsSinceEpoch,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
          'result': result.toJson(),
        });
    await _atomicWrite(jsonFile, '$content\n');
    final File srtFile = File(p.setExtension(jsonFile.path, '.srt'));
    await _atomicWrite(srtFile, renderSubtitles(result, 'srt'));
    final File checkpointFile = await _checkpointFile(
      mediaPath,
      createDirectory: false,
    );
    if (await checkpointFile.exists()) await checkpointFile.delete();
    return srtFile.path;
  }

  /// 列出缓存文件并校验元数据；损坏或原视频已删除的条目也会返回，供用户清理。
  Future<VideoSubtitleCacheSummary> inspect({
    String? configurationScope,
  }) async {
    final Directory directory = Directory(await directoryPath(create: false));
    if (!await directory.exists()) {
      return const VideoSubtitleCacheSummary(
        entries: <VideoSubtitleCacheEntry>[],
        bytes: 0,
      );
    }
    final Set<String> jsonPaths = <String>{};
    await for (final FileSystemEntity entity in directory.list()) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.json')) {
        jsonPaths.add(entity.path);
      } else if (entity.path.endsWith('.json.checkpoint')) {
        jsonPaths.add(
          entity.path.substring(0, entity.path.length - '.checkpoint'.length),
        );
      }
    }
    final List<VideoSubtitleCacheEntry> entries = <VideoSubtitleCacheEntry>[];
    for (final String jsonPath in jsonPaths) {
      entries.add(
        await _inspectFile(
          File(jsonPath),
          configurationScope: configurationScope,
        ),
      );
    }
    entries.sort(
      (VideoSubtitleCacheEntry left, VideoSubtitleCacheEntry right) =>
          right.lastAccessedAt.compareTo(left.lastAccessedAt),
    );
    return VideoSubtitleCacheSummary(
      entries: List<VideoSubtitleCacheEntry>.unmodifiable(entries),
      bytes: entries.fold<int>(
        0,
        (int sum, VideoSubtitleCacheEntry entry) => sum + entry.bytes,
      ),
    );
  }

  /// 删除单个媒体的完整缓存。受保护的媒体（当前播放或正在检查点写入）会跳过。
  Future<VideoSubtitleCacheCleanupReport> deleteMedia(
    String mediaPath, {
    Set<String> protectedMediaPaths = const <String>{},
  }) async {
    final String normalized = p.normalize(mediaPath);
    if (protectedMediaPaths.map(p.normalize).contains(normalized)) {
      return const VideoSubtitleCacheCleanupReport(
        removedEntries: 0,
        removedBytes: 0,
        skippedEntries: 1,
      );
    }
    final VideoSubtitleCacheSummary summary = await inspect();
    final VideoSubtitleCacheEntry? entry = _findEntry(
      summary.entries,
      normalized,
    );
    if (entry == null) {
      return const VideoSubtitleCacheCleanupReport(
        removedEntries: 0,
        removedBytes: 0,
        skippedEntries: 0,
      );
    }
    final int bytes = entry.bytes;
    await _deleteEntryFiles(entry);
    return VideoSubtitleCacheCleanupReport(
      removedEntries: 1,
      removedBytes: bytes,
      skippedEntries: 0,
    );
  }

  /// 删除所有非保护缓存；同时清理过期的原子写临时文件。
  Future<VideoSubtitleCacheCleanupReport> clearAll({
    Set<String> protectedMediaPaths = const <String>{},
  }) async {
    final VideoSubtitleCacheSummary summary = await inspect();
    int removedEntries = 0;
    int removedBytes = 0;
    int skippedEntries = 0;
    final Set<String> protected = protectedMediaPaths.map(p.normalize).toSet();
    for (final VideoSubtitleCacheEntry entry in summary.entries) {
      if (await _isProtectedEntry(entry, protected)) {
        skippedEntries++;
        continue;
      }
      await _deleteEntryFiles(entry);
      removedEntries++;
      removedBytes += entry.bytes;
    }
    await cleanupStaleTemporaryFiles(protectedMediaPaths: protectedMediaPaths);
    await _cleanupOrphanFiles(
      summary.entries,
      protectedMediaPaths: protectedMediaPaths,
    );
    return VideoSubtitleCacheCleanupReport(
      removedEntries: removedEntries,
      removedBytes: removedBytes,
      skippedEntries: skippedEntries,
    );
  }

  /// 只清理超过保留期限的临时文件；近期临时文件可能仍在原子写入中。
  Future<int> cleanupStaleTemporaryFiles({
    Duration maxAge = const Duration(days: 7),
    Set<String> protectedMediaPaths = const <String>{},
  }) async {
    final Directory directory = Directory(await directoryPath(create: false));
    if (!await directory.exists()) return 0;
    final DateTime cutoff = DateTime.now().subtract(maxAge);
    final protected = await _protectedBases(protectedMediaPaths);
    int removed = 0;
    await for (final FileSystemEntity entity in directory.list()) {
      if (entity is! File || !entity.path.endsWith('.tmp')) continue;
      final FileStat stat = await entity.stat();
      if (stat.modified.isAfter(cutoff)) continue;
      if (!protected.contains(_mediaBase(entity.path))) {
        await entity.delete();
        removed++;
      }
    }
    return removed;
  }

  /// 按最近访问时间保留缓存，保护当前播放/写入中的媒体不被驱逐。
  Future<VideoSubtitleCacheCleanupReport> trimToMaxBytes(
    int maxBytes, {
    Set<String> protectedMediaPaths = const <String>{},
  }) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final VideoSubtitleCacheSummary summary = await inspect();
    int remaining = summary.bytes;
    int removedEntries = 0;
    int removedBytes = 0;
    int skippedEntries = 0;
    final Set<String> protected = protectedMediaPaths.map(p.normalize).toSet();
    final List<VideoSubtitleCacheEntry> oldest =
        <VideoSubtitleCacheEntry>[...summary.entries]..sort(
          (VideoSubtitleCacheEntry left, VideoSubtitleCacheEntry right) =>
              left.lastAccessedAt.compareTo(right.lastAccessedAt),
        );
    for (final VideoSubtitleCacheEntry entry in oldest) {
      if (remaining <= maxBytes) break;
      if (await _isProtectedEntry(entry, protected)) {
        skippedEntries++;
        continue;
      }
      await _deleteEntryFiles(entry);
      remaining -= entry.bytes;
      removedEntries++;
      removedBytes += entry.bytes;
    }
    return VideoSubtitleCacheCleanupReport(
      removedEntries: removedEntries,
      removedBytes: removedBytes,
      skippedEntries: skippedEntries,
    );
  }

  Future<VideoSubtitleCacheEntry> _inspectFile(
    File jsonFile, {
    String? configurationScope,
  }) async {
    String mediaPath = jsonFile.path;
    final index = _trackFromPath(jsonFile.path);
    String entryConfigurationScope = '';
    DateTime updatedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    bool isValid = false;
    bool isComplete = false;
    bool mediaMatches = false;
    try {
      final File metadataFile = await jsonFile.exists()
          ? jsonFile
          : File('${jsonFile.path}.checkpoint');
      final Object? decoded = jsonDecode(await metadataFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        final Object? rawPath = decoded['media_path'];
        if (rawPath is String && rawPath.trim().isNotEmpty) {
          mediaPath = p.normalize(rawPath);
        }
        final Object? rawScope = decoded['configuration_scope'];
        if (rawScope is String) entryConfigurationScope = rawScope;
        final Object? rawUpdatedAt = decoded['updated_at'];
        if (rawUpdatedAt is String) {
          updatedAt = DateTime.tryParse(rawUpdatedAt) ?? updatedAt;
        }
        isComplete = decoded['complete'] != false;
        if (decoded['schema'] == kVideoSubtitleCacheSchema &&
            decoded['version'] == kVideoSubtitleCacheVersion &&
            (decoded['audio_track_index'] ?? 0) == index &&
            decoded['result'] != null) {
          final TranscriptionResult result = TranscriptionResult.fromJson(
            decoded['result'],
          );
          ensureValidSubtitleTimeline(
            result.segments,
            duration: result.duration,
          );
          isValid = true;
        }
      }
    } on Object {
      // 保留损坏条目的文件信息，用户可以从缓存管理器中清除它。
    }
    final String srtPath = p.setExtension(jsonFile.path, '.srt');
    final String checkpointPath = '${jsonFile.path}.checkpoint';
    final File accessFile = await jsonFile.exists()
        ? jsonFile
        : File(checkpointPath);
    final DateTime lastAccessedAt = await accessFile.exists()
        ? (await accessFile.stat()).modified
        : updatedAt;
    final File media = File(mediaPath);
    final bool mediaExists = await media.exists();
    if (mediaExists) {
      try {
        final FileStat stat = await media.stat();
        final Object? decoded = await _readMetadataFile(jsonFile);
        if (decoded is Map<String, dynamic>) {
          mediaMatches =
              decoded['media_size'] == stat.size &&
              decoded['media_modified_ms'] ==
                  stat.modified.millisecondsSinceEpoch;
        }
      } on Object {
        mediaMatches = false;
      }
    }
    return VideoSubtitleCacheEntry(
      mediaPath: mediaPath,
      audioTrackIndex: index,
      jsonPath: jsonFile.path,
      srtPath: srtPath,
      checkpointPath: checkpointPath,
      bytes:
          await _length(jsonFile) +
          await _length(File(srtPath)) +
          await _length(File(checkpointPath)),
      updatedAt: updatedAt,
      lastAccessedAt: lastAccessedAt,
      isValid: isValid,
      isComplete: isComplete,
      mediaExists: mediaExists,
      mediaMatches: mediaMatches,
      configurationMatches:
          configurationScope == null ||
          configurationScope == entryConfigurationScope,
    );
  }

  Future<Object?> _readMetadataFile(File jsonFile) async {
    final File metadataFile = await jsonFile.exists()
        ? jsonFile
        : File('${jsonFile.path}.checkpoint');
    return jsonDecode(await metadataFile.readAsString());
  }

  VideoSubtitleCacheEntry? _findEntry(
    List<VideoSubtitleCacheEntry> entries,
    String mediaPath,
  ) {
    for (final VideoSubtitleCacheEntry entry in entries) {
      if (p.normalize(entry.mediaPath) == mediaPath &&
          entry.audioTrackIndex == audioTrackIndex) {
        return entry;
      }
    }
    return null;
  }

  Future<bool> _isProtectedEntry(
    VideoSubtitleCacheEntry entry,
    Set<String> protectedMediaPaths,
  ) async {
    if (protectedMediaPaths.contains(p.normalize(entry.mediaPath))) {
      return true;
    }
    for (final String mediaPath in protectedMediaPaths) {
      final File jsonFile = await _jsonFile(mediaPath, createDirectory: false);
      if (_mediaBase(jsonFile.path) == _mediaBase(entry.jsonPath)) return true;
    }
    return false;
  }

  Future<void> _deleteEntryFiles(VideoSubtitleCacheEntry entry) async {
    for (final String path in <String>[
      entry.jsonPath,
      entry.srtPath,
      entry.checkpointPath,
    ]) {
      final File file = File(path);
      if (await file.exists()) await file.delete();
    }
  }

  Future<int> _length(File file) async {
    if (!await file.exists()) return 0;
    return (await file.stat()).size;
  }

  Future<void> _cleanupOrphanFiles(
    List<VideoSubtitleCacheEntry> entries, {
    required Set<String> protectedMediaPaths,
  }) async {
    final Directory directory = Directory(await directoryPath(create: false));
    if (!await directory.exists()) return;
    final Set<String> known = <String>{
      for (final VideoSubtitleCacheEntry entry in entries) ...<String>[
        entry.jsonPath,
        entry.srtPath,
        entry.checkpointPath,
      ],
    };
    final protected = await _protectedBases(protectedMediaPaths);
    await for (final FileSystemEntity entity in directory.list()) {
      if (entity is! File ||
          (!entity.path.endsWith('.srt') &&
              !entity.path.endsWith('.json.checkpoint'))) {
        continue;
      }
      if (!known.contains(entity.path) &&
          !protected.contains(_mediaBase(entity.path))) {
        await entity.delete();
      }
    }
  }

  // 保护正在播放或写入的原片时，同时覆盖所有音轨和原子写入的临时文件。
  static String _mediaBase(String path) => path.replaceFirst(
    RegExp(r'(?:-audio-\d+)?\.(?:json|srt)(?:\.checkpoint)?(?:\.tmp)?$'),
    '',
  );

  Future<Set<String>> _protectedBases(Set<String> paths) async => {
    for (final path in paths)
      _mediaBase((await _jsonFile(path, createDirectory: false)).path),
  };

  static int _trackFromPath(String path) {
    final match = RegExp(r'-audio-([0-9]+)\.json$').firstMatch(path);
    final number = int.tryParse(match?.group(1) ?? '');
    return number != null && number > 1 ? number - 1 : 0;
  }

  Future<File> _jsonFile(
    String mediaPath, {
    required bool createDirectory,
  }) async {
    final String directory = await directoryPath(create: createDirectory);
    final String normalized = p.normalize(mediaPath);
    final String digest = sha256
        .convert(utf8.encode(normalized))
        .toString()
        .substring(0, 12);
    final String rawName = p.basenameWithoutExtension(mediaPath);
    final String safeName = rawName
        .replaceAll(RegExp(r'[^A-Za-z0-9._\-\u4e00-\u9fff]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final suffix = audioTrackIndex == 0 ? '' : '-audio-${audioTrackIndex + 1}';
    final String fileName =
        '${safeName.isEmpty ? 'video' : safeName}-$digest$suffix.json';
    return File(p.join(directory, fileName));
  }

  Future<File> _checkpointFile(
    String mediaPath, {
    required bool createDirectory,
  }) async {
    final File jsonFile = await _jsonFile(
      mediaPath,
      createDirectory: createDirectory,
    );
    return File('${jsonFile.path}.checkpoint');
  }

  Future<void> _atomicWrite(File target, String content) async {
    final File temporary = File('${target.path}.tmp');
    await temporary.writeAsString(content, flush: true);
    if (await target.exists()) await target.delete();
    await temporary.rename(target.path);
  }
}
