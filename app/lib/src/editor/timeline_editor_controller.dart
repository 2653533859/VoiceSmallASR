/// 时间线剪辑控制器：改工程、跑导出、存读工程文件。
///
/// 只管状态，不碰 Widget；所有落盘动作都通过注入的 [TimelineExporter] 与
/// 显式传入的路径完成，方便测试注入替身。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/editor/fcpxml_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/editor/timeline_output.dart';
import 'package:vsasr_app/src/editor/timeline_recovery.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/watermark.dart';

/// 时间线编辑器状态。
class TimelineEditorController extends ChangeNotifier {
  TimelineEditorController({
    TimelineExporter? exporter,
    TimelineProject? initial,
    this.recovery,
  }) : _exporter = exporter ?? const NoopTimelineExporter(),
       _project = initial ?? const TimelineProject(),
       _savedProject = initial ?? const TimelineProject();

  final TimelineExporter _exporter;
  final TimelineRecoveryStore? recovery;

  /// 界面文案。页面在 build 时同步当前语言；没同步过时按简体中文走。
  AppStrings strings = const AppStrings(UiLanguage.zhHans);

  TimelineProject _project;
  // 工程更新会创建新快照，历史只引用不可变的数据，不复制媒体。
  TimelineProject? _savedProject;
  final _undo = <({TimelineProject project, String? selected})>[];
  final _redo = <({TimelineProject project, String? selected})>[];
  String? _selectedClipId;
  DateTime? _lastSavedAt;
  bool _exporting = false;
  String? _status;
  ({String path, Duration? duration})? _lastOutput;
  int _sequence = 0;
  String? _projectPath;
  String? _savedText;
  String? _recoveredName;
  String? _draftId;
  String? _recoveryError;
  Future<void> _writes = Future.value();
  bool _changingProject = false;
  bool _modified = false;
  bool _disposed = false;

  String? get projectPath => _projectPath;
  bool get modified => _modified;
  DateTime? get lastSavedAt => _lastSavedAt;
  String? get selectedClipId => _selectedClipId;
  bool get canUndo => !_exporting && _undo.isNotEmpty;
  bool get canRedo => !_exporting && _redo.isNotEmpty;

  void selectClip(String id) {
    if (_selectedClipId == id || _exporting) return;
    _selectedClipId = id;
    _notify();
  }

  void undo() => _stepHistory(redo: false);
  void redo() => _stepHistory(redo: true);

  void _stepHistory({required bool redo}) {
    if (_changingProject || _disposed || !(redo ? canRedo : canUndo)) return;
    final next = (redo ? _redo : _undo).removeLast();
    (redo ? _undo : _redo).add((project: _project, selected: _selectedClipId));
    _selectedClipId = next.selected;
    final dirty = !identical(next.project, _savedProject);
    if (!dirty) unawaited(_clearDraft());
    _update(next.project, modified: dirty, fromHistory: true);
  }

  String? get projectName =>
      _projectPath == null ? _recoveredName : p.basename(_projectPath!);
  String? get recoveryError => _recoveryError;
  bool ownsDraft(TimelineDraft draft) => draft.id == _draftId;
  Future<void> get pendingRecovery => _writes;

