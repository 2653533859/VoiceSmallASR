/// Vimpo 1:1 像素级「AI 服务」设置面板（专注第三方自定义 OpenAI-Compatible 服务）。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/translation/translation_provider.dart';
import 'package:vsasr_app/src/ui/settings/settings_widgets.dart';
import 'package:vsasr_app/src/ui/theme/studio_theme.dart';

class VimpoAiSettingsView extends StatefulWidget {
  const VimpoAiSettingsView({
    super.key,
    this.repository,
  });

  final AppSettingsRepository? repository;

  @override
  State<VimpoAiSettingsView> createState() => _VimpoAiSettingsViewState();
}

class _VimpoAiSettingsViewState extends State<VimpoAiSettingsView> {
  late final AppSettingsRepository _repo = widget.repository ?? AppSettingsRepository();
  final TextEditingController _endpointController = TextEditingController(text: 'https://api.deepseek.com/v1');
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _modelController = TextEditingController(text: 'deepseek-chat');

  bool _obscureApiKey = true;
  bool _isTesting = false;
  bool _sessionOnly = false;
  bool _saving = false;
  bool _saved = false;
  Timer? _saveTimer;
  String? _testResult;
  bool? _testSuccess;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer?.cancel();
      unawaited(_saveSettings());
    } else {
      _saveTimer?.cancel();
    }
    _endpointController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  void _scheduleAutoSave() {
    _saveTimer?.cancel();
    setState(() {
      _saving = true;
      _saved = false;
    });
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_saveSettings());
    });
  }

  Future<void> _loadSettings() async {
    final settings = await _repo.loadTranslationApiSettings();
    final key = await _repo.translationSecrets.readApiKey();
    if (!mounted) return;
    setState(() {
      _endpointController.text = settings.endpoint.isNotEmpty ? settings.endpoint : 'https://api.deepseek.com/v1';
      _modelController.text = settings.model.isNotEmpty ? settings.model : 'deepseek-chat';
      if (key != null) _apiKeyController.text = key;
      _sessionOnly = _repo.translationSecrets.sessionOnly;
    });
  }

  Future<void> _saveSettings() async {
    final String key = _apiKeyController.text.trim();
    final String endpoint = _endpointController.text.trim();
    final String model = _modelController.text.trim();
    if (key.isNotEmpty) {
      await _repo.translationSecrets.saveApiKey(key);
    } else {
      await _repo.translationSecrets.deleteApiKey();
    }

    final current = await _repo.loadTranslationApiSettings();
    final updated = TranslationApiSettings(
      endpoint: endpoint,
      model: model,
      targetLanguage: current.targetLanguage,
      glossary: current.glossary,
      contextWindowSize: current.contextWindowSize,
      customPrompt: current.customPrompt,
      reasoningEffort: current.reasoningEffort,
      maxConcurrency: current.maxConcurrency,
      customHeaders: current.customHeaders,
      promptTemplate: current.promptTemplate,
    );
    await _repo.saveTranslationApiSettings(updated);
    if (mounted) {
      setState(() {
        _sessionOnly = _repo.translationSecrets.sessionOnly;
        _saving = false;
        _saved = true;
      });
    }
  }

  Future<void> _testConnection() async {
    final endpoint = _endpointController.text.trim();
    final key = _apiKeyController.text.trim();
    final model = _modelController.text.trim();

    if (endpoint.isEmpty || key.isEmpty) {
      setState(() {
        _testSuccess = false;
        _testResult = '请先填写 Endpoint 与 API Key';
      });
      return;
    }

    setState(() {
      _isTesting = true;
      _testResult = null;
      _testSuccess = null;
    });

    final stopwatch = Stopwatch()..start();
    // 直接复刻真实翻译的整条链路（端点归一化、自定义请求头、Responses 协议、
    // 响应解析），避免「测试连接成功，真实翻译却 404 / 解析失败」。
    final settings = await _repo.loadTranslationApiSettings();
    final String savedHeaders =
        await _repo.translationSecrets.readCustomHeaders() ?? '';
    final provider = ApiTranslationProvider(
      apiKey: key,
      endpoint: endpoint,
      model: model.isNotEmpty ? model : settings.model,
      customHeaders: savedHeaders,
      timeout: const Duration(seconds: 15),
    );
    try {
      await provider.testConnection(targetLanguage: settings.targetLanguage);
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _testSuccess = true;
        _testResult = '连接成功（耗时 ${stopwatch.elapsedMilliseconds} ms）';
      });
    } catch (e) {
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _testSuccess = false;
        _testResult = e is TranslationException ? '连接失败：${e.message}' : '请求异常: $e';
      });
    } finally {
      provider.close();
      if (mounted) {
        setState(() => _isTesting = false);
      }
    }
  }

  void _applyPreset(String name, String endpoint, String model) {
    setState(() {
      _endpointController.text = endpoint;
      _modelController.text = model;
    });
    unawaited(_saveSettings());
  }

  @override
  Widget build(BuildContext context) {
    return SettingsCenteredBody(
      children: <Widget>[
          Text(
            'AI 服务',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: StudioColors.textPrimary,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '配置第三方自定义 OpenAI Compatible 服务商（如 DeepSeek、OpenAI、SiliconFlow、Ollama 等），用于智能字幕翻译与上下文连贯生成。',
            style: TextStyle(fontSize: 12.5, color: StudioColors.warmTextQuaternary),
          ),
          if (_sessionOnly) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: StudioColors.warningSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: StudioColors.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: <Widget>[
                  Icon(CupertinoIcons.exclamationmark_triangle, size: 16, color: StudioColors.warningText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '当前环境无法访问系统钥匙串，API Key 仅在本次会话中保留，重启后需重新填写。',
                      style: TextStyle(fontSize: 12, color: StudioColors.warningText),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),

          // 常用预设快捷填入
          const SettingsSectionHeader('服务商快捷预设'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _buildPresetChip('DeepSeek (推荐高性价比)', 'https://api.deepseek.com/v1', 'deepseek-chat'),
              _buildPresetChip('SiliconFlow 硅基流动', 'https://api.siliconflow.cn/v1', 'Qwen/Qwen2.5-7B-Instruct'),
              _buildPresetChip('Ollama 本地大模型', 'http://localhost:11434/v1', 'qwen2.5:7b'),
              _buildPresetChip('OpenAI 官方', 'https://api.openai.com/v1', 'gpt-4o-mini'),
            ],
          ),
          const SizedBox(height: 20),

          // 分组: API 参数
          const SettingsSectionHeader('OpenAI 兼容接口配置'),
          SettingsCard(
            children: <Widget>[
              // Base URL
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Base URL / Endpoint', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _endpointController,
                    onChanged: (_) => _scheduleAutoSave(),
                    style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      hintText: 'https://api.deepseek.com/v1',
                      hintStyle: TextStyle(fontSize: 12, color: StudioColors.warmTextPlaceholder),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // API Key
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('API Key', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _apiKeyController,
                    obscureText: _obscureApiKey,
                    onChanged: (_) => _scheduleAutoSave(),
                    style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      hintText: 'sk-xxxxxxxxxxxxxxxxxxxxxxxx',
                      hintStyle: TextStyle(fontSize: 12, color: StudioColors.warmTextPlaceholder),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      suffixIcon: IconButton(
                        icon: Icon(_obscureApiKey ? CupertinoIcons.eye_slash : CupertinoIcons.eye, size: 16, color: StudioColors.warmTextQuaternary),
                        onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 模型名
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('Model Name', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: StudioColors.warmTextSecondary)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _modelController,
                    onChanged: (_) => _scheduleAutoSave(),
                    style: TextStyle(fontSize: 13, color: StudioColors.textPrimary),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: StudioColors.chromeFill,
                      hintText: 'deepseek-chat',
                      hintStyle: TextStyle(fontSize: 12, color: StudioColors.warmTextPlaceholder),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: StudioColors.inputBorder)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 底部操作栏：测试连接 + 自动保存状态
              Row(
                children: <Widget>[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: StudioColors.inputBorder),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    icon: _isTesting
                        ? SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: StudioColors.primary))
                        : Icon(CupertinoIcons.bolt, size: 14, color: StudioColors.primary),
                    label: Text(_isTesting ? '正在测试…' : '测试连接'),
                    onPressed: _isTesting ? null : _testConnection,
                  ),
                  const Spacer(),
                  SettingsSaveStatusPill(saving: _saving, saved: _saved),
                ],
              ),

              if (_testResult != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _testSuccess == true ? StudioColors.successSubtle : StudioColors.errorSubtle,
                    borderRadius: BorderRadius.circular(StudioRadius.sm),
                    border: Border.all(color: _testSuccess == true ? StudioColors.success : StudioColors.error, width: 0.8),
                  ),
                  child: Text(
                    _testResult!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: _testSuccess == true ? StudioColors.successText : StudioColors.errorText,
                    ),
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }

  Widget _buildPresetChip(String label, String endpoint, String model) {
    return ActionChip(
      backgroundColor: StudioColors.chromeCard,
      side: BorderSide(color: StudioColors.chromeOutline, width: 0.8),
      label: Text(label, style: TextStyle(fontSize: 11, color: StudioColors.warmTextSecondary)),
      onPressed: () => _applyPreset(label, endpoint, model),
    );
  }
}
