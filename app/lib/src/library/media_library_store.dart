/// 媒体资料库目录包的读写与扫描。
///
/// 磁盘布局与 Vimpo 一致，因此两种资料库可以互相打开：
///
/// ```text
/// 影视库.vlib/
/// ├── library.json                     资料库清单
/// └── <标题> [<ID 前 8 位>]/
///     ├── item.json                    条目元数据
///     ├── cover.jpg                    封面（可选）
///     └── video.<lang>.srt             字幕（按语言后缀）
/// ```
///
/// 写入一律走「同目录临时文件 + rename」，避免崩溃留下半个 JSON。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/library/trash.dart';

/// 资料库目录包读写器。
class MediaLibraryStore {
  const MediaLibraryStore({this.trash = const TrashService()});

  /// 删除走废纸篓；测试注入替身，避免真的往用户家目录里丢东西。
  final TrashService trash;

  static const String _manifestFileName = 'library.json';
  static const String _itemFileName = 'item.json';

  static final JsonEncoder _encoder = const JsonEncoder.withIndent('  ');

  /// 路径是否看起来像一个资料库目录包。
  static bool looksLikeLibrary(String path) {
    final String lower = path.toLowerCase();
    for (final String extension in kLibraryExtensions) {
      if (lower.endsWith(extension)) return true;
    }
    return false;
  }

  /// 打开已有资料库。同时接受本应用的 `.vlib` 与 Vimpo 的 `.vimpo`。
  Future<MediaLibrary> open(String path) async {
    final Directory root = Directory(path);
    if (!await root.exists()) {
      throw FormatException('资料库目录不存在：$path');
    }
    final File manifestFile = File(p.join(path, _manifestFileName));
    if (!await manifestFile.exists()) {
      throw FormatException('这不是媒体资料库：缺少 $_manifestFileName');
    }
    final LibraryManifest manifest = _decodeManifest(
      await manifestFile.readAsString(),
    );
    final List<LibraryItem> items = await scanItems(root);
    return MediaLibrary(directory: root, manifest: manifest, items: items);
  }

  /// 新建资料库。目标目录已存在且非空时报错，避免把普通文件夹变成资料库。
  Future<MediaLibrary> create(String path, {String? title}) async {
    final Directory root = Directory(path);
    if (await root.exists() && !await _isEmptyDirectory(root)) {
      throw FormatException('目标已存在且不是空文件夹：$path');
    }
    await root.create(recursive: true);
    final LibraryManifest manifest = LibraryManifest(
      id: LibraryItem.newId(path),
      title: title,
      createdAt: DateTime.now().toUtc(),
    );
    await _writeManifest(root, manifest);
    return MediaLibrary(
      directory: root,
      manifest: manifest,
      items: const <LibraryItem>[],
    );
  }

  /// 扫描资料库下的全部条目目录。损坏的 item.json 会被跳过而不是让整库打不开。
  Future<List<LibraryItem>> scanItems(Directory root) async {
    final List<LibraryItem> items = <LibraryItem>[];
    await for (final FileSystemEntity entry in root.list()) {
      if (entry is! Directory) continue;
      final File itemFile = File(p.join(entry.path, _itemFileName));
      if (!await itemFile.exists()) continue;
      LibraryItem item;
      try {
        item = _decodeItem(await itemFile.readAsString());
      } on Object {
        continue;
      }
      items.add(item.copyWith(folderName: p.basename(entry.path)));
    }
    items.sort(_newestFirst);
    return items;
  }

  /// 写入条目元数据，返回回填了目录名的副本。
  Future<LibraryItem> saveItem(MediaLibrary library, LibraryItem item) =>
      saveItemAt(p.join(library.path, item.resolvedFolderName), item);

  /// 把条目元数据写进指定的条目目录（不要求先 [open] 资料库）。
  ///
  /// 导入入库与播放器保存片段时手里只有条目目录路径，统一走这里，
  /// 保证 item.json 始终是 [LibraryItem.toJson] 的结构且原子落盘。
  Future<LibraryItem> saveItemAt(String itemDirectory, LibraryItem item) async {
    final Directory target = Directory(itemDirectory);
    await target.create(recursive: true);
    final File file = File(p.join(target.path, _itemFileName));
    await _writeItemJson(file, item.toJson());
    return item.copyWith(folderName: p.basename(target.path));
  }

  Future<void> _writeItemJson(File file, Map<String, Object?> data) async {
    final File temporary = File('${file.path}.tmp');
    final String content = _encoder.convert(data);
    await temporary.writeAsString('$content\n', flush: true);
    await temporary.rename(file.path);
  }

  /// 从磁盘合并最新条目。只修改媒体引用，保留后台写入的字幕、片段和外部字段。
  Future<LibraryItem> relinkMediaAt(
    String directory, {
    required String id,
    required String videoPath,
    String? expectedPath,
    String? signature,
    Duration? duration,
  }) async {
    final file = File(p.join(directory, _itemFileName));
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final latest = LibraryItem.fromJson(data);
    if (latest.id != id ||
        (expectedPath != null && (latest.linkedVideo ?? '') != expectedPath)) {
      throw StateError('原条目已发生变化，请刷新后重试');
    }
    if (latest.mediaSignature != null && latest.mediaSignature != signature) {
      throw StateError('文件内容与原片不符，请重新选择');
    }
    if (latest.linkedVideo != videoPath) data.remove('linkedVideoBookmark');
    data['linkedVideo'] = videoPath;
    if (signature != null) data['mediaSignature'] = signature;
    if (latest.duration == Duration.zero && duration != null) {
      data['duration'] = duration.inMilliseconds / 1000;
    }
    if (latest.title == '未命名') {
      data['title'] = LibraryItem.titleFromPath(videoPath);
    }
    final updated = LibraryItem.fromJson(data);
    await _writeItemJson(file, data);
    return updated.copyWith(folderName: p.basename(directory));
  }

