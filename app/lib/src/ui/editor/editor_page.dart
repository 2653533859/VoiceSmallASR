/// 工作室选区、工程轨道与成片导出。
library;

import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/player/clip_marker.dart' show formatEditTimecode;
import 'package:vsasr_app/src/player/frame_stepper.dart';
import 'package:vsasr_app/src/video/remote_source.dart' show isAudioOnlyFile;
import 'package:vsasr_app/src/ui/editor/export_preview.dart';
import 'package:vsasr_app/src/ui/editor/timeline_dialogs.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/watermark.dart';

/// 工作室和系统直接打开工程共用同一个编辑页，返回时保留原页面。
Future<void> showTimelineEditor(
  BuildContext context,
  EditorPage page, {
  String backLabel = '返回工作室',
}) {
  final back = context.ui(backLabel);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext routeContext) => Scaffold(
        backgroundColor: StudioColors.background,
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Container(
                height: 48,
                padding: EdgeInsets.only(
                  left: defaultTargetPlatform == TargetPlatform.macOS ? 78 : 16,
                  right: 16,
                ),
                color: StudioColors.background,
                child: Row(
                  children: <Widget>[
                    IconButton(
                      key: const Key('multitrackBackButton'),
                      tooltip: back,
                      icon: Icon(
                        CupertinoIcons.chevron_back,
                        semanticLabel: back,
                        size: 14,
                        color: StudioColors.warmTextTertiary,
                      ),
                      onPressed: () => Navigator.of(routeContext).maybePop(),
                    ),
                    Text(
                      context.ui('多轨剪辑'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: StudioColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: page),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<bool> confirmTimelineChange(BuildContext context, String title) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: Theme.of(context).colorScheme.surface,
          title: Text(title),
          content: Text(context.ui('此操作只影响当前剪辑，未保存的修改将丢失。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.ui('取消')),
            ),
            FilledButton(
              key: const Key('editorConfirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.ui('确认操作')),
            ),
          ],
        ),
      ) ??
      false;
}

class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.controller,
    this.sourceClips = const [],
    this.promptInsert = false,
    this.currentMedia,
    this.currentDuration = Duration.zero,
    this.currentFrameRate,
    this.currentAspectRatio,
    this.pickSourceFile,
    this.pickSubtitleFile,
    this.pickProjectFile,
    this.pickExportPath,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
  });

  final TimelineEditorController controller;
  final List<TimelineClip> sourceClips;
  final bool promptInsert;
  final String? currentMedia;
  final Duration currentDuration;
  final double? currentFrameRate;
  final double? currentAspectRatio;

  /// 选源媒体（视频/音频）。为空时只能手填路径。
  final Future<String?> Function()? pickSourceFile;

  /// 选要烧进画面的字幕文件。
  final Future<String?> Function()? pickSubtitleFile;

  /// 选要打开的工程文件。
  final Future<String?> Function()? pickProjectFile;

  /// 问导出落盘路径（给建议文件名）。为空时禁用导出。
  final Future<String?> Function(String suggestedName)? pickExportPath;

  /// 导出时叠加的用户文字水印（默认关闭，来自设置）。
  final WatermarkSettings watermark;

  /// drawtext 要的字体文件路径；为空表示这个环境叠不了水印。
  final String watermarkFontFile;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  TimelineExportMode get _mode => _controller.project.exportMode;
  int _sourceIndex = 0;
  bool _choosing = false;
  String? _choiceError;
  final _feedback = GlobalKey();
  final _selectedCard = GlobalKey();
  String? _lastSelected;
  TimelineProject? _checkedProject;
  Set<String> _missing = const {};

  String get _resolution => _controller.project.outputSize;
  String? get _subtitlePath => _controller.project.subtitlePath;
  TimelineClip? get _source => widget.sourceClips.elementAtOrNull(_sourceIndex);

  TimelineEditorController get _controller => widget.controller;
  bool get _canSave =>
      widget.pickExportPath != null &&
      (_controller.modified ||
          _controller.project.tracks.isNotEmpty ||
          _subtitlePath != null);

  // 带 Command 的系统菜单由 AppKit 优先处理。只在多轨页位于最上层时接管，
  // 防止弹框、片库或播放器误触发工程写入。
  static const _menu = OptionalMethodChannel('vsasr/timeline_menu');
  bool _menuActive = false;

  void _setMenuActive(bool active) {
    if (_menuActive == active) return;
    _menuActive = active;
    _menu.setMethodCallHandler(active ? _menuCommand : null);
    unawaited(_menu.invokeMethod<void>('setActive', active));
  }

  bool get _allowHistory {
    final focus = FocusManager.instance.primaryFocus?.context;
    return !_choosing &&
        !_controller.exporting &&
        ModalRoute.of(context)?.isCurrent != false &&
        focus?.widget is! EditableText &&
        focus?.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  KeyEventResult _handleHistory(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    final command = defaultTargetPlatform == TargetPlatform.macOS
        ? keys.isMetaPressed && !keys.isControlPressed
        : keys.isControlPressed && !keys.isMetaPressed;
    if (event.logicalKey != LogicalKeyboardKey.keyZ ||
        !command ||
        keys.isAltPressed ||
        !_allowHistory) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      keys.isShiftPressed ? _controller.redo() : _controller.undo();
    }
    return KeyEventResult.handled;
  }

  Future<void> _menuCommand(MethodCall call) async {
    if (!mounted || call.method != 'command' || !_menuActive) return;
    if (call.arguments == 'timeline.undo' ||
        call.arguments == 'timeline.redo') {
      if (_allowHistory) {
        call.arguments == 'timeline.undo'
            ? _controller.undo()
            : _controller.redo();
      }
      return;
    }
    if (!_canSave) return;
    if (call.arguments == 'timeline.saveAs') {
      await _choose(_saveProject);
    } else if (call.arguments == 'timeline.save' && _controller.modified) {
      await _choose(() => _saveProject(saveAs: false));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      _setMenuActive(ModalRoute.isCurrentOf(context) == true);
    }
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _lastSelected = _controller.selectedClipId;
    _checkSources();
    if (widget.promptInsert && _source != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_controller.exporting) _addClip();
      });
    }
  }

  @override
  void didUpdateWidget(covariant EditorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      _controller.addListener(_onChanged);
      _checkSources();
    }
  }

  @override
  void dispose() {
    _setMenuActive(false);
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    final selected = _controller.selectedClipId;
    if (selected != _lastSelected) {
      _lastSelected = selected;
      if (selected != null) _revealSelected();
    }
    if (!identical(_checkedProject, _controller.project)) _checkSources();
    setState(() => _choiceError = null);
  }

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _selectedCard.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: .5,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _checkSources() async {
    final snapshot = _checkedProject = _controller.project;
    final missing = <String>{};
    for (final path in snapshot.sources) {
      if (!mounted || !identical(_controller.project, snapshot)) return;
      if (!await File(path).exists()) missing.add(path);
    }
    if (mounted &&
        identical(_controller.project, snapshot) &&
        !setEquals(_missing, missing)) {
      setState(() => _missing = missing);
    }
  }

  Future<void> _relink(TimelineClip clip) async {
    final project = _controller.project;
    final path = await widget.pickSourceFile?.call();
    if (path == null || !mounted || !identical(_controller.project, project)) {
      return;
    }
    final exists = await File(path).exists();
    if (!mounted || !identical(_controller.project, project)) return;
    if (!exists) throw FormatException(context.ui('原媒体缺失，需要重新定位'));
    if (isAudioOnlyFile(path) &&
        project.tracks.any(
          (t) =>
              t.kind != TimelineTrackKind.audio &&
              t.clips.any((c) => c.sourcePath == clip.sourcePath),
        )) {
      throw FormatException(context.ui('请选择带画面的素材，或加入音频轨'));
    }
    final error = _controller.relinkSource(clip.sourcePath, path);
    if (error != null) throw FormatException(error);
    if (path == clip.sourcePath) await _checkSources();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _buildEditor(
      context,
      pinHistory:
          defaultTargetPlatform == TargetPlatform.macOS && box.maxHeight < 450,
    ),
  );

  Widget _buildEditor(BuildContext context, {required bool pinHistory}) {
    final ThemeData theme = Theme.of(context);
    final AppStrings strings = context.strings;
    // 控制器自己拿不到 BuildContext，语言由页面每次 build 同步过去。
    _controller.strings = strings;
    final TimelineProject project = _controller.project;
    final List<String> problems = _controller.problems;
    final busy = _choosing || _controller.exporting;
    final projectName = _controller.projectName;
    final status = _controller.status;
    final saved = _controller.lastSavedAt;
    final output = _controller.lastOutputPath;
    final resultFile = output != null && status?.contains(output) == true
        ? output
        : _controller.projectPath;
    // 插入片段后会自动滚到所选轨道，低矮窗口将常用操作留在可见区域。
    final duration = Text(
      context.ui('总时长 %1', <Object>[formatEditTimecode(project.totalDuration)]),
      key: const Key('editorTotalDuration'),
      style: theme.textTheme.bodySmall,
    );
    final history = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('editorUndo'),
          tooltip: context.ui('撤销剪辑 (⌘Z)'),
          icon: Icon(
            Icons.undo_rounded,
            size: 18,
            semanticLabel: context.ui('撤销剪辑 (⌘Z)'),
          ),
          onPressed: !busy && _controller.canUndo ? _controller.undo : null,
        ),
        IconButton(
          key: const Key('editorRedo'),
          tooltip: context.ui('重做剪辑 (⇧⌘Z)'),
          icon: Icon(
            Icons.redo_rounded,
            size: 18,
            semanticLabel: context.ui('重做剪辑 (⇧⌘Z)'),
          ),
          onPressed: !busy && _controller.canRedo ? _controller.redo : null,
        ),
      ],
    );
    final editor = AbsorbPointer(
      absorbing: busy,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 230),
                  child: Text(
                    projectName == null
                        ? context.ui('未命名工程')
                        : p.basename(projectName),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_controller.modified)
                  Text(
                    context.ui('未保存'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                if (saved != null)
                  Tooltip(
                    message: saved.toLocal().toString().split('.').first,
                    child: Text(
                      context.ui('上次保存 %1', [
                        TimeOfDay.fromDateTime(saved).format(context),
                      ]),
                      key: const Key('editorSavedAt'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (!pinHistory) ...[duration, history],
                OutlinedButton.icon(
                  key: const Key('editorOpenProject'),
                  onPressed: widget.pickProjectFile == null
                      ? null
                      : () => _choose(_openProject),
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: Text(context.ui('打开工程')),
                ),
                Tooltip(
                  message: defaultTargetPlatform == TargetPlatform.macOS
                      ? context.ui('保存 ⌘S · 另存为 ⇧⌘S')
                      : context.ui('保存工程'),
                  child: OutlinedButton.icon(
                    key: const Key('editorSaveProject'),
                    onPressed: _canSave ? () => _choose(_saveProject) : null,
                    icon: const Icon(Icons.save_outlined, size: 16),
                    label: Text(context.ui('保存工程')),
                  ),
                ),
                TextButton(
                  key: const Key('editorReset'),
                  onPressed:
                      !_controller.modified &&
                          project.tracks.isEmpty &&
                          _subtitlePath == null
                      ? null
                      : () => _choose(_clearProject),
                  child: Text(context.ui('清空')),
                ),
              ],
            ),
            if (_controller.recoveryError case final warning?)
              Text(warning, style: TextStyle(color: theme.colorScheme.error)),
            if (_source case final clip?) ...[
              const SizedBox(height: 12),
              _sourceStrip(clip, theme),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('editorAddVideoTrack'),
                  onPressed: project.videoTrack == null
                      ? () => _controller.addTrack(TimelineTrackKind.video)
                      : null,
                  icon: const Icon(Icons.movie_outlined, size: 18),
                  label: Text(context.ui('加主视频轨')),
                ),
                OutlinedButton.icon(
                  key: const Key('editorAddOverlayTrack'),
                  onPressed: () =>
                      _controller.addTrack(TimelineTrackKind.overlay),
                  icon: const Icon(
                    Icons.picture_in_picture_alt_outlined,
                    size: 18,
                  ),
                  label: Text(context.ui('加叠加轨')),
                ),
                OutlinedButton.icon(
                  key: const Key('editorAddAudioTrack'),
                  onPressed: () =>
                      _controller.addTrack(TimelineTrackKind.audio),
                  icon: const Icon(Icons.audiotrack_outlined, size: 18),
                  label: Text(context.ui('加配音轨')),
                ),
              ],
            ),
            const SizedBox(height: 16),
            project.tracks.isEmpty
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 24,
                      horizontal: 12,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.dividerColor),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.video_library_outlined,
                          size: 27,
                          color: theme.hintColor,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _source == null
                              ? context.ui('先加一条轨道，再往里放片段')
                              : context.ui('加入上方片段，或打开已有工程继续剪辑'),
                          key: const Key('editorEmptyHint'),
                          textAlign: TextAlign.center,
                        ),
                        if (_source == null)
                          Text(
                            problems.first,
                            key: const Key('editorProblems'),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  )
                : ListView.separated(
                    key: const Key('editorTrackList'),
                    shrinkWrap: true,
                    primary: false,
                    itemCount: project.tracks.length,
                    separatorBuilder: (BuildContext context, int index) =>
                        const SizedBox(height: 12),
                    itemBuilder: (BuildContext context, int index) =>
                        _buildTrack(theme, project.tracks[index], strings),
                  ),
            const Divider(height: 28),
            Text(context.ui('输出'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            KeyedSubtree(
              key: ValueKey((_resolution, _mode)),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 164,
                    child: DropdownButtonFormField<String>(
                      key: const Key('editorResolution'),
                      initialValue: _resolution,
                      // 英文标签比中文长，不开 isExpanded 会在固定宽度里撑破 Row。
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.ui('分辨率'),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: <DropdownMenuItem<String>>[
                        for (final String value in timelineSizes)
                          DropdownMenuItem<String>(
                            value: value,
                            child: Text(value),
                          ),
                      ],
                      onChanged: (String? value) {
                        if (value != null) _controller.setResolution(value);
                      },
                    ),
                  ),
                  SizedBox(
                    width: 204,
                    child: DropdownButtonFormField<TimelineExportMode>(
                      key: const Key('editorExportMode'),
                      initialValue: _mode,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.ui('导出方式'),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: <DropdownMenuItem<TimelineExportMode>>[
                        DropdownMenuItem<TimelineExportMode>(
                          value: TimelineExportMode.accurate,
                          child: Text(context.ui('重编码（帧精确）')),
                        ),
                        DropdownMenuItem<TimelineExportMode>(
                          value: TimelineExportMode.fast,
                          child: Text(context.ui('尽量流复制')),
                        ),
                      ],
                      onChanged: (TimelineExportMode? value) {
                        if (value != null) _controller.setExportMode(value);
                      },
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('editorPickSubtitle'),
                    onPressed: widget.pickSubtitleFile == null
                        ? null
                        : () => _choose(_pickSubtitle),
                    icon: const Icon(Icons.subtitles_outlined, size: 18),
                    label: Text(
                      _subtitlePath == null
                          ? context.ui('导入字幕')
                          : context.ui('字幕已选'),
                    ),
                  ),
                  if (_subtitlePath != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              p.basename(_subtitlePath!),
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            key: const Key('editorClearSubtitle'),
                            icon: Icon(
                              Icons.close,
                              size: 16,
                              semanticLabel: context.ui('不烧字幕'),
                            ),
                            tooltip: context.ui('不烧字幕'),
                            onPressed: () => _controller.setSubtitle(null),
                          ),
                        ],
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const Key('editorExportFcpXml'),
                    onPressed:
                        widget.pickExportPath == null ||
                            project.videoTrack?.clips.isNotEmpty != true
                        ? null
                        : () => _choose(_exportFcpXml),
                    icon: const Icon(Icons.file_present_outlined, size: 18),
                    label: Text(context.ui('导出 FCPXML')),
                  ),
                  FilledButton.icon(
                    key: const Key('editorExport'),
                    onPressed:
                        _controller.canExport && widget.pickExportPath != null
                        ? () => _choose(_export)
                        : null,
                    icon: _controller.exporting
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.movie_creation_outlined, size: 18),
                    label: Text(
                      _controller.exporting
                          ? context.ui('导出中…')
                          : context.ui('导出视频'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _mode == TimelineExportMode.fast
                  ? context.ui('流复制按关键帧截取。精确剪辑请用重编码。')
                  : _subtitlePath == null
                  ? context.ui('工程保留轨道和素材引用，FCPXML 仅导出主视频轨。')
                  : context.ui('字幕按成片时间轴烧入 MP4，不改动原文件。'),
              style: theme.textTheme.bodySmall,
            ),
            if (project
                .tracksOfKind(TimelineTrackKind.audio)
                .any((t) => !t.isEmpty))
              Text(
                context.ui('配音轨会替换原声，未覆盖的部分保持静音。'),
                key: const Key('editorDubHint'),
                style: theme.textTheme.bodySmall,
              ),
            if (!project.isEmpty && problems.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                problems.join(strings.listSeparator),
                key: const Key('editorProblems'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            if (_choiceError case final message?) ...[
              const SizedBox(height: 8),
              Text(
                message,
                key: _feedback,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ] else if (status != null) ...[
              const SizedBox(height: 8),
              Wrap(
                key: _feedback,
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: status,
                    child: SelectableText(
                      resultFile == null
                          ? status
                          : status.replaceFirst(
                              resultFile,
                              p.basename(resultFile),
                            ),
                      key: const Key('editorStatus'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  if (output != null && !status.contains(output))
                    Text(
                      context.ui('导出完成：%1', [p.basename(output)]),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (output case final path?)
                    FilledButton.tonalIcon(
                      key: const Key('editorPlayOutput'),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(context.ui('回放成片')),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => ExportPreview(
                          path: path,
                          videoDuration: _controller.lastOutputDuration,
                          frameRate:
                              _controller.project.firstVideo?.frameRate ??
                              (_mode == TimelineExportMode.accurate
                                  ? 30.0
                                  : null),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
    return Focus(
      autofocus: true,
      onKeyEvent: _handleHistory,
      child: pinHistory
          ? Column(
              children: [
                Container(
                  height: 36,
                  color: StudioColors.chromePanel,
                  padding: const EdgeInsets.only(left: 20, right: 12),
                  child: Row(
                    children: [
                      Expanded(child: duration),
                      history,
                    ],
                  ),
                ),
                Expanded(child: editor),
              ],
            )
          : editor,
    );
  }

  (TimelineTrack, TimelineClip)? _placedSource(TimelineClip source) {
    (TimelineTrack, TimelineClip)? match;
    for (final track in _controller.project.tracks) {
      for (final clip in track.clips) {
        if (clip.sourcePath != source.sourcePath ||
            clip.sourceStart != source.sourceStart ||
            clip.sourceEnd != source.sourceEnd) {
          continue;
        }
        match = (track, clip);
        if (clip.id == _controller.selectedClipId) return match;
      }
    }
    return match;
  }

  Widget _sourceStrip(TimelineClip clip, ThemeData theme) {
    final placed = _placedSource(clip);
    final accent = theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: .25)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final info = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                clip.id == 'selection'
                    ? context.ui('当前选区')
                    : context.ui('已存片段'),
                style: theme.textTheme.labelMedium?.copyWith(color: accent),
              ),
              if (widget.sourceClips.length > 1)
                DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    key: const Key('editorClipSource'),
                    isDense: true,
                    isExpanded: true,
                    value: _sourceIndex,
                    selectedItemBuilder: (_) => [
                      for (final c in widget.sourceClips)
                        Text(
                          c.label ?? p.basename(c.sourcePath),
                          style: theme.textTheme.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                    items: [
                      for (final (index, c) in widget.sourceClips.indexed)
                        DropdownMenuItem(
                          value: index,
                          child: Text(
                            '${c.label ?? p.basename(c.sourcePath)}  ·  ${_timeRange(c)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _sourceIndex = value);
                    },
                  ),
                )
              else
                Text(
                  clip.label ?? p.basename(clip.sourcePath),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              const SizedBox(height: 3),
              Text(_timeRange(clip), style: theme.textTheme.bodySmall),
            ],
          );
          final add = Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (placed != null)
                TextButton.icon(
                  key: const Key('editorRevealSelection'),
                  onPressed: () {
                    if (_controller.selectedClipId == placed.$2.id) {
                      _revealSelected();
                    } else {
                      _controller.selectClip(placed.$2.id);
                    }
                  },
                  icon: const Icon(Icons.check_circle_outline, size: 16),
                  label: Text(
                    context.ui('已加入%1轨', [
                      _controller.project.titleOf(placed.$1, context.strings),
                    ]),
                  ),
                ),
              FilledButton.icon(
                key: const Key('editorInsertSelection'),
                onPressed: () => _addClip(),
                icon: const Icon(Icons.playlist_add_rounded, size: 18),
                label: Text(context.ui(placed == null ? '加入轨道' : '再次添加')),
              ),
            ],
          );
          if (box.maxWidth < (placed == null ? 415 : 600)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [info, const SizedBox(height: 8), add],
            );
          }
          return Row(
            children: [
              Icon(Icons.content_cut_rounded, color: accent, size: 20),
              const SizedBox(width: 14),
              Expanded(child: info),
              const SizedBox(width: 10),
              add,
            ],
          );
        },
      ),
    );
  }

  String _timeRange(TimelineClip clip) =>
      _sourceRange(context, clip.sourceStart, clip.sourceEnd, clip.frameRate);

  Widget _buildTrack(ThemeData theme, TimelineTrack track, AppStrings strings) {
    final title = _controller.project.titleOf(track, strings);
    return Container(
      key: Key('editorTrack-${track.id}'),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.35,
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              // 标题吃掉多余宽度并省略，不要用 Spacer：英文标题更长，
              // 窄窗口下 Spacer 不会让位，Row 会直接溢出。
              Expanded(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 8),
              if (track.clips.isNotEmpty)
                Text(
                  formatEditTimecode(track.end),
                  style: theme.textTheme.bodySmall,
                ),
              TextButton.icon(
                key: Key('editorAddClip-${track.id}'),
                onPressed: () => _addClip(track),
                icon: const Icon(Icons.add, size: 16),
                label: Text(context.ui('加片段')),
              ),
              IconButton(
                key: Key('editorRemoveTrack-${track.id}'),
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  semanticLabel: '${context.ui('删除轨道')} $title',
                ),
                tooltip: context.ui('删除轨道'),
                onPressed: () async {
                  if (track.isEmpty ||
                      await confirmTimelineChange(
                        context,
                        context.ui('删除轨道和其中的片段？'),
                      )) {
                    if (mounted) _controller.removeTrack(track.id);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (track.clips.isEmpty)
            Text(
              context.ui('这一轨还是空的'),
              key: Key('editorTrackEmpty-${track.id}'),
              style: theme.textTheme.bodySmall,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (int i = 0; i < track.clips.length; i++)
                  _buildClipChip(theme, track, track.clips[i], i),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildClipChip(
    ThemeData theme,
    TimelineTrack track,
    TimelineClip clip,
    int index,
  ) {
    final title = clip.label?.trim().isNotEmpty == true
        ? clip.label!.trim()
        : p.basename(clip.sourcePath);
    final color = switch (track.kind) {
      TimelineTrackKind.video => theme.colorScheme.primary,
      TimelineTrackKind.overlay => const Color(0xFF9979E2),
      TimelineTrackKind.audio => const Color(0xFF28977F),
    };
    final selected = clip.id == _controller.selectedClipId;
    final missing = _missing.contains(clip.sourcePath);
    final card = Container(
      key: Key('editorClip-${clip.id}'),
      width: 294,
      padding: const EdgeInsets.fromLTRB(10, 7, 0, 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: selected ? .19 : .08),
        borderRadius: BorderRadius.circular(7),
        border: selected
            ? Border.all(color: color, width: 1.5)
            : Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: clip.sourcePath,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    key: Key('editorClipLabel-${clip.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(_timeRange(clip), style: theme.textTheme.bodySmall),
                  Text(
                    context.ui('时间线 %1', [
                      _editRange(clip.position, clip.position + clip.duration),
                    ]),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (missing && widget.pickSourceFile != null)
                    TextButton.icon(
                      key: Key('editorRelink-${clip.id}'),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.folder_off_outlined, size: 15),
                      label: Text(context.ui('素材缺失 · 重新定位')),
                      onPressed: () => _choose(() => _relink(clip)),
                    ),
                ],
              ),
            ),
          ),
          if (selected) Icon(Icons.check_circle, size: 16, color: color),
          PopupMenuButton<int>(
            key: Key('editorClipMenu-${clip.id}'),
            tooltip: context.ui('片段操作'),
            icon: Icon(
              Icons.more_horiz,
              size: 18,
              semanticLabel: '${context.ui('片段操作')} $title',
            ),
            itemBuilder: (_) => [
              if (track.kind == TimelineTrackKind.video) ...[
                PopupMenuItem(
                  value: -1,
                  enabled: index > 0,
                  child: Text(context.ui('前移一位')),
                ),
                PopupMenuItem(
                  value: 1,
                  enabled: index + 1 < track.clips.length,
                  child: Text(context.ui('后移一位')),
                ),
              ],
              if (widget.pickSourceFile != null)
                PopupMenuItem(value: 2, child: Text(context.ui('重新定位媒体'))),
              PopupMenuItem(value: 0, child: Text(context.ui('移除片段'))),
            ],
            onSelected: (delta) {
              if (delta == 2) {
                _choose(() => _relink(clip));
              } else if (delta == 0) {
                _controller.removeClip(track.id, clip.id);
              } else {
                _controller.moveClip(track.id, clip.id, delta);
              }
            },
          ),
        ],
      ),
    );
    return Semantics(
      key: selected ? _selectedCard : null,
      selected: selected,
      child: InkWell(
        onTap: () => _controller.selectClip(clip.id),
        borderRadius: BorderRadius.circular(7),
        child: card,
      ),
    );
  }

  Future<void> _choose(Future<void> Function() action) async {
    if (_choosing || _controller.exporting) return;
    final previous = _controller.status;
    setState(() {
      _choosing = true;
      _choiceError = null;
    });
    try {
      await action();
    } on Object catch (error) {
      _choiceError = error is FormatException ? error.message : '$error';
    } finally {
      if (mounted) {
        setState(() => _choosing = false);
        if (_choiceError != null || previous != _controller.status) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final target = _feedback.currentContext;
            if (target == null || !mounted) return;
            Scrollable.ensureVisible(
              target,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            );
          });
        }
      }
    }
  }

  Future<void> _addClip([TimelineTrack? track]) async {
    final project = _controller.project;
    final audio = isAudioOnlyFile(_source?.sourcePath ?? widget.currentMedia);
    final choices = <TimelineTrack>[
      if (track != null)
        track
      else ...[
        for (final t in project.tracks)
          if (!audio || t.kind == TimelineTrackKind.audio) t,
        for (final kind in TimelineTrackKind.values)
          if ((!audio || kind == TimelineTrackKind.audio) &&
              (kind != TimelineTrackKind.video || project.videoTrack == null))
            TimelineTrack(
              id: '',
              kind: kind,
              name: context.ui('新建%1轨', [kind.labelIn(context.strings)]),
            ),
      ],
    ];
    final target =
        track ??
        choices.firstWhere(
          (t) =>
              t.kind ==
              (audio ? TimelineTrackKind.audio : TimelineTrackKind.video),
        );
    await showDialog<void>(
      context: context,
      builder: (_) => _ClipDialog(
        controller: _controller,
        track: target,
        tracks: choices,
        clip:
            _source ??
            (widget.currentMedia != null &&
                    widget.currentDuration > Duration.zero
                ? TimelineClip(
                    id: 'current',
                    sourcePath: widget.currentMedia!,
                    sourceStart: Duration.zero,
                    sourceEnd: widget.currentDuration,
                    frameRate: widget.currentFrameRate,
                    aspectRatio: widget.currentAspectRatio,
                  )
                : null),
        currentMedia: widget.currentMedia,
        currentDuration: widget.currentDuration,
        pickSourceFile: widget.pickSourceFile,
      ),
    );
  }

  Future<void> _export() async {
    final Future<String?> Function(String)? pick = widget.pickExportPath;
    if (pick == null) return;
    final String? target = await pick('成片.mp4');
    if (target == null || target.isEmpty || !mounted) return;
    final List<String> size = _resolution.split('x');
    await _controller.export(
      outputPath: target,
      currentMedia: widget.currentMedia,
      mode: _mode,
      burnSubtitles: _subtitlePath,
      width: int.tryParse(size.first) ?? 1280,
      height: int.tryParse(size.last) ?? 720,
      watermark: widget.watermark,
      watermarkFontFile: widget.watermarkFontFile,
    );
    if (mounted && _controller.lastOutputPath == null) await _checkSources();
  }

  /// 导出 FCPXML：给 Final Cut / Premiere 接着剪，不重编码、不复制媒体。
  Future<void> _exportFcpXml() async {
    final Future<String?> Function(String)? pick = widget.pickExportPath;
    if (pick == null) return;
    final String? target = await pick('时间线.fcpxml');
    if (target == null || target.isEmpty || !mounted) return;
    await _controller.exportFcpXmlTo(target, currentMedia: widget.currentMedia);
  }

  Future<void> _saveProject({bool saveAs = true}) async {
    await _controller.runProjectAction(
      () => saveTimeline(
        context,
        _controller,
        pickPath: widget.pickExportPath,
        currentMedia: widget.currentMedia,
        saveAs: saveAs,
      ),
    );
  }

  Future<void> _clearProject() async {
    final title = context.ui('清空当前剪辑工程？');
    if (!_controller.modified && !await confirmTimelineChange(context, title)) {
      return;
    }
    if (!mounted) return;
    await protectTimeline(
      context,
      _controller,
      title: context.ui('清空前保存剪辑工程？'),
      pickPath: widget.pickExportPath,
      currentMedia: widget.currentMedia,
      proceed: () async {
        _controller.reset();
        await _controller.pendingRecovery;
        return true;
      },
    );
  }

  Future<void> _openProject() async {
    final Future<String?> Function()? pick = widget.pickProjectFile;
    if (pick == null) return;
    final String? path = await pick();
    if (path == null || path.isEmpty || !mounted) return;
    await protectTimeline(
      context,
      _controller,
      title: context.ui('打开其他工程前保存当前剪辑？'),
      pickPath: widget.pickExportPath,
      currentMedia: widget.currentMedia,
      proceed: () async => await _controller.loadFrom(path) == null,
    );
  }

  Future<void> _pickSubtitle() async {
    final Future<String?> Function()? pick = widget.pickSubtitleFile;
    if (pick == null) return;
    final String? path = await pick();
    if (path == null || path.isEmpty || !mounted) return;
    _controller.setSubtitle(path);
  }
}