  /// 工程对话框和系统退出共用，另存面板打开时不能再发起替换或退出。
  Future<bool> runProjectAction(Future<bool> Function() action) async {
    if (_changingProject || _disposed) return false;
    _changingProject = true;
    try {
      return await action();
    } finally {
      _changingProject = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  TimelineProject get project => _project;
  bool get exporting => _exporting;
  String? get status => _status;
  String? get lastOutputPath => _lastOutput?.path;
  Duration? get lastOutputDuration => _lastOutput?.duration;

  /// 当前工程能不能导出。
  List<String> get problems => _project.validate(strings: strings);

  bool get canExport => !_exporting && problems.isEmpty;

  /// 工程文件后缀。与 Vimpo 的 `.vimpo` 资料库一样，是个可读的 JSON。
  static const String fileExtension = 'vtimeline';

  void _update(
    TimelineProject next, {
    bool modified = true,
    bool restored = false,
    bool fromHistory = false,
    String? select,
  }) {
    if (!fromHistory) {
      if (!modified || restored) {
        _undo.clear();
        _redo.clear();
        _savedProject = restored ? null : next;
        _selectedClipId = null;
        _lastSavedAt = null;
      } else {
        if (identical(_project, next)) return;
        _undo.add((project: _project, selected: _selectedClipId));
        if (_undo.length > 100) _undo.removeAt(0);
        _redo.clear();
        _selectedClipId = select ?? _selectedClipId;
        if (_selectedClipId != null &&
            !next.tracks.any(
              (t) => t.clips.any((c) => c.id == _selectedClipId),
            )) {
          _selectedClipId = null;
        }
      }
    }
    _project = next;
    _modified = modified;
    _status = null;
    _lastOutput = null;
    final store = recovery;
    if (modified && store != null && !restored) {
      final draft = TimelineDraft(
        id: _draftId ??= store.newId(),
        project: next,
        name: projectName,
        modified: DateTime.now(),
      );
      // 只在编排变化时写入，首笔不等防抖。排队期间的新版本取代中间版本。
      _writes = _writes.then((_) async {
        if (!identical(_project, next) || draft.id != _draftId) return;
        try {
          await store.save(draft);
          if (_recoveryError != null && draft.id == _draftId) {
            _recoveryError = null;
            _notify();
          }
        } on Object {
          if (draft.id != _draftId) return;
          _recoveryError = strings.ui('无法更新恢复副本，请立即保存工程。');
          _notify();
        }
      });
    }
    _notify();
  }

  /// 删除也排在已开始的写入之后，防止保存/放弃后迟到的写入重新生成草稿。
  Future<void> _clearDraft() {
    final id = _draftId;
    _draftId = null;
    _recoveredName = null;
    _recoveryError = null;
    if (id == null || recovery == null) return _writes;
    return _writes = _writes.then((_) async {
      try {
        await recovery!.clear(id);
      } on Object {
        _recoveryError = strings.ui('未能移除本机恢复副本。');
        _notify();
      }
    });
  }

  /// 只在已确认放弃并将退出时清理，不把普通的 dispose 当作用户选择。
  Future<void> discardOnExit() => _clearDraft();

  Future<void> restoreDraft(TimelineDraft draft) async {
    if (_draftId != draft.id) unawaited(_clearDraft());
    _draftId = draft.id;
    _projectPath = null;
    _savedText = null;
    _recoveredName = draft.name;
    _update(draft.project, restored: true);
    await pendingRecovery;
  }

  String _nextId(String prefix) {
    // 打开外部工程后，内存计数器从零开始，不能重用已存片段的 id。
    String id;
    do {
      id = '$prefix${++_sequence}';
    } while (_project.tracks.any(
      (t) => t.id == id || t.clips.any((c) => c.id == id),
    ));
    return id;
  }

  void reset() {
    unawaited(_clearDraft());
    _projectPath = null;
    _savedText = null;
    _update(const TimelineProject(), modified: false);
  }

  void setSubtitle(String? path) {
    if (path == _project.subtitlePath) return;
    _update(
      TimelineProject(
        tracks: _project.tracks,
        subtitlePath: path,
        resolution: _project.resolution,
        exportMode: _project.exportMode,
      ),
    );
  }

  void setExportMode(TimelineExportMode mode) {
    if (_project.exportMode == mode) return;
    _update(
      TimelineProject(
        tracks: _project.tracks,
        subtitlePath: _project.subtitlePath,
        resolution: _project.resolution,
        exportMode: mode,
      ),
    );
  }

  void setResolution(String size) {
    if (!timelineSizes.contains(size) || size == _project.resolution) return;
    _update(
      TimelineProject(
        tracks: _project.tracks,
        subtitlePath: _project.subtitlePath,
        resolution: size,
        exportMode: _project.exportMode,
      ),
    );
  }

  /// 加一条轨道，返回新轨道 id。
  ///
  /// 不写死名字：标题由 [TimelineProject.titleOf] 按当前语言现算，
  /// 否则创建时的语言会被存进工程文件，换语言后标题还是老样子。
  String addTrack(TimelineTrackKind kind) {
    if (kind == TimelineTrackKind.video && _project.videoTrack != null) {
      return _project.videoTrack!.id;
    }
    final String id = _nextId('t');
    _update(_project.addTrack(TimelineTrack(id: id, kind: kind)));
    return id;
  }

  void removeTrack(String trackId) => _update(_project.removeTrack(trackId));

  /// 往轨道上加片段。返回错误文案，成功返回 null。
  String? addClip({
    required String trackId,
    required String sourcePath,
    Duration sourceStart = Duration.zero,
    Duration sourceEnd = Duration.zero,
    Duration position = Duration.zero,
    String? label,
    double? frameRate,
    double? aspectRatio,
    TimelineTrackKind? newTrack,
  }) {
    if (newTrack == TimelineTrackKind.video && _project.videoTrack != null) {
      return strings.ui('主视频轨已存在');
    }
    final track = newTrack == null
        ? _project.trackById(trackId)
        : TimelineTrack(id: _nextId('t'), kind: newTrack);
    if (track == null) return strings.ui('轨道不存在');
    final String source = sourcePath.trim();
    if (source.isEmpty) return strings.ui('请选择源媒体');
    if (sourceStart.isNegative || position.isNegative) {
      return strings.ui('时间不能为负数');
    }
    Duration end = sourceEnd;
    if (end <= Duration.zero) {
      // 没给出点就先给 10 秒，用户可以再改——总比建一个非法片段好。
      end = sourceStart + const Duration(seconds: 10);
    }
    if (end <= sourceStart) return strings.ui('出点必须晚于入点');
    final TimelineClip clip = TimelineClip(
      id: _nextId('c'),
      sourcePath: source,
      frameRate: frameRate,
      aspectRatio: aspectRatio,
      sourceStart: sourceStart,
      sourceEnd: end,
      position: position,
      label: label,
    );
    final TimelineTrack next = track.addClip(clip);
    if (next.clips.length == track.clips.length) {
      return strings.ui('这个位置与轨道上已有片段重叠');
    }
    _update(
      newTrack == null ? _project.replaceTrack(next) : _project.addTrack(next),
      select: clip.id,
    );
    return null;
  }

  void removeClip(String trackId, String clipId) {
    final TimelineTrack? track = _project.trackById(trackId);
    if (track == null || !track.clips.any((c) => c.id == clipId)) return;
    _update(_project.replaceTrack(track.removeClip(clipId)));
  }

  /// 同一份素材可能同时用于主轨、叠加和配音。一次替换只生成一笔历史。
  String? relinkSource(String source, String replacement) {
    if (source == replacement) return null;
    final tracks = _project.tracks.where(
      (track) => track.clips.any((c) => c.sourcePath == source),
    );
    if (tracks.isEmpty) return strings.ui('片段不存在');
    if (replacement.trim().isEmpty) return strings.ui('请选择源媒体');
    var next = _project;
    for (final track in tracks) {
      next = next.replaceTrack(
        track.replaceClips([
          for (final clip in track.clips)
            if (clip.sourcePath == source)
              clip.copyWith(sourcePath: replacement)
            else
              clip,
        ]),
      );
    }
    _update(next);
    return null;
  }

  /// 主视频轨上调序（前移/后移一位）。
  void moveClip(String trackId, String clipId, int delta) {
    final TimelineTrack? track = _project.trackById(trackId);
    if (track == null || track.kind != TimelineTrackKind.video) return;
    final int index = track.clips.indexWhere(
      (TimelineClip clip) => clip.id == clipId,
    );
    if (index < 0) return;
    final int target = index + delta;
    if (target < 0 || target >= track.clips.length) return;
    final List<TimelineClip> clips = <TimelineClip>[...track.clips];
    final TimelineClip moved = clips.removeAt(index);
    clips.insert(target, moved);
    _update(_project.replaceTrack(track.arrangeClips(clips)), select: clipId);
  }

  /// 改片段的入出点或位置。返回错误文案。
  String? updateClip(
    String trackId,
    String clipId, {
    Duration? sourceStart,
    Duration? sourceEnd,
    Duration? position,
    String? label,
  }) {
    final TimelineTrack? track = _project.trackById(trackId);
    if (track == null) return strings.ui('轨道不存在');
    TimelineClip? current;
    for (final TimelineClip clip in track.clips) {
      if (clip.id == clipId) {
        current = clip;
        break;
      }
    }
    if (current == null) return strings.ui('片段不存在');
    final TimelineClip updated = current.copyWith(
      sourceStart: sourceStart,
      sourceEnd: sourceEnd,
      position: position,
      label: label,
    );
    if (updated.sourceStart.isNegative || updated.position.isNegative) {
      return strings.ui('时间不能为负数');
    }
    if (track.kind != TimelineTrackKind.video &&
        track.clips.any(
          (other) =>
              other.id != clipId &&
              updated.position < other.timelineEnd &&
              updated.timelineEnd > other.position,
        )) {
      return strings.ui('这个位置与轨道上已有片段重叠');
    }
    if (updated.sourceEnd <= updated.sourceStart) {
      return strings.ui('出点必须晚于入点');
    }
    final List<TimelineClip> clips = <TimelineClip>[
      for (final TimelineClip clip in track.clips)
        if (clip.id == clipId) updated else clip,
    ];
    _update(_project.replaceTrack(track.arrangeClips(clips)), select: clipId);
    return null;
  }

  Future<void> export({
    required String outputPath,
    TimelineExportMode mode = TimelineExportMode.accurate,
    String? burnSubtitles,
    int width = 1280,
    int height = 720,
    String? currentMedia,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  }) async {
    if (_exporting) return;
    final List<String> issues = problems;
    if (issues.isNotEmpty) {
      _status = issues.join(strings.listSeparator);
      _notify();
      return;
    }
    _exporting = true;
    _status = strings.ui('导出中…');
    _lastOutput = null;
    _notify();
    try {
      final result = await _exporter.export(
        TimelineExportRequest(
          project: _project,
          outputPath: outputPath,
          mode: mode,
          burnSubtitles: burnSubtitles ?? _project.subtitlePath,
          width: width,
          height: height,
          fps: _project.firstVideo?.frameRate ?? 30,
          protectedPaths: [?currentMedia, ?_projectPath],
          watermark: watermark,
          watermarkFontFile: watermarkFontFile,
          strings: strings,
        ),
      );
      if (result.success) {
        final path = result.outputPath ?? outputPath;
        _lastOutput = (path: path, duration: result.videoDuration);
        _status = strings.ui('导出完成：%1', <Object>[path]);
      } else {
        _status = strings.ui('导出失败：%1', <Object>[
          result.message ?? strings.ui('未知原因'),
        ]);
      }
    } on Object catch (error) {
      _status = strings.ui('导出失败：%1', <Object>['$error']);
    } finally {
      _exporting = false;
      _notify();
    }
  }

  List<String> _inputs(String? currentMedia) => [
    ..._project.sources,
    ?currentMedia,
    ?_project.subtitlePath,
  ];

  /// 导出 FCPXML：把主视频轨的片段交给 Final Cut / Premiere 接着剪。
  ///
  /// 只写 XML，不动媒体文件。空工程直接返回 null 并给出说明。
  Future<String?> exportFcpXmlTo(String path, {String? currentMedia}) async {
    final clips = _project.videoTrack?.clips;
    if (clips == null || clips.isEmpty) {
      _status = strings.ui('没有可导出的片段：先在主视频轨上加入片段');
      _notify();
      return null;
    }
    try {
      final xml = buildFcpXmlFromProject(
        _project,
        projectName: p.basenameWithoutExtension(path),
      );
      await writeTimelineOutput(
        path,
        extension: 'fcpxml',
        protected: [..._inputs(currentMedia), ?_projectPath],
        write: (file) => file.writeAsString(xml, flush: true),
      );
      _status = strings.ui('已导出 FCPXML：%1（%2 个片段，媒体仍在原处）', <Object>[
        path,
        clips.length,
      ]);
      _notify();
      return path;
    } on Object catch (error) {
      _status = strings.ui('导出 FCPXML 失败：%1', <Object>['$error']);
      _notify();
      return null;
    }
  }

  /// 存工程。仅当写入时那一版仍是当前工程，才清除未保存标记。
  Future<String?> saveTo(String path, {String? currentMedia}) async {
    final snapshot = _project;
    final expected = path == _projectPath ? _savedText : null;
    try {
      final text = const JsonEncoder.withIndent('  ')
          .convert(snapshot.toJson());
      await writeTimelineOutput(
        path,
        extension: fileExtension,
        protected: _inputs(currentMedia),
        write: (file) async {
          await file.writeAsString(text, flush: true);
          // 等临时文件写完再比较，避免漏掉写入期间外部程序的修改。
          if (expected != null && await File(path).readAsString() != expected) {
            throw const FormatException('原工程已在其他位置修改，请另存工程。');
          }
          if (!identical(snapshot, _project)) {
            throw const FormatException('当前剪辑已变更，请重试。');
          }
        },
      );
      if (identical(snapshot, _project)) {
        _projectPath = path;
        _savedText = text;
        _savedProject = snapshot;
        _lastSavedAt = DateTime.now();
        _modified = false;
        await _clearDraft();
      }
      _status = strings.ui('已保存到 %1', <Object>[path]);
      _notify();
      return path;
    } on Object catch (error) {
      final reason = switch (error) {
        FormatException(:final message, source: null) ||
        FileSystemException(:final message, osError: null) => message,
        _ => '请检查保存位置、可用空间和写入权限。',
      };
      _status = strings.ui('保存失败：%1', [strings.ui(reason)]);
      _notify();
      return null;
    }
  }

  /// 读工程。文件坏了不会把当前工程清掉。
  Future<String?> loadFrom(String path) async {
    final before = _project;
    try {
      final String text = await File(path).readAsString();
      final TimelineProject loaded = TimelineProject.fromJson(jsonDecode(text));
      final savedAt = await File(path).stat();
      if (!identical(before, _project)) {
        throw FormatException(strings.ui('当前剪辑已变更，请重试。'));
      }
      // 只有目标工程可读取、校验通过后才能丢弃现有副本。
      unawaited(_clearDraft());
      _projectPath = path;
      _savedText = text;
      _update(loaded, modified: false);
      if (savedAt.type == FileSystemEntityType.file) {
        _lastSavedAt = savedAt.modified;
      }
      _status = strings.ui('已载入 %1', <Object>[path]);
      _notify();
      await pendingRecovery;
      return null;
    } on Object catch (error) {
      final reason = switch (error) {
        FileSystemException() => '请检查文件是否存在且可读取。',
        FormatException(:final message, source: null) => message,
        _ => '工程文件不完整或格式不受支持。',
      };
      final message = strings.ui('读取工程失败：%1', [strings.ui(reason)]);
      _status = message;
      _notify();
      return message;
    }
  }
}
