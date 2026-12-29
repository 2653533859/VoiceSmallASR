import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/library/android_media_documents.dart';
import 'package:vsasr_app/src/library/media_duration_probe.dart';
import 'package:vsasr_app/src/library/media_library_item.dart';
import 'package:vsasr_app/src/ui/library/media_item_record.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/video/remote_source.dart';
import 'package:vsasr_app/src/video/video_player_widgets.dart'
    show formatVideoDuration;

enum MissingMediaAction { details, locate, retry, subtitles, changed }

/// 单独查看条目内的文稿，不把离线条目的字幕载入正在播放的影片。
class MediaRelinkDialog extends StatefulWidget {
  const MediaRelinkDialog({
    super.key,
    required this.item,
    required this.action,
    required this.signature,
    required this.subtitles,
    required this.probe,
    required this.pickFile,
    required this.onConfirm,
  });

  final MediaItemRecord item;
  final MissingMediaAction action;
  final String? signature;
  final TranscriptionResult? subtitles;
  final MediaDurationProbe probe;
  final Future<String?> Function() pickFile;
  final Future<void> Function(String path, String signature, Duration? duration)
  onConfirm;

  @override
  State<MediaRelinkDialog> createState() => _MediaRelinkDialogState();
}

class _MediaRelinkDialogState extends State<MediaRelinkDialog> {
  bool _reading = false;
  bool _busy = false;
  String? _error;
  ({String path, String signature, Duration? duration})? _selection;

  String get _original => widget.item.mediaPath == widget.item.itemDirectory
      ? ''
      : widget.item.mediaPath;
  bool get _hasSubtitles => widget.subtitles?.segments.isNotEmpty == true;

