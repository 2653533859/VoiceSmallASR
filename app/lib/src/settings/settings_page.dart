/// 应用设置页：识别参数与第三方翻译 API 配置。
library;

import 'package:flutter/material.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/transcribe_controller.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';

/// 设置页。普通配置保存到偏好存储，API Key 始终交给安全存储。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.controller,
    required this.repository,
    this.externalTaskState,
    this.externalAsrBusy,
  });

  final TranscribeController controller;
  final AppSettingsRepository repository;
  final Listenable? externalTaskState;
  final bool Function()? externalAsrBusy;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late String _language;
  String _targetLanguage = kDefaultTranslationTargetLanguage;
  late bool _useItn;
  late bool _offlineMode;
  late int _numThreads;
  late double _partialInterval;
  late double _vadThreshold;
  late double _minSilenceDuration;
  late double _minSpeechDuration;
  late double _inputGainDb;
  bool _videoSubtitleCacheEnabled = true;
  late final TextEditingController _apiEndpoint;
  late final TextEditingController _apiModel;
  late final TextEditingController _apiGlossary;
  late final TextEditingController _apiKey;
  List<TranslationProviderPreset> _translationPresets =
      <TranslationProviderPreset>[];
  String? _selectedPresetId;

  bool _loading = true;
  bool _saving = false;
  bool _testingConnection = false;
  bool _loadingModels = false;
  List<String> _availableModels = <String>[];
  String? _errorText;
  String? _connectionStatus;

  @override
  void initState() {
    super.initState();
    final AsrConfig config = widget.controller.config;
    _language = config.language;
    _useItn = config.useItn;
    _offlineMode = widget.controller.offlineMode;
    _numThreads = config.numThreads.clamp(1, 16).toInt();
    _partialInterval = config.partialInterval.clamp(0.0, 3.0).toDouble();
    _vadThreshold = config.vad.threshold.clamp(0.1, 0.9).toDouble();
    _minSpeechDuration = config.vad.minSpeechDuration;
    _inputGainDb = config.inputGainDb;
    _minSilenceDuration = config.vad.minSilenceDuration
        .clamp(0.1, 1.5)
        .toDouble();
    _apiEndpoint = TextEditingController();
    _apiModel = TextEditingController();
    _apiGlossary = TextEditingController();
    _apiKey = TextEditingController();
    widget.controller.addListener(_onControllerChanged);
    widget.externalTaskState?.addListener(_onControllerChanged);
    _loadTranslationSettings();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadTranslationSettings() async {
    try {
      final TranslationApiSettings settings = await widget.repository
          .loadTranslationApiSettings();
      final List<TranslationProviderPreset> presets = await widget.repository
          .loadTranslationProviderPresets();
      final VideoSubtitleSettings videoSettings = await widget.repository
          .loadVideoSubtitleSettings();
      final String? key = await widget.repository.translationSecrets
          .readApiKey();
      if (!mounted) return;
      _apiEndpoint.text = settings.endpoint;
      _apiModel.text = settings.model;
      _apiGlossary.text = settings.glossary;
      _apiKey.text = key ?? '';
      _targetLanguage = settings.targetLanguage.trim().isEmpty
          ? kDefaultTranslationTargetLanguage
          : settings.targetLanguage.trim();
      setState(() {
        _translationPresets = presets;
        _videoSubtitleCacheEnabled = videoSettings.cacheEnabled;
        _selectedPresetId = null;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = '读取翻译配置失败：$error';
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.externalTaskState?.removeListener(_onControllerChanged);
    _apiEndpoint.dispose();
    _apiModel.dispose();
    _apiGlossary.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_loading ||
        _saving ||
        _testingConnection ||
        _loadingModels ||
        _asrBusy) {
      return;
    }
    setState(() {
      _saving = true;
      _errorText = null;
      _connectionStatus = null;
    });
    final AsrConfig current = widget.controller.config;
    final AsrConfig next = current.copyWith(
      language: _language,
      useItn: _useItn,
      numThreads: _numThreads,
      partialInterval: _partialInterval,
      inputGainDb: _inputGainDb,
      vad: current.vad.copyWith(
        threshold: _vadThreshold,
        minSilenceDuration: _minSilenceDuration,
        minSpeechDuration: _minSpeechDuration,
      ),
    );
    try {
      await widget.repository.saveConfig(next);
      await widget.repository.saveOfflineMode(_offlineMode);
      final TranslationApiSettings currentTranslation =
          await widget.repository.loadTranslationApiSettings();
      await widget.repository.saveTranslationApiSettings(
        TranslationApiSettings(
          endpoint: _apiEndpoint.text,
          model: _apiModel.text,
          targetLanguage: _targetLanguage,
          glossary: _apiGlossary.text,
          contextWindowSize: currentTranslation.contextWindowSize,
          customPrompt: currentTranslation.customPrompt,
          reasoningEffort: currentTranslation.reasoningEffort,
          maxConcurrency: currentTranslation.maxConcurrency,
          customHeaders: currentTranslation.customHeaders,
          promptTemplate: currentTranslation.promptTemplate,
        ),
      );
      await widget.repository.saveVideoSubtitleSettings(
        VideoSubtitleSettings(
          subtitlesEnabled: false,
          translationEnabled: false,
          cacheEnabled: _videoSubtitleCacheEnabled,
          displayMode: VideoSubtitleDisplayMode.off,
        ),
      );
      final String key = _apiKey.text.trim();
      if (key.isEmpty) {
        await widget.repository.translationSecrets.deleteApiKey();
      } else {
        await widget.repository.translationSecrets.saveApiKey(key);
      }
      await widget.controller.applyConfig(next);
      widget.controller.setOfflineMode(_offlineMode);
      if (!mounted) return;
      Navigator.of(context).pop();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = '保存设置失败：$error';
      });
    }
  }

  Future<void> _testConnection() async {
    if (_loading || _saving || _testingConnection || _loadingModels) return;
    final String apiKey = _apiKey.text.trim();
    if (apiKey.isEmpty) {
      setState(() {
        _connectionStatus = null;
        _errorText = '连接测试失败：请先输入 API Key';
      });
      return;
    }
    final String endpoint = _apiEndpoint.text.trim();
    final String model = _apiModel.text.trim();
    setState(() {
      _testingConnection = true;
      _errorText = null;
      _connectionStatus = '正在测试 ${_safeEndpoint(endpoint)} / 模型 $model…';
    });
    final ApiTranslationProvider provider;
    try {
      // 与其它入口共用同一套构造逻辑，避免新增字段时接线漂移。
      provider = ApiTranslationProvider.fromSettings(
        apiKey: apiKey,
        settings: _currentTranslationSettings(
          await widget.repository.loadTranslationApiSettings(),
        ),
      );
      try {
        await provider.testConnection(targetLanguage: _targetLanguage);
        if (!mounted) return;
        setState(() {
          _connectionStatus =
              '连接成功：${_safeEndpoint(endpoint)} / 模型 $model 已返回响应';
        });
      } finally {
        provider.close();
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _connectionStatus = null;
        _errorText =
            '连接失败（${_safeEndpoint(endpoint)} / 模型 $model）：'
            '${_redactApiKey(error.toString(), apiKey)}';
      });
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }

  Future<void> _fetchModels() async {
    if (_loading || _saving || _testingConnection || _loadingModels) return;
    final String apiKey = _apiKey.text.trim();
    if (apiKey.isEmpty) {
      setState(() {
        _connectionStatus = null;
        _errorText = '获取模型失败：请先输入 API Key';
      });
      return;
    }
    final String endpoint = _apiEndpoint.text.trim();
    setState(() {
      _loadingModels = true;
      _errorText = null;
      _connectionStatus = '正在获取 ${_safeEndpoint(endpoint)} 的模型列表…';
    });
    try {
      final String savedHeaders =
          await widget.repository.translationSecrets.readCustomHeaders() ??
          '';
      final List<String> models = await fetchTranslationModels(
        apiKey: apiKey,
        endpoint: endpoint,
        customHeaders: savedHeaders,
      );
      if (!mounted) return;
      final String currentModel = _apiModel.text.trim();
      final List<String> options = <String>[
        if (currentModel.isNotEmpty && !models.contains(currentModel))
          currentModel,
        ...models,
      ];
      setState(() {
        _availableModels = options;
        _connectionStatus = '已获取 ${models.length} 个模型，可选择或手动填写模型名';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _availableModels = <String>[];
        _connectionStatus = null;
        _errorText =
            '获取模型失败（${_safeEndpoint(endpoint)}）：'
            '${_redactApiKey(error.toString(), apiKey)}';
      });
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  TranslationApiSettings _currentTranslationSettings(
    TranslationApiSettings current,
  ) => TranslationApiSettings(
    endpoint: _apiEndpoint.text,
    model: _apiModel.text,
    targetLanguage: _targetLanguage,
    glossary: _apiGlossary.text,
    contextWindowSize: current.contextWindowSize,
    customPrompt: current.customPrompt,
    reasoningEffort: current.reasoningEffort,
    maxConcurrency: current.maxConcurrency,
    customHeaders: current.customHeaders,
    promptTemplate: current.promptTemplate,
  );

  void _onTranslationFieldChanged(String _) {
    if (_selectedPresetId != null) {
      setState(() => _selectedPresetId = null);
    }
  }

  void _onTranslationEndpointChanged(String _) {
    setState(() {
      _availableModels = <String>[];
      _selectedPresetId = null;
    });
  }

  void _onTranslationApiKeyChanged(String _) {
    if (_availableModels.isEmpty && _selectedPresetId == null) return;
    setState(() {
      _availableModels = <String>[];
      _selectedPresetId = null;
    });
  }

  Future<void> _applyTranslationPreset(String id) async {
    TranslationProviderPreset? selected;
    for (final TranslationProviderPreset preset in _translationPresets) {
      if (preset.id == id) {
        selected = preset;
        break;
      }
    }
    if (selected == null) return;
    final TranslationApiSettings settings = selected.settings;
    _apiEndpoint.text = settings.endpoint;
    _apiModel.text = settings.model;
    _apiGlossary.text = settings.glossary;
    _targetLanguage = settings.targetLanguage.trim().isEmpty
        ? kDefaultTranslationTargetLanguage
        : settings.targetLanguage.trim();
    setState(() {
      _selectedPresetId = selected!.id;
      _availableModels = <String>[];
    });
    // 思考强度、并发、提示词模板在本页没有输入控件，应用预设时必须随表单
    // 一起落盘，否则点「保存设置」时又会被仓库里的旧值覆盖回去。
    // 上下文窗口、自定义 Prompt 与请求头不属于预设内容，沿用仓库现值。
    try {
      final TranslationApiSettings current =
          await widget.repository.loadTranslationApiSettings();
      await widget.repository.saveTranslationApiSettings(
        TranslationApiSettings(
          endpoint: settings.endpoint,
          model: settings.model,
          targetLanguage: _targetLanguage,
          glossary: settings.glossary,
          contextWindowSize: current.contextWindowSize,
          customPrompt: current.customPrompt,
          reasoningEffort: settings.reasoningEffort,
          maxConcurrency: settings.maxConcurrency,
          customHeaders: current.customHeaders,
          promptTemplate: settings.promptTemplate,
        ),
      );
      if (!mounted) return;
      setState(() => _errorText = null);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _errorText = '应用翻译服务预设失败：$error');
    }
  }

  Future<void> _saveTranslationPreset() async {
    if (_loading || _saving || _testingConnection || _loadingModels) return;
    final TextEditingController nameController = TextEditingController(
      text: _translationPresets
          .where(
            (TranslationProviderPreset preset) =>
                preset.id == _selectedPresetId,
          )
          .map((TranslationProviderPreset preset) => preset.name)
          .firstOrNull,
    );
    final String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('保存翻译服务预设'),
          content: TextField(
            key: const Key('translationPresetName'),
            controller: nameController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '预设名称',
              hintText: '例如：工作账号、备用服务',
            ),
            onSubmitted: (String value) => Navigator.of(context).pop(value),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(nameController.text),
              child: const Text('保存'),
            ),
          ],
        ),
      );
    } finally {
      nameController.dispose();
    }
    if (name == null || !mounted) return;
    try {
      // 更新旧预设时沿用预设里已有的思考强度、并发与提示词模板：本页没有
      // 这些输入控件，不能拿其它页面改过的全局值把它们悄悄覆盖。
      final TranslationApiSettings repo =
          await widget.repository.loadTranslationApiSettings();
      final TranslationProviderPreset? existing = _selectedPresetId == null
          ? null
          : _translationPresets
                .where(
                  (TranslationProviderPreset preset) =>
                      preset.id == _selectedPresetId,
                )
                .firstOrNull;
      final TranslationApiSettings base = existing == null
          ? repo
          : TranslationApiSettings(
              endpoint: repo.endpoint,
              model: repo.model,
              targetLanguage: repo.targetLanguage,
              glossary: repo.glossary,
              contextWindowSize: repo.contextWindowSize,
              customPrompt: repo.customPrompt,
              reasoningEffort: existing.settings.reasoningEffort,
              maxConcurrency: existing.settings.maxConcurrency,
              customHeaders: repo.customHeaders,
              promptTemplate: existing.settings.promptTemplate,
            );
      final List<TranslationProviderPreset> presets = await widget.repository
          .saveTranslationProviderPreset(
            name: name,
            settings: _currentTranslationSettings(base),
            id: _selectedPresetId,
          );
      if (!mounted) return;
      final String normalizedName = name.trim();
      final TranslationProviderPreset? saved = presets
          .where(
            (TranslationProviderPreset preset) => preset.name == normalizedName,
          )
          .firstOrNull;
      setState(() {
        _translationPresets = presets;
        _selectedPresetId = saved?.id;
        _errorText = null;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已保存翻译服务预设“$normalizedName”')));
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _errorText = '保存翻译服务预设失败：$error');
    }
  }

  Future<void> _deleteTranslationPreset() async {
    if (_loading ||
        _saving ||
        _testingConnection ||
        _loadingModels ||
        _selectedPresetId == null) {
      return;
    }
    final TranslationProviderPreset? selected = _translationPresets
        .where(
          (TranslationProviderPreset preset) => preset.id == _selectedPresetId,
        )
        .firstOrNull;
    if (selected == null) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除翻译服务预设？'),
        content: Text('将删除预设“${selected.name}”，不会影响当前已填写的配置。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final List<TranslationProviderPreset> presets = await widget.repository
          .deleteTranslationProviderPreset(selected.id);
      if (!mounted) return;
      setState(() {
        _translationPresets = presets;
        _selectedPresetId = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _errorText = '删除翻译服务预设失败：$error');
    }
  }

  List<String> _translationLanguageOptions() {
    final List<String> options = <String>[...kTranslationLanguages];
    final String target = _targetLanguage.trim();
    if (target.isNotEmpty && !options.contains(target)) options.add(target);
    return options;
  }

  Future<void> _deleteModel() async {
    if (_saving || _asrBusy || !widget.controller.modelReady) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除本地模型？'),
        content: Text(
          '将删除约 ${_formatBytes(widget.controller.modelBytes)} 的模型文件。下次识别前需要重新下载。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await widget.controller.deleteModel();
  }

  @override
  Widget build(BuildContext context) {
    final bool disabled =
        _loading || _saving || _testingConnection || _loadingModels || _asrBusy;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: <Widget>[
                Text('识别设置', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const Key('settingsLanguage'),
                  initialValue: _language,
                  decoration: const InputDecoration(
                    labelText: '识别语言（原音频）',
                    helperText: '主要是日语时选日文；多语种混合时选自动检测。不会改变翻译目标语言。',
                    helperMaxLines: 3,
                  ),
                  onChanged: disabled
                      ? null
                      : (String? value) {
                          if (value != null) setState(() => _language = value);
                        },
                  items: <DropdownMenuItem<String>>[
                    for (final String code in kLanguages)
                      DropdownMenuItem<String>(
                        value: code,
                        child: Text(kLanguageLabels[code] ?? code),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  key: const Key('settingsThreads'),
                  initialValue: _numThreads,
                  decoration: const InputDecoration(labelText: '识别线程数'),
                  onChanged: disabled
                      ? null
                      : (int? value) {
                          if (value != null) {
                            setState(() => _numThreads = value);
                          }
                        },
                  items: <DropdownMenuItem<int>>[
                    for (final int value in <int>[
                      1,
                      2,
                      3,
                      4,
                      5,
                      6,
                      7,
                      8,
                      9,
                      10,
                      11,
                      12,
                      13,
                      14,
                      15,
                      16,
                    ])
                      DropdownMenuItem<int>(
                        value: value,
                        child: Text('$value'),
                      ),
                  ],
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用标点与数字规范化'),
                  subtitle: const Text('输出字幕时保留标点和阿拉伯数字'),
                  value: _useItn,
                  onChanged: disabled
                      ? null
                      : (bool value) => setState(() => _useItn = value),
                ),
                Text('翻译', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                if (_translationPresets.isNotEmpty) ...<Widget>[
                  DropdownButtonFormField<String>(
                    key: const Key('translationProviderPreset'),
                    initialValue: _selectedPresetId,
                    decoration: const InputDecoration(
                      labelText: '翻译服务预设',
                      hintText: '选择已保存的 endpoint、模型和术语表组合',
                    ),
                    onChanged: disabled
                        ? null
                        : (String? value) {
                            if (value != null) _applyTranslationPreset(value);
                          },
                    items: <DropdownMenuItem<String>>[
                      for (final TranslationProviderPreset preset
                          in _translationPresets)
                        DropdownMenuItem<String>(
                          value: preset.id,
                          child: Text(preset.name),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('saveTranslationPreset'),
                        onPressed: disabled ? null : _saveTranslationPreset,
                        icon: const Icon(Icons.bookmark_add_outlined),
                        label: const Text('保存为预设'),
                      ),
                    ),
                    if (_selectedPresetId != null) ...<Widget>[
                      const SizedBox(width: 8),
                      IconButton(
                        key: const Key('deleteTranslationPreset'),
                        tooltip: '删除当前预设',
                        onPressed: disabled ? null : _deleteTranslationPreset,
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('translationApiEndpoint'),
                  controller: _apiEndpoint,
                  enabled: !disabled,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.url,
                  onChanged: _onTranslationEndpointChanged,
                  decoration: const InputDecoration(
                    labelText: '翻译 API 地址',
                    hintText: 'OpenAI-compatible /v1/chat/completions 地址',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const Key('translationTargetLanguage'),
                  initialValue: _targetLanguage,
                  decoration: const InputDecoration(
                    labelText: '翻译目标语言',
                    helperText: '仅决定译文语言，不影响原文识别。检查识别结果时可切换为仅原文。',
                    helperMaxLines: 3,
                  ),
                  onChanged: disabled
                      ? null
                      : (String? value) {
                          if (value != null) {
                            setState(() {
                              _targetLanguage = value;
                              _selectedPresetId = null;
                            });
                          }
                        },
                  items: <DropdownMenuItem<String>>[
                    for (final String code in _translationLanguageOptions())
                      DropdownMenuItem<String>(
                        value: code,
                        child: Text(kTranslationLanguageLabels[code] ?? code),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('translationApiModel'),
                  controller: _apiModel,
                  enabled: !disabled,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: _onTranslationFieldChanged,
                  decoration: const InputDecoration(
                    labelText: '翻译模型名称',
                    hintText: '可手动填写，也可从下方列表选择',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const Key('fetchTranslationModels'),
                    onPressed: disabled ? null : _fetchModels,
                    icon: _loadingModels
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined),
                    label: Text(_loadingModels ? '获取模型中…' : '获取模型列表'),
                  ),
                ),
                if (_availableModels.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  InputDecorator(
                    key: const Key('translationModelSelector'),
                    decoration: const InputDecoration(
                      labelText: '已获取的模型',
                      border: OutlineInputBorder(),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _availableModels.contains(_apiModel.text.trim())
                            ? _apiModel.text.trim()
                            : null,
                        hint: const Text('选择模型后填入名称'),
                        items: <DropdownMenuItem<String>>[
                          for (final String model in _availableModels)
                            DropdownMenuItem<String>(
                              value: model,
                              child: Text(
                                model,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: disabled
                            ? null
                            : (String? value) {
                                if (value == null) return;
                                setState(() {
                                  _apiModel.text = value;
                                  _selectedPresetId = null;
                                });
                              },
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                TextField(
                  key: const Key('translationGlossary'),
                  controller: _apiGlossary,
                  enabled: !disabled,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.multiline,
                  minLines: 3,
                  maxLines: 8,
                  onChanged: _onTranslationFieldChanged,
                  decoration: const InputDecoration(
                    labelText: '翻译术语表（可选）',
                    hintText: '每行填写：原词=译词；空行或 # 开头的行会被忽略',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('translationApiKey'),
                  controller: _apiKey,
                  enabled: !disabled,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: _onTranslationApiKeyChanged,
                  decoration: const InputDecoration(
                    labelText: '第三方翻译 API Key',
                    hintText: '留空可清除已保存的 Key',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                if (widget.repository.translationSecrets.sessionOnly)
                  Text(
                    '当前系统安全存储不可用，API Key 只保存在本次运行内；退出应用后需要重新输入。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  )
                else
                  const Text('API 地址和模型名保存到普通设置；API Key 只保存到系统安全存储。'),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('testTranslationConnection'),
                  onPressed: disabled ? null : _testConnection,
                  icon: _testingConnection
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: Text(_testingConnection ? '测试连接中…' : '测试 API 连接'),
                ),
                if (_connectionStatus != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    _connectionStatus!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
                const Divider(height: 24),
                Text('视频字幕', style: Theme.of(context).textTheme.titleMedium),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.closed_caption_off_outlined),
                  title: Text('播放页默认不加载字幕和翻译'),
                  subtitle: Text('打开视频后，可在播放页选择仅加载已有字幕或缺失时自动识别。'),
                ),
                SwitchListTile.adaptive(
                  key: const Key('videoSubtitleCacheEnabled'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动缓存视频字幕'),
                  subtitle: const Text('选择“缺失时自动识别”后缓存字幕，并预处理列表中的后续视频'),
                  value: _videoSubtitleCacheEnabled,
                  onChanged: disabled
                      ? null
                      : (bool value) =>
                            setState(() => _videoSubtitleCacheEnabled = value),
                ),
                const Divider(height: 24),
                Text('实时识别', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                _ValueSlider(
                  label: '临时结果间隔',
                  valueText: _partialInterval == 0
                      ? '关闭'
                      : '${_partialInterval.toStringAsFixed(1)} 秒',
                  value: _partialInterval,
                  min: 0,
                  max: 3,
                  divisions: 12,
                  enabled: !disabled,
                  onChanged: (double value) =>
                      setState(() => _partialInterval = value),
                ),
                const SizedBox(height: 8),
                const Divider(height: 24),
                Text(
                  '语音检测与输入音量（文件、视频、实时通用）',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    OutlinedButton(
                      key: const Key('quietSpeechPreset'),
                      onPressed: disabled
                          ? null
                          : () => setState(() {
                              _vadThreshold = 0.35;
                              _minSilenceDuration = 0.5;
                              _minSpeechDuration = 0.15;
                              _inputGainDb = 6;
                            }),
                      child: const Text('应用小声语音预设'),
                    ),
                    TextButton(
                      key: const Key('standardSpeechPreset'),
                      onPressed: disabled
                          ? null
                          : () => setState(() {
                              const VadConfig defaults = VadConfig();
                              _vadThreshold = defaults.threshold;
                              _minSilenceDuration = defaults.minSilenceDuration;
                              _minSpeechDuration = defaults.minSpeechDuration;
                              _inputGainDb = 0;
                            }),
                      child: const Text('恢复标准语音参数'),
                    ),
                  ],
                ),
                const Text(
                  '小声预设：阈值 0.35、句末静音 0.50 秒、最短语音 0.15 秒、增益 +6 dB。需要保存后重新转写；不会自动切换识别语言。',
                ),
                _ValueSlider(
                  label: '语音检测阈值（越低越容易接收小声语音）',
                  valueText: _vadThreshold.toStringAsFixed(2),
                  value: _vadThreshold,
                  min: 0.1,
                  max: 0.9,
                  divisions: 16,
                  enabled: !disabled,
                  onChanged: (double value) =>
                      setState(() => _vadThreshold = value),
                ),
                const Text('这是语音概率阈值，不是音量大小。降低可能增加噪声误识别。'),
                Text(
                  '当前最短语音：${_minSpeechDuration.toStringAsFixed(2)} 秒；更短的片段会被过滤。',
                ),
                _ValueSlider(
                  label: '识别输入增益',
                  valueText: _inputGainDb == 0
                      ? '关闭（0 dB）'
                      : '+${_inputGainDb.toStringAsFixed(0)} dB',
                  value: _inputGainDb,
                  min: 0,
                  max: 12,
                  divisions: 12,
                  enabled: !disabled,
                  onChanged: (double value) =>
                      setState(() => _inputGainDb = value),
                ),
                const Text(
                  '只增强送入识别器的音频，原文件和播放音量不变。增益也会放大噪声；峰值限幅，过高可能失真，建议先试 +6 dB。',
                ),
                _ValueSlider(
                  label: '句末静音时长',
                  valueText: '${_minSilenceDuration.toStringAsFixed(2)} 秒',
                  value: _minSilenceDuration,
                  min: 0.1,
                  max: 1.5,
                  divisions: 28,
                  enabled: !disabled,
                  onChanged: (double value) =>
                      setState(() => _minSilenceDuration = value),
                ),
                const Divider(height: 24),
                Text('模型', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  widget.controller.modelReady
                      ? '模型已就绪，占用 ${_formatBytes(widget.controller.modelBytes)}'
                      : '${widget.controller.modelStatus} · '
                          '需下载${widget.controller.currentInspection?.downloadLabel ?? widget.controller.currentModel.sizeLabel}',
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('离线模式'),
                  subtitle: const Text('自动准备模型时不联网；设置页仍可手动下载'),
                  value: _offlineMode,
                  onChanged: disabled
                      ? null
                      : (bool value) => setState(() => _offlineMode = value),
                ),
                if (widget.controller.busy) ...<Widget>[
                  LinearProgressIndicator(value: widget.controller.progress),
                  if (widget.controller.statusText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(widget.controller.statusText),
                    ),
                ],
                Row(
                  children: <Widget>[
                    if (!widget.controller.modelReady)
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: disabled
                              ? null
                              : widget.controller.downloadModel,
                          icon: const Icon(Icons.download),
                          label: Text(widget.controller.currentInspection?.repair == true
                              ? '修复缺项' : '下载模型'),
                        ),
                      ),
                    if (widget.controller.modelReady)
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: disabled ? null : _deleteModel,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('删除模型'),
                        ),
                      ),
                  ],
                ),
                if (_errorText != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    _errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: disabled ? null : _save,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? '保存中…' : '保存设置'),
                ),
              ],
            ),
    );
  }

  bool get _asrBusy =>
      widget.controller.busy || (widget.externalAsrBusy?.call() ?? false);
}

String _safeEndpoint(String value) {
  try {
    final Uri uri = Uri.parse(value);
    if (uri.host.isEmpty) return '<无效地址>';
    return uri.replace(userInfo: '', query: '', fragment: '').toString();
  } on FormatException {
    return '<无效地址>';
  }
}

String _redactApiKey(String message, String apiKey) {
  if (apiKey.isEmpty) return message;
  return message.replaceAll(apiKey, '[API Key 已隐藏]');
}

String _formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _ValueSlider extends StatelessWidget {
  const _ValueSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(label)),
            Text(valueText, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: valueText,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
