/// 选区识别参数与新旧字幕预览。确认前不修改编辑器。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/asr/segment.dart';
import 'package:vsasr_app/src/audio/audio_decoder.dart';
import 'package:vsasr_app/src/diagnostics/recognition_failure.dart';
import 'package:vsasr_app/src/subtitles/subtitle_editor_controller.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

class RangeReplacement {
  const RangeReplacement(this.start, this.end, this.segments);
  final double start;
  final double end;
  final List<Segment> segments;
}

class RangeRetranscriptionDialog extends StatefulWidget {
  const RangeRetranscriptionDialog({
    super.key,
    required this.controller,
    required this.initial,
    required this.position,
    this.mediaDuration,
    this.mediaPath,
    this.audioTrack = const AudioStreamSelection(),
    this.audioTrackName,
    this.initialEnd,
  });
  final TranscribeController controller;
  final TranscriptionResult initial;
  final double position;
  final double? mediaDuration;
  final String? mediaPath;
  final AudioStreamSelection audioTrack;
  final String? audioTrackName;
  final double? initialEnd;

  @override
  State<RangeRetranscriptionDialog> createState() =>
      _RangeRetranscriptionDialogState();
}

class _RangeRetranscriptionDialogState
    extends State<RangeRetranscriptionDialog> {
  late final TextEditingController _start;
  late final TextEditingController _end;
  late final SubtitleEditorController _bounds;
  late AsrConfig _config;
  RangeReplacement? _preview;
  bool _running = false;
  final _resultKey = GlobalKey();
  String? _error;

  @override
  void initState() {
    super.initState();
    _bounds = SubtitleEditorController(initial: widget.initial);
    final double start = widget.position.clamp(
      0,
      (widget.mediaDuration ?? widget.initial.duration),
    );
    _start = TextEditingController(text: start.toStringAsFixed(3));
    _end = TextEditingController(
      text: (widget.initialEnd ?? start + 10)
          .clamp(0, (widget.mediaDuration ?? widget.initial.duration))
          .toStringAsFixed(3),
    );
    _config = widget.controller.config;
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _bounds.dispose();
    super.dispose();
  }

  ({double start, double end}) _range() => _bounds.resolveRange(
    double.tryParse(_start.text) ?? double.nan,
    double.tryParse(_end.text) ?? double.nan,
    mediaDuration: widget.mediaDuration,
  );

  Future<void> _recognize() async {
    setState(() {
      _error = null;
      _preview = null;
    });
    try {
      final range = _range();
      if (range.end - range.start > 120) {
        throw const SubtitleEditException('扩展后的选区不能超过 120 秒');
      }
      setState(() {
        _running = true;
      });
      final segments = await widget.controller.previewRange(
        start: range.start,
        end: range.end,
        config: _config,
        mediaPath: widget.mediaPath,
        audioTrack: widget.audioTrack,
        mediaDuration: widget.mediaDuration,
        isCancelled: () => !mounted,
      );
      if (!mounted) return;
      setState(() {
        if (segments.isEmpty) {
          _error = '没有识别到语音，原字幕保持不变。可调整参数后重试。';
        } else {
          _preview = RangeReplacement(range.start, range.end, segments);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is SubtitleEditException
              ? error.message
              : RecognitionFailure.from(error).message;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _resultKey.currentContext;
          if (target != null) {
            Scrollable.ensureVisible(
              target,
              duration: const Duration(milliseconds: 180),
              alignment: .5,
            );
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String rangeText;
    List<Segment> old = const [];
    try {
      final range = _range();
      rangeText =
          '实际范围：${range.start.toStringAsFixed(3)}–${range.end.toStringAsFixed(3)} 秒';
      old = widget.initial.segments
          .where((s) => s.end > range.start && s.start < range.end)
          .toList();
    } catch (_) {
      rangeText = '请输入有效起止时间';
    }
    final wide = MediaQuery.sizeOf(context).width >= 615;
    Widget timeField(
      String id,
      TextEditingController controller,
      String label,
    ) {
      return Expanded(
        child: TextField(
          key: Key(id),
          controller: controller,
          enabled: !_running,
          decoration: InputDecoration(labelText: label),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {
            _preview = null;
            _error = null;
          }),
        ),
      );
    }

    final language = DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: _config.language,
      decoration: const InputDecoration(labelText: '识别语言（原音频）'),
      items: kLanguages
          .map(
            (l) => DropdownMenuItem(value: l, child: Text(kLanguageLabels[l]!)),
          )
          .toList(),
      onChanged: _running
          ? null
          : (value) => setState(() {
              _config = _config.copyWith(language: value);
              _preview = null;
            }),
    );
    final gain = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('输入增益：+${_config.inputGainDb.toStringAsFixed(0)} dB'),
        Slider(
          value: _config.inputGainDb,
          min: 0,
          max: 12,
          divisions: 12,
          onChanged: _running
              ? null
              : (value) => setState(() {
                  _config = _config.copyWith(inputGainDb: value);
                  _preview = null;
                }),
        ),
      ],
    );
    final threshold = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('语音检测阈值：${_config.vad.threshold.toStringAsFixed(2)}'),
        Slider(
          value: _config.vad.threshold.clamp(.1, .9),
          min: .1,
          max: .9,
          divisions: 16,
          onChanged: _running
              ? null
              : (value) => setState(() {
                  _config = _config.copyWith(
                    vad: _config.vad.copyWith(threshold: value),
                  );
                  _preview = null;
                }),
        ),
      ],
    );
    return AlertDialog(
      title: Text(
        widget.audioTrackName == null
            ? '选区重新识别'
            : '选区重新识别 · ${widget.audioTrackName}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      content: SizedBox(
        width: 548,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('单次最多识别 120 秒，自动对齐完整字幕。参数仅用于本次识别。'),
              const SizedBox(height: 18),
              Row(
                children: [
                  timeField('rangeStart', _start, '开始时间（秒）'),
                  const SizedBox(width: 12),
                  timeField('rangeEnd', _end, '结束时间（秒）'),
                  if (wide) ...[
                    const SizedBox(width: 12),
                    Expanded(child: language),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(rangeText),
              if (!wide) ...[const SizedBox(height: 16), language],
              const SizedBox(height: 16),
              if (wide)
                Row(
                  children: [
                    Expanded(child: gain),
                    const SizedBox(width: 16),
                    Expanded(child: threshold),
                  ],
                )
              else ...[
                gain,
                threshold,
              ],
              TextButton(
                onPressed: _running
                    ? null
                    : () => setState(() {
                        _config = _config.copyWith(
                          inputGainDb: 6,
                          vad: _config.vad.copyWith(
                            threshold: .35,
                            minSilenceDuration: .5,
                            minSpeechDuration: .15,
                          ),
                        );
                        _preview = null;
                      }),
                child: const Text('应用小声语音预设'),
              ),
              if (_running) const LinearProgressIndicator(),
              SizedBox(key: _resultKey, height: 4),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              const Text('原字幕', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                old.isEmpty
                    ? '（选区没有字幕）'
                    : old
                          .map(
                            (s) =>
                                '${s.start.toStringAsFixed(2)}–${s.end.toStringAsFixed(2)}  ${s.text}',
                          )
                          .join('\n'),
              ),
              if (_preview != null) ...[
                const Divider(height: 22),
                Text(
                  '新字幕（替换后需重新翻译，可撤销）',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _preview!.segments
                      .map(
                        (s) =>
                            '${s.start.toStringAsFixed(2)}–${s.end.toStringAsFixed(2)}  ${s.text}',
                      )
                      .join('\n'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_running ? '取消识别' : '取消'),
        ),
        TextButton(
          onPressed: _running ? null : _recognize,
          child: const Text('识别并预览'),
        ),
        FilledButton(
          onPressed: _running || _preview == null
              ? null
              : () => Navigator.pop(context, _preview),
          child: const Text('确认替换'),
        ),
      ],
    );
  }
}