String _editRange(Duration start, Duration end) =>
    '${formatEditTimecode(start)} – ${formatEditTimecode(end)}';

String _sourceRange(
  BuildContext context,
  Duration start,
  Duration end,
  double? rate,
) {
  final range = _editRange(start, end);
  if (rate == null || rate <= 0 || !rate.isFinite) return range;
  final count = FrameStepper(frameRate: rate).frameCount(end - start);
  return '$range  ·  ${context.ui('%1 帧', [count])}';
}

/// 加片段的对话框。
class _ClipDialog extends StatefulWidget {
  const _ClipDialog({
    required this.controller,
    required this.track,
    required this.tracks,
    required this.clip,
    required this.currentMedia,
    required this.currentDuration,
    this.pickSourceFile,
  });

  final TimelineEditorController controller;
  final TimelineTrack track;
  final List<TimelineTrack> tracks;
  final TimelineClip? clip;
  final String? currentMedia;
  final Duration currentDuration;
  final Future<String?> Function()? pickSourceFile;

  @override
  State<_ClipDialog> createState() => _ClipDialogState();
}

class _ClipDialogState extends State<_ClipDialog> {
  late TimelineTrack _track = widget.track;
  late final _source = TextEditingController(
    text: widget.clip?.sourcePath ?? widget.currentMedia,
  );
  bool _editPath = false;
  late bool _precision = widget.clip == null || widget.clip?.id == 'current';
  late final _start = TextEditingController(
    text: _time(widget.clip?.sourceStart ?? Duration.zero),
  );
  late final _end = TextEditingController(
    text: _time(
      widget.clip?.sourceEnd ??
          (widget.currentDuration > Duration.zero
              ? widget.currentDuration
              : const Duration(seconds: 10)),
    ),
  );
  late final _position = TextEditingController(text: _time(_track.end));
  late final _label = TextEditingController(text: widget.clip?.label);
  final _timeFields = GlobalKey();
  final _validation = GlobalKey();
  String? _error;

