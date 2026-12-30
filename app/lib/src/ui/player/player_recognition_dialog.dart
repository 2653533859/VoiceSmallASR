import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_models.dart';
import 'package:vsasr_app/src/diagnostics/video_transcription_report.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/asr_model_picker.dart';
import 'package:vsasr_app/src/ui/theme/apple_glass.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';

enum PlayerModelAction { recognize, importFile }

/// 仅显示本次识别的度量值，不将路径、字幕正文或引擎日志带到界面。
class PlayerRecognitionDetails extends StatelessWidget {
  const PlayerRecognitionDetails({
    super.key,
    required this.report,
    this.failure,
  });

  final VideoTranscriptionReport report;
  final String? failure;

  String _time(Duration value) => value.inMilliseconds < 1000
      ? '${value.inMilliseconds} 毫秒'
      : '${(value.inMilliseconds / 1000).toStringAsFixed(2)} 秒';

  @override
  Widget build(BuildContext context) {
    final runtime = report.runtimeInfo;
    final first = report.firstFinalElapsed;
    final elapsed = report.elapsed;
    final speed = elapsed.inMicroseconds > 0
        ? report.processedDurationSeconds * 1000000 / elapsed.inMicroseconds
        : 0.0;
    final secondary = TextStyle(
      fontSize: 12,
      color: StudioColors.textSecondary,
    );
    final primary = TextStyle(
      fontSize: 13,
      color: StudioColors.textPrimary,
      fontFeatures: StudioTypography.tabularFigures,
    );
    Widget row(String name, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(name, style: secondary)),
          Expanded(
            child: Text(value, textAlign: TextAlign.end, style: primary),
          ),
        ],
      ),
    );

    return Dialog(
      key: const Key('playerRecognitionDetails'),
      backgroundColor: StudioColors.background,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 368,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '识别详情',
                      style: primary.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 19,
                    ),
                    color: StudioColors.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      [
                        if (runtime != null)
                          asrModelById(runtime.modelId).displayName,
                        '音轨 ${report.audioTrackIndex + 1}',
                      ].join('  ·  '),
                      style: secondary,
                    ),
                    if (failure != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          failure!,
                          style: primary.copyWith(color: StudioColors.error),
                        ),
                      ),
                    const Divider(height: 22),
                    row(
                      '推理后端',
                      runtime == null
                          ? '未启动'
                          : runtime.confirmedProvider == 'cpu'
                          ? 'CPU · ${runtime.threads} 线程'
                          : '未确认',
                    ),
                    if (runtime?.coreMlUnavailable == true)
                      Text('当前引擎未启用 Core ML，使用 CPU 识别。', style: secondary),
                    row('首句定稿', first == null ? '未生成' : _time(first)),
                    row('处理耗时', _time(elapsed)),
                    if (speed > 0)
                      row('处理速度', '${speed.toStringAsFixed(1)} 倍实时'),
                    row(
                      '应用内存峰值（采样）',
                      '${(report.peakRssBytes / 1048576).round()} MiB',
                    ),
                    ExpansionTile(
                      key: const Key('playerRecognitionMetrics'),
                      tilePadding: EdgeInsets.zero,
                      dense: true,
                      title: Text('技术信息', style: primary),
                      children: [
                        if (runtime != null) ...[
                          row('后端偏好', switch (runtime.requested) {
                            'auto' => '自动',
                            'coreml' => 'Core ML',
                            'cpu' => 'CPU',
                            'nnapi' => 'NNAPI',
                            _ => '其他',
                          }),
                          row('sherpa-onnx', runtime.engineVersion),
                          row('ONNX Runtime', runtime.ortVersion),
                        ],
                        row('排队等待', _time(report.queueWait)),
                        row('模型准备', _time(report.modelPreparationElapsed)),
                        row('音轨解码', _time(report.decodeElapsed)),
                        row('语音识别', _time(report.transcriptionElapsed)),
                        row(
                          '已处理音频',
                          '${report.processedDurationSeconds.toStringAsFixed(1)} 秒',
                        ),
                        Text('首句与处理耗时均不含排队和保存字幕的时间。', style: secondary),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 仅在本片需要模型时展示。选择语言、检查本地文件均不发起网络请求。
class PlayerModelSetup extends StatefulWidget {
  const PlayerModelSetup({
    super.key,
    required this.controller,
    required this.repository,
    required this.title,
    required this.destination,
  });

  final TranscribeController controller;
  final AppSettingsRepository repository;
  final String title;
  final String destination;

  @override
  State<PlayerModelSetup> createState() => _PlayerModelSetupState();
}

class _PlayerModelSetupState extends State<PlayerModelSetup> {
  late final _initial = widget.controller.currentModel;
  late AsrModelOption _model = _initial;
  late String _language = widget.controller.language;
  final _available = <AsrModelOption>[];
  bool _checking = true;
  bool _preparing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_checkLocal());
  }

  Future<void> _checkLocal() async {
    final manual = !_checking;
    if (manual) {
      setState(() {
        _checking = true;
        _error = null;
      });
    }
    await widget.controller.scanLocalModel(verify: manual);
    _available.clear();
    for (final model in kAsrModelOptions) {
      if (!mounted) return;
      try {
        if (await widget.controller.isModelReady(model)) _available.add(model);
      } on Object {
        // 本机目录不可用时仍可返回影片或导入字幕。
      }
    }
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _prepare() async {
    final c = widget.controller;
    if (_checking || _preparing || c.busy) return;
    final download = !_available.contains(_model);
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      final config = c.config.copyWith(modelId: _model.id, language: _language);
      await c.applyConfig(config, markProjectChange: false);
      if (!mounted || c.config.modelId != _model.id) return;
      // 只有点明示下载量的按钮才允许联网，已安装的模型始终离线加载。
      await c.prepare(allowDownload: download);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (!c.modelReady || c.errorText != null) {
        setState(() {
          _available.remove(_model);
          _error = c.modelError ?? '未能加载模型，请重试。';
        });
        return;
      }
      if (!_available.contains(_model)) _available.add(_model);
      await widget.repository.saveConfig(config);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, PlayerModelAction.recognize);
      }
    } on Object {
      if (mounted) setState(() => _error = '未能保存识别设置，请重试。');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final installed = _available.contains(_model);
    final scan = c.inspectionFor(_model);
    final repair = !installed && (scan?.repair ?? false);
    final secondary = TextStyle(
      fontSize: 12.5,
      height: 1.48,
      color: StudioColors.textSecondary,
    );
    return Dialog(
      key: const Key('playerModelSetup'),
      backgroundColor: StudioColors.background,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.all(12),
      child: SizedBox(
        width: 430,
        child: ListenableBuilder(
          listenable: Listenable.merge([c, c.scheduler]),
          builder: (context, _) {
            final locked =
                _preparing ||
                _checking ||
                c.busy ||
                c.scheduler.active != null ||
                c.scheduler.queuedLabels.isNotEmpty;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons.waveform,
                        size: 28,
                        color: StudioColors.primaryBright,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '在本机生成字幕',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: StudioColors.textPrimary,
                              ),
                            ),
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: secondary,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: StudioColors.chromeCard,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 4,
                          children: [
                            if (_checking ||
                                _available.where((m) => m != _initial).isEmpty)
                              Text(
                                _model.displayName,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: StudioColors.textPrimary,
                                ),
                              )
                            else
                              AppleDropdown<AsrModelOption>(
                                dropdownKey: const Key('playerModelChoice'),
                                isExpanded: true,
                                value: _model,
                                items: [
                                  for (final item in {_initial, ..._available})
                                    DropdownMenuItem(
                                      value: item,
                                      child: Text(
                                        item.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: locked
                                    ? null
                                    : (next) {
                                        if (next != null) {
                                          setState(() {
                                            _model = next;
                                            _error = null;
                                          });
                                        }
                                      },
                              ),
                            Text(
                              _checking
                                  ? '检查中…'
                                  : installed
                                  ? '已安装'
                                  : '下载${scan?.downloadLabel ?? _model.sizeLabel}',
                              style: secondary.copyWith(
                                color: installed
                                    ? StudioColors.success
                                    : StudioColors.primaryBright,
                              ),
                            ),
                          ],
                        ),
                        if (repair && !_checking)
                          Text(
                            '${scan!.detail}，只替换缺失或损坏的文件。',
                            style: secondary,
                          ),
                        Divider(height: 20, color: StudioColors.glassBorder),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 6,
                          children: [
                            Text(
                              '对白语言',
                              style: TextStyle(
                                fontSize: 13,
                                color: StudioColors.textPrimary,
                              ),
                            ),
                            AsrLanguagePicker(
                              value: _language,
                              onChanged: locked
                                  ? null
                                  : (language) {
                                      if (language != null) {
                                        setState(() => _language = language);
                                      }
                                    },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '音视频留在本机，无需翻译服务。\n${widget.destination}',
                    style: secondary,
                  ),
                  if (_model.isWhisper && _language == 'yue')
                    Text(
                      'Whisper 会自动检测语言。指定粤语请使用 SenseVoice。',
                      style: secondary,
                    ),
                  if (!_preparing &&
                      (_error != null || !installed && !_checking))
                    const SizedBox(height: 6),
                  if (_preparing) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: c.progress?.clamp(0, 1),
                      minHeight: 3,
                      semanticsLabel: '准备识别模型',
                    ),
                    const SizedBox(height: 6),
                    Text(c.modelProgressLabel, style: secondary),
                    Text('返回影片后会继续准备模型，不会自动识别。', style: secondary),
                  ] else if (_error != null)
                    Text(
                      _error!,
                      key: const Key('playerModelError'),
                      style: secondary.copyWith(color: StudioColors.error),
                    )
                  else if (!installed && !_checking)
                    Text(
                      c.offlineMode
                          ? '已开启「仅使用本机模型」。本次只联网下载模型。'
                          : '只需下载一次，之后可以离线识别。',
                      style: secondary,
                    ),
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (!_preparing)
                        IconButton(
                          key: const Key('setupRescan'),
                          tooltip: '重新扫描本机模型',
                          onPressed: locked ? null : _checkLocal,
                          icon: const Icon(
                            CupertinoIcons.refresh,
                            size: 16,
                            semanticLabel: '重新扫描本机模型',
                          ),
                        ),
                      if (!_preparing)
                        TextButton(
                          key: const Key('setupImportSubtitle'),
                          onPressed: () => Navigator.pop(
                            context,
                            PlayerModelAction.importFile,
                          ),
                          child: const Text('导入字幕…'),
                        ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('返回影片'),
                      ),
                      if (!_preparing)
                        FilledButton(
                          key: const Key('setupRecognize'),
                          onPressed: locked ? null : _prepare,
                          child: Text(
                            _checking
                                ? '检查文件中…'
                                : installed
                                ? '开始识别'
                                : _error == null
                                ? repair
                                      ? '修复并识别'
                                      : '下载并识别'
                                : '重试下载',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
