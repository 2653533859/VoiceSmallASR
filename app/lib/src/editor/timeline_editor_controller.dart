/// 时间线剪辑控制器：改工程、跑导出、存读工程文件。
///
/// 只管状态，不碰 Widget；所有落盘动作都通过注入的 [TimelineExporter] 与
/// 显式传入的路径完成，方便测试注入替身。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/editor/fcpxml_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/watermark.dart';

/// 时间线编辑器状态。
class TimelineEditorController extends ChangeNotifier {
  TimelineEditorController({
    TimelineExporter? exporter,
    TimelineProject? initial,
  }) : _exporter = exporter ?? const NoopTimelineExporter(),
       _project = initial ?? const TimelineProject();

  final TimelineExporter _exporter;

  /// 界面文案。页面在 build 时同步当前语言；没同步过时按简体中文走。
  AppStrings strings = const AppStrings(UiLanguage.zhHans);

  TimelineProject _project;
  bool _exporting = false;
  String? _status;
  String? _lastOutputPath;
  int _sequence = 0;

  TimelineProject get project => _project;
  bool get exporting => _exporting;
  String? get status => _status;
  String? get lastOutputPath => _lastOutputPath;

  /// 当前工程能不能导出。
  List<String> get problems => _project.validate(strings: strings);

  bool get canExport => !_exporting && problems.isEmpty;

  /// 工程文件后缀。与 Vimpo 的 `.vimpo` 资料库一样，是个可读的 JSON。
  static const String fileExtension = 'vtimeline';

  void _update(TimelineProject next) {
    _project = next;
    _status = null;
    notifyListeners();
  }

  String _nextId(String prefix) => '$prefix${++_sequence}';

  void reset() => _update(const TimelineProject());

  /// 加一条轨道，返回新轨道 id。
  ///
  /// 不写死名字：标题由 [TimelineProject.titleOf] 按当前语言现算，
  /// 否则创建时的语言会被存进工程文件，换语言后标题还是老样子。
  String addTrack(TimelineTrackKind kind) {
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
  }) {
    final TimelineTrack? track = _project.trackById(trackId);
    if (track == null) return strings.ui('轨道不存在');
    final String source = sourcePath.trim();
    if (source.isEmpty) return strings.ui('请选择源媒体');
    Duration end = sourceEnd;
    if (end <= Duration.zero) {
      // 没给出点就先给 10 秒，用户可以再改——总比建一个非法片段好。
      end = sourceStart + const Duration(seconds: 10);
    }
    if (end <= sourceStart) return strings.ui('出点必须晚于入点');
    final TimelineClip clip = TimelineClip(
      id: _nextId('c'),
      sourcePath: source,
      sourceStart: sourceStart,
      sourceEnd: end,
      position: position,
      label: label,
    );
    final TimelineTrack next = track.addClip(clip);
    if (next.clips.length == track.clips.length) {
      return strings.ui('这个位置与轨道上已有片段重叠');
    }
    _update(_project.replaceTrack(next));
    return null;
  }

  void removeClip(String trackId, String clipId) {
    final TimelineTrack? track = _project.trackById(trackId);
    if (track == null) return;
    _update(_project.replaceTrack(track.removeClip(clipId)));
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
    // 位置由轨道重排时重算，这里清空再交给 replaceTrack 排序。
    final List<TimelineClip> rebuilt = <TimelineClip>[];
    Duration cursor = Duration.zero;
    for (final TimelineClip clip in clips) {
      rebuilt.add(clip.copyWith(position: cursor));
      cursor += clip.duration;
    }
    _update(_project.replaceTrack(track.replaceClips(rebuilt)));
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
    if (updated.sourceEnd <= updated.sourceStart) {
      return strings.ui('出点必须晚于入点');
    }
    final List<TimelineClip> clips = <TimelineClip>[
      for (final TimelineClip clip in track.clips)
        if (clip.id == clipId) updated else clip,
    ];
    _update(_project.replaceTrack(track.replaceClips(clips)));
    return null;
  }

  Future<void> export({
    required String outputPath,
    TimelineExportMode mode = TimelineExportMode.accurate,
    String? burnSubtitles,
    int width = 1280,
    int height = 720,
    WatermarkSettings watermark = const WatermarkSettings(),
    String watermarkFontFile = '',
  }) async {
    if (_exporting) return;
    final List<String> issues = problems;
    if (issues.isNotEmpty) {
      _status = issues.join(strings.listSeparator);
      notifyListeners();
      return;
    }
    _exporting = true;
    _status = strings.ui('导出中…');
    _lastOutputPath = null;
    notifyListeners();
    final TimelineExportResult result = await _exporter.export(
      TimelineExportRequest(
        project: _project,
        outputPath: outputPath,
        mode: mode,
        burnSubtitles: burnSubtitles,
        width: width,
        height: height,
        watermark: watermark,
        watermarkFontFile: watermarkFontFile,
        strings: strings,
      ),
    );
    _exporting = false;
    _status = result.success
        ? strings.ui('导出完成：%1', <Object>[result.outputPath ?? outputPath])
        : strings.ui('导出失败：%1', <Object>[result.message ?? strings.ui('未知原因')]);
    if (result.success) _lastOutputPath = result.outputPath ?? outputPath;
    notifyListeners();
  }

  /// 导出 FCPXML：把主视频轨的片段交给 Final Cut / Premiere 接着剪。
  ///
  /// 只写 XML，不动媒体文件。空工程直接返回 null 并给出说明。
  Future<String?> exportFcpXmlTo(String path) async {
    final List<FcpXmlClip> clips = <FcpXmlClip>[
      for (final TimelineClip clip
          in _project.videoTrack?.clips ?? const <TimelineClip>[])
        if (FcpXmlClip.fromTimelineClip(clip) case final FcpXmlClip mapped)
          mapped,
    ];
    if (clips.isEmpty) {
      _status = strings.ui('没有可导出的片段：先在主视频轨上加入片段');
      notifyListeners();
      return null;
    }
    try {
      final File file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        buildFcpXml(
          FcpXmlExportRequest(
            clips: clips,
            projectName: p.basenameWithoutExtension(path),
          ),
        ),
      );
      _status = strings.ui('已导出 FCPXML：%1（%2 个片段，媒体仍在原处）', <Object>[
        path,
        clips.length,
      ]);
      notifyListeners();
      return path;
    } on Object catch (error) {
      _status = strings.ui('导出 FCPXML 失败：%1', <Object>['$error']);
      notifyListeners();
      return null;
    }
  }

  /// 存工程。
  Future<String?> saveTo(String path) async {
    try {
      final File file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(_project.toJson()),
      );
      _status = strings.ui('已保存到 %1', <Object>[path]);
      notifyListeners();
      return path;
    } on Object catch (error) {
      _status = strings.ui('保存失败：%1', <Object>['$error']);
      notifyListeners();
      return null;
    }
  }

  /// 读工程。文件坏了不会把当前工程清掉。
  Future<String?> loadFrom(String path) async {
    try {
      final String text = await File(path).readAsString();
      final TimelineProject loaded = TimelineProject.fromJson(jsonDecode(text));
      _update(loaded);
      _status = strings.ui('已载入 %1', <Object>[path]);
      notifyListeners();
      return null;
    } on Object catch (error) {
      final String message = strings.ui('读取工程失败：%1', <Object>['$error']);
      _status = message;
      notifyListeners();
      return message;
    }
  }
}
