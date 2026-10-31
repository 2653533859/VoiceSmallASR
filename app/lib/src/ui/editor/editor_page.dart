/// 剪辑页：多轨时间线 + 导出成片。
///
/// 不提供拖拽——那需要一整套手势与吸附逻辑，收益远小于代价。
/// 这里的操作是"选轨道 → 填入出点 → 加片段"，顺序和位置都能改，
/// 最后一键导出。对位 Vimpo 的"标记片段 → 生成成片"链路，只是把它摊成多轨。
library;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'package:vsasr_app/src/editor/timeline_editor_controller.dart';
import 'package:vsasr_app/src/editor/timeline_exporter.dart';
import 'package:vsasr_app/src/editor/timeline_project.dart';
import 'package:vsasr_app/src/settings/ui_language.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/video/watermark.dart';

class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.controller,
    this.pickSourceFile,
    this.pickSubtitleFile,
    this.pickProjectFile,
    this.pickExportPath,
    this.watermark = const WatermarkSettings(),
    this.watermarkFontFile = '',
  });

  final TimelineEditorController controller;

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
  TimelineExportMode _mode = TimelineExportMode.accurate;
  String _resolution = '1280x720';
  String? _subtitlePath;

  static const List<String> _resolutions = <String>[
    '640x360',
    '1280x720',
    '1920x1080',
  ];

  TimelineEditorController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EditorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      _controller.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppStrings strings = context.strings;
    // 控制器自己拿不到 BuildContext，语言由页面每次 build 同步过去。
    _controller.strings = strings;
    final TimelineProject project = _controller.project;
    final List<String> problems = _controller.problems;
    // 整页可滚动：轨道数量本来就少（几条），用 shrinkWrap 换掉
    // "Expanded + ListView" 是有意的——那样在窗口变矮时会直接溢出报错。
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 用 Wrap 而不是 Row + Spacer：窗口变窄时按钮会换行，而不是把布局撑爆。
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(context.ui('剪辑'), style: theme.textTheme.headlineSmall),
              Text(
                context.ui('总时长 %1', <Object>[_clock(project.totalDuration)]),
                key: const Key('editorTotalDuration'),
                style: theme.textTheme.bodySmall,
              ),
              OutlinedButton.icon(
                key: const Key('editorOpenProject'),
                onPressed: widget.pickProjectFile == null ? null : _openProject,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: Text(context.ui('打开工程')),
              ),
              OutlinedButton.icon(
                key: const Key('editorSaveProject'),
                onPressed: _controller.project.isEmpty ? null : _saveProject,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: Text(context.ui('保存工程')),
              ),
              TextButton(
                key: const Key('editorReset'),
                onPressed: _controller.project.isEmpty
                    ? null
                    : () => _controller.reset(),
                child: Text(context.ui('清空')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              OutlinedButton.icon(
                key: const Key('editorAddVideoTrack'),
                onPressed: () => _controller.addTrack(TimelineTrackKind.video),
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
                onPressed: () => _controller.addTrack(TimelineTrackKind.audio),
                icon: const Icon(Icons.audiotrack_outlined, size: 18),
                label: Text(context.ui('加配音轨')),
              ),
            ],
          ),
          const SizedBox(height: 16),
          project.tracks.isEmpty
              ? Center(
                  child: Text(
                    context.ui('先加一条轨道，再往里放片段'),
                    key: const Key('editorEmptyHint'),
                    style: theme.textTheme.bodyMedium,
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
          const Divider(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              SizedBox(
                width: 220,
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
                    for (final String value in _resolutions)
                      DropdownMenuItem<String>(
                        value: value,
                        child: Text(value),
                      ),
                  ],
                  onChanged: (String? value) {
                    if (value != null) setState(() => _resolution = value);
                  },
                ),
              ),
              SizedBox(
                width: 260,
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
                    if (value != null) setState(() => _mode = value);
                  },
                ),
              ),
              OutlinedButton.icon(
                key: const Key('editorPickSubtitle'),
                onPressed: widget.pickSubtitleFile == null
                    ? null
                    : _pickSubtitle,
                icon: const Icon(Icons.subtitles_outlined, size: 18),
                label: Text(
                  _subtitlePath == null
                      ? context.ui('烧字幕（可选）')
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
                        icon: const Icon(Icons.close, size: 16),
                        tooltip: context.ui('不烧字幕'),
                        onPressed: () => setState(() => _subtitlePath = null),
                      ),
                    ],
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('editorExportFcpXml'),
                onPressed: widget.pickExportPath == null ? null : _exportFcpXml,
                icon: const Icon(Icons.file_present_outlined, size: 18),
                label: Text(context.ui('导出 FCPXML')),
              ),
              FilledButton.icon(
                key: const Key('editorExport'),
                onPressed: _controller.canExport ? _export : null,
                icon: _controller.exporting
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.movie_creation_outlined, size: 18),
                label: Text(
                  _controller.exporting
                      ? context.ui('导出中…')
                      : context.ui('导出成片'),
                ),
              ),
            ],
          ),
          if (problems.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              problems.join(strings.listSeparator),
              key: const Key('editorProblems'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          if (_controller.status != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _controller.status!,
              key: const Key('editorStatus'),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTrack(ThemeData theme, TimelineTrack track, AppStrings strings) {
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
                  _controller.project.titleOf(track, strings),
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                track.kind.labelIn(strings),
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
                icon: const Icon(Icons.delete_outline, size: 18),
                tooltip: context.ui('删除轨道'),
                onPressed: () => _controller.removeTrack(track.id),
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
    return Chip(
      key: Key('editorClip-${clip.id}'),
      avatar: Icon(
        track.kind == TimelineTrackKind.audio
            ? Icons.audiotrack_outlined
            : Icons.movie_outlined,
        size: 16,
      ),
      label: Text(
        '${clip.label?.trim().isNotEmpty ?? false ? clip.label!.trim() : p.basename(clip.sourcePath)}'
        ' ${_clock(clip.sourceStart)}→${_clock(clip.sourceEnd)}'
        ' @${_clock(clip.position)}',
        key: Key('editorClipLabel-${clip.id}'),
      ),
      onDeleted: () => _controller.removeClip(track.id, clip.id),
      deleteIcon: const Icon(Icons.close, size: 16),
    );
  }

  Future<void> _addClip(TimelineTrack track) async {
    final String? error = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _ClipDialog(
        track: track,
        trackTitle: _controller.project.titleOf(track, context.strings),
        pickSourceFile: widget.pickSourceFile,
        onSubmit:
            ({
              required String sourcePath,
              required Duration sourceStart,
              required Duration sourceEnd,
              required Duration position,
              String? label,
            }) {
              return _controller.addClip(
                trackId: track.id,
                sourcePath: sourcePath,
                sourceStart: sourceStart,
                sourceEnd: sourceEnd,
                position: position,
                label: label,
              );
            },
      ),
    );
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _export() async {
    final Future<String?> Function(String)? pick = widget.pickExportPath;
    if (pick == null) return;
    final String? target = await pick('成片.mp4');
    if (target == null || target.isEmpty || !mounted) return;
    final List<String> size = _resolution.split('x');
    await _controller.export(
      outputPath: target,
      mode: _mode,
      burnSubtitles: _subtitlePath,
      width: int.tryParse(size.first) ?? 1280,
      height: int.tryParse(size.last) ?? 720,
      watermark: widget.watermark,
      watermarkFontFile: widget.watermarkFontFile,
    );
  }

  /// 导出 FCPXML：给 Final Cut / Premiere 接着剪，不重编码、不复制媒体。
  Future<void> _exportFcpXml() async {
    final Future<String?> Function(String)? pick = widget.pickExportPath;
    if (pick == null) return;
    final String? target = await pick('时间线.fcpxml');
    if (target == null || target.isEmpty || !mounted) return;
    await _controller.exportFcpXmlTo(target);
  }

  Future<void> _saveProject() async {
    final Future<String?> Function(String)? pick = widget.pickExportPath;
    if (pick == null) return;
    final String? target = await pick(
      '工程.${TimelineEditorController.fileExtension}',
    );
    if (target == null || target.isEmpty) return;
    await _controller.saveTo(target);
  }

  Future<void> _openProject() async {
    final Future<String?> Function()? pick = widget.pickProjectFile;
    if (pick == null) return;
    final String? path = await pick();
    if (path == null || path.isEmpty) return;
    final String? error = await _controller.loadFrom(path);
    if (error != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  Future<void> _pickSubtitle() async {
    final Future<String?> Function()? pick = widget.pickSubtitleFile;
    if (pick == null) return;
    final String? path = await pick();
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _subtitlePath = path);
  }
}

/// 加片段的对话框。
class _ClipDialog extends StatefulWidget {
  const _ClipDialog({
    required this.track,
    required this.trackTitle,
    this.pickSourceFile,
    required this.onSubmit,
  });

  final TimelineTrack track;

  /// 轨道标题。由页面按当前语言算好传进来，对话框自己不碰工程结构。
  final String trackTitle;
  final Future<String?> Function()? pickSourceFile;

  /// 提交，返回错误文案或 null。
  final String? Function({
    required String sourcePath,
    required Duration sourceStart,
    required Duration sourceEnd,
    required Duration position,
    String? label,
  })
  onSubmit;

  @override
  State<_ClipDialog> createState() => _ClipDialogState();
}

class _ClipDialogState extends State<_ClipDialog> {
  late final TextEditingController _source = TextEditingController();
  late final TextEditingController _start = TextEditingController(text: '0');
  late final TextEditingController _end = TextEditingController(text: '10');
  late final TextEditingController _position = TextEditingController(text: '0');
  late final TextEditingController _label = TextEditingController();
  String? _error;

  bool get _isVideo => widget.track.kind == TimelineTrackKind.video;

  @override
  void dispose() {
    _source.dispose();
    _start.dispose();
    _end.dispose();
    _position.dispose();
    _label.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error = widget.onSubmit(
      sourcePath: _source.text,
      sourceStart: _seconds(_start.text),
      sourceEnd: _seconds(_end.text),
      position: _isVideo ? Duration.zero : _seconds(_position.text),
      label: _label.text.trim().isEmpty ? null : _label.text.trim(),
    );
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _error = error);
  }

  Duration _seconds(String text) {
    final double? value = double.tryParse(text.trim());
    return Duration(milliseconds: ((value ?? 0) * 1000).round());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.ui('往「%1」加片段', <Object>[widget.trackTitle])),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('clipSource'),
                    controller: _source,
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
                    icon: const Icon(Icons.folder_open_outlined, size: 20),
                    tooltip: context.ui('选择文件'),
                    onPressed: () async {
                      final String? path = await widget.pickSourceFile!.call();
                      if (path != null && mounted) {
                        setState(() => _source.text = path);
                      }
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('clipStart'),
                    controller: _start,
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
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: context.ui('出点（秒）'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('clipLabel'),
              controller: _label,
              decoration: InputDecoration(
                labelText: context.ui('备注（可选）'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (!_isVideo) ...<Widget>[
              const SizedBox(height: 8),
              TextField(
                key: const Key('clipPosition'),
                controller: _position,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: context.ui('在时间线上的起点（秒）'),
                  helperText: context.ui('主视频轨是首尾相接的，不需要填位置'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                key: const Key('clipError'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.ui('取消')),
        ),
        FilledButton(
          key: const Key('clipSubmit'),
          onPressed: _submit,
          child: Text(context.ui('加入轨道')),
        ),
      ],
    );
  }
}

String _clock(Duration value) {
  final int total = value.inSeconds < 0 ? 0 : value.inSeconds;
  final int minutes = total ~/ 60;
  final int seconds = total % 60;
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}
