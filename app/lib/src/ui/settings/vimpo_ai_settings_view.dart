/// Vimpo 1:1 像素级「AI 服务」设置面板（专注第三方自定义 OpenAI-Compatible 服务）。
library;

import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:vsasr_app/src/translation/api_provider.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';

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
  String? _testResult;
  bool? _testSuccess;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _endpointController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final settings = await _repo.loadTranslationApiSettings();
    final key = await _repo.translationSecrets.readApiKey();
    if (!mounted) return;
    setState(() {
      _endpointController.text = settings.endpoint.isNotEmpty ? settings.endpoint : 'https://api.deepseek.com/v1';
      _modelController.text = settings.model.isNotEmpty ? settings.model : 'deepseek-chat';
      if (key != null) _apiKeyController.text = key;
    });
  }

  Future<void> _saveSettings() async {
    final key = _apiKeyController.text.trim();
    if (key.isNotEmpty) {
      await _repo.translationSecrets.saveApiKey(key);
    } else {
      await _repo.translationSecrets.deleteApiKey();
    }

    final current = await _repo.loadTranslationApiSettings();
    final updated = TranslationApiSettings(
      endpoint: _endpointController.text.trim(),
      model: _modelController.text.trim(),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('AI 服务配置已安全保存')),
      );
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
    try {
      final uri = Uri.parse(endpoint.endsWith('/') ? '${endpoint}chat/completions' : '$endpoint/chat/completions');
      // 连通性探测与真实翻译走同一份已保存配置，避免「测试成功但翻译失败」。
      final String savedHeaders =
          await _repo.translationSecrets.readCustomHeaders() ?? '';
      final res = await http.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $key',
          ...parseTranslationCustomHeaders(savedHeaders),
        },
        body: jsonEncode(<String, dynamic>{
          'model': model.isNotEmpty ? model : 'deepseek-chat',
          'messages': <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'ping'}
          ],
          'max_tokens': 5,
        }),
      ).timeout(const Duration(seconds: 10));

      stopwatch.stop();
      if (res.statusCode >= 200 && res.statusCode < 300) {
        setState(() {
          _testSuccess = true;
          _testResult = '连接成功 (${res.statusCode} OK，耗时 ${stopwatch.elapsedMilliseconds} ms)';
        });
      } else {
        setState(() {
          _testSuccess = false;
          _testResult = '连接失败 (HTTP ${res.statusCode}): ${res.body.length > 80 ? res.body.substring(0, 80) : res.body}';
        });
      }
    } catch (e) {
      stopwatch.stop();
      setState(() {
        _testSuccess = false;
        _testResult = '请求异常: $e';
      });
    } finally {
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
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF141210),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: <Widget>[
          const Text(
            'AI 服务',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: Color(0xFFEDEDED),
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '配置第三方自定义 OpenAI Compatible 服务商（如 DeepSeek、OpenAI、SiliconFlow、Ollama 等），用于智能字幕翻译与上下文连贯生成。',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF8A827A)),
          ),
          const SizedBox(height: 24),

          // 常用预设快捷填入
          _buildGroupHeader('服务商快捷预设'),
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
          _buildGroupHeader('OpenAI 兼容接口配置'),
          _buildSettingsCard(
            children: <Widget>[
              // Base URL
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('Base URL / Endpoint', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFD4CDC5))),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _endpointController,
                    style: const TextStyle(fontSize: 13, color: Color(0xFFEDEDED)),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF26211E),
                      hintText: 'https://api.deepseek.com/v1',
                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF6B635B)),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38312B))),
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
                  const Text('API Key', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFD4CDC5))),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _apiKeyController,
                    obscureText: _obscureApiKey,
                    style: const TextStyle(fontSize: 13, color: Color(0xFFEDEDED)),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF26211E),
                      hintText: 'sk-xxxxxxxxxxxxxxxxxxxxxxxx',
                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF6B635B)),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38312B))),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      suffixIcon: IconButton(
                        icon: Icon(_obscureApiKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 16, color: const Color(0xFF8A827A)),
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
                  const Text('Model Name', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFD4CDC5))),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _modelController,
                    style: const TextStyle(fontSize: 13, color: Color(0xFFEDEDED)),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF26211E),
                      hintText: 'deepseek-chat',
                      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF6B635B)),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF38312B))),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 底部操作栏：测试连接 + 保存
              Row(
                children: <Widget>[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF38312B)),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    icon: _isTesting
                        ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFFD97706)))
                        : const Icon(Icons.bolt_rounded, size: 14, color: Color(0xFFD97706)),
                    label: Text(_isTesting ? '正在测试…' : '测试连接'),
                    onPressed: _isTesting ? null : _testConnection,
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFD97706),
                      foregroundColor: const Color(0xFF141210),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 14),
                    label: const Text('保存配置', style: TextStyle(fontWeight: FontWeight.w700)),
                    onPressed: _saveSettings,
                  ),
                ],
              ),

              if (_testResult != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _testSuccess == true ? const Color(0xFF14291E) : const Color(0xFF2E1A1A),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: _testSuccess == true ? const Color(0xFF10B981) : const Color(0xFFEF4444), width: 0.8),
                  ),
                  child: Text(
                    _testResult!,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: _testSuccess == true ? const Color(0xFF34D399) : const Color(0xFFF87171),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPresetChip(String label, String endpoint, String model) {
    return ActionChip(
      backgroundColor: const Color(0xFF211D1A),
      side: const BorderSide(color: Color(0xFF2E2824), width: 0.8),
      label: Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFFD4CDC5))),
      onPressed: () => _applyPreset(label, endpoint, model),
    );
  }

  Widget _buildGroupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4),
      child: Text(
        title,
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF8A827A), letterSpacing: 0.3),
      ),
    );
  }

  Widget _buildSettingsCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1917),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF26211E), width: 0.8),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}
