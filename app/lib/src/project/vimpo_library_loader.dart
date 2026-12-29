/// Vimpo 本地媒体库加载与扫描工具。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/project/vimpo_bundle.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/video/media_source.dart';

// 缓存已验证的字幕概要。只读字幕文件，不在扫描时打开影片。
final _countCache = <Object, SubtitleAvailability>{};

Future<SubtitleAvailability> _librarySubtitles(
  Directory directory,
  VimpoItemMetadata item,
) async {
  final original = item.originalTrack;
  final translated = item.translatedTrack;
  // 库中没有字幕轨时，仍需等待本机缓存和内嵌轨检查。
  if (original == null && translated == null) {
    return SubtitleAvailability.unknown;
  }
  const invalid = SubtitleAvailability(SubtitleSource.libraryMissing);
  if (original == null || p.basename(original.fileName) != original.fileName) {
    return invalid;
  }
  Future<Object?> fingerprint(VimpoSubtitleMetadata? track) async {
    if (track == null || p.basename(track.fileName) != track.fileName) {
      return null;
    }
    final file = File(p.join(directory.path, track.fileName));
    final stat = await file.stat();
    return (
      file.path,
      stat.size,
      stat.modified,
      stat.changed,
      track.languageCode,
    );
  }

  try {
    final key = (await fingerprint(original), await fingerprint(translated));
    final cached = _countCache[key];
    if (cached != null) return cached;
    final result = await readVimpoSubtitles(directory, item);
    final info = SubtitleAvailability.fromResult(
      SubtitleSource.library,
      result,
    );
    if (_countCache.length >= 512) _countCache.remove(_countCache.keys.first);
    return _countCache[key] = info.available ? info : invalid;
  } on FileSystemException {
    return invalid;
  } on FormatException {
    return invalid;
  }
}

/// 扫描指定的 Vimpo 资料库目录（例如 /Volumes/EAGET/VV/影视库.vimpo），
/// 解析其中的全部影片条目（item.json 与 cover.jpg）。
Future<List<MediaItemRecord>> scanVimpoLibrary(
  String libraryPath, {
  Set<String> previouslyMissing = const {},
}) async {
  final Directory dir = Directory(libraryPath);
  if (!await dir.exists()) return const <MediaItemRecord>[];

  final List<MediaItemRecord> items = <MediaItemRecord>[];
  try {
    final List<FileSystemEntity> entities = await dir.list().toList();
    entities.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

    for (final FileSystemEntity entity in entities) {
      if (entity is! Directory) continue;
      final File itemJson = File(p.join(entity.path, 'item.json'));
      if (!await itemJson.exists()) continue;

      try {
        final String raw = await itemJson.readAsString();
        final Map<String, dynamic> data = jsonDecode(raw) as Map<String, dynamic>;
        final String title = data['title'] as String? ?? p.basename(entity.path);
        final double duration = (data['duration'] as num?)?.toDouble() ?? 0.0;
        final String linkedVideo = data['linkedVideo'] as String? ?? '';
        final signature = data['mediaSignature'];
        // 只对曾失效又出现的原路径复核采样，正常浏览不用读取整库的视频。
        final available =
            linkedVideo.trim().isNotEmpty &&
            (isNetworkMediaSource(linkedVideo) ||
                await AndroidMediaDocuments.available(linkedVideo) &&
                    (!previouslyMissing.contains(linkedVideo) ||
                        signature is! String ||
                        await LibraryItem.sampleMedia(linkedVideo) ==
                            signature));
        final String? coverName = data['cover'] as String?;
        final DateTime createdAt =
            DateTime.tryParse((data['createdAt'] as String? ?? '').trim()) ??
            await itemJson.lastModified();
        final File coverFile = File(p.join(entity.path, coverName ?? 'cover.jpg'));

        final metadata = VimpoItemMetadata.fromJson(data);
        final captions = await _librarySubtitles(entity, metadata);

        String resolution = '';
        if (title.contains('1080p') || title.contains('FHD')) {
          resolution = '1080p';
        } else if (title.contains('720p')) {
          resolution = '720p';
        } else if (title.contains('4K') || title.contains('2160p')) {
          resolution = '4K';
        }

        items.add(
          MediaItemRecord(
            id: data['id'] as String? ?? entity.path,
            title: title,
            mediaPath: linkedVideo.isNotEmpty ? linkedVideo : entity.path,
            itemDirectory: entity.path,
            coverPath: await coverFile.exists() ? coverFile.path : null,
            duration: Duration(
              microseconds: (duration * Duration.microsecondsPerSecond).round(),
            ),
            resolution: resolution,
            mediaSignature: signature is String ? signature : null,
            spokenLanguage: captions.language,
            targetLanguage: captions.target,
            availability: captions,
            subtitleState: captions.state,
            lineCount: captions.lines,
            unalignedTranslationCount: captions.unaligned,
            taskPhase: available
                ? MediaTaskPhase.completed
                : MediaTaskPhase.missing,
            createdAt: createdAt,
          ),
        );
      } catch (_) {
        // 忽略单个损坏条目
      }
    }
  } catch (_) {
    // 忽略目录不可读
  }
  items.sort((MediaItemRecord a, MediaItemRecord b) {
    final DateTime? left = a.createdAt;
    final DateTime? right = b.createdAt;
    if (left == null && right == null) return a.title.compareTo(b.title);
    if (left == null) return 1;
    if (right == null) return -1;
    return right.compareTo(left);
  });
  return items;
}
