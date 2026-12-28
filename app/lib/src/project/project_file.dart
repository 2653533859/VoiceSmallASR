/// VoiceSmallASR 项目文件：媒体路径引用、识别配置和当前字幕快照。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/subtitles/subtitles.dart';

const String kProjectSchema = 'voicesmallasr.project';
const int kProjectVersion = 1;

/// 可恢复的项目快照。媒体文件只保存路径，不复制音频或视频内容。
class VsasrProject {
  const VsasrProject({
    required this.mediaPath,
    required this.config,
    required this.result,
  });

  final String? mediaPath;
  final AsrConfig config;
  final TranscriptionResult result;

  factory VsasrProject.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('项目文件根节点必须是 JSON 对象');
    }
    if (value['schema'] != kProjectSchema) {
      throw FormatException('不是 VoiceSmallASR 项目文件：${value['schema']}');
    }
    final Object? rawVersion = value['version'];
    if (rawVersion != kProjectVersion) {
      throw FormatException('不支持的项目文件版本：$rawVersion');
    }
    final Object? rawMediaPath = value['media_path'];
    if (rawMediaPath != null && rawMediaPath is! String) {
      throw const FormatException('media_path 必须是字符串或 null');
    }
    final TranscriptionResult result = TranscriptionResult.fromJson(
      value['result'],
    );
    ensureValidSubtitleTimeline(result.segments, duration: result.duration);
    return VsasrProject(
      mediaPath: rawMediaPath as String?,
      config: AsrConfig.fromJson(value['config']),
      result: result,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema': kProjectSchema,
    'version': kProjectVersion,
    'media_path': mediaPath,
    'config': config.toJson(),
    'result': result.toJson(),
  };
}

/// 项目文件读写器。保存采用同目录临时文件，避免应用崩溃留下半个 JSON。
class ProjectFileStore {
  const ProjectFileStore();

  Future<void> save(String path, VsasrProject project) =>
      _write(path, project, autosave: false);

  Future<void> _write(
    String path,
    VsasrProject project, {
    required bool autosave,
  }) async {
    final File target = File(path);
    final File temporary = File('$path.tmp');
    ensureValidSubtitleTimeline(
      project.result.segments,
      duration: project.result.duration,
    );
    final data = project.toJson();
    // 仅私有草稿带编辑标记。旧版仅播放也会保存空快照，用户主动删完字幕则应可恢复。
    if (autosave) data['recovery_edit'] = true;
    final String content = const JsonEncoder.withIndent('  ').convert(data);
    await temporary.writeAsString('$content\n', flush: true);
    await temporary.rename(target.path);
  }

  Future<VsasrProject> load(String path) async {
    final String content = await File(path).readAsString();
    return _decode(content);
  }

  /// 从文件选择器或 SAF 读取的字节解析项目，不要求底层存在本地路径。
  VsasrProject loadBytes(Uint8List bytes) => _decode(utf8.decode(bytes));

  /// 在应用支持目录写入一份稳定副本，供 Android 最近项目跨进程重启恢复。
  /// [identity] 只用于生成文件名，不会写入项目内容。
  Future<String> cacheForRecentProject(
    VsasrProject project, {
    required String identity,
  }) async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory directory = Directory(
      p.join(support.path, 'recent_projects'),
    );
    await directory.create(recursive: true);
    final String digest = sha256
        .convert(utf8.encode(identity))
        .toString()
        .substring(0, 32);
    final String path = p.join(directory.path, '$digest.vsasr.json');
    await save(path, project);
    return path;
  }

  VsasrProject _decode(String content) {
    try {
      return VsasrProject.fromJson(jsonDecode(content));
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      throw FormatException('项目文件 JSON 无法解析：$error');
    }
  }
}

/// 自动保存与异常恢复的存储抽象。
///
/// 自动保存放在应用私有目录，不会覆盖用户主动保存的项目文件；测试和桌面
/// 集成可以注入自己的实现，避免依赖平台文件选择器。
abstract interface class ProjectAutosaveStore {
  Future<bool> wasPreviousSessionUnclean();