  void _reveal(GlobalKey key) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  bool get _isVideo => _track.kind == TimelineTrackKind.video;
  String _time(Duration value) => (value.inMicroseconds / 1e6)
      .toStringAsFixed(6)
      .replaceFirst(RegExp(r'\.?0+$'), '');

  @override
  void dispose() {
    _source.dispose();
    _start.dispose();
    _end.dispose();
    _position.dispose();
    _label.dispose();
    super.dispose();
  }

  // 未编辑的端点沿用原始微秒值，显示用的毫秒时间码永不参与反算。
  Duration? _read(TextEditingController field, Duration? original) =>
      original != null && field.text == _time(original)
      ? original
      : _seconds(field.text);

  Duration? get _from => _read(_start, widget.clip?.sourceStart);
  Duration? get _to => _read(_end, widget.clip?.sourceEnd);
  Duration? get _at => _isVideo ? _track.end : _read(_position, _track.end);

  void _submit() {
    final start = _from;
    final end = _to;
    final position = _at;
    final path = _source.text.trim();
    if (start == null || end == null || position == null) {
      setState(() {
        _precision = true;
        _error = context.ui('请输入有效的非负秒数');
      });
      return;
    }
    if (end <= start) {
      setState(() {
        _precision = true;
        _error = context.ui('出点必须晚于入点');
      });
      return;
    }
    if (path == widget.currentMedia &&
        widget.currentDuration > Duration.zero &&
        end > widget.currentDuration) {
      setState(() => _error = context.ui('片段超出当前影片时长'));
      return;
    }
    if (_track.kind != TimelineTrackKind.audio && isAudioOnlyFile(path)) {
      setState(() => _error = context.ui('请选择带画面的素材，或加入音频轨'));
      return;
    }
    final same = path == widget.clip?.sourcePath;
    final error = widget.controller.addClip(
      trackId: _track.id,
      newTrack: _track.id.isEmpty ? _track.kind : null,
      sourcePath: path,
      sourceStart: start,
      sourceEnd: end,
      position: position,
      frameRate: same ? widget.clip?.frameRate : null,
      aspectRatio: same ? widget.clip?.aspectRatio : null,
      label: _label.text.trim().isEmpty ? null : _label.text.trim(),
    );
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _error = error);
  }

  Duration? _seconds(String text) {
    // 中文输入法可能把小数键提交为句号。只在读秒数时转换，保留编辑中的光标。
    final decimal = text.trim().replaceAll('。', '.').replaceAll('．', '.');
    final value = double.tryParse(decimal);
    if (value == null || !value.isFinite || value < 0 || value > 9e12) {
      return null;
    }
    return Duration(microseconds: (value * 1000000).round());
  }

  void _refreshSummary(String _) => setState(() => _error = null);

  Widget _summary({required bool compact}) {
    final start = _from, end = _to, at = _at;
    final rate = _source.text.trim() == widget.clip?.sourcePath
        ? widget.clip?.frameRate
        : null;
    final valid = start != null && end != null && end > start;
    final grid = rate == null || rate <= 0
        ? null
        : FrameStepper(frameRate: rate);
    final theme = Theme.of(context);
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    Widget row(String id, String label, String value) => Row(
      children: [
        SizedBox(
          width: 76,
          child: Text(label, style: theme.textTheme.bodySmall),
        ),
        Expanded(
          child: Text(value, key: Key(id), style: valueStyle),
        ),
      ],
    );
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 6 : 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Column(
        children: [
          row(
            'clipSourceRange',
            context.ui('来源片段'),
            valid ? _sourceRange(context, start, end, rate) : '—',
          ),
          const SizedBox(height: 6),
          row(
            'clipTimelineRange',
            context.ui('成片位置'),
            valid && at != null ? _editRange(at, at + (end - start)) : '—',
          ),
          const SizedBox(height: 6),
          row(
            'clipDuration',
            context.ui('时长'),
            valid ? formatEditTimecode(end - start) : '—',
          ),
          if (valid && grid != null) ...[
            const SizedBox(height: 6),
            row(
              'clipFirstFrame',
              context.ui('首帧编号'),
              '${grid.frameIndex(start)}  ·  ${grid.effectiveFrameRate.toStringAsFixed(2)} fps',
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _buildDialog(
      context,
      compact:
          defaultTargetPlatform == TargetPlatform.macOS && box.maxHeight < 500,
      narrow: box.maxWidth < 400,
    ),
  );

  Widget _buildDialog(
    BuildContext context, {
    required bool compact,
    required bool narrow,
  }) {
    final project = widget.controller.project;
    final precision = TextButton.icon(
      key: const Key('clipPrecision'),
      onPressed: () {
        setState(() => _precision = !_precision);
        if (_precision && compact) _reveal(_timeFields);
      },
      icon: Icon(_precision ? Icons.expand_less : Icons.expand_more, size: 18),
      label: Text(context.ui('精确秒数')),
    );
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      scrollable: true,
      insetPadding: EdgeInsets.symmetric(
        horizontal: 18,
        vertical: compact ? 8 : 20,
      ),
      titlePadding: compact ? const EdgeInsets.fromLTRB(18, 12, 18, 0) : null,
      contentPadding: compact ? const EdgeInsets.fromLTRB(18, 12, 18, 8) : null,
      actionsPadding: compact ? const EdgeInsets.fromLTRB(14, 4, 14, 8) : null,
      title: Text(
        widget.tracks.length > 1
            ? context.ui('加入剪辑')
            : context.ui('往「%1」加片段', [
                project.titleOf(_track, context.strings),
              ]),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (widget.tracks.length > 1) ...[
              DropdownButtonFormField<TimelineTrack>(
                key: const Key('clipTrack'),
                initialValue: _track,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.ui('目标轨道'),
                  isDense: compact ? true : null,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final t in widget.tracks)
                    DropdownMenuItem(
                      value: t,
                      child: Text(
                        project.titleOf(t, context.strings),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _track = value;
                    _position.text = _time(value.end);
                    _error = null;
                  });
                },
              ),
              SizedBox(height: compact ? 8 : 12),
            ],
            Row(
              children: <Widget>[
                Expanded(
                  child:
                      !_editPath &&
                          widget.clip != null &&
                          _source.text.isNotEmpty
                      ? Tooltip(
                          message: _source.text,
                          child: OutlinedButton.icon(
                            key: const Key('clipSourceName'),
                            icon: const Icon(
                              Icons.insert_drive_file_outlined,
                              size: 16,
                            ),
                            style: OutlinedButton.styleFrom(
                              alignment: Alignment.centerLeft,
                              minimumSize: const Size(0, 44),
                            ),
                            onPressed: () => setState(() {
                              _editPath = true;
                              _source.selection = TextSelection.collapsed(
                                offset: _source.text.length,
                              );
                            }),
                            label: Text(
                              p.basename(_source.text),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                      : TextField(
                          key: const Key('clipSource'),
                          controller: _source,
                          onChanged: _refreshSummary,
                          autofocus: _editPath,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: context.ui('源媒体路径'),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                ),
                if (widget.pickSourceFile != null) ...<Widget>[
                  const SizedBox(width: 8),
                  IconButton(
                    key: const Key('clipPickSource'),
                    icon: Icon(
                      Icons.folder_open_outlined,
                      size: 20,
                      semanticLabel: context.ui('选择文件'),
                    ),
                    tooltip: context.ui('选择文件'),
                    onPressed: () async {
                      final String? path = await widget.pickSourceFile!.call();
                      if (path != null && mounted) {
                        setState(() {
                          if (_label.text == widget.clip?.label &&
                              path != _source.text) {
                            _label.text = p.basenameWithoutExtension(path);
                          }
                          _source.text = path;
                          _editPath = false;
                          _precision = path != widget.clip?.sourcePath;
                          _error = null;
                        });
                      }
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            _summary(compact: compact),
            if (_track.kind == TimelineTrackKind.audio) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  context.ui('配音轨会替换原声，未覆盖的部分保持静音。'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
            if (!compact || narrow)
              Align(alignment: Alignment.centerLeft, child: precision),
            SizedBox(height: compact ? 10 : 6),
            if (_precision) ...[
              Row(
                key: _timeFields,
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('clipStart'),
                      controller: _start,
                      onChanged: _refreshSummary,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.ui('入点（秒）'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('clipEnd'),
                      controller: _end,
                      onChanged: _refreshSummary,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.ui('出点（秒）'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              if (!_isVideo) ...<Widget>[
                const SizedBox(height: 8),
                TextField(
                  key: const Key('clipPosition'),
                  controller: _position,
                  onChanged: _refreshSummary,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: context.ui('在时间线上的起点（秒）'),
                    helperText: context.ui('从成片开头计算'),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 8),
            ],
            // 光标会把秒数输入框滚回可见区，错误提示紧跟输入框，避免被备注挤出小窗。
            if (_error != null)
              Padding(
                key: _validation,
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  key: const Key('clipError'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            TextField(
              key: const Key('clipLabel'),
              controller: _label,
              decoration: InputDecoration(
                labelText: context.ui('备注（可选）'),
                isDense: compact ? true : null,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        if (compact && !narrow) precision,
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.ui('取消')),
        ),
        FilledButton(
          key: const Key('clipSubmit'),
          onPressed: () {
            _submit();
            if (compact && _error != null) _reveal(_validation);
          },
          child: Text(context.ui('加入轨道')),
        ),
      ],
    );
  }
}
