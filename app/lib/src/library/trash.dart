/// 把文件或目录移进系统废纸篓。
///
/// Vimpo 的删除是「移到废纸篓」而不是直接删：条目文件夹（封面和字幕）进废纸篓，
/// 需要时可以从废纸篓放回资料库；链接的原视频文件不受影响。
///
/// 没有废纸篓可去的平台（Windows / iOS / Android）一律返回
/// [TrashOutcome.unsupported] 且**不删任何东西**——宁可让界面再问一次，
/// 也不能假装安全删除然后真删了。跨磁盘（外置盘）rename 会失败，
/// 退化为「复制进废纸篓再删原件」，结果同样是 [TrashOutcome.moved]。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// 一次删除动作的结果。
enum TrashOutcome {
  /// 已进废纸篓，可从废纸篓放回。
  moved,

  /// 已永久删除，无法恢复。
  deleted,

  /// 这台设备/这个平台没有废纸篓，什么都没做。
  unsupported,

  /// 尝试了但失败，什么都没删。
  failed,
}

class TrashResult {
  const TrashResult({required this.outcome, this.trashPath, this.message});

  final TrashOutcome outcome;

  /// 废纸篓里的最终位置；[TrashOutcome.moved] 时才有值。
  final String? trashPath;

  /// 失败或不支持时的说明。
  final String? message;

  /// 文件是否已经不在原处（进废纸篓或已删除）。
  bool get isGone =>
      outcome == TrashOutcome.moved || outcome == TrashOutcome.deleted;

  /// 给界面的一句话结果，可直接丢给 SnackBar。
  String get description => switch (outcome) {
    TrashOutcome.moved => '已移到废纸篓',
    TrashOutcome.deleted => '已永久删除',
    TrashOutcome.unsupported => message ?? '这台设备没有废纸篓，无法安全删除',
    TrashOutcome.failed => message ?? '删除失败',
  };
}

/// 废纸篓服务。
///
/// [environment] 与 [uid] 只在测试里注入，生产走 [Platform.environment]。
class TrashService {
  const TrashService({this.environment, this.uid});

  final Map<String, String>? environment;
  final int? uid;

  Map<String, String> get _environment => environment ?? Platform.environment;

  /// 当前平台是否有可用的废纸篓。
  ///
  /// Windows 的回收站要走 shell API，纯 Dart 没有等价实现；iOS / Android
  /// 没有用户可见的废纸篓；其余平台还要能定位到家目录才算数。
  bool get supported {
    if (Platform.isWindows || Platform.isAndroid || Platform.isIOS) {
      return false;
    }
    return _trashDirectoryPath() != null;
  }

  /// 废纸篓目录。macOS 是 `~/.Trash`，Linux 走 XDG 的 `Trash/files`。
  String? _trashDirectoryPath() {
    final String? home = _environment['HOME'];
    if (home == null || home.isEmpty) return null;
    if (Platform.isMacOS) return p.join(home, '.Trash');
    if (Platform.isLinux) {
      final String? xdg = _environment['XDG_DATA_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return p.join(xdg, 'Trash', 'files');
      }
      return p.join(home, '.local', 'share', 'Trash', 'files');
    }
    return null;
  }

  /// 把 [path] 移进废纸篓。
  Future<TrashResult> moveToTrash(String path) async {
    final String? trash = _trashDirectoryPath();
    if (trash == null) {
      return const TrashResult(
        outcome: TrashOutcome.unsupported,
        message: '当前平台没有废纸篓，只能永久删除',
      );
    }
    final FileSystemEntityType type = FileSystemEntity.typeSync(
      path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      return TrashResult(
        outcome: TrashOutcome.failed,
        message: '找不到要删除的路径：$path',
      );
    }

    final Directory trashDirectory = Directory(trash);
    try {
      await trashDirectory.create(recursive: true);
    } on Object catch (error) {
      return TrashResult(
        outcome: TrashOutcome.failed,
        message: '无法创建废纸篓目录：$error',
      );
    }

    final String target = _uniqueTarget(trashDirectory, p.basename(path));
    try {
      await _rename(path, target, type);
      return TrashResult(outcome: TrashOutcome.moved, trashPath: target);
    } on FileSystemException catch (error) {
      // 外置盘/网络盘上 rename 会跨设备失败（EXDEV），退化为复制后删除。
      final bool copied = await _copyThenDelete(path, target, type);
      if (copied) {
        return TrashResult(
          outcome: TrashOutcome.moved,
          trashPath: target,
          message: '不在同一块磁盘上，已复制进废纸篓',
        );
      }
      return TrashResult(
        outcome: TrashOutcome.failed,
        message: '移到废纸篓失败：${error.message}',
      );
    }
  }

  Future<void> _rename(
    String from,
    String to,
    FileSystemEntityType type,
  ) async {
    if (type == FileSystemEntityType.directory) {
      await Directory(from).rename(to);
    } else {
      await File(from).rename(to);
    }
  }

  Future<bool> _copyThenDelete(
    String from,
    String to,
    FileSystemEntityType type,
  ) async {
    try {
      if (type == FileSystemEntityType.directory) {
        await _copyDirectory(Directory(from), Directory(to));
        await Directory(from).delete(recursive: true);
      } else {
        await File(from).copy(to);
        await File(from).delete();
      }
      return true;
    } on Object {
      // 复制一半失败时，原件必须留着——宁可删不掉，也不能丢数据。
      return false;
    }
  }

  Future<void> _copyDirectory(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final FileSystemEntity entity in from.list(followLinks: false)) {
      final String name = p.basename(entity.path);
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(p.join(to.path, name)));
      } else if (entity is File) {
        await entity.copy(p.join(to.path, name));
      }
    }
  }

  /// 废纸篓里同名就加序号，避免后来的把先前的覆盖了。
  String _uniqueTarget(Directory trash, String name) {
    String candidate = p.join(trash.path, name);
    int counter = 1;
    while (FileSystemEntity.typeSync(candidate, followLinks: false) !=
        FileSystemEntityType.notFound) {
      counter++;
      candidate = p.join(trash.path, _withSuffix(name, ' $counter'));
    }
    return candidate;
  }

  static String _withSuffix(String name, String suffix) {
    final String extension = p.extension(name);
    if (extension.isEmpty) return '$name$suffix';
    final String base = name.substring(0, name.length - extension.length);
    return '$base$suffix$extension';
  }
}
