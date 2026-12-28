import 'dart:io';

import 'package:path/path.dart' as p;

/// 只在完整写入成功后替换目标。临时文件和目标位于同一文件系统。
Future<void> writeTimelineOutput(
  String path, {
  required String extension,
  required Iterable<String> protected,
  required Future<void> Function(File file) write,
}) async {
  final target = File(path);
  if (p.extension(path).toLowerCase() != '.$extension') {
    throw FormatException('请选择 .$extension 文件');
  }
  // identical 在部分平台比较的是链接本身。先解析两端的符号链接，
  // 再比较文件标识，覆盖硬链接和大小写不同的同一文件。
  final resolved = await target.exists()
      ? await target.resolveSymbolicLinks()
      : null;
  for (final source in protected.toSet()) {
    final input = File(source);
    if (p.equals(input.absolute.path, target.absolute.path) ||
        (resolved != null &&
            await input.exists() &&
            await FileSystemEntity.identical(
              resolved,
              await input.resolveSymbolicLinks(),
            ))) {
      throw const FileSystemException('不能覆盖源素材、字幕或当前工程');
    }
  }
  await target.parent.create(recursive: true);
  final temp = await target.parent.createTemp('.vsasr-export-');
  try {
    final pending = File(p.join(temp.path, 'output.$extension'));
    await write(pending);
    if (!await pending.exists() || await pending.length() == 0) {
      throw const FileSystemException('没有生成有效的输出文件');
    }
    await pending.rename(path);
  } finally {
    try {
      await temp.delete(recursive: true);
    } on FileSystemException {
      // 输出已原子替换或原始异常正在上抛，清理失败不能改变写入结果。
    }
  }
}
