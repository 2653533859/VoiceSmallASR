/// 播放器的本地模型、识别参数与字幕缓存。
library;

import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/settings/asr_model_picker.dart';
import 'package:vsasr_app/src/ui/settings/settings_widgets.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/video/video_cache_manager_dialog.dart';

class VimpoSpeechSettingsView extends StatefulWidget {
  const VimpoSpeechSettingsView({
    super.key,
    required this.controller,
    this.repository,
    this.onManageSubtitleCache,
    this.headerKey,
  });

  final TranscribeController controller;
  final AppSettingsRepository? repository;
  final VoidCallback? onManageSubtitleCache;
  final Key? headerKey;

  @override
  State<VimpoSpeechSettingsView> createState() =>
      _VimpoSpeechSettingsViewState();
}

class _VimpoSpeechSettingsViewState extends State<VimpoSpeechSettingsView>
    with WidgetsBindingObserver {
  late final AppSettingsRepository _repo =
      widget.repository ?? AppSettingsRepository();
  late String _language = widget.controller.language;
  late int _threads = widget.controller.config.numThreads;
  late int _threadLimit = _threads.clamp(8, 16);
  final _models = GlobalKey<SettingsDisclosureState>();
  int _modelRefresh = 0;
  late bool _lowVolumePreset = widget.controller.config.inputGainDb > 0;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.controller.scanLocalModel());
    _loadSettings();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_scan());
  }

  Future<void> _scan({bool manual = false}) async {
    final c = widget.controller;
    if (manual) {
      await c.refreshModel(verify: true);
    } else {
      await c.scanLocalModel();
    }
    if (mounted) setState(() => _modelRefresh++);
  }

  Future<void> _showFiles() async {
    try {
      final path = await widget.controller.modelDirectory();
      await Directory(path).create(recursive: true);
      final result = await Process.run('/usr/bin/open', [path]);
      if (result.exitCode == 0) return;
    } on FileSystemException {
      // 无法创建目录或启动 Finder 时给出可操作的提示。
    } on ProcessException {
      // 同上。
    }
    if (mounted) setState(() => _saveError = '无法打开模型文件夹，请检查目录权限');
  }

  Future<void> _loadSettings() async {
    final config = await _repo.loadConfig(fallback: widget.controller.config);
    if (!mounted) return;
    setState(() {
      _language = config.language;
      _threads = config.numThreads;
      _threadLimit = _threads.clamp(8, 16);
      _lowVolumePreset = config.inputGainDb > 0.0;
    });
  }

  Future<void> _saveSetting({bool changeGain = false}) async {
    final current = widget.controller.config;
    final AsrConfig updated = current.copyWith(
      language: _language,
      numThreads: _threads,
      inputGainDb: changeGain
          ? (_lowVolumePreset ? 6.0 : 0.0)
          : current.inputGainDb,
      vad: changeGain
          ? current.vad.copyWith(
              threshold: _lowVolumePreset ? .35 : const VadConfig().threshold,
            )
          : current.vad,
    );
    try {
      await widget.controller.applyConfig(updated);
      await _repo.saveConfig(updated);
      if (mounted && _saveError != null) setState(() => _saveError = null);
    } on Object {
      if (mounted) setState(() => _saveError = '设置未能保存，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.scheduler]),
      builder: (context, _) {
        final locked =
            c.busy ||
            c.scheduler.active != null ||
            c.scheduler.queuedLabels.isNotEmpty;
        final preparing =
            c.stage == JobStage.managingModel ||
            c.stage == JobStage.preparingModel;
        final model = c.currentModel;
        final appleSilicon = Abi.current() == Abi.macosArm64;
        final current = model.displayName;
        final scan = c.currentInspection;
        final repair = scan?.repair ?? false;
        final size = c.modelBytes > 0
            ? ' · 占用 ${formatVideoCacheBytes(c.modelBytes)}'
            : '';
        final error = c.modelError;
        final detail = TextStyle(
          fontSize: 12,
          height: 1.45,
          color: StudioColors.textSecondary,
        );
        return SettingsCenteredBody(
          children: [
            Text(
              '本机识别',
              key: widget.headerKey,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: StudioColors.textPrimary,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text('识别引擎已内置。准备一个模型后即可离线生成字幕，无需配置翻译服务。', style: detail),
            const SizedBox(height: 18),
            const SettingsSectionHeader('模型管理'),
            SettingsCard(
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.waveform,
                      size: 24,
                      color: StudioColors.primaryBright,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            current,
                            key: const Key('currentAsrModel'),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: StudioColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c.stage == JobStage.checkingModel
                                ? '正在检查模型…'
                                : c.modelReady
                                ? '${c.modelStatus}$size'
                                : '${c.modelStatus}$size · 需下载${scan?.downloadLabel ?? model.sizeLabel}',
                            key: const Key('currentAsrAvailability'),
                            style: detail.copyWith(
                              color: c.modelReady
                                  ? StudioColors.success
                                  : StudioColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!preparing)
                      IconButton(
                        key: const Key('chooseAsrModel'),
                        tooltip: '切换识别模型',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          CupertinoIcons.arrow_up_arrow_down,
                          semanticLabel: '切换识别模型',
                          size: 16,
                        ),
                        onPressed: () {
                          _models.currentState?.expand();
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            final target = _models.currentContext;
                            if (target != null) {
                              Scrollable.ensureVisible(
                                target,
                                duration: const Duration(milliseconds: 230),
                              );
                            }
                          });
                        },
                      ),
                    if (!preparing)
                      TextButton(
                        key: const Key('prepareCurrentModel'),
                        onPressed: locked
                            ? null
                            : () async {
                                if (c.modelReady) {
                                  await c.refreshModel(verify: true);
                                } else {
                                  await c.downloadModel();
                                }
                                if (mounted) setState(() => _modelRefresh++);
                              },
                        child: Text(
                          c.modelReady
                              ? '检查文件'
                              : repair
                              ? '修复组件'
                              : error == null
                              ? '下载模型'
                              : '重试下载',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 9),
                if (repair) ...[
                  Text(
                    '${scan!.detail}，保留已通过校验的文件。',
                    key: const Key('asrModelComponents'),
                    style: detail.copyWith(color: StudioColors.primaryBright),
                  ),
                  const SizedBox(height: 4),
                ],
                Text(model.note, style: detail),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      key: const Key('rescanAsrModel'),
                      onPressed: locked ? null : () => _scan(manual: true),
                      icon: const Icon(CupertinoIcons.refresh, size: 14),
                      label: const Text('重新扫描'),
                    ),
                    if (Platform.isMacOS)
                      TextButton.icon(
                        key: const Key('showAsrModelFiles'),
                        onPressed: _showFiles,
                        icon: const Icon(CupertinoIcons.folder, size: 14),
                        label: const Text('在 Finder 中显示'),
                      ),
                  ],
                ),
                if (preparing) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: c.progress?.clamp(0, 1),
                    semanticsLabel: '模型准备进度',
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  const SizedBox(height: 5),
                  Text(c.modelProgressLabel, style: detail),
                ] else if (error != null || _saveError != null)
                  Text(
                    _saveError ?? error!,
                    key: const Key('asrSettingsError'),
                    style: detail.copyWith(color: StudioColors.error),
                  )
                else if (c.statusText == '模型文件校验通过')
                  Text(
                    c.statusText,
                    style: detail.copyWith(color: StudioColors.success),
                  )
                else if (locked)
                  Text('任务结束后可以切换模型和调整识别参数。', style: detail),
                Divider(color: StudioColors.chromeFill, height: 18),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 6,
                  children: [
                    Text(
                      '默认语音语言',
                      style: TextStyle(
                        fontSize: 13,
                        color: StudioColors.textPrimary,
                      ),
                    ),
                    AsrLanguagePicker(
                      value: _language,
                      onChanged: locked
                          ? null
                          : (value) {
                              if (value == null || _language == value) return;
                              setState(() => _language = value);
                              unawaited(_saveSetting());
                            },
                    ),
                  ],
                ),
                if (model.isWhisper && _language == 'yue')
                  Text('Whisper 会自动检测语言。需要指定粤语时请选择 SenseVoice。', style: detail),
              ],
            ),
            if (widget.onManageSubtitleCache != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '本机缓存可供同一文件和识别设置复用。要在其他播放器使用，请导出字幕。',
                      style: detail,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    key: const Key('managePlayerSubtitleCache'),
                    onPressed: widget.onManageSubtitleCache,
                    child: const Text('管理字幕缓存…'),
                  ),
                ],
              ),
            ],
            SettingsDisclosure(
              key: const Key('advancedSpeechSettings'),
              title: '高级识别选项',
              children: [
                SettingsCard(
                  children: [
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '推理线程数',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: StudioColors.textPrimary,
                                ),
                              ),
                              Text(
                                appleSilicon
                                    ? '边看边识别建议 2 线程，整片提速可选 4 线程'
                                    : '通常选择 2 到 4 个线程',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: StudioColors.warmTextFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '$_threads 线程',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: StudioColors.primary,
                          ),
                        ),
                      ],
                    ),
                    if (appleSilicon) ...[
                      const SizedBox(height: 10),
                      IgnorePointer(
                        ignoring: locked,
                        child: CupertinoSlidingSegmentedControl<int>(
                          key: const Key('macRecognitionThreads'),
                          groupValue: _threads == 2 || _threads == 4
                              ? _threads
                              : null,
                          backgroundColor: StudioColors.chromeFill,
                          thumbColor: StudioColors.surfaceElevated,
                          onValueChanged: (value) {
                            if (locked || value == null || value == _threads) {
                              return;
                            }
                            setState(() => _threads = value);
                            unawaited(_saveSetting());
                          },
                          children: {
                            for (final n in [2, 4])
                              n: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Text(
                                  n == 2 ? '均衡 · 2 线程' : '提速 · 4 线程',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: locked || n != _threads
                                        ? StudioColors.textSecondary
                                        : StudioColors.textPrimary,
                                  ),
                                ),
                              ),
                          },
                        ),
                      ),
                    ],
                    Slider(
                      value: _threads.toDouble(),
                      min: 1,
                      max: _threadLimit.toDouble(),
                      divisions: _threadLimit - 1,
                      activeColor: StudioColors.primary,
                      onChanged: locked
                          ? null
                          : (double v) => setState(() => _threads = v.toInt()),
                      onChangeEnd: locked
                          ? null
                          : (_) => unawaited(_saveSetting()),
                    ),
                    Divider(color: StudioColors.chromeFill, height: 20),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '增强轻声对白',
                          style: TextStyle(
                            fontSize: 13,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          '识别时提高 6 dB，保留更多轻声片段。不会改变播放音量。',
                          style: TextStyle(
                            fontSize: 11,
                            color: StudioColors.warmTextFaint,
                          ),
                        ),
                        value: _lowVolumePreset,
                        activeTrackColor: StudioColors.primary,
                        onChanged: locked
                            ? null
                            : (bool val) {
                                setState(() => _lowVolumePreset = val);
                                _saveSetting(changeGain: true);
                              },
                      ),
                    ),

                    Divider(color: StudioColors.chromeFill, height: 18),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 10,
                      runSpacing: 5,
                      children: [
                        Text(
                          '下载镜像源',
                          style: TextStyle(
                            fontSize: 13,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                        Text('优先使用 GitHub，失败时尝试备用镜像', style: detail),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '仅使用本机模型',
                          style: TextStyle(
                            fontSize: 13,
                            color: StudioColors.textPrimary,
                          ),
                        ),
                        subtitle: Text('不自动下载缺失的模型。点击下载按钮仍会联网。', style: detail),
                        value: c.offlineMode,
                        onChanged: locked
                            ? null
                            : (value) async {
                                c.setOfflineMode(value);
                                try {
                                  await _repo.saveOfflineMode(value);
                                  if (mounted && _saveError != null) {
                                    setState(() => _saveError = null);
                                  }
                                } on Object {
                                  if (mounted) {
                                    setState(() => _saveError = '离线设置未能保存，请重试');
                                  }
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            SettingsDisclosure(
              key: _models,
              title: '更多本地模型',
              children: [
                AsrModelPicker(
                  key: ValueKey(_modelRefresh),
                  controller: c,
                  enabled: !locked,
                  onChanged: () => unawaited(_saveSetting()),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