  @override
  void initState() {
    super.initState();
    _reading = widget.action == MissingMediaAction.subtitles && _hasSubtitles;
    if (widget.action == MissingMediaAction.locate ||
        widget.action == MissingMediaAction.retry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _check(retry: widget.action == MissingMediaAction.retry);
      });
    }
  }

  Future<void> _check({bool retry = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = retry ? _original : await widget.pickFile();
      if (!mounted || path == null) return;
      final signature = await LibraryItem.sampleMedia(path);
      if (signature == null) {
        throw StateError(
          retry && !Platform.isAndroid
              ? '仍无法读取原文件。请连接原磁盘，或选择文件的新位置。'
              : '所选文件无法读取，请检查文件和访问权限。',
        );
      }
      if (widget.signature != null && signature != widget.signature) {
        throw StateError('文件内容与原片不符，请重新选择。');
      }
      if (_original.isNotEmpty &&
          isAudioOnlyFile(_original) != isAudioOnlyFile(path)) {
        throw StateError('音频和视频类型不一致，请重新选择。');
      }
      final duration = await widget.probe
          .probe(path)
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      final known = widget.item.duration;
      if (duration != null &&
          known > Duration.zero &&
          (duration - known).abs() > const Duration(seconds: 1)) {
        throw StateError(
          '时长不符。原片 ${formatVideoDuration(known)}，所选文件 ${formatVideoDuration(duration)}。',
        );
      }
      if (widget.signature == null &&
          duration == null &&
          widget.probe is FfmpegDurationProbe &&
          await File((widget.probe as FfmpegDurationProbe).executable)
              .exists()) {
        throw StateError('无法读取所选媒体的时长，请检查是否为有效的音视频。');
      }
      if (p.equals(path, _original)) {
        if (AndroidMediaDocuments.manages(path)) {
          await AndroidMediaDocuments.accept(path);
        }
        if (mounted) Navigator.pop(context, _original);
        return;
      }
      _selection = (path: path, signature: signature, duration: duration);
    } on Object catch (error) {
      _selection = null;
      _error = error is StateError ? error.message : '无法检查文件，请重试。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm() async {
    final file = _selection;
    if (_busy || file == null) return;
    setState(() => _busy = true);
    try {
      if (await LibraryItem.sampleMedia(file.path) != file.signature) {
        throw StateError('所选文件已被移动或更改，请重新选择。');
      }
      if (!mounted) return;
      if (AndroidMediaDocuments.manages(file.path)) {
        await AndroidMediaDocuments.accept(file.path);
        if (!mounted) return;
      }
      await widget.onConfirm(file.path, file.signature, file.duration);
      if (mounted) Navigator.pop(context, file.path);
    } on Object catch (error) {
      _selection = null;
      _error = error is StateError ? error.message : '未能保存新位置，请检查文件和写入权限。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _location(String label, String path, Duration? duration) {
    final time = duration != null && duration > Duration.zero
        ? '  ·  ${formatVideoDuration(duration)}'
        : '';
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label$time',
            style: TextStyle(fontSize: 11.5, color: StudioColors.textMuted),
          ),
          const SizedBox(height: 3),
          SelectableText(
            path.isEmpty
                ? '未记录文件路径'
                : AndroidMediaDocuments.manages(path) ? p.basename(path) : path,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: StudioColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _transcript(TranscriptionResult result) => ConstrainedBox(
    constraints: const BoxConstraints(maxHeight: 280),
    child: ListView.separated(
      primary: false,
      shrinkWrap: true,
      itemCount: result.segments.length,
      separatorBuilder: (_, _) =>
          Divider(color: StudioColors.border, height: 18),
      itemBuilder: (context, index) {
        final line = result.segments[index];
        final time = Duration(milliseconds: (line.start * 1000).round());
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              formatVideoDuration(time),
              style: TextStyle(color: StudioColors.textMuted, fontSize: 12),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: SelectableText(
                [
                  line.text,
                  if (line.translation?.isNotEmpty == true) line.translation!,
                ].join('\n'),
                style: TextStyle(
                  color: StudioColors.textPrimary,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final selected = _selection;
    final locating = selected != null;
    final title = _reading
        ? '已有字幕 · ${widget.subtitles!.length} 句'
        : locating
        ? '确认重新定位'
        : '找回文件';
    final message = locating
        ? widget.signature != null
              ? '文件采样一致。确认后会更新原条目的位置，保留字幕、片段、收藏和播放进度。'
              : '旧记录没有文件采样。请核对路径和时长，确认这是原片后再更新位置。'
        : widget.action == MissingMediaAction.changed
        ? '原位置的文件与原片不符。已保留原片的进度、收藏和字幕，请重新定位原片。'
        : Platform.isAndroid
        ? '原片可能已移动或读取授权已失效。请点“重新定位”，从系统文件选择器中再次选择原片。'
        : '原文件可能已移动、改名或磁盘已断开。连接磁盘后可重试，也可以选择文件的新位置。';
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        key: const Key('mediaRecovery'),
        backgroundColor: StudioColors.surfaceElevated,
        insetPadding: const EdgeInsets.all(14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 470),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      _reading
                          ? CupertinoIcons.captions_bubble
                          : CupertinoIcons.folder,
                      size: 21,
                      color: StudioColors.primaryBright,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: StudioColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  widget.item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: StudioColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                if (_reading)
                  _transcript(widget.subtitles!)
                else ...[
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: StudioColors.textSecondary,
                    ),
                  ),
                  _location('原位置', _original, widget.item.duration),
                  if (selected != null)
                    _location('新位置', selected.path, selected.duration),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          fontSize: 13,
                          color: StudioColors.warningText,
                        ),
                      ),
                    ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    ),
                ],
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (_reading)
                      TextButton(
                        onPressed: () => setState(() => _reading = false),
                        child: const Text('返回'),
                      )
                    else if (_hasSubtitles && !locating)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _reading = true),
                        child: const Text('查看字幕'),
                      ),
                    TextButton(
                      key: const Key('relinkCancel'),
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: Text(_reading ? '关闭' : '取消'),
                    ),
                    if (!_reading && !locating && _original.isNotEmpty)
                      TextButton(
                        key: const Key('relinkRetry'),
                        onPressed: _busy ? null : () => _check(retry: true),
                        child: const Text('重试'),
                      ),
                    if (!_reading && locating)
                      TextButton(
                        onPressed: _busy ? null : () => _check(),
                        child: const Text('重新选择'),
                      ),
                    if (!_reading)
                      FilledButton(
                        key: Key(locating ? 'relinkConfirm' : 'relinkChoose'),
                        onPressed: _busy
                            ? null
                            : locating
                            ? _confirm
                            : () => _check(),
                        child: Text(locating ? '确认定位' : '重新定位'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
