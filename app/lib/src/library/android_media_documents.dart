import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/library/cover_extractor.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';

/// 系统选择器的持久只读授权与播放器工作文件。浏览片库只检查来源，
/// 打开影片或复核文件指纹时才恢复被系统回收的工作文件。
abstract final class AndroidMediaDocuments {
  static const _channel = MethodChannel('vsasr/media_documents');
  static final _path = RegExp(r'/cache/media_documents/[a-f0-9]{64}/[^/]+$');

  static bool manages(String path) =>
      Platform.isAndroid && _path.hasMatch(path);

  static Future<List<String>> pick(
    List<String> extensions, {
    bool multiple = false,
    bool deferAccess = false,
  }) async {
    try {
      return await _channel.invokeListMethod<String>('pick', {
            'extensions': extensions,
            'multiple': multiple,
            'deferAccess': deferAccess,
          }) ??
          const [];
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法打开系统文件选择器');
    }
  }

  /// 入库或重新定位确认后才持久授权。拷贝模式只生成独立副本。
  static Future<bool> accept(String path, {String? copyTo}) async {
    if (!manages(path)) return false;
    try {
      return await _channel.invokeMethod<bool>('accept', {
            'path': path,
            'copyTo': copyTo,
          }) ==
          true;
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '无法读取所选文件');
    }
  }

  static Future<void> discard() async {
    if (Platform.isAndroid) await _channel.invokeMethod<void>('discard');
  }

  static Future<bool> available(String path, {bool restore = false}) async {
    if (!manages(path)) return File(path).exists();
    try {
      return await _channel.invokeMethod<bool>(
            restore ? 'restore' : 'check',
            path,
          ) ==
          true;
    } on PlatformException {
      return false;
    }
  }
}

/// 复用系统文档通道的后台线程。缺少封面或时长时仍可正常入库。
class AndroidMediaMetadata implements CoverExtractor, MediaDurationProbe {
  const AndroidMediaMetadata();

  @override
  Future<Duration?> probe(String videoPath) async {
    try {
      final ms = await AndroidMediaDocuments._channel.invokeMethod<int>(
        'duration',
        {'path': videoPath},
      );
      return ms != null && ms > 0 ? Duration(milliseconds: ms) : null;
    } on PlatformException {
      return null;
    }
  }

  Future<Uint8List?> thumbnail(
    String videoPath,
    Duration time, {
    bool preview = false,
  }) async {
    try {
      return await AndroidMediaDocuments._channel.invokeMethod<Uint8List>(
        preview ? 'preview' : 'cover',
        {'path': videoPath, 'timeUs': time.inMicroseconds},
      );
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String?> extractCover({
    required String videoPath,
    required String outputDirectory,
    Duration seekTo = const Duration(seconds: 10),
  }) async {
    try {
      final bytes = await thumbnail(videoPath, seekTo);
      if (bytes == null || bytes.isEmpty) return null;
      const name = 'cover.jpg';
      final output = File(p.join(outputDirectory, name));
      await output.writeAsBytes(bytes);
      return name;
    } on FileSystemException {
      return null;
    }
  }
}
