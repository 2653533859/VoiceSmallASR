/// Vimpo 本地媒体库加载与扫描工具。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/ui/library/media_item_record.dart';

/// 扫描指定的 Vimpo 资料库目录（例如 /Volumes/EAGET/VV/影视库.vimpo），
/// 解析其中的全部影片条目（item.json 与 cover.jpg）。
Future<List<MediaItemRecord>> scanVimpoLibrary(String libraryPath) async {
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
        final String? coverName = data['cover'] as String?;
        final DateTime createdAt =
            DateTime.tryParse((data['createdAt'] as String? ?? '').trim()) ??
            await itemJson.lastModified();
        final File coverFile = File(p.join(entity.path, coverName ?? 'cover.jpg'));

        final List<dynamic> subs = data['subtitles'] as List<dynamic>? ?? <dynamic>[];
        final bool hasTranslation = subs.any((s) => s is Map && s['isOriginal'] == false);
        // 影视墙卡片的语言标牌取自字幕轨：原文轨的语言是原声，译文轨的语言是目标语言。
        String spokenLanguage = 'auto';
        String? targetLanguage;
        for (final Object? s in subs) {
          if (s is! Map) continue;
          final String code = (s['languageCode'] as String?)?.trim() ?? '';
          if (code.isEmpty) continue;
          if (s['isOriginal'] == true) {
            if (spokenLanguage == 'auto') spokenLanguage = code;
          } else {
            targetLanguage ??= code;
          }
        }

        String resolution = 'HD';
        if (title.contains('1080p') || title.contains('FHD')) {
          resolution = '1080p';
        } else if (title.contains('720p')) {
          resolution = '720p';
        } else if (title.contains('4K') || title.contains('2160p')) {
          resolution = '4K';
        }

        items.add(MediaItemRecord(
          id: data['id'] as String? ?? entity.path,
          title: title,
          mediaPath: linkedVideo.isNotEmpty ? linkedVideo : entity.path,
          itemDirectory: entity.path,
          coverPath: await coverFile.exists() ? coverFile.path : null,
          duration: Duration(seconds: duration.round()),
          resolution: resolution,
          spokenLanguage: spokenLanguage,
          targetLanguage: targetLanguage,
          subtitleState: hasTranslation
              ? SubtitleState.bilingual
              : (subs.isNotEmpty ? SubtitleState.recognizedOnly : SubtitleState.none),
          lineCount: subs.fold<int>(0, (sum, s) => sum + ((s is Map ? s['lineCount'] as int? : 0) ?? 0)),
          taskPhase: MediaTaskPhase.completed,
          createdAt: createdAt,
        ));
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
