/// 多轨工程的本机恢复副本。只记录编排和素材引用，不复制媒体或覆盖原工程。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vsasr_app/src/editor/timeline_output.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';

class TimelineDraft {
  const TimelineDraft({
    required this.id,
    required this.project,
    required this.modified,
    this.name,
  });

  final String id;
  final TimelineProject project;
  final DateTime modified;
  // 恢复后仍需用户选择保存位置，不能以快照里的路径为依据直接写回。
  final String? name;
}

class TimelineRecoveryStore {
  const TimelineRecoveryStore({this.rootDirectory});

  final Directory? rootDirectory;
  static int _sequence = 0;
  static final _validId = RegExp(r'^\d+-\d+-\d+$');

  String newId() =>
      '${DateTime.now().microsecondsSinceEpoch}-$pid-${++_sequence}';

  Future<Directory> _directory() async {
    final root = rootDirectory ?? await getApplicationSupportDirectory();
    return Directory(p.join(root.path, 'recovery', 'timelines'));
  }

  Future<File> _file(String id) async {
    if (!_validId.hasMatch(id)) throw const FormatException('无效的剪辑草稿标识');
    return File(p.join((await _directory()).path, '$id.json'));
  }

  Future<void> save(TimelineDraft draft) async {
    final file = await _file(draft.id);
    await writeTimelineOutput(
      file.path,
      extension: 'json',
      protected: const [],
      write: (pending) => pending.writeAsString(
        jsonEncode({
          'version': 1,
          'modified': draft.modified.toUtc().toIso8601String(),
          'name': ?draft.name,
          'project': draft.project.toJson(),
        }),
        flush: true,
      ),
    );
  }

  Future<void> clear(String id) async {
    final file = await _file(id);
    if (await file.exists()) await file.delete();
  }

  Future<List<TimelineDraft>> drafts() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final results = <TimelineDraft>[];
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File || p.extension(file.path) != '.json') continue;
      final id = p.basenameWithoutExtension(file.path);
      if (!_validId.hasMatch(id)) continue;
      try {
        final data = jsonDecode(await file.readAsString());
        if (data is! Map || data['version'] != 1) continue;
        results.add(
          TimelineDraft(
            id: id,
            modified: DateTime.parse(data['modified'] as String).toLocal(),
            name: data['name'] == null
                ? null
                : p.basename(data['name'] as String),
            project: TimelineProject.fromJson(data['project']),
          ),
        );
      } on Object {
        // 保留不兼容、损坏或暂时不可读的文件，继续读取其他工程。
      }
    }
    results.sort((a, b) => b.modified.compareTo(a.modified));
    return results;
  }
}
