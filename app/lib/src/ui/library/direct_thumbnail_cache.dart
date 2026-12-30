import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/audio/audio_decoder.dart' show kVideoExtensions;
import 'package:vsasr_app/src/library/cover_extractor.dart' show coverSeekFor;
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/player/frame_extractor.dart'
    show resolveFfmpegExecutable;

typedef _PendingThumbnail = ({
  String? signature,
  Future<MemoryImage?> load,
  bool Function()? visible,
});

/// 直开历史不建库，也不在影片旁边或缓存目录中留下截图。
class DirectThumbnailCache {
  DirectThumbnailCache({this.extract = _extract});

  final Future<Uint8List?> Function(String path, Duration at) extract;
  final _images = <String, ({Object stamp, MemoryImage image})>{};
  final _pending = <String, _PendingThumbnail>{};
  Future<void> _tail = Future.value();

  Future<MemoryImage?> load(
    String path,
    Duration duration,
    String? signature, {
    bool Function()? visible,
  }) {
    // 排除网址、音频、播放列表和非文件路径。只为可见的历史卡片请求预览。
    if (!p.isAbsolute(path) ||
        !kVideoExtensions.contains(
          p.extension(path).toLowerCase().replaceFirst('.', ''),
        )) {
      return Future.value();
    }
    final queued = _pending[path];
    if (queued != null && queued.signature == signature) {
      // 新列表可在旧卡片卸载之前接手同一请求。
      _pending[path] = (
        signature: signature,
        load: queued.load,
        visible: visible,
      );
      return queued.load;
    }

    // 在后台依次解码。离开片库或移除记录后，排队任务和已迟到的帧都会失效。
    late final Future<MemoryImage?> load;
    bool active() =>
        identical(_pending[path]?.load, load) &&
        (_pending[path]?.visible?.call() ?? true);
    load = _tail.then((_) async {
      try {
        if (!active()) return null;
        final file = File(path);
        final stat = await file.stat();
        if (!active()) return null;
        final stamp = (signature, stat.size, stat.modified, stat.changed);
        final old = _images.remove(path);
        if (old != null &&
            old.stamp == stamp &&
            stat.type == FileSystemEntityType.file) {
          _images[path] = old;
          return old.image;
        }
        if (old != null) unawaited(old.image.evict());
        if (stat.type != FileSystemEntityType.file || stat.size == 0) {
          return null;
        }
        if (signature != null &&
            await LibraryItem.sampleMedia(path) != signature) {
          return null;
        }
        if (!active()) return null;
        final at = duration > Duration.zero
            ? coverSeekFor(duration)
            : Duration.zero;
        final bytes = await extract(path, at);
        if (!active() || bytes == null || bytes.isEmpty) return null;
        final current = await file.stat();
        if (!active() ||
            stamp !=
                (signature, current.size, current.modified, current.changed)) {
          return null;
        }
        if (_images.length >= 32) {
          unawaited(_images.remove(_images.keys.first)!.image.evict());
        }
        final image = MemoryImage(bytes);
        _images[path] = (stamp: stamp, image: image);
        return image;
      } on Object {
        // 无权限、外接盘断开或解码失败时保留卡片和正常打开操作。
        return null;
      } finally {
        if (identical(_pending[path]?.load, load)) _pending.remove(path);
      }
    });
    _pending[path] = (signature: signature, load: load, visible: visible);
    _tail = load.then<void>((_) {});
    return load;
  }

  void forget(String path) {
    _pending.remove(path);
    final old = _images.remove(path);
    if (old != null) unawaited(old.image.evict());
  }

  void clear() {
    _pending.clear();
    for (final entry in _images.values) {
      unawaited(entry.image.evict());
    }
    _images.clear();
  }

  static Future<Uint8List?> _extract(String path, Duration at) async {
    const channel = MethodChannel('vsasr/player_window');
    final native = await channel.invokeMethod<Uint8List>('directThumbnail', {
      'path': path,
      'ms': at.inMilliseconds,
    });
    if (native != null && native.isNotEmpty) return native;
    // 部分 MKV、WebM 无系统解码器。与进度预览一样仅通过管道读取一帧。
    final executable = resolveFfmpegExecutable(
      environment: Platform.environment['VSASR_FFMPEG_PATH'],
      exists: (path) => File(path).existsSync(),
    );
    final job = await Process.start(executable, [
      '-nostdin',
      '-loglevel',
      'error',
      '-protocol_whitelist',
      'file',
      '-ss',
      '${at.inMilliseconds / 1000}',
      '-i',
      path,
      '-frames:v',
      '1',
      '-an',
      '-vf',
      'scale=480:480:force_original_aspect_ratio=decrease',
      '-f',
      'image2pipe',
      '-vcodec',
      'mjpeg',
      'pipe:1',
    ]);
    unawaited(job.stderr.drain<void>());
    final timeout = Timer(const Duration(seconds: 4), () => job.kill());
    try {
      final data = BytesBuilder(copy: false);
      await job.stdout.forEach(data.add);
      return await job.exitCode == 0 ? data.takeBytes() : null;
    } finally {
      timeout.cancel();
    }
  }
}