  /// 读回条目目录里当前的 item.json；缺失或损坏返回 null。
  ///
  /// 回填封面、时长这类「补元数据」的写入前先读一次最新内容再合并，
  /// 否则会把后台识别刚并进去的字幕轨用内存里的旧副本盖掉。
  Future<LibraryItem?> readItemAt(String itemDirectory) async {
    final File file = File(p.join(itemDirectory, _itemFileName));
    try {
      if (!await file.exists()) return null;
      return _decodeItem(
        await file.readAsString(),
      ).copyWith(folderName: p.basename(itemDirectory));
    } on Object {
      return null;
    }
  }

  /// 删除条目。
  ///
  /// 默认移进废纸篓（可从废纸篓放回资料库）；[permanent] 为真时才真的删。
  /// 没有废纸篓的平台返回 [TrashOutcome.unsupported] 且**不删任何东西**，
  /// 由界面决定是否改为永久删除。只允许删除资料库内部的目录。
  Future<TrashResult> removeItem(
    MediaLibrary library,
    LibraryItem item, {
    bool permanent = false,
  }) async {
    final Directory target = itemDirectory(library, item);
    final String canonicalLibrary = await _canonical(library.path);
    final String canonicalTarget = await _canonical(target.path);
    if (!p.isWithin(canonicalLibrary, canonicalTarget)) {
      throw FormatException('拒绝删除资料库之外的目录：${target.path}');
    }
    if (!await target.exists()) {
      return const TrashResult(outcome: TrashOutcome.deleted);
    }
    if (permanent) {
      await target.delete(recursive: true);
      return const TrashResult(outcome: TrashOutcome.deleted);
    }
    return trash.moveToTrash(target.path);
  }

  /// 条目目录里是否自带视频文件（拷贝入库，区别于只记录路径的链接入库）。
  ///
  /// 删除警告要区分这两种：自带视频的会连视频一起进废纸篓，
  /// 只链接的不动原文件。当前版本入库一律是链接，但这个判断不能写死，
  /// 否则以后支持「拷贝到资料库」时文案就错了。
  Future<bool> itemHoldsVideoFile(
    MediaLibrary library,
    LibraryItem item,
  ) async {
    final Directory directory = itemDirectory(library, item);
    if (!await directory.exists()) return false;
    await for (final FileSystemEntity entity
        in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      if (kVideoFileExtensions.contains(
        p.extension(entity.path).toLowerCase(),
      )) {
        return true;
      }
    }
    return false;
  }

  /// 条目所在目录。
  Directory itemDirectory(MediaLibrary library, LibraryItem item) =>
      Directory(p.join(library.path, item.resolvedFolderName));

  /// 条目封面文件的绝对路径；不存在时返回 null。
  Future<String?> coverPath(MediaLibrary library, LibraryItem item) async {
    final String? coverFile = item.coverFile;
    if (coverFile == null || coverFile.isEmpty) return null;
    final File file = File(p.join(itemDirectory(library, item).path, coverFile));
    if (!await file.exists()) return null;
    return file.path;
  }

  /// 条目下某条字幕的绝对路径；文件不存在时仍返回路径（可能尚未生成）。
  String subtitlePath(
    MediaLibrary library,
    LibraryItem item,
    LibrarySubtitleTrack track,
  ) => p.join(itemDirectory(library, item).path, track.fileName);

  Future<void> _writeManifest(Directory root, LibraryManifest manifest) async {
    final File file = File(p.join(root.path, _manifestFileName));
    final File temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      '${_encoder.convert(manifest.toJson())}\n',
      flush: true,
    );
    await temporary.rename(file.path);
  }

  LibraryManifest _decodeManifest(String content) {
    try {
      return LibraryManifest.fromJson(jsonDecode(content));
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('资料库清单无法解析：$error');
    }
  }

  LibraryItem _decodeItem(String content) {
    try {
      return LibraryItem.fromJson(jsonDecode(content));
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('媒体条目无法解析：$error');
    }
  }

  static Future<bool> _isEmptyDirectory(Directory directory) async {
    await for (final FileSystemEntity _ in directory.list()) {
      return false;
    }
    return true;
  }

  static Future<String> _canonical(String path) async {
    try {
      return await Directory(path).resolveSymbolicLinks();
    } on Object {
      return path;
    }
  }

  static int _newestFirst(LibraryItem a, LibraryItem b) {
    final DateTime? left = a.createdAt;
    final DateTime? right = b.createdAt;
    if (left == null && right == null) return a.title.compareTo(b.title);
    if (left == null) return 1;
    if (right == null) return -1;
    return right.compareTo(left);
  }
}