  Future<void> beginSession();

  Future<void> endSession();

  Future<VsasrProject?> load();

  Future<void> save(VsasrProject project);

  Future<void> clear();
}

/// 把最近一次可恢复快照保存到应用支持目录。
class FileProjectAutosaveStore implements ProjectAutosaveStore {
  const FileProjectAutosaveStore({this.rootDirectory})
    : _fileName = 'autosave.vsasr.json';

  const FileProjectAutosaveStore._draft(this.rootDirectory, this._fileName);

  final Directory? rootDirectory;

  static const String _directoryName = 'recovery';
  final String _fileName;
  static const String _sessionFileName = 'session.lock';

  Future<File> _file() async {
    final Directory support =
        rootDirectory ?? await getApplicationSupportDirectory();
    final Directory directory = Directory(p.join(support.path, _directoryName));
    await directory.create(recursive: true);
    return File(p.join(directory.path, _fileName));
  }

  Future<File> _sessionFile() async {
    final File file = await _file();
    return File(p.join(file.parent.path, _sessionFileName));
  }

  /// 重命名归档不会改变字幕实际写入时间，旧草稿也能显示原修改时间。
  Future<DateTime?> lastModified() async {
    try {
      return await (await _file()).lastModified();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<bool> wasPreviousSessionUnclean() async {
    return (await _sessionFile()).exists();
  }

  @override
  Future<void> beginSession() async {
    final File file = await _sessionFile();
    await file.writeAsString(
      '${DateTime.now().toUtc().toIso8601String()}\n',
      flush: true,
    );
  }

  @override
  Future<void> endSession() async {
    final File file = await _sessionFile();
    if (await file.exists()) await file.delete();
  }

  @override
  Future<VsasrProject?> load() async {
    final File file = await _file();
    if (!await file.exists()) return null;
    try {
      final data = jsonDecode(await file.readAsString());
      final project = VsasrProject.fromJson(data);
      if (project.result.isEmpty && data['recovery_edit'] != true) return null;
      return project;
    } on FormatException {
      // 旧格式或文件损坏不阻塞启动，也不要因读取失败就删除用户数据。
      return null;
    }
  }

  @override
  Future<void> save(VsasrProject project) async {
    final File file = await _file();
    await const ProjectFileStore()._write(file.path, project, autosave: true);
  }

  /// 为即将被替换的文稿单独保存快照，不覆盖其它影片尚未保存的工作。
  Future<FileProjectAutosaveStore> saveDraft(VsasrProject project) async {
    final name = 'draft-${DateTime.now().microsecondsSinceEpoch}.vsasr.json';
    final draft = FileProjectAutosaveStore._draft(rootDirectory, name);
    await draft.save(project);
    return draft;
  }

  /// 将上一个会话的编辑移出当前写入位置。原子改名后即使再次中断也能手动取回。
  Future<FileProjectAutosaveStore> keepDraft() async {
    final file = await _file();
    final name = 'draft-${DateTime.now().microsecondsSinceEpoch}.vsasr.json';
    await file.rename(p.join(file.parent.path, name));
    return FileProjectAutosaveStore._draft(rootDirectory, name);
  }

  /// 只列文件名，用户查看时才读取可能很长的字幕。
  Future<List<FileProjectAutosaveStore>> drafts() async {
    final directory = (await _file()).parent;
    final names = <String>[];
    await for (final entry in directory.list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (entry is File && RegExp(r'^draft-\d+\.vsasr\.json$').hasMatch(name)) {
        names.add(name);
      }
    }
    names.sort((a, b) => b.compareTo(a));
    return [
      for (final name in names)
        FileProjectAutosaveStore._draft(rootDirectory, name),
    ];
  }

  @override
  Future<void> clear() async {
    final File file = await _file();
    final File temporary = File('${file.path}.tmp');
    if (await file.exists()) await file.delete();
    if (await temporary.exists()) await temporary.delete();
  }
}
