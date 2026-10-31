/// 字幕校对页面：编辑文本/时间、合并/拆分，并可联动播放器定位。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/settings/ui_strings.dart';
import 'package:vsasr_app/src/subtitles/subtitle_editor_controller.dart';
import 'package:vsasr_app/src/video/video_playback_controller.dart';

typedef SaveSubtitleResult = void Function(TranscriptionResult result);

class SubtitleEditorPage extends StatefulWidget {
  const SubtitleEditorPage({
    super.key,
    required this.initialResult,
    required this.onSave,
    this.player,
  });

  final TranscriptionResult initialResult;
  final SaveSubtitleResult onSave;
  final VideoPlaybackController? player;

  @override
  State<SubtitleEditorPage> createState() => _SubtitleEditorPageState();
}

class _SubtitleEditorPageState extends State<SubtitleEditorPage> {
  late final SubtitleEditorController _editor;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _editor = SubtitleEditorController(initial: widget.initialResult);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 控制器自己拿不到 BuildContext，语言在这里同步过去。
    _editor.strings = context.strings;
  }

  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  void _runEdit(void Function() action) {
    try {
      action();
      setState(() => _errorText = null);
    } on SubtitleEditException catch (error) {
      setState(() => _errorText = error.message);
    } on Object catch (error) {
      setState(() => _errorText = '$error');
    }
  }

  void _save() {
    try {
      widget.onSave(_editor.result);
      Navigator.of(context).pop();
    } on Object catch (error) {
      setState(() => _errorText = '$error');
    }
  }

  Future<void> _split(int index) async {
    final Segment segment = _editor.result.segments[index];
    final TextEditingController offset = TextEditingController(
      text: (segment.text.trim().length ~/ 2)
          .clamp(1, segment.text.trim().length - 1)
          .toString(),
    );
    final TextEditingController time = TextEditingController(
      text: ((segment.start + segment.end) / 2).toStringAsFixed(3),
    );
    final _SplitRequest? request = await showDialog<_SplitRequest>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(context.ui('拆分第 %1 条字幕', <Object>[index + 1])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('subtitleSplitOffset'),
              controller: offset,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: context.ui('左侧字数')),
            ),
            TextField(
              key: const Key('subtitleSplitTime'),
              controller: time,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(labelText: context.ui('分割时间（秒）')),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.ui('取消')),
          ),
          FilledButton(
            key: const Key('subtitleSplitConfirm'),
            onPressed: () {
              final int? parsedOffset = int.tryParse(offset.text.trim());
              final double? parsedTime = double.tryParse(time.text.trim());
              if (parsedOffset == null || parsedTime == null) return;
              Navigator.pop(context, _SplitRequest(parsedOffset, parsedTime));
            },
            child: Text(context.ui('拆分')),
          ),
        ],
      ),
    );
    offset.dispose();
    time.dispose();
    if (!mounted || request == null) return;
    _runEdit(
      () => _editor.splitSegment(
        index,
        characterOffset: request.offset,
        splitTime: request.time,
      ),
    );
  }

  Future<void> _shiftTime() async {
    String input = '0.000';
    final double? seconds = await showDialog<double>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(context.ui('批量偏移字幕时间')),
        content: TextFormField(
          key: const Key('subtitleOffsetSeconds'),
          initialValue: '0.000',
          onChanged: (String value) => input = value,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(labelText: context.ui('偏移秒数（正数后移，负数前移）')),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.ui('取消')),
          ),
          FilledButton(
            key: const Key('subtitleOffsetConfirm'),
            onPressed: () {
              final double? value = double.tryParse(input.trim());
              if (value == null) return;
              Navigator.pop(context, value);
            },
            child: Text(context.ui('应用偏移')),
          ),
        ],
      ),
    );
    if (!mounted || seconds == null) return;
    _runEdit(() => _editor.shiftTimeOffset(seconds));
  }

  Future<void> _alignToAnchor() async {
    final List<Segment> segments = _editor.result.segments;
    if (segments.isEmpty) return;
    final _AnchorRequest? request = await showDialog<_AnchorRequest>(
      context: context,
      builder: (BuildContext context) => _AnchorDialog(segments: segments),
    );
    if (!mounted || request == null) return;
    final Duration? duration = widget.player?.duration;
    _runEdit(
      () => _editor.alignToAnchor(
        request.index,
        request.time,
        mediaDuration: duration == null || duration <= Duration.zero
            ? null
            : duration.inMicroseconds / Duration.microsecondsPerSecond,
      ),
    );
  }

  Future<void> _replaceText() async {
    String query = '';
    String replacement = '';
    bool caseSensitive = true;
    final _ReplaceRequest? request = await showDialog<_ReplaceRequest>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder:
            (
              BuildContext context,
              void Function(void Function()) setDialogState,
            ) {
              return AlertDialog(
                title: Text(context.ui('搜索替换字幕文本')),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    TextFormField(
                      key: const Key('subtitleReplaceQuery'),
                      onChanged: (String value) =>
                          setDialogState(() => query = value),
                      decoration: InputDecoration(
                        labelText: context.ui('搜索内容'),
                      ),
                    ),
                    TextFormField(
                      key: const Key('subtitleReplaceWith'),
                      onChanged: (String value) =>
                          setDialogState(() => replacement = value),
                      decoration: InputDecoration(
                        labelText: context.ui('替换为（可为空）'),
                      ),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: caseSensitive,
                      onChanged: (bool? value) =>
                          setDialogState(() => caseSensitive = value ?? true),
                      title: Text(context.ui('区分大小写')),
                    ),
                  ],
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.ui('取消')),
                  ),
                  FilledButton(
                    key: const Key('subtitleReplaceConfirm'),
                    onPressed: query.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            _ReplaceRequest(
                              query: query,
                              replacement: replacement,
                              caseSensitive: caseSensitive,
                            ),
                          ),
                    child: Text(context.ui('替换全部')),
                  ),
                ],
              );
            },
      ),
    );
    if (!mounted || request == null) return;
    _runEdit(
      () => _editor.replaceText(
        query: request.query,
        replacement: request.replacement,
        caseSensitive: request.caseSensitive,
      ),
    );
  }

  Future<void> _checkReadingSpeed() async {
    String input = kDefaultMaxCharactersPerSecond.toStringAsFixed(1);
    final double? threshold = await showDialog<double>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(context.ui('检查阅读速度')),
        content: TextFormField(
          key: const Key('subtitleMaxCharactersPerSecond'),
          initialValue: input,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (String value) => input = value,
          decoration: InputDecoration(labelText: context.ui('最大阅读速度（字符/秒）')),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.ui('取消')),
          ),
          FilledButton(
            key: const Key('subtitleReadingSpeedConfirm'),
            onPressed: () {
              final double? value = double.tryParse(input.trim());
              if (value == null) return;
              Navigator.pop(context, value);
            },
            child: Text(context.ui('开始检查')),
          ),
        ],
      ),
    );
    if (!mounted || threshold == null) return;

    try {
      final List<SubtitleReadingSpeedIssue> issues = _editor.checkReadingSpeed(
        maxCharactersPerSecond: threshold,
      );
      setState(() => _errorText = null);
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: Text(
            issues.isEmpty
                ? context.ui('阅读速度检查完成')
                : context.ui('发现 %1 条字幕阅读过快', <Object>[issues.length]),
          ),
          content: issues.isEmpty
              ? Text(context.ui('没有超过设定阈值的字幕。'))
              : SizedBox(
                  width: double.maxFinite,
                  height: 300,
                  child: ListView.builder(
                    itemCount: issues.length,
                    itemBuilder: (BuildContext context, int index) {
                      final SubtitleReadingSpeedIssue issue = issues[index];
                      return ListTile(
                        dense: true,
                        title: Text(
                          context.ui('第 %1 条：%2 字/秒', <Object>[
                            issue.index + 1,
                            issue.charactersPerSecond.toStringAsFixed(1),
                          ]),
                        ),
                        subtitle: Text(
                          context.ui('%1 字 / %2 秒', <Object>[
                            issue.characters,
                            issue.duration.toStringAsFixed(2),
                          ]),
                        ),
                      );
                    },
                  ),
                ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.ui('关闭')),
            ),
          ],
        ),
      );
    } on SubtitleEditException catch (error) {
      if (mounted) setState(() => _errorText = error.message);
    }
  }

  void _seek(double seconds) {
    final VideoPlaybackController? player = widget.player;
    if (player == null) return;
    unawaited(
      player.seek(
        Duration(
          microseconds: (seconds * Duration.microsecondsPerSecond).round(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.ui('字幕校对'))),
      body: ListenableBuilder(
        listenable: _editor,
        builder: (BuildContext context, Widget? _) {
          final List<Segment> segments = _editor.result.segments;
          return Column(
            children: <Widget>[
              _EditorToolbar(
                editor: _editor,
                errorText: _errorText,
                onUndo: _editor.undo,
                onRedo: _editor.redo,
                onOffset: () => unawaited(_shiftTime()),
                onAlign: () => unawaited(_alignToAnchor()),
                onReplace: () => unawaited(_replaceText()),
                onReadingSpeed: () => unawaited(_checkReadingSpeed()),
                onSave: _save,
              ),
              Expanded(
                child: segments.isEmpty
                    ? Center(child: Text(context.ui('没有可校对的字幕')))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                        itemCount: segments.length,
                        itemBuilder: (BuildContext context, int index) {
                          final Segment segment = segments[index];
                          return _EditableSegmentTile(
                            key: ValueKey<String>('subtitleRow_$index'),
                            segment: segment,
                            canMerge: index + 1 < segments.length,
                            canSplit: segment.text.trim().length >= 2,
                            onSeek: widget.player == null
                                ? null
                                : () => _seek(segment.start),
                            onApply:
                                (
                                  String text,
                                  double start,
                                  double end,
                                  String speaker,
                                ) => _runEdit(
                                  () => _editor.updateSegment(
                                    index,
                                    text: text,
                                    start: start,
                                    end: end,
                                    speaker: speaker,
                                  ),
                                ),
                            onMerge: () =>
                                _runEdit(() => _editor.mergeSegments(index)),
                            onSplit: () => _split(index),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EditorToolbar extends StatelessWidget {
  const _EditorToolbar({
    required this.editor,
    required this.errorText,
    required this.onUndo,
    required this.onRedo,
    required this.onOffset,
    required this.onAlign,
    required this.onReplace,
    required this.onReadingSpeed,
    required this.onSave,
  });

  final SubtitleEditorController editor;
  final String? errorText;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onOffset;
  final VoidCallback onAlign;
  final VoidCallback onReplace;
  final VoidCallback onReadingSpeed;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Row(
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    IconButton(
                      key: const Key('subtitleUndo'),
                      tooltip: context.ui('撤销'),
                      onPressed: editor.canUndo ? onUndo : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      key: const Key('subtitleRedo'),
                      tooltip: context.ui('重做'),
                      onPressed: editor.canRedo ? onRedo : null,
                      icon: const Icon(Icons.redo),
                    ),
                    IconButton(
                      key: const Key('subtitleOffset'),
                      tooltip: context.ui('批量偏移时间'),
                      onPressed: onOffset,
                      icon: const Icon(Icons.schedule),
                    ),
                    IconButton(
                      key: const Key('subtitleAnchorAlign'),
                      tooltip: context.ui('按锚点校时'),
                      onPressed: onAlign,
                      icon: const Icon(Icons.vertical_align_center),
                    ),
                    IconButton(
                      key: const Key('subtitleReplace'),
                      tooltip: context.ui('搜索替换'),
                      onPressed: onReplace,
                      icon: const Icon(Icons.find_replace),
                    ),
                    IconButton(
                      key: const Key('subtitleReadingSpeed'),
                      tooltip: context.ui('检查阅读速度'),
                      onPressed: onReadingSpeed,
                      icon: const Icon(Icons.speed),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: errorText == null
                  ? Text(
                      context.ui('%1 条字幕', <Object>[editor.result.length]),
                      textAlign: TextAlign.center,
                    )
                  : Text(
                      errorText!,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
            ),
            FilledButton.icon(
              key: const Key('subtitleSave'),
              onPressed: onSave,
              icon: const Icon(Icons.check),
              label: Text(context.ui('完成')),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditableSegmentTile extends StatefulWidget {
  const _EditableSegmentTile({
    super.key,
    required this.segment,
    required this.canMerge,
    required this.canSplit,
    required this.onApply,
    required this.onMerge,
    required this.onSplit,
    this.onSeek,
  });

  final Segment segment;
  final bool canMerge;
  final bool canSplit;
  final VoidCallback? onSeek;
  final void Function(String text, double start, double end, String speaker)
  onApply;
  final VoidCallback onMerge;
  final VoidCallback onSplit;

  @override
  State<_EditableSegmentTile> createState() => _EditableSegmentTileState();
}

class _EditableSegmentTileState extends State<_EditableSegmentTile> {
  late final TextEditingController _text;
  late final TextEditingController _start;
  late final TextEditingController _end;
  late final TextEditingController _speaker;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.segment.text);
    _start = TextEditingController(
      text: widget.segment.start.toStringAsFixed(3),
    );
    _end = TextEditingController(text: widget.segment.end.toStringAsFixed(3));
    _speaker = TextEditingController(text: widget.segment.speaker ?? '');
  }

  @override
  void didUpdateWidget(covariant _EditableSegmentTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_text.text != widget.segment.text) _text.text = widget.segment.text;
    final String start = widget.segment.start.toStringAsFixed(3);
    final String end = widget.segment.end.toStringAsFixed(3);
    if (_start.text != start) _start.text = start;
    if (_end.text != end) _end.text = end;
    final String speaker = widget.segment.speaker ?? '';
    if (_speaker.text != speaker) _speaker.text = speaker;
  }

  @override
  void dispose() {
    _text.dispose();
    _start.dispose();
    _end.dispose();
    _speaker.dispose();
    super.dispose();
  }

  void _apply() {
    final double? start = double.tryParse(_start.text.trim());
    final double? end = double.tryParse(_end.text.trim());
    if (start == null || end == null) return;
    widget.onApply(_text.text, start, end, _speaker.text);
  }

  @override
  Widget build(BuildContext context) {
    final int index = widget.segment.index;
    return Card(
      key: Key('subtitleCard_$index'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  context.ui('第 %1 条', <Object>[index + 1]),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Spacer(),
                if (widget.onSeek != null)
                  IconButton(
                    key: Key('subtitleSeek_$index'),
                    tooltip: context.ui('定位到此处'),
                    onPressed: widget.onSeek,
                    icon: const Icon(Icons.my_location_outlined),
                  ),
                IconButton(
                  key: Key('subtitleApply_$index'),
                  tooltip: context.ui('应用修改'),
                  onPressed: _apply,
                  icon: const Icon(Icons.done),
                ),
                if (widget.canMerge)
                  IconButton(
                    key: Key('subtitleMerge_$index'),
                    tooltip: context.ui('与下一条合并'),
                    onPressed: widget.onMerge,
                    icon: const Icon(Icons.merge),
                  ),
                if (widget.canSplit)
                  IconButton(
                    key: Key('subtitleSplit_$index'),
                    tooltip: context.ui('拆分此条'),
                    onPressed: widget.onSplit,
                    icon: const Icon(Icons.call_split),
                  ),
              ],
            ),
            TextField(
              key: Key('subtitleText_$index'),
              controller: _text,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(labelText: context.ui('字幕文本')),
            ),
            const SizedBox(height: 4),
            TextField(
              key: Key('subtitleSpeaker_$index'),
              controller: _speaker,
              decoration: InputDecoration(labelText: context.ui('说话人标签（可选）')),
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: Key('subtitleStart_$index'),
                    controller: _start,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(labelText: context.ui('开始（秒）')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: Key('subtitleEnd_$index'),
                    controller: _end,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(labelText: context.ui('结束（秒）')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AnchorDialog extends StatefulWidget {
  const _AnchorDialog({required this.segments});

  final List<Segment> segments;

  @override
  State<_AnchorDialog> createState() => _AnchorDialogState();
}

class _AnchorDialogState extends State<_AnchorDialog> {
  int _selectedIndex = 0;
  late final TextEditingController _time = TextEditingController(
    text: widget.segments.first.start.toStringAsFixed(3),
  );

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.ui('按锚点校时')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DropdownButtonFormField<int>(
            key: const Key('subtitleAnchorSegment'),
            initialValue: _selectedIndex,
            decoration: InputDecoration(labelText: context.ui('锚点字幕')),
            items: <DropdownMenuItem<int>>[
              for (int index = 0; index < widget.segments.length; index++)
                DropdownMenuItem<int>(
                  value: index,
                  child: Text(
                    context.ui('第 %1 条 · %2 秒', <Object>[
                      index + 1,
                      widget.segments[index].start.toStringAsFixed(3),
                    ]),
                  ),
                ),
            ],
            onChanged: (int? value) {
              if (value == null) return;
              setState(() => _selectedIndex = value);
              _time.text = widget.segments[value].start.toStringAsFixed(3);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('subtitleAnchorTime'),
            controller: _time,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: context.ui('实际开始时间（秒）'),
              helperText: context.ui('整份字幕会保持相对间隔并一起移动'),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.ui('取消')),
        ),
        FilledButton(
          key: const Key('subtitleAnchorConfirm'),
          onPressed: () {
            final double? anchorTime = double.tryParse(_time.text.trim());
            if (anchorTime == null) return;
            Navigator.pop(context, _AnchorRequest(_selectedIndex, anchorTime));
          },
          child: Text(context.ui('整体对齐')),
        ),
      ],
    );
  }
}

class _SplitRequest {
  const _SplitRequest(this.offset, this.time);

  final int offset;
  final double time;
}

class _AnchorRequest {
  const _AnchorRequest(this.index, this.time);

  final int index;
  final double time;
}

class _ReplaceRequest {
  const _ReplaceRequest({
    required this.query,
    required this.replacement,
    required this.caseSensitive,
  });

  final String query;
  final String replacement;
  final bool caseSensitive;
}
